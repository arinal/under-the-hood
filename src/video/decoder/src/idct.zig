//! 8x8 inverse discrete cosine transform.
//!
//! The encoder transformed each 8x8 block of pixels into frequency
//! coefficients (mostly zero for smooth content — that is where compression
//! comes from). The decoder runs the transform backwards: coefficients in,
//! spatial residual out.
//!
//! This is a straightforward separable float IDCT: a 1-D IDCT applied to each
//! row, then to each column. It is not the fastest approach, but it is the
//! clearest and is numerically accurate, which is what we want while getting
//! the decoder correct.

const std = @import("std");

const pi = std.math.pi;

/// Precomputed cosine basis: cos_table[x][u] = C(u) * cos((2x+1)*u*pi/16),
/// with C(0) = 1/sqrt(2), C(u>0) = 1, and the 1/2 normalisation folded in
/// across the two 1-D passes (sqrt(2/8) per pass -> 1/2 total scale per axis).
const cos_table = blk: {
    @setEvalBranchQuota(100000);
    var t: [8][8]f64 = undefined;
    for (0..8) |x| {
        for (0..8) |u| {
            const cu: f64 = if (u == 0) 1.0 / std.math.sqrt2 else 1.0;
            t[x][u] = 0.5 * cu * @cos((2.0 * @as(f64, @floatFromInt(x)) + 1.0) *
                @as(f64, @floatFromInt(u)) * pi / 16.0);
        }
    }
    break :blk t;
};

fn idct1d(in: *const [8]f64, out: *[8]f64) void {
    for (0..8) |x| {
        var sum: f64 = 0;
        for (0..8) |u| {
            sum += cos_table[x][u] * in[u];
        }
        out[x] = sum;
    }
}

/// Inverse-transform an 8x8 block of coefficients (raster order) into spatial
/// residuals (raster order). Input and output may be the same buffer.
pub fn idct8x8(block: *const [64]i32, out: *[64]i32) void {
    var tmp: [64]f64 = undefined;

    // Rows.
    var row: [8]f64 = undefined;
    var rowo: [8]f64 = undefined;
    for (0..8) |y| {
        for (0..8) |x| row[x] = @floatFromInt(block[y * 8 + x]);
        idct1d(&row, &rowo);
        for (0..8) |x| tmp[y * 8 + x] = rowo[x];
    }

    // Columns.
    var col: [8]f64 = undefined;
    var colo: [8]f64 = undefined;
    for (0..8) |x| {
        for (0..8) |y| col[y] = tmp[y * 8 + x];
        idct1d(&col, &colo);
        for (0..8) |y| {
            out[y * 8 + x] = @intFromFloat(@round(colo[y]));
        }
    }
}

test "DC-only block is flat" {
    // A block with only a DC coefficient should reconstruct to a constant.
    var block = [_]i32{0} ** 64;
    block[0] = 8 * 8; // some DC value
    var out: [64]i32 = undefined;
    idct8x8(&block, &out);
    // All samples equal; DC=64 -> 64 * (0.5/sqrt2)^2 * ... check uniformity.
    for (out) |v| try std.testing.expectEqual(out[0], v);
}

test "round trip-ish: single AC produces zero-mean" {
    var block = [_]i32{0} ** 64;
    block[1] = 100; // a horizontal frequency
    var out: [64]i32 = undefined;
    idct8x8(&block, &out);
    var sum: i64 = 0;
    for (out) |v| sum += v;
    // AC-only -> mean should be ~0.
    try std.testing.expect(@abs(sum) <= 8);
}
