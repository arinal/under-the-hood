//! MPEG-1 video decoder core: turns a parsed bitstream into YUV frames.
//!
//! Decoding proceeds macroblock by macroblock. Each macroblock is a 16x16 luma
//! region plus two 8x8 chroma regions (4:2:0).
//!
//!   - Intra (I) macroblocks: decode DC + AC coefficients, dequantize, inverse
//!     DCT, and write the samples directly into the frame.
//!   - Inter (P) macroblocks: copy a motion-compensated region from the previous
//!     reference frame (motion.zig), then add the decoded residual on top. Some
//!     macroblocks are skipped entirely and copied verbatim from the reference —
//!     that is where most of the compression of moving video comes from.

const std = @import("std");
const BitReader = @import("bitreader.zig").BitReader;
const headers = @import("headers.zig");
const vlc = @import("vlc.zig");
const dct_vlc = @import("dct_vlc.zig");
const idct = @import("idct.zig");
const motion = @import("motion.zig");

const zigzag = headers.zigzag;
const PictureType = headers.PictureType;

/// A decoded picture in planar YUV 4:2:0.
pub const Frame = struct {
    width: u32,
    height: u32,
    y: []u8,
    cb: []u8,
    cr: []u8,
    alloc: std.mem.Allocator,

    pub fn init(alloc: std.mem.Allocator, mb_w: u32, mb_h: u32) !Frame {
        // Allocate to macroblock-aligned dimensions to simplify writes.
        const w = mb_w * 16;
        const h = mb_h * 16;
        const cw = mb_w * 8;
        const ch = mb_h * 8;
        const f = Frame{
            .width = w,
            .height = h,
            .y = try alloc.alloc(u8, w * h),
            .cb = try alloc.alloc(u8, cw * ch),
            .cr = try alloc.alloc(u8, cw * ch),
            .alloc = alloc,
        };
        @memset(f.y, 0);
        @memset(f.cb, 128);
        @memset(f.cr, 128);
        return f;
    }

    pub fn deinit(self: *Frame) void {
        self.alloc.free(self.y);
        self.alloc.free(self.cb);
        self.alloc.free(self.cr);
    }

    pub fn lumaStride(self: *const Frame) u32 {
        return self.width;
    }
    pub fn chromaStride(self: *const Frame) u32 {
        return self.width / 2;
    }
    pub fn chromaHeight(self: *const Frame) u32 {
        return self.height / 2;
    }
};

