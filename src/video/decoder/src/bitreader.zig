//! MSB-first bit reader over a byte slice.
//!
//! MPEG-1 video is a bitstream: fields are not byte-aligned, they are packed
//! tightest-bit-first. Everything the decoder does starts here — reading N bits,
//! peeking ahead for variable-length codes, and finding the next start code.

const std = @import("std");

pub const BitReader = struct {
    data: []const u8,
    /// Absolute bit position from the start of `data`.
    bit_pos: usize = 0,

    pub fn init(data: []const u8) BitReader {
        return .{ .data = data };
    }

    /// Bits remaining in the stream.
    pub fn bitsLeft(self: *const BitReader) usize {
        return self.data.len * 8 - self.bit_pos;
    }

    /// Read a single bit (0 or 1). Returns 0 past end-of-stream.
    pub fn readBit(self: *BitReader) u32 {
        const byte_idx = self.bit_pos >> 3;
        if (byte_idx >= self.data.len) {
            self.bit_pos += 1;
            return 0;
        }
        const bit_idx: u3 = @intCast(7 - (self.bit_pos & 7));
        self.bit_pos += 1;
        return (self.data[byte_idx] >> bit_idx) & 1;
    }

    /// Read `n` bits MSB-first into an unsigned value (n <= 32).
    pub fn readBits(self: *BitReader, n: u6) u32 {
        var v: u32 = 0;
        var i: u6 = 0;
        while (i < n) : (i += 1) {
            v = (v << 1) | self.readBit();
        }
        return v;
    }

    /// Look at the next `n` bits without consuming them (n <= 32).
    pub fn peekBits(self: *BitReader, n: u6) u32 {
        const save = self.bit_pos;
        const v = self.readBits(n);
        self.bit_pos = save;
        return v;
    }

    /// Skip `n` bits.
    pub fn skipBits(self: *BitReader, n: usize) void {
        self.bit_pos += n;
    }

    /// True when the next bits up to the next byte boundary are all zero,
    /// which is how MPEG-1 pads before a start code.
    pub fn isByteAligned(self: *const BitReader) bool {
        return (self.bit_pos & 7) == 0;
    }

    /// Advance to the next byte boundary.
    pub fn alignToByte(self: *BitReader) void {
        self.bit_pos = (self.bit_pos + 7) & ~@as(usize, 7);
    }

    /// Current byte offset (rounded down).
    pub fn bytePos(self: *const BitReader) usize {
        return self.bit_pos >> 3;
    }

    /// Scan forward (byte-aligned) to the next 0x000001 start-code prefix and
    /// position just before it. Returns the start-code value (the byte after
    /// the prefix) or null at end of stream. After this call, bit_pos points
    /// at the start-code prefix itself.
    pub fn findStartCode(self: *BitReader) ?u8 {
        self.alignToByte();
        var i = self.bytePos();
        while (i + 3 < self.data.len) : (i += 1) {
            if (self.data[i] == 0 and self.data[i + 1] == 0 and self.data[i + 2] == 1) {
                self.bit_pos = i * 8;
                return self.data[i + 3];
            }
        }
        self.bit_pos = self.data.len * 8;
        return null;
    }

    /// True if a 0x000001 start-code prefix begins at the current byte position.
    /// Used to detect the end of macroblock/slice data.
    pub fn atStartCode(self: *BitReader) bool {
        const i = self.bytePos();
        if (i + 2 >= self.data.len) return false;
        return self.data[i] == 0 and self.data[i + 1] == 0 and self.data[i + 2] == 1;
    }
};

test "readBits MSB-first" {
    // 0b1011_0010 0b1100_0000
    var br = BitReader.init(&[_]u8{ 0xB2, 0xC0 });
    try std.testing.expectEqual(@as(u32, 0b101), br.readBits(3));
    try std.testing.expectEqual(@as(u32, 0b10010), br.readBits(5));
    try std.testing.expectEqual(@as(u32, 0b11), br.readBits(2));
}

test "peek does not consume" {
    var br = BitReader.init(&[_]u8{ 0xFF, 0x00 });
    try std.testing.expectEqual(@as(u32, 0xF), br.peekBits(4));
    try std.testing.expectEqual(@as(u32, 0xF), br.peekBits(4));
    try std.testing.expectEqual(@as(u32, 0xFF), br.readBits(8));
}

test "find start code" {
    var br = BitReader.init(&[_]u8{ 0xAA, 0x00, 0x00, 0x01, 0xB3, 0xFF });
    const code = br.findStartCode();
    try std.testing.expectEqual(@as(?u8, 0xB3), code);
    try std.testing.expectEqual(@as(usize, 1), br.bytePos());
}
