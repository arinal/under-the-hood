//! Write a decoded YUV 4:2:0 frame as a binary PPM (P6) RGB image.
//! Uses BT.601 coefficients matching MPEG-1 conventions.

const std = @import("std");
const Io = std.Io;
const Frame = @import("decoder.zig").Frame;

fn clampU8(v: i32) u8 {
    return @intCast(std.math.clamp(v, 0, 255));
}

pub fn writePpm(io: Io, frame: *const Frame, crop_w: u32, crop_h: u32, path: []const u8) !void {
    const alloc = frame.alloc;

    var out: std.ArrayList(u8) = .empty;
    defer out.deinit(alloc);

    try out.print(alloc, "P6\n{d} {d}\n255\n", .{ crop_w, crop_h });

    const ystride = frame.lumaStride();
    const cstride = frame.chromaStride();

    for (0..crop_h) |y| {
        for (0..crop_w) |x| {
            const yv: i32 = frame.y[y * ystride + x];
            const cb: i32 = @as(i32, frame.cb[(y / 2) * cstride + (x / 2)]) - 128;
            const cr: i32 = @as(i32, frame.cr[(y / 2) * cstride + (x / 2)]) - 128;

            const r = yv + (@as(i32, 1436) * cr >> 10);
            const g = yv - (@as(i32, 352) * cb >> 10) - (@as(i32, 731) * cr >> 10);
            const b = yv + (@as(i32, 1815) * cb >> 10);

            try out.append(alloc, clampU8(r));
            try out.append(alloc, clampU8(g));
            try out.append(alloc, clampU8(b));
        }
    }

    try Io.Dir.cwd().writeFile(io, .{ .sub_path = path, .data = out.items });
}