pub const Decoder = struct {
    alloc: std.mem.Allocator,
    seq: headers.SequenceHeader,
    quant_scale: u32 = 1,

    // Per-picture state.
    picture_type: PictureType = .intra,
    full_pel_forward: bool = false,
    forward_r_size: u5 = 0,

    // DC predictors for intra coding (one per component), reset per slice / on
    // non-intra macroblocks.
    dc_pred: [3]i32 = .{ 128, 128, 128 },

    // Forward motion vector predictors (carried between macroblocks in a slice).
    mv_fwd_h: i32 = 0,
    mv_fwd_v: i32 = 0,

    pub fn init(alloc: std.mem.Allocator, seq: headers.SequenceHeader) Decoder {
        return .{ .alloc = alloc, .seq = seq };
    }

    /// Decode a whole picture into `frame`. For P-pictures, `ref` is the
    /// previously decoded reference frame. `br` must be positioned just after
    /// the picture header (the picture-level fields are passed in).
    pub fn decodePicture(
        self: *Decoder,
        br: *BitReader,
        frame: *Frame,
        ref: ?*const Frame,
        ph: headers.PictureHeader,
    ) !void {
        self.picture_type = ph.picture_type;
        self.full_pel_forward = ph.full_pel_forward;
        // r_size = forward_f_code - 1 (f_code 0 is illegal for P).
        self.forward_r_size = if (ph.forward_f_code > 0) @intCast(ph.forward_f_code - 1) else 0;

        while (true) {
            const code = br.findStartCode() orelse break;
            if (code < 0x01 or code > 0xAF) break; // not a slice: picture done
            try self.decodeSlice(br, frame, ref);
        }
    }

    fn decodeSlice(self: *Decoder, br: *BitReader, frame: *Frame, ref: ?*const Frame) !void {
        const slice_vert = br.data[br.bytePos() + 3]; // slice start code = vertical position
        br.skipBits(32);

        self.quant_scale = br.readBits(5);
        while (br.readBit() == 1) {
            _ = br.readBits(8); // extra slice information
        }

        // Reset predictors at the start of each slice.
        self.dc_pred = .{ 128, 128, 128 };
        self.mv_fwd_h = 0;
        self.mv_fwd_v = 0;

        const mb_width = self.seq.mb_width;
        // The macroblock address is a linear index; the first increment of a
        // slice is relative to the start of the previous row.
        var mb_addr: i64 = @as(i64, slice_vert - 1) * @as(i64, mb_width) - 1;
        var slice_begin = true;

        while (true) {
            if (br.bitsLeft() < 24) break;
            if (br.peekBits(23) == 0) break; // next start code

            // macroblock_address_increment (escapes add 33, stuffing ignored).
            var inc: i32 = 0;
            while (true) {
                const v = try vlc.mb_addr_inc.read(br);
                if (v == vlc.MB_ESCAPE) {
                    inc += 33;
                } else if (v == vlc.MB_STUFFING) {
                    continue;
                } else {
                    inc += v;
                    break;
                }
            }

            if (slice_begin) {
                slice_begin = false;
                mb_addr += inc;
            } else {
                // Skipped macroblocks (increment > 1): in a P-picture they are
                // copied from the reference with a zero motion vector, and they
                // reset the predictors.
                if (inc > 1) {
                    self.dc_pred = .{ 128, 128, 128 };
                    self.mv_fwd_h = 0;
                    self.mv_fwd_v = 0;
                    var skip = inc - 1;
                    while (skip > 0) : (skip -= 1) {
                        mb_addr += 1;
                        if (ref) |r| self.copyFromRef(frame, r, @intCast(mb_addr), 0, 0);
                    }
                }
                mb_addr += 1;
            }

            const mbx: u32 = @intCast(@mod(mb_addr, mb_width));
            const mby: u32 = @intCast(@divFloor(mb_addr, mb_width));

            try self.decodeMacroblock(br, frame, ref, mbx, mby);
        }
    }

    fn decodeMacroblock(
        self: *Decoder,
        br: *BitReader,
        frame: *Frame,
        ref: ?*const Frame,
        mbx: u32,
        mby: u32,
    ) !void {
        const mtype = try self.readMacroblockType(br);

        if (mtype & vlc.MB_QUANT != 0) {
            self.quant_scale = br.readBits(5);
        }

        const is_intra = mtype & vlc.MB_INTRA != 0;

        if (is_intra) {
            // Intra macroblocks reset motion vector predictors.
            self.mv_fwd_h = 0;
            self.mv_fwd_v = 0;
        } else {
            // Non-intra macroblocks reset DC predictors.
            self.dc_pred = .{ 128, 128, 128 };

            // Forward motion vector (P-pictures).
            if (mtype & vlc.MB_MOTION_FWD != 0) {
                self.mv_fwd_h = try motion.decodeComponent(br, self.forward_r_size, self.mv_fwd_h);
                self.mv_fwd_v = try motion.decodeComponent(br, self.forward_r_size, self.mv_fwd_v);
            } else {
                // No motion info: predict with zero vector.
                self.mv_fwd_h = 0;
                self.mv_fwd_v = 0;
            }

            // Motion-compensated prediction from the reference frame.
            if (ref) |r| {
                var h = self.mv_fwd_h;
                var v = self.mv_fwd_v;
                if (self.full_pel_forward) {
                    h <<= 1;
                    v <<= 1;
                }
                self.predict(frame, r, mbx, mby, h, v);
            }
        }

        // Coded block pattern: which of the 6 blocks carry residual coefficients.
        const cbp: u6 = if (mtype & vlc.MB_PATTERN != 0)
            @intCast(try vlc.coded_block_pattern.read(br))
        else if (is_intra)
            0x3f
        else
            0;

        var coeffs: [64]i32 = undefined;
        var pixels: [64]i32 = undefined;

        // Blocks 0..3 luma, 4 = Cb, 5 = Cr. Mask is MSB-first (block 0 = 0x20).
        var block: u3 = 0;
        while (block < 6) : (block += 1) {
            const mask = @as(u6, 0x20) >> block;
            if (cbp & mask == 0) continue;

            const comp: u2 = if (block < 4) 0 else if (block == 4) 1 else 2;
            if (is_intra) {
                try self.decodeIntraBlock(br, comp, &coeffs);
            } else {
                try self.decodeNonIntraBlock(br, &coeffs);
            }
            idct.idct8x8(&coeffs, &pixels);
            self.writeOrAddBlock(frame, block, mbx, mby, &pixels, is_intra);
        }
    }

    fn readMacroblockType(self: *Decoder, br: *BitReader) !i32 {
        return switch (self.picture_type) {
            .intra => try vlc.mb_type_i.read(br),
            .predictive => try vlc.mb_type_p.read(br),
            else => error.UnsupportedPictureType,
        };
    }

    /// Decode one intra block's coefficients into `out` (raster order, dequantized).
    fn decodeIntraBlock(self: *Decoder, br: *BitReader, comp: u2, out: *[64]i32) !void {
        @memset(out, 0);
        const intra_q = self.seq.intra_quant;

        // DC: size VLC + differential, predicted from the previous block of the
        // same component.
        const dc_size: i32 = if (comp == 0)
            try vlc.dct_dc_size_luma.read(br)
        else
            try vlc.dct_dc_size_chroma.read(br);

        var dc_diff: i32 = 0;
        if (dc_size > 0) {
            const bits = br.readBits(@intCast(dc_size));
            dc_diff = decodeDcDiff(bits, @intCast(dc_size));
        }
        self.dc_pred[comp] += dc_diff;
        out[0] = self.dc_pred[comp] * 8; // intra DC step is fixed at 8

        // AC: run-level codes until End-of-Block. Intra DC was coded separately,
        // so every AC uses the dct_coeff_next context (is_first = false).
        var idx: usize = 1;
        while (true) {
            const r = try dct_vlc.read(br, false);
            var run: usize = undefined;
            var level: i32 = undefined;
            switch (r) {
                .end_of_block => break,
                .escape => {
                    run = br.readBits(6);
                    level = decodeEscapeLevel(br);
                },
                .run_level => |rls| {
                    run = rls.run;
                    level = if (br.readBit() == 1) -rls.level else rls.level;
                },
            }
            idx += run;
            if (idx >= 64) return error.TooManyCoefficients;
            const pos = zigzag[idx];
            out[pos] = dequantIntra(level, intra_q[pos], self.quant_scale);
            idx += 1;
        }
    }

    /// Decode one non-intra (inter residual) block. No separate DC: the very
    /// first coefficient uses the dct_coeff_first context.
    fn decodeNonIntraBlock(self: *Decoder, br: *BitReader, out: *[64]i32) !void {
        @memset(out, 0);
        const q = self.seq.non_intra_quant;

        var idx: i64 = -1; // first coefficient lands at index 0
        var first = true;
        while (true) {
            const r = try dct_vlc.read(br, first);
            first = false;
            var run: usize = undefined;
            var level: i32 = undefined;
            switch (r) {
                .end_of_block => break,
                .escape => {
                    run = br.readBits(6);
                    level = decodeEscapeLevel(br);
                },
                .run_level => |rls| {
                    run = rls.run;
                    level = if (br.readBit() == 1) -rls.level else rls.level;
                },
            }
            idx += @as(i64, @intCast(run)) + 1;
            if (idx >= 64) return error.TooManyCoefficients;
            const pos = zigzag[@intCast(idx)];
            out[pos] = dequantNonIntra(level, q[pos], self.quant_scale);
        }
    }

    /// Motion-compensate all three planes of one macroblock from the reference.
    fn predict(self: *Decoder, frame: *Frame, ref: *const Frame, mbx: u32, mby: u32, h: i32, v: i32) void {
        _ = self;
        motion.predictPlane(ref.y, frame.y, frame.lumaStride(), frame.height, mbx, mby, h, v, 16);
        // Chroma is half-resolution, so the motion vector is halved.
        motion.predictPlane(ref.cb, frame.cb, frame.chromaStride(), frame.chromaHeight(), mbx, mby, @divTrunc(h, 2), @divTrunc(v, 2), 8);
        motion.predictPlane(ref.cr, frame.cr, frame.chromaStride(), frame.chromaHeight(), mbx, mby, @divTrunc(h, 2), @divTrunc(v, 2), 8);
    }

    /// Copy a macroblock verbatim from the reference (used for skipped MBs).
    fn copyFromRef(self: *Decoder, frame: *Frame, ref: *const Frame, mb_addr: u32, h: i32, v: i32) void {
        const mb_width = self.seq.mb_width;
        const mbx = mb_addr % mb_width;
        const mby = mb_addr / mb_width;
        self.predict(frame, ref, mbx, mby, h, v);
    }

    /// Place a reconstructed 8x8 block. For intra it overwrites; for inter it is
    /// the residual added on top of the motion-compensated prediction.
    fn writeOrAddBlock(self: *Decoder, frame: *Frame, block: u3, mbx: u32, mby: u32, pix: *const [64]i32, is_intra: bool) void {
        _ = self;
        var plane: []u8 = undefined;
        var stride: u32 = undefined;
        var x0: u32 = undefined;
        var y0: u32 = undefined;
        if (block < 4) {
            plane = frame.y;
            stride = frame.lumaStride();
            x0 = mbx * 16 + (if (block & 1 != 0) @as(u32, 8) else 0);
            y0 = mby * 16 + (if (block & 2 != 0) @as(u32, 8) else 0);
        } else {
            plane = if (block == 4) frame.cb else frame.cr;
            stride = frame.chromaStride();
            x0 = mbx * 8;
            y0 = mby * 8;
        }

        for (0..8) |y| {
            for (0..8) |x| {
                const di = (y0 + y) * stride + (x0 + x);
                const res = pix[y * 8 + x];
                const out: i32 = if (is_intra) res else @as(i32, plane[di]) + res;
                plane[di] = @intCast(std.math.clamp(out, 0, 255));
            }
        }
    }
};

