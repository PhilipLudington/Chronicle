const std = @import("std");
const Allocator = std.mem.Allocator;

const compat = @import("compat.zig");

const log = std.log.scoped(.git);

/// Longest output of one git command that is accepted.
const max_output_bytes = 10 * 1024 * 1024;

/// How git prints one commit: hash, short hash, author, date, subject and body, each ended by a NUL.
/// Any of them can be empty, so only their count tells where a commit ends. None can hold a NUL: git
/// cuts a commit's text at the first one.
const commit_format = "--format=%H%x00%h%x00%an%x00%aI%x00%s%x00%b%x00";
const commit_field_count = 6;

/// Errors that can occur during git operations.
pub const GitError = error{
    /// Git started and then failed, or could not be started for a reason other than `GitNotFound`.
    CommandFailed,
    /// Not inside a git repository.
    NotARepository,
    /// The specified ref (tag, branch, commit) does not exist.
    RefNotFound,
    /// No tags found in the repository.
    NoTagsFound,
    /// Failed to parse git output.
    ParseError,
    /// Git binary not found.
    GitNotFound,
    /// Out of memory.
    OutOfMemory,
};

/// A parsed commit from git log output.
pub const RawCommit = struct {
    hash: []const u8,
    short_hash: []const u8,
    author: []const u8,
    date: []const u8,
    subject: []const u8,
    body: ?[]const u8,

    /// Frees all memory owned by this commit.
    pub fn deinit(self: *RawCommit, allocator: Allocator) void {
        allocator.free(self.hash);
        allocator.free(self.short_hash);
        allocator.free(self.author);
        allocator.free(self.date);
        allocator.free(self.subject);
        if (self.body) |b| allocator.free(b);
        self.* = undefined;
    }
};

