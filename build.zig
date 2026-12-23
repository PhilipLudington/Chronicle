//! Chronicle Build Configuration
//!
//! A changelog generator with Zig CLI core.
//!
//! ## Build Commands
//! - `zig build` - Build the chronicle executable
//! - `zig build run` - Build and run chronicle
//! - `zig build test` - Run all tests
//!
//! ## Build Options
//! - `-Doptimize=<mode>` - Debug, ReleaseSafe, ReleaseFast, ReleaseSmall
//! - `-Dtarget=<triple>` - Cross-compilation target
//! - `-Dlog=<bool>` - Enable debug logging

const std = @import("std");

pub fn build(b: *std.Build) void {
    // ===== Standard Options =====
    const target = b.standardTargetOptions(.{});
    const optimize = b.standardOptimizeOption(.{});

    // ===== Custom Options =====
    const enable_logging = b.option(
        bool,
        "log",
        "Enable debug logging",
    ) orelse (optimize == .Debug);

    // Create options module for compile-time configuration
    const options = b.addOptions();
    options.addOption(bool, "enable_logging", enable_logging);

    // ===== Executable =====
    const exe = b.addExecutable(.{
        .name = "chronicle",
        .root_module = b.createModule(.{
            .root_source_file = b.path("src/main.zig"),
            .target = target,
            .optimize = optimize,
            .imports = &.{
                .{ .name = "config", .module = options.createModule() },
            },
        }),
    });
    b.installArtifact(exe);

    // ===== Run Step =====
    const run_cmd = b.addRunArtifact(exe);
    run_cmd.step.dependOn(b.getInstallStep());

    if (b.args) |args| {
        run_cmd.addArgs(args);
    }

    const run_step = b.step("run", "Run chronicle");
    run_step.dependOn(&run_cmd.step);

    // ===== Tests =====
    const exe_tests = b.addTest(.{
        .root_module = exe.root_module,
    });

    // Git can set these for a hook, and `git -C` obeys them: the tests would write to the real repository.
    const test_run = b.addRunArtifact(exe_tests);
    for ([_][]const u8{
        "GIT_DIR",
        "GIT_WORK_TREE",
        "GIT_INDEX_FILE",
        "GIT_COMMON_DIR",
        "GIT_OBJECT_DIRECTORY",
    }) |name| test_run.removeEnvironmentVariable(name);

    // Some tests run the built program in a repository of their own.
    test_run.step.dependOn(b.getInstallStep());
    test_run.setEnvironmentVariable("CHRONICLE", b.pathFromRoot(b.getInstallPath(.bin, exe.out_filename)));

    const test_step = b.step("test", "Run all tests");
    test_step.dependOn(&test_run.step);

    // Runs the built program: the unit tests never go through its real main().
    const version_run = b.addRunArtifact(exe);
    version_run.addArg("--version");
    version_run.expectStdOutEqual("chronicle 0.1.0\n");
    test_step.dependOn(&version_run.step);
}