// --- helpers ---

/// DC differential sign convention: if the top bit of the size-bit field is 0,
/// the value is negative and offset.
fn decodeDcDiff(bits: u32, size: u5) i32 {
    const half = @as(u32, 1) << (size - 1);
    if (bits >= half) {
        return @intCast(bits);
    } else {
        const max = (@as(u32, 1) << size) - 1;
        return @as(i32, @intCast(bits)) - @as(i32, @intCast(max));
    }
}

/// Escape-coded levels (MPEG-1 8/16-bit forms).
fn decodeEscapeLevel(br: *BitReader) i32 {
    const first = br.readBits(8);
    if (first == 0) {
        return @as(i32, @intCast(br.readBits(8)));
    } else if (first == 0x80) {
        return @as(i32, @intCast(br.readBits(8))) - 256;
    } else if (first < 0x80) {
        return @as(i32, @intCast(first));
    } else {
        return @as(i32, @intCast(first)) - 256;
    }
}

/// Dequantize an intra AC coefficient: (2*level*quant_scale*weight)/16 with
/// mismatch control (force odd).
fn dequantIntra(level: i32, weight: u8, quant_scale: u32) i32 {
    const w: i32 = @intCast(weight);
    const qs: i32 = @intCast(quant_scale);
    // Arithmetic shift (rounds toward -inf), matching the spec's integer math.
    var val = (2 * level * qs * w) >> 4;
    if (@mod(val, 2) == 0) {
        if (val > 0) val -= 1 else if (val < 0) val += 1;
    }
    return std.math.clamp(val, -2048, 2047);
}

