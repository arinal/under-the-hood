//! Motion compensation for P-frames (ISO/IEC 11172-2 §2.4.4.2).
//!
//! This is the heart of inter-frame compression and the reason a 5-minute video
//! is not 5 minutes of full images. A P-macroblock says "I look almost exactly
//! like a 16x16 region of the PREVIOUS frame, shifted by this motion vector" and
//! then carries only the small residual difference. The decoder copies that
//! shifted region from the reference frame, then adds the residual on top.
//!
//! Motion vectors have half-pixel precision: an odd component means the
//! predicted sample is the average of two adjacent reference pixels (bilinear).

const std = @import("std");
const BitReader = @import("bitreader.zig").BitReader;
const vlc = @import("vlc.zig");

/// Decode one motion-vector component, given the previous (predictor) value.
/// `r_size` = forward_f_code - 1; the residual is split into a VLC "code" plus
/// `r_size` literal bits, matching the reference decoder exactly.
pub fn decodeComponent(br: *BitReader, r_size: u5, prev: i32) !i32 {
    const fscale: i32 = @as(i32, 1) << r_size;
    const m_code = try vlc.motion_code.read(br);

    var d: i32 = undefined;
    if (m_code != 0 and fscale != 1) {
        const r: i32 = @intCast(br.readBits(r_size));
        d = ((@as(i32, @intCast(@abs(m_code))) - 1) << r_size) + r + 1;
        if (m_code < 0) d = -d;
    } else {
        d = m_code;
    }

    var motion = prev + d;
    // Wrap into the legal range [-(fscale<<4), (fscale<<4)-1].
    const hi = (fscale << 4) - 1;
    const lo = -(fscale << 4);
    if (motion > hi) {
        motion -= fscale << 5;
    } else if (motion < lo) {
        motion += fscale << 5;
    }
    return motion;
}

/// Copy a `block_size`x`block_size` region from reference plane `src` to the
/// current plane `dst` at macroblock (mb_col, mb_row), displaced by the motion
/// vector (motion_h, motion_v) in half-pixel units. Plane stride is `stride`.
pub fn predictPlane(
    src: []const u8,
    dst: []u8,
    stride: u32,
    plane_h: u32,
    mb_col: u32,
    mb_row: u32,
    motion_h: i32,
    motion_v: i32,
    block_size: u32,
) void {
    const hp = motion_h >> 1; // integer pixel part
    const vp = motion_v >> 1;
    const odd_h = (motion_h & 1) != 0;
    const odd_v = (motion_v & 1) != 0;

    const base_x: i32 = @as(i32, @intCast(mb_col * block_size)) + hp;
    const base_y: i32 = @as(i32, @intCast(mb_row * block_size)) + vp;

    const w: i32 = @intCast(stride);
    const h: i32 = @intCast(plane_h);

    var y: u32 = 0;
    while (y < block_size) : (y += 1) {
        var x: u32 = 0;
        while (x < block_size) : (x += 1) {
            const sx = base_x + @as(i32, @intCast(x));
            const sy = base_y + @as(i32, @intCast(y));
            // Clamp source coordinates to the plane (edge replication) so a
            // motion vector pointing past the border is still safe.
            const cx = std.math.clamp(sx, 0, w - 1);
            const cy = std.math.clamp(sy, 0, h - 1);
            const cx1 = std.math.clamp(sx + 1, 0, w - 1);
            const cy1 = std.math.clamp(sy + 1, 0, h - 1);

            const s00: u32 = src[@intCast(cy * w + cx)];
            var val: u32 = s00;
            if (odd_h and odd_v) {
                const s01: u32 = src[@intCast(cy * w + cx1)];
                const s10: u32 = src[@intCast(cy1 * w + cx)];
                const s11: u32 = src[@intCast(cy1 * w + cx1)];
                val = (s00 + s01 + s10 + s11 + 2) >> 2;
            } else if (odd_h) {
                const s01: u32 = src[@intCast(cy * w + cx1)];
                val = (s00 + s01 + 1) >> 1;
            } else if (odd_v) {
                const s10: u32 = src[@intCast(cy1 * w + cx)];
                val = (s00 + s10 + 1) >> 1;
            }

            const dx = mb_col * block_size + x;
            const dy = mb_row * block_size + y;
            dst[dy * stride + dx] = @intCast(val);
        }
    }
}

test "integer-pel copy reproduces source" {
    // 4x4 plane, copy a 2x2 block with zero motion.
    const src = [_]u8{
        10, 20, 30, 40,
        50, 60, 70, 80,
        11, 21, 31, 41,
        51, 61, 71, 81,
    };
    var dst = [_]u8{0} ** 16;
    predictPlane(&src, &dst, 4, 4, 0, 0, 0, 0, 2);
    try std.testing.expectEqual(@as(u8, 10), dst[0]);
    try std.testing.expectEqual(@as(u8, 20), dst[1]);
    try std.testing.expectEqual(@as(u8, 50), dst[4]);
    try std.testing.expectEqual(@as(u8, 60), dst[5]);
}

test "half-pel horizontal averages neighbours" {
    const src = [_]u8{
        10, 20, 30, 40,
        50, 60, 70, 80,
        11, 21, 31, 41,
        51, 61, 71, 81,
    };
    var dst = [_]u8{0} ** 16;
    // motion_h = 1 -> hp=0, odd_h=true: average of col0 and col1.
    predictPlane(&src, &dst, 4, 4, 0, 0, 1, 0, 2);
    try std.testing.expectEqual(@as(u8, (10 + 20 + 1) >> 1), dst[0]);
    try std.testing.expectEqual(@as(u8, (20 + 30 + 1) >> 1), dst[1]);
}
