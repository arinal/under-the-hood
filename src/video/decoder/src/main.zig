const std = @import("std");
const BitReader = @import("bitreader.zig").BitReader;
const headers = @import("headers.zig");
const Decoder = @import("decoder.zig").Decoder;
const Frame = @import("decoder.zig").Frame;
const ppm = @import("ppm.zig");
const Player = @import("player.zig").Player;

// When true, emit raw YUV420 planes alongside each PPM. Handy for byte-exact
// comparison against `ffmpeg -pix_fmt yuv420p`; off by default.
const dump_yuv = false;

const usage =
    \\usage: mpeg1-decoder [--play [--scale N]] <file.m1v> [out_prefix]
    \\
    \\  default       decode every frame to <out_prefix>_NNN.ppm (out_prefix defaults to "frame")
    \\  --play        open a window and play the video in real time (Esc/q to quit)
    \\  --scale N     integer window scale factor for --play (default 1; auto-shrinks to fit screen)
    \\
;

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;

    // --- argument parsing ---
    var play = false;
    var scale: u32 = 1;
    var path: ?[]const u8 = null;
    var out_prefix: []const u8 = "frame";

    var args = std.process.Args.iterate(init.minimal.args);
    _ = args.next(); // program name
    var positional: usize = 0;
    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--play")) {
            play = true;
        } else if (std.mem.eql(u8, arg, "--scale")) {
            const v = args.next() orelse {
                std.debug.print("--scale needs a value\n{s}", .{usage});
                return;
            };
            scale = std.fmt.parseInt(u32, v, 10) catch 3;
        } else if (std.mem.startsWith(u8, arg, "--")) {
            std.debug.print("unknown option: {s}\n{s}", .{ arg, usage });
            return;
        } else switch (positional) {
            0 => {
                path = arg;
                positional += 1;
            },
            else => {
                out_prefix = arg;
                positional += 1;
            },
        }
    }

    const clip = path orelse {
        std.debug.print("{s}", .{usage});
        return;
    };

    const data = try std.Io.Dir.cwd().readFileAlloc(io, clip, gpa, .unlimited);
    defer gpa.free(data);

    var br = BitReader.init(data);
    const seq = try headers.parseSequenceHeader(&br);
    const fps = headers.frameRate(seq.frame_rate_code);
    std.debug.print("sequence: {d}x{d} ({d}x{d} MBs), fps={d:.3}\n", .{
        seq.width, seq.height, seq.mb_width, seq.mb_height, fps,
    });

    var dec = Decoder.init(gpa, seq);

    // Optional playback window.
    var player: ?Player = if (play) try Player.init(seq.width, seq.height, scale) else null;
    defer if (player) |*p| p.deinit();
    const frame_ms: u32 = @intFromFloat(@round(1000.0 / fps));

    // Double-buffer: decode into `cur`, which then becomes the reference (`ref`)
    // for the next P-frame. Pictures are in display order (no B-frames), so the
    // most recently decoded frame is always the reference.
    var cur = try Frame.init(gpa, seq.mb_width, seq.mb_height);
    defer cur.deinit();
    var ref = try Frame.init(gpa, seq.mb_width, seq.mb_height);
    defer ref.deinit();
    var have_ref = false;

    var frame_idx: usize = 0;
    while (br.findStartCode()) |code| {
        switch (code) {
            headers.START_PICTURE => {
                const ph = try headers.parsePictureHeader(&br);

                const ref_arg: ?*const Frame = if (ph.picture_type == .predictive and have_ref) &ref else null;
                if (ph.picture_type == .predictive and !have_ref) {
                    std.debug.print("  picture #{d}: P-frame with no reference, skipping\n", .{frame_idx});
                    frame_idx += 1;
                    continue;
                }

                dec.decodePicture(&br, &cur, ref_arg, ph) catch |e| {
                    std.debug.print("  picture #{d} ({s}): decode error {s}\n", .{ frame_idx, @tagName(ph.picture_type), @errorName(e) });
                    frame_idx += 1;
                    continue;
                };

                if (player) |*p| {
                    if (p.shouldQuit()) break;
                    p.present(&cur);
                    p.delay(frame_ms);
                } else {
                    try writeOutputs(io, gpa, &cur, seq, out_prefix, frame_idx);
                    std.debug.print("  picture #{d} ({s}) -> {s}_{d:0>3}.ppm\n", .{ frame_idx, @tagName(ph.picture_type), out_prefix, frame_idx });
                }

                // The just-decoded frame becomes the reference for the next one.
                std.mem.swap(Frame, &cur, &ref);
                have_ref = true;
                frame_idx += 1;
            },
            headers.START_GOP, headers.START_SEQUENCE, headers.START_SEQUENCE_END => br.skipBits(32),
            else => br.skipBits(32),
        }
    }

    std.debug.print("decoded {d} frames\n", .{frame_idx});

    // Leave the window up on the final frame until the user closes it.
    if (player) |*p| p.waitUntilClosed();
}

/// Write one frame as PPM (and optionally raw YUV) for the non-interactive path.
fn writeOutputs(io: std.Io, gpa: std.mem.Allocator, frame: *const Frame, seq: headers.SequenceHeader, prefix: []const u8, idx: usize) !void {
    var namebuf: [256]u8 = undefined;
    const name = try std.fmt.bufPrint(&namebuf, "{s}_{d:0>3}.ppm", .{ prefix, idx });
    try ppm.writePpm(io, frame, seq.width, seq.height, name);

    if (dump_yuv) {
        var yb: std.ArrayList(u8) = .empty;
        defer yb.deinit(gpa);
        for (0..seq.height) |y| try yb.appendSlice(gpa, frame.y[y * frame.lumaStride() ..][0..seq.width]);
        for (0..seq.height / 2) |y| try yb.appendSlice(gpa, frame.cb[y * frame.chromaStride() ..][0 .. seq.width / 2]);
        for (0..seq.height / 2) |y| try yb.appendSlice(gpa, frame.cr[y * frame.chromaStride() ..][0 .. seq.width / 2]);
        var yn: [256]u8 = undefined;
        const ynm = try std.fmt.bufPrint(&yn, "{s}_{d:0>3}.yuv", .{ prefix, idx });
        try std.Io.Dir.cwd().writeFile(io, .{ .sub_path = ynm, .data = yb.items });
    }
}
