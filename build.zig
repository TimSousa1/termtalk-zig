const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const exe = b.addExecutable(.{
        .name = "termtalk-zig",
        .root_source_file = b.path("src/server.zig"),
        .target = target,
        .optimize = optimize
    });
    b.installArtifact(exe);

    const run_exe = b.addRunArtifact(exe);
    const run_step = b.step("run", "run the program");
    run_step.dependOn(&run_exe.step);
}
