const std = @import("std");

pub fn build(b: *std.Build) void {
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});
    const version_file = b.build_root.handle.readFileAlloc(b.allocator, "VERSION", 128) catch @panic("cannot read VERSION");
    const version_text = std.mem.trim(u8, version_file, " \r\n");

    const options = b.addOptions();
    options.addOption([]const u8, "version", version_text);

    const root_module = b.createModule(.{
        .root_source_file = b.path("src/main.zig"),
        .target = target,
        .optimize = optimize,
        .link_libc = false,
        .single_threaded = true,
        .strip = optimize != .Debug,
    });
    root_module.addOptions("build_options", options);

    const exe = b.addExecutable(.{
        .name = "timeout-zig",
        .root_module = root_module,
    });
    b.installArtifact(exe);

    const unit_tests = b.addTest(.{
        .root_module = root_module,
    });
    const run_unit_tests = b.addRunArtifact(unit_tests);
    const test_step = b.step("test", "Run unit tests");
    test_step.dependOn(&run_unit_tests.step);
}
