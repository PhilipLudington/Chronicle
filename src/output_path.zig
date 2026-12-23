//! Keeps the program's output inside the repository it runs in.
//!
//! A repository's author can commit a link in place of a file or folder, and writing through it
//! would change a file of the user's somewhere else.

const std = @import("std");
const builtin = @import("builtin");
const Allocator = std.mem.Allocator;

const compat = @import("compat.zig");

/// Longest chain of links that is followed. Linux gives up after the same number.
const max_links = 40;

/// Tells whether `path` goes through a link inside the repository and ends outside it.
/// A link that is itself outside is the user's own, and does not count.
/// The file at the end need not exist. `repo_root` is the repository's top folder.
pub fn leavesRepository(allocator: Allocator, path: []const u8, repo_root: []const u8) !bool {
    // Git for Windows checks a link out as a plain text file unless the user turns links on.
    if (builtin.os.tag == .windows) return false;

    var arena_state = std.heap.ArenaAllocator.init(allocator);
    defer arena_state.deinit();
    const arena = arena_state.allocator();

    const root = try compat.realPathAlloc(arena, repo_root);
    // `folder` holds no links; `rest` is the part of the path still to be read.
    var folder: []const u8 = if (std.fs.path.isAbsolute(path)) "/" else try compat.realPathAlloc(arena, ".");
    var rest = path;
    var link_count: usize = 0;
    var uses_repo_link = false;

    while (true) {
        rest = std.mem.trimStart(u8, rest, "/");
        if (rest.len == 0) break;
        const name_len = std.mem.indexOfScalar(u8, rest, '/') orelse rest.len;
        const name = rest[0..name_len];
        rest = rest[name_len..];

        if (std.mem.eql(u8, name, ".")) continue;
        if (std.mem.eql(u8, name, "..")) {
            folder = std.fs.path.dirname(folder) orelse "/";
            continue;
        }

        const entry = try std.fs.path.join(arena, &.{ folder, name });
        if (try compat.readLinkAlloc(arena, entry)) |target| {
            link_count += 1;
            if (link_count > max_links) return error.SymLinkLoop;
            if (isInside(root, entry)) uses_repo_link = true;
            if (std.fs.path.isAbsolute(target)) folder = "/";
            rest = try std.fs.path.join(arena, &.{ target, rest });
        } else if (rest.len == 0) {
            folder = entry;
        } else {
            // On a disk that ignores case, this also turns the name into the one on disk.
            folder = compat.realPathAlloc(arena, entry) catch |err| switch (err) {
                error.OutOfMemory => return err,
                else => entry,
            };
        }
    }
    return uses_repo_link and !isInside(root, folder);
}

/// Both paths are absolute and hold no links.
/// The `.git` folder is not inside: no commit holds it, and git runs programs from it.
fn isInside(root: []const u8, path: []const u8) bool {
    if (!std.mem.startsWith(u8, path, root)) return false;
    const inner = path[root.len..];
    if (inner.len == 0) return false;
    if (inner[0] != '/' and !std.mem.endsWith(u8, root, "/")) return false;

    var names = std.mem.tokenizeScalar(u8, inner, '/');
    while (names.next()) |name| {
        if (std.ascii.eqlIgnoreCase(name, ".git")) return false;
    }
    return true;
}

// Tests

test "isInside accepts only what is below the root and not in .git" {
    const cases = [_]struct { root: []const u8 = "/a/repo", path: []const u8, expected: bool }{
        .{ .path = "/a/repo/CHANGELOG.md", .expected = true },
        .{ .path = "/a/repo/docs/x.md", .expected = true },
        .{ .path = "/a/repo/.gitignore", .expected = true },
        .{ .path = "/a/repo", .expected = false },
        .{ .path = "/a/repository/x.md", .expected = false },
        .{ .path = "/a/x.md", .expected = false },
        .{ .path = "/a/repo/.git/config", .expected = false },
        .{ .path = "/a/repo/docs/.GIT/config", .expected = false },
        .{ .root = "/", .path = "/x.md", .expected = true },
    };
    for (cases) |case| {
        errdefer std.debug.print("root {s}, path {s}\n", .{ case.root, case.path });
        try std.testing.expectEqual(case.expected, isInside(case.root, case.path));
    }
}
