const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    const server_exe = b.addExecutable(.{
        .name = "termtalk-zig",
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize
    });
    b.installArtifact(server_exe);

    const client_exe = b.addExecutable(.{
        .name = "termtalk-zig",
        .root_source_file = b.path("src/client.zig"),
        .target = target,
        .optimize = optimize
    });
    b.installArtifact(client_exe);

    const run_client = b.addRunArtifact(client_exe);
    const client_run_step = b.step("run", "run the client");
    client_run_step.dependOn(&run_client.step);

    const run_server = b.addRunArtifact(server_exe);
    const server_run_step = b.step("run-server", "run the server");
    server_run_step.dependOn(&run_server.step);
}
