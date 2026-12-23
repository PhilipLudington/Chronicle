//! Operating-system calls whose standard library API differs between Zig 0.15 and 0.16.
//!
//! Zig 0.16 moved files, child processes and the clock behind `std.Io`, and passes command-line
//! arguments to `main`. Every other file calls this one instead of testing the Zig version.
//!
//! NOT thread-safe: `setProcessIo` must run before any other call here.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;

/// True on Zig 0.16 and later, where the standard library has `std.Io`.
pub const has_io = builtin.zig_version.order(.{ .major = 0, .minor = 16, .patch = 0 }) != .lt;

const StdFile = if (has_io) std.Io.File else std.fs.File;
const StdDir = if (has_io) std.Io.Dir else std.fs.Dir;

/// The `std.Io` that `main` was given. Unused on Zig 0.15, and in tests, which have their own.
var process_io: if (has_io) std.Io else void = undefined;

/// Stores the `std.Io` for every later call. Zig 0.16 and later only.
pub fn setProcessIo(new_io: std.Io) void {
    process_io = new_io;
}

fn currentIo() std.Io {
    return if (builtin.is_test) std.testing.io else process_io;
}

fn cwd() StdDir {
    return if (has_io) std.Io.Dir.cwd() else std.fs.cwd();
}

/// An open file.
pub const File = struct {
    inner: StdFile,

    pub fn stdout() File {
        return .{ .inner = StdFile.stdout() };
    }

    pub fn stderr() File {
        return .{ .inner = StdFile.stderr() };
    }

    pub fn writeAll(self: File, bytes: []const u8) !void {
        if (has_io) {
            try self.inner.writeStreamingAll(currentIo(), bytes);
        } else {
            try self.inner.writeAll(bytes);
        }
    }

    pub fn close(self: File) void {
        if (has_io) self.inner.close(currentIo()) else self.inner.close();
    }
};

/// Creates a file, or empties an existing one. Caller must close it.
/// The path is relative to the current directory.
pub fn createFile(path: []const u8) !File {
    const inner = if (has_io)
        try cwd().createFile(currentIo(), path, .{})
    else
        try cwd().createFile(path, .{});
    return .{ .inner = inner };
}

/// Creates a file that must not exist yet. Caller must close it.
/// Returns `error.PathAlreadyExists` when anything is at the path, a link to a missing file included.
pub fn createNewFile(path: []const u8) !File {
    const inner = if (has_io)
        try cwd().createFile(currentIo(), path, .{ .exclusive = true })
    else
        try cwd().createFile(path, .{ .exclusive = true });
    return .{ .inner = inner };
}

/// Returns the text a link holds, or null when the path is no link or nothing is there.
/// Caller owns the returned memory.
pub fn readLinkAlloc(allocator: Allocator, path: []const u8) !?[]u8 {
    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const result = if (has_io)
        cwd().readLink(currentIo(), path, &buffer)
    else
        cwd().readLink(path, &buffer);
    const target = result catch |err| switch (err) {
        error.NotLink, error.FileNotFound, error.NotDir => return null,
        else => return err,
    };
    return try allocator.dupe(u8, if (has_io) buffer[0..target] else target);
}

/// Returns the absolute path of an existing file or folder, with every link resolved.
/// Caller owns the returned memory.
pub fn realPathAlloc(allocator: Allocator, path: []const u8) ![]u8 {
    if (!has_io) return cwd().realpathAlloc(allocator, path);

    var buffer: [std.fs.max_path_bytes]u8 = undefined;
    const len = try cwd().realPathFile(currentIo(), path, &buffer);
    return allocator.dupe(u8, buffer[0..len]);
}

/// Reads a whole file. Caller owns the returned memory.
/// Returns `error.FileTooBig` when the file is larger than `max_bytes`.
pub fn readFileAlloc(allocator: Allocator, path: []const u8, max_bytes: usize) ![]u8 {
    if (!has_io) return cwd().readFileAlloc(allocator, path, max_bytes);

    // Zig 0.16 also refuses a file of exactly the limit, so the limit is one byte higher.
    return cwd().readFileAlloc(currentIo(), path, allocator, .limited(max_bytes +| 1)) catch |err| switch (err) {
        error.StreamTooLong => error.FileTooBig,
        else => |other| other,
    };
}

/// Seconds since 1970-01-01 UTC.
pub fn timestamp() i64 {
    return if (has_io) std.Io.Timestamp.now(currentIo(), .real).toSeconds() else std.time.timestamp();
}

/// What a finished child process left behind.
pub const RunResult = struct {
    stdout: []u8,
    stderr: []u8,
    /// Null when the process did not exit by itself, e.g. a signal ended it.
    exit_code: ?u8,

    pub fn deinit(self: *RunResult, allocator: Allocator) void {
        allocator.free(self.stdout);
        allocator.free(self.stderr);
        self.* = undefined;
    }
};

/// Runs a program to its end and collects its output. Caller must deinit the result.
/// Fails when stdout or stderr is longer than `max_output_bytes`.
/// Returns `error.FileNotFound` when the program is not installed.
pub fn run(allocator: Allocator, argv: []const []const u8, max_output_bytes: usize) !RunResult {
    if (has_io) {
        const result = try std.process.run(allocator, currentIo(), .{
            .argv = argv,
            .stdout_limit = .limited(max_output_bytes),
            .stderr_limit = .limited(max_output_bytes),
        });
        return .{
            .stdout = result.stdout,
            .stderr = result.stderr,
            .exit_code = switch (result.term) {
                .exited => |code| code,
                else => null,
            },
        };
    }

    const result = try std.process.Child.run(.{
        .allocator = allocator,
        .argv = argv,
        .max_output_bytes = max_output_bytes,
    });
    return .{
        .stdout = result.stdout,
        .stderr = result.stderr,
        .exit_code = switch (result.term) {
            .Exited => |code| code,
            else => null,
        },
    };
}

// Tests

test "readFileAlloc accepts a file of exactly the limit and refuses a longer one" {
    const allocator = std.testing.allocator;
    var tmp = std.testing.tmpDir(.{});
    defer tmp.cleanup();
    const path = try std.fmt.allocPrint(allocator, ".zig-cache/tmp/{s}/four.txt", .{tmp.sub_path});
    defer allocator.free(path);

    const file = try createFile(path);
    try file.writeAll("four");
    file.close();

    const content = try readFileAlloc(allocator, path, 4);
    defer allocator.free(content);
    try std.testing.expectEqualStrings("four", content);
    try std.testing.expectError(error.FileTooBig, readFileAlloc(allocator, path, 3));
}

test "timestamp is in seconds" {
    const year_2026 = 1_767_225_600;
    const year_2100 = 4_102_444_800;
    try std.testing.expect(timestamp() > year_2026 and timestamp() < year_2100);
}

test "run returns output, exit code, and null for a process ended by a signal" {
    const allocator = std.testing.allocator;

    var failed = try run(allocator, &.{ "sh", "-c", "echo out; echo err >&2; exit 3" }, 1024);
    defer failed.deinit(allocator);
    try std.testing.expectEqualStrings("out\n", failed.stdout);
    try std.testing.expectEqualStrings("err\n", failed.stderr);
    try std.testing.expectEqual(@as(?u8, 3), failed.exit_code);

    var killed = try run(allocator, &.{ "sh", "-c", "kill -9 $$" }, 1024);
    defer killed.deinit(allocator);
    try std.testing.expectEqual(@as(?u8, null), killed.exit_code);

    try std.testing.expectError(error.FileNotFound, run(allocator, &.{"no-such-program"}, 1024));
}