/// Git operations interface.
pub const Git = struct {
    allocator: Allocator,
    repo_path: ?[]const u8,

    const Self = @This();

    /// Creates a Git instance for the current directory.
    pub fn init(allocator: Allocator) Self {
        return .{
            .allocator = allocator,
            .repo_path = null,
        };
    }

    /// Creates a Git instance for a specific repository path.
    pub fn initWithPath(allocator: Allocator, path: []const u8) !Self {
        const owned_path = try allocator.dupe(u8, path);
        return .{
            .allocator = allocator,
            .repo_path = owned_path,
        };
    }

    pub fn deinit(self: *Self) void {
        if (self.repo_path) |path| {
            self.allocator.free(path);
        }
        self.* = undefined;
    }

    /// Runs a git command to its end, whatever its exit code. Caller must deinit the result.
    /// Returns `error.GitNotFound` when git is not installed.
    fn execute(self: *const Self, args: []const []const u8) !compat.RunResult {
        var argv = std.ArrayListUnmanaged([]const u8).empty;
        defer argv.deinit(self.allocator);

        try argv.append(self.allocator, "git");

        if (self.repo_path) |path| {
            try argv.append(self.allocator, "-C");
            try argv.append(self.allocator, path);
        }

        for (args) |arg| {
            try argv.append(self.allocator, arg);
        }

        return compat.run(self.allocator, argv.items, max_output_bytes) catch |err| switch (err) {
            error.OutOfMemory => GitError.OutOfMemory,
            error.FileNotFound => GitError.GitNotFound,
            else => GitError.CommandFailed,
        };
    }

    /// Runs a git command and returns stdout on success.
    /// Caller owns the returned memory.
    pub fn runCommand(self: *const Self, args: []const []const u8) ![]u8 {
        return self.outputOf(try self.execute(args));
    }

    /// Asks git a question it answers "no" with exit code 1, as `--quiet` commands do.
    /// Returns null for "no". Caller owns the returned memory.
    fn ask(self: *const Self, args: []const []const u8) !?[]u8 {
        var result = try self.execute(args);
        if (result.exit_code != 1) return try self.outputOf(result);
        result.deinit(self.allocator);

        // A broken install can exit 1 as well, so "no" counts only from a git that can answer.
        self.allocator.free(try self.runCommand(&.{ "rev-parse", "--git-dir" }));
        return null;
    }

    /// Returns the stdout of a command that succeeded, or the error its failure means.
    /// Takes over `result`. Caller owns the returned memory.
    fn outputOf(self: *const Self, result: compat.RunResult) ![]u8 {
        errdefer self.allocator.free(result.stdout);
        defer self.allocator.free(result.stderr);

        if (result.exit_code != 0) {
            log.debug("git command failed: {s}", .{result.stderr});

            if (std.mem.indexOf(u8, result.stderr, "not a git repository") != null) {
                return GitError.NotARepository;
            }
            if (std.mem.indexOf(u8, result.stderr, "unknown revision") != null or
                std.mem.indexOf(u8, result.stderr, "bad revision") != null)
            {
                return GitError.RefNotFound;
            }
            return GitError.CommandFailed;
        }

        return result.stdout;
    }

    /// Runs a git command on one revision or range, and returns stdout on success.
    /// Caller owns the returned memory.
    fn runOnRevision(self: *const Self, options: []const []const u8, revision: []const u8) ![]u8 {
        const args = try self.revisionArgs(options, revision);
        defer self.allocator.free(args);

        return self.runCommand(args);
    }

    /// Puts a revision or range after a git command's options.
    /// Every ref given to git as an argument of its own goes through here: a tag can be named like an
    /// option, and git would obey it (`--output=<path>` overwrites that file).
    /// Caller owns the returned slice, but not the strings in it.
    fn revisionArgs(self: *const Self, options: []const []const u8, revision: []const u8) ![][]const u8 {
        return std.mem.concat(self.allocator, []const u8, &.{
            options,
            &.{ "--end-of-options", revision },
        });
    }

    /// Gets the top folder of the repository's files.
    /// Returns null when there is none, as in a bare repository. Caller owns the returned memory.
    pub fn getWorkTree(self: *const Self) !?[]u8 {
        const answer = try self.runCommand(&.{ "rev-parse", "--is-inside-work-tree" });
        defer self.allocator.free(answer);
        if (!std.mem.eql(u8, std.mem.trimEnd(u8, answer, "\r\n"), "true")) return null;

        const output = try self.runCommand(&.{ "rev-parse", "--show-toplevel" });
        defer self.allocator.free(output);
        return try self.allocator.dupe(u8, std.mem.trimEnd(u8, output, "\r\n"));
    }

    /// Gets all tags in the repository, sorted by version (newest first).
    /// The slice is empty when there are none. Caller owns the returned slice and its contents.
    pub fn getTags(self: *const Self) ![][]const u8 {
        const output = try self.runCommand(&.{
            "tag",
            "--list",
            "--sort=-version:refname",
        });
        defer self.allocator.free(output);

        return parseLines(self.allocator, output);
    }

    /// Gets the latest tag in the repository.
    /// Returns null if no tag is on the current commit or before it. Caller owns the returned memory.
    pub fn getLatestTag(self: *const Self) !?[]const u8 {
        return self.nearestTag("HEAD");
    }

    /// Gets the tag before the specified tag.
    /// Returns null if no previous tag exists. Caller owns the returned memory.
    pub fn getPreviousTag(self: *const Self, tag: []const u8) !?[]const u8 {
        const parent = try std.fmt.allocPrint(self.allocator, "{s}^", .{tag});
        defer self.allocator.free(parent);
        return self.nearestTag(parent);
    }

    /// Gets the nearest tag on a commit or before it.
    /// Returns null when the commit does not exist, or no tag is there. Caller owns the returned memory.
    fn nearestTag(self: *const Self, revision: []const u8) !?[]const u8 {
        const output = self.runOnRevision(&.{
            "describe",
            "--tags",
            "--abbrev=0",
        }, revision) catch |err| switch (err) {
            // Git fails alike when it finds no tag and when it breaks, so ask which one it was.
            error.CommandFailed, error.RefNotFound => {
                if (!try self.hasTagUpTo(revision)) return null;
                return err;
            },
            else => return err,
        };
        defer self.allocator.free(output);

        const trimmed = std.mem.trim(u8, output, " \t\n\r");
        if (trimmed.len == 0) return null;

        return try self.allocator.dupe(u8, trimmed);
    }

    /// Checks if any tag is on a commit or before it. False when the commit does not exist.
    fn hasTagUpTo(self: *const Self, revision: []const u8) !bool {
        if (!try self.refExists(revision)) {
            // HEAD names no commit on a new branch, and on a damaged one, which git cannot name either.
            if (std.mem.eql(u8, revision, "HEAD")) {
                const branch = try self.getCurrentBranch() orelse return GitError.CommandFailed;
                self.allocator.free(branch);
            }
            return false;
        }

        // One argument with its option, so a revision named like an option cannot be read as one.
        const merged = try std.fmt.allocPrint(self.allocator, "--merged={s}", .{revision});
        defer self.allocator.free(merged);
        const output = try self.runCommand(&.{ "for-each-ref", "--count=1", merged, "refs/tags" });
        defer self.allocator.free(output);
        return output.len > 0;
    }

    /// Gets commits between two refs (exclusive from, inclusive to).
    /// If from is null, gets all commits up to `to`.
    /// Caller owns the returned slice and its contents.
    pub fn getCommits(self: *const Self, from: ?[]const u8, to: []const u8) ![]RawCommit {
        var range_buf: [512]u8 = undefined;
        const range = if (from) |f|
            std.fmt.bufPrint(&range_buf, "{s}..{s}", .{ f, to }) catch return GitError.ParseError
        else
            to;

        const output = try self.runOnRevision(&.{
            "log",
            commit_format,
        }, range);
        defer self.allocator.free(output);

        return parseCommits(self.allocator, output);
    }

    /// Gets the full details of a single commit.
    /// Returns `error.RefNotFound` when the ref does not exist or names no commit, as a tag on a file.
    pub fn showCommit(self: *const Self, ref: []const u8) !RawCommit {
        // Without `^{commit}`, git prints a tagged file whole, and the text of an annotated tag.
        const commit_ref = try std.fmt.allocPrint(self.allocator, "{s}^{{commit}}", .{ref});
        defer self.allocator.free(commit_ref);

        const output = self.runOnRevision(&.{ "show", "-s", commit_format }, commit_ref) catch |err| switch (err) {
            // Which of the two it is depends on git's message, which can be translated, so ask what is there.
            error.CommandFailed, error.RefNotFound => {
                if (try self.isFileOrTree(ref)) return GitError.RefNotFound;
                // A ref whose commit is missing from a damaged repository.
                if (try self.refExists(ref)) return GitError.CommandFailed;
                return err;
            },
            else => return err,
        };
        defer self.allocator.free(output);

        var commits = try parseCommits(self.allocator, output);
        defer self.allocator.free(commits);

        if (commits.len == 0) {
            return GitError.RefNotFound;
        }
        for (commits[1..]) |*c| {
            c.deinit(self.allocator);
        }

        // Move ownership of first commit to caller
        return commits[0];
    }

    /// Checks if a ref names a file or a tree, as a tag can. False when git cannot say.
    fn isFileOrTree(self: *const Self, ref: []const u8) !bool {
        // `^{}` looks through an annotated tag to what it names.
        const object = try std.fmt.allocPrint(self.allocator, "{s}^{{}}", .{ref});
        defer self.allocator.free(object);
        const output = self.runOnRevision(&.{ "cat-file", "-t" }, object) catch |err| {
            return if (err == error.OutOfMemory) err else false;
        };
        defer self.allocator.free(output);

        const object_type = std.mem.trim(u8, output, " \t\n\r");
        return std.mem.eql(u8, object_type, "blob") or std.mem.eql(u8, object_type, "tree");
    }

    /// Gets the diff for a commit (patch format).
    /// Caller owns the returned memory.
    pub fn getCommitDiff(self: *const Self, ref: []const u8) ![]u8 {
        return self.runOnRevision(&.{
            "show",
            "--patch",
            "--format=",
        }, ref);
    }

    /// Checks if a ref exists.
    pub fn refExists(self: *const Self, ref: []const u8) !bool {
        const args = try self.revisionArgs(&.{ "rev-parse", "--verify", "--quiet" }, ref);
        defer self.allocator.free(args);

        const output = try self.ask(args) orelse return false;
        self.allocator.free(output);
        return true;
    }

    /// Gets the current branch name.
    /// Returns null if in detached HEAD state. Caller owns the returned memory.
    pub fn getCurrentBranch(self: *const Self) !?[]const u8 {
        const output = try self.ask(&.{
            "symbolic-ref",
            "--quiet",
            "--short",
            "HEAD",
        }) orelse return null;
        defer self.allocator.free(output);

        const trimmed = std.mem.trim(u8, output, " \t\n\r");
        if (trimmed.len == 0) return null;

        return try self.allocator.dupe(u8, trimmed);
    }
};

