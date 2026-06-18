const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "mpeg1-decoder",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
        }),
    });
    // The player uses SDL2 via C interop, so we need libc + the SDL2 system lib.
    exe.root_module.link_libc = true;
    exe.root_module.linkSystemLibrary("SDL2", .{});
    b.installArtifact(exe);

    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());
    if (b.args) |args| run_cmd.addArgs(args);
    const run_step = b.step("run", "Run the decoder");
    run_step.dependOn(&run_cmd.step);

    // Unit tests across modules.
    const test_step = b.step("test", "Run unit tests");
    for ([_][]const u8{
        "src/bitreader.zig",
        "src/headers.zig",
        "src/vlc.zig",
        "src/dct_vlc.zig",
        "src/idct.zig",
        "src/motion.zig",
        "src/decoder.zig",
    }) |src| {
        const t = b.addTest(.{
            .root_module = b.createModule(.{
                .root_source_file = b.path(src),
                .target = target,
                .optimize = optimize,
            }),
        });
        test_step.dependOn(&b.addRunArtifact(t).step);
    }
}