/// Dequantize a non-intra coefficient. Unlike intra, the magnitude is first
/// nudged away from zero ((2*level ± 1)) before scaling, then forced odd.
fn dequantNonIntra(level: i32, weight: u8, quant_scale: u32) i32 {
    const w: i32 = @intCast(weight);
    const qs: i32 = @intCast(quant_scale);
    var l2 = 2 * level;
    // Non-intra nudges the doubled level away from zero before scaling.
    l2 += if (l2 < 0) @as(i32, -1) else @as(i32, 1);
    var val = (l2 * qs * w) >> 4;
    if (@mod(val, 2) == 0) {
        if (val > 0) val -= 1 else if (val < 0) val += 1;
    }
    return std.math.clamp(val, -2048, 2047);
}

test "decodeDcDiff sign convention" {
    try std.testing.expectEqual(@as(i32, 1), decodeDcDiff(1, 1));
    try std.testing.expectEqual(@as(i32, -1), decodeDcDiff(0, 1));
    try std.testing.expectEqual(@as(i32, 3), decodeDcDiff(0b11, 2));
    try std.testing.expectEqual(@as(i32, 2), decodeDcDiff(0b10, 2));
    try std.testing.expectEqual(@as(i32, -2), decodeDcDiff(0b01, 2));
    try std.testing.expectEqual(@as(i32, -3), decodeDcDiff(0b00, 2));
}