/// Parses newline-separated output into a slice of strings.
fn parseLines(allocator: Allocator, output: []const u8) ![][]const u8 {
    var lines = std.ArrayListUnmanaged([]const u8).empty;
    errdefer {
        for (lines.items) |line| {
            allocator.free(line);
        }
        lines.deinit(allocator);
    }

    var iter = std.mem.splitScalar(u8, output, '\n');
    while (iter.next()) |line| {
        const trimmed = std.mem.trim(u8, line, " \t\r");
        if (trimmed.len > 0) {
            const owned = try allocator.dupe(u8, trimmed);
            try lines.append(allocator, owned);
        }
    }

    return lines.toOwnedSlice(allocator);
}

/// Parses what git prints for `commit_format`: one record for each commit, each ended by a newline.
fn parseCommits(allocator: Allocator, output: []const u8) ![]RawCommit {
    var commits = std.ArrayListUnmanaged(RawCommit).empty;
    errdefer {
        for (commits.items) |*c| {
            c.deinit(allocator);
        }
        commits.deinit(allocator);
    }

    var rest = output;
    while (rest.len > 0) {
        var record_len: usize = 0;
        for (0..commit_field_count) |_| {
            const field_end = std.mem.indexOfScalarPos(u8, rest, record_len, '\x00') orelse return GitError.ParseError;
            record_len = field_end + 1;
        }
        if (record_len == rest.len or rest[record_len] != '\n') return GitError.ParseError;

        try commits.ensureUnusedCapacity(allocator, 1);
        commits.appendAssumeCapacity(try parseCommitRecord(allocator, rest[0 .. record_len - 1]));
        rest = rest[record_len + 1 ..];
    }

    return commits.toOwnedSlice(allocator);
}

/// Parses a single commit record, without the NUL that ends its last field.
fn parseCommitRecord(allocator: Allocator, record: []const u8) !RawCommit {
    var parts = std.mem.splitScalar(u8, record, '\x00');

    const hash = parts.next() orelse return GitError.ParseError;
    const short_hash = parts.next() orelse return GitError.ParseError;
    const author = parts.next() orelse return GitError.ParseError;
    const date = parts.next() orelse return GitError.ParseError;
    const subject = parts.next() orelse return GitError.ParseError;
    const body_raw = parts.next();

    const owned_hash = try allocator.dupe(u8, hash);
    errdefer allocator.free(owned_hash);

    const owned_short_hash = try allocator.dupe(u8, short_hash);
    errdefer allocator.free(owned_short_hash);

    const owned_author = try allocator.dupe(u8, author);
    errdefer allocator.free(owned_author);

    const owned_date = try allocator.dupe(u8, date);
    errdefer allocator.free(owned_date);

    const owned_subject = try allocator.dupe(u8, subject);
    errdefer allocator.free(owned_subject);

    const owned_body: ?[]const u8 = if (body_raw) |b| blk: {
        const trimmed = std.mem.trim(u8, b, " \t\n\r");
        if (trimmed.len == 0) break :blk null;
        break :blk try allocator.dupe(u8, trimmed);
    } else null;

    return RawCommit{
        .hash = owned_hash,
        .short_hash = owned_short_hash,
        .author = owned_author,
        .date = owned_date,
        .subject = owned_subject,
        .body = owned_body,
    };
}

// Tests
test "Git.init creates instance" {
    var git = Git.init(std.testing.allocator);
    defer git.deinit();

    try std.testing.expect(git.repo_path == null);
}

test "Git.initWithPath stores path" {
    var git = try Git.initWithPath(std.testing.allocator, "/tmp/test");
    defer git.deinit();

    try std.testing.expectEqualStrings("/tmp/test", git.repo_path.?);
}

test "parseLines splits output correctly" {
    const output = "v1.0.0\nv0.9.0\nv0.8.0\n";
    const lines = try parseLines(std.testing.allocator, output);
    defer {
        for (lines) |line| {
            std.testing.allocator.free(line);
        }
        std.testing.allocator.free(lines);
    }

    try std.testing.expectEqual(@as(usize, 3), lines.len);
    try std.testing.expectEqualStrings("v1.0.0", lines[0]);
    try std.testing.expectEqualStrings("v0.9.0", lines[1]);
    try std.testing.expectEqualStrings("v0.8.0", lines[2]);
}

test "parseLines handles empty lines" {
    const output = "v1.0.0\n\n\nv0.9.0\n";
    const lines = try parseLines(std.testing.allocator, output);
    defer {
        for (lines) |line| {
            std.testing.allocator.free(line);
        }
        std.testing.allocator.free(lines);
    }

    try std.testing.expectEqual(@as(usize, 2), lines.len);
}

test "parseCommitRecord parses valid record" {
    const record = "abc123def456\x00abc123d\x00John Doe\x002026-01-19T10:00:00Z\x00feat: add feature\x00This is the body";
    var commit = try parseCommitRecord(std.testing.allocator, record);
    defer commit.deinit(std.testing.allocator);

    try std.testing.expectEqualStrings("abc123def456", commit.hash);
    try std.testing.expectEqualStrings("abc123d", commit.short_hash);
    try std.testing.expectEqualStrings("John Doe", commit.author);
    try std.testing.expectEqualStrings("2026-01-19T10:00:00Z", commit.date);
    try std.testing.expectEqualStrings("feat: add feature", commit.subject);
    try std.testing.expectEqualStrings("This is the body", commit.body.?);
}

test "parseCommitRecord handles empty body" {
    const record = "abc123\x00abc\x00Author\x002026-01-19\x00subject\x00";
    var commit = try parseCommitRecord(std.testing.allocator, record);
    defer commit.deinit(std.testing.allocator);

    try std.testing.expect(commit.body == null);
}
