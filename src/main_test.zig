//! Tests that compile the whole program, and run its git and file code for real.

const std = @import("std");
const testing = std.testing;

const main = @import("main.zig");
const config = @import("config.zig");
const git = @import("git.zig");

test {
    // Zig runs only the tests of files a test refers to.
    _ = @import("changelog.zig");
    _ = @import("config.zig");
    _ = @import("filter.zig");
    _ = @import("format/github.zig");
    _ = @import("format/json.zig");
    _ = @import("format/markdown.zig");
    _ = @import("git.zig");
    _ = @import("github_api.zig");
    _ = @import("grouper.zig");
    _ = @import("highlights.zig");
    _ = @import("monorepo.zig");
    _ = @import("parser.zig");
}

test "main compiles with every command it can run" {
    _ = &main.main;
}

test "GitHubAPI compiles its gh calls" {
    const GitHubAPI = @import("github_api.zig").GitHubAPI;
    _ = &GitHubAPI.isAvailable;
    _ = &GitHubAPI.getPRForCommit;
    _ = &GitHubAPI.getPRsForCommits;
}

/// A git repository in a temporary folder, for one test.
const TempRepo = struct {
    tmp: testing.TmpDir,
    path_buffer: [64]u8,
    path_len: usize,

    fn init() !TempRepo {
        var self = TempRepo{ .tmp = testing.tmpDir(.{}), .path_buffer = undefined, .path_len = 0 };
        errdefer self.tmp.cleanup();
        self.path_len = (try std.fmt.bufPrint(&self.path_buffer, ".zig-cache/tmp/{s}", .{self.tmp.sub_path})).len;

        try self.run(&.{ "init", "--quiet" });
        return self;
    }

    fn deinit(self: *TempRepo) void {
        self.tmp.cleanup();
    }

    fn path(self: *const TempRepo) []const u8 {
        return self.path_buffer[0..self.path_len];
    }

    fn run(self: *const TempRepo, args: []const []const u8) !void {
        testing.allocator.free(try self.read(args));
    }

    /// Caller owns the returned output.
    fn read(self: *const TempRepo, args: []const []const u8) ![]u8 {
        var repo = try git.Git.initWithPath(testing.allocator, self.path());
        defer repo.deinit();
        return repo.runCommand(args);
    }

    fn commit(self: *const TempRepo, message: []const u8) !void {
        try self.run(&.{
            "-c",            "user.name=Test",
            "-c",            "user.email=test@example.com",
            "-c",            "commit.gpgsign=false",
            "commit",        "--quiet",
            "--allow-empty", "--no-verify",
            "-m",            message,
        });
    }
};

// Red when the caller's GIT_DIR reaches the tests, as it does from a git hook.
test "TempRepo runs git in its own folder" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    const git_dir = try temp.read(&.{ "rev-parse", "--absolute-git-dir" });
    defer testing.allocator.free(git_dir);

    const expected = try std.fmt.allocPrint(testing.allocator, "/{s}/.git\n", .{temp.path()});
    defer testing.allocator.free(expected);
    try testing.expectStringEndsWith(git_dir, expected);
}

test "Git reads tags and commits from a real repository" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.commit("feat: first");
    try temp.run(&.{ "-c", "tag.gpgsign=false", "tag", "v1.0.0" });
    try temp.commit("fix: second");

    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();

    const tag = (try repo.getLatestTag()).?;
    defer testing.allocator.free(tag);
    try testing.expectEqualStrings("v1.0.0", tag);

    const commits = try repo.getCommits(tag, "HEAD");
    defer {
        for (commits) |*commit| commit.deinit(testing.allocator);
        testing.allocator.free(commits);
    }
    try testing.expectEqual(@as(usize, 1), commits.len);
    try testing.expectEqualStrings("fix: second", commits[0].subject);
}

test "Git reports a missing ref and a folder that is no repository" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.commit("feat: first");
    try testing.expectError(error.RefNotFound, temp.read(&.{ "log", "no-such-ref..HEAD" }));

    var outside = try git.Git.initWithPath(testing.allocator, "/");
    defer outside.deinit();
    try testing.expectError(error.NotARepository, outside.runCommand(&.{"log"}));
}

/// A tag name that git reads as an option, and then writes its output to the file `pwned`.
const option_tag = "--output=pwned";

/// A repository with `feat: first` tagged v1.0.0, then `fix: second` tagged `option_tag`.
/// The second commit adds CHANGELOG.md.
fn initOptionTagRepo() !TempRepo {
    var temp = try TempRepo.init();
    errdefer temp.deinit();
    try temp.commit("feat: first");
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });

    const file_path = try std.fmt.allocPrint(testing.allocator, "{s}/CHANGELOG.md", .{temp.path()});
    defer testing.allocator.free(file_path);
    try main.writeChangelog(testing.allocator, file_path, "second\n");
    try temp.run(&.{ "add", "CHANGELOG.md" });
    try temp.commit("fix: second");
    try temp.run(&.{ "update-ref", "refs/tags/" ++ option_tag, "HEAD" });
    return temp;
}

/// Fails when git wrote any file into the repository's folder.
fn expectNoNewFiles(temp: *const TempRepo) !void {
    const new_files = try temp.read(&.{ "ls-files", "--others" });
    defer testing.allocator.free(new_files);
    try testing.expectEqualStrings("", new_files);
}

test "getCommits reads a ref named like an option as a ref, at either end of the range" {
    var temp = try initOptionTagRepo();
    defer temp.deinit();
    try temp.commit("feat: third");
    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();

    const cases = [_]struct { from: ?[]const u8, to: []const u8, newest: []const u8, count: usize }{
        .{ .from = null, .to = option_tag, .newest = "fix: second", .count = 2 },
        .{ .from = "v1.0.0", .to = option_tag, .newest = "fix: second", .count = 1 },
        .{ .from = option_tag, .to = "HEAD", .newest = "feat: third", .count = 1 },
    };
    for (cases) |case| {
        const commits = try repo.getCommits(case.from, case.to);
        defer {
            for (commits) |*commit| commit.deinit(testing.allocator);
            testing.allocator.free(commits);
        }
        try expectNoNewFiles(&temp);
        try testing.expectEqual(case.count, commits.len);
        try testing.expectEqualStrings(case.newest, commits[0].subject);
    }
}

test "showCommit reads a ref named like an option as a ref" {
    var temp = try initOptionTagRepo();
    defer temp.deinit();
    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();

    var commit = try repo.showCommit(option_tag);
    defer commit.deinit(testing.allocator);
    try testing.expectEqualStrings("fix: second", commit.subject);
    try expectNoNewFiles(&temp);
}

test "showCommit returns RefNotFound when git prints no commit" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    // A tag can point at a file. Git prints that file, and this one is empty.
    const blob = try temp.read(&.{ "hash-object", "-w", "-t", "blob", "/dev/null" });
    defer testing.allocator.free(blob);
    try temp.run(&.{ "update-ref", "refs/tags/empty-file", std.mem.trim(u8, blob, "\n") });

    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();
    try testing.expectError(error.RefNotFound, repo.showCommit("empty-file"));
}

test "getCommitDiff reads a ref named like an option as a ref" {
    var temp = try initOptionTagRepo();
    defer temp.deinit();
    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();

    const diff = try repo.getCommitDiff(option_tag);
    defer testing.allocator.free(diff);
    try expectNoNewFiles(&temp);
    try testing.expect(std.mem.indexOf(u8, diff, "CHANGELOG.md") != null);
}

test "getPreviousTag finds the tag before one named like an option" {
    var temp = try initOptionTagRepo();
    defer temp.deinit();
    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();

    const previous = try repo.getPreviousTag(option_tag) orelse return error.TestExpectedPreviousTag;
    defer testing.allocator.free(previous);
    try testing.expectEqualStrings("v1.0.0", previous);
}

test "refExists reads a ref named like an option as a ref" {
    var temp = try initOptionTagRepo();
    defer temp.deinit();
    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();

    try testing.expect(try repo.refExists(option_tag));
    try testing.expect(!try repo.refExists("--output=no-such-tag"));
}

test "writeChangelog creates the file, then puts a newer entry above the older one" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    const file_path = try std.fmt.allocPrint(testing.allocator, "{s}/CHANGELOG.md", .{temp.path()});
    defer testing.allocator.free(file_path);

    try main.writeChangelog(testing.allocator, file_path, "## [v1] - 2026-01-01\n");
    try main.writeChangelog(testing.allocator, file_path, "## [v2] - 2026-01-02\n");

    // Read back through git, so the test needs no file API of its own.
    try temp.run(&.{ "-c", "core.autocrlf=false", "add", "CHANGELOG.md" });
    const written = try temp.read(&.{ "show", ":CHANGELOG.md" });
    defer testing.allocator.free(written);
    try testing.expectEqualStrings(
        "# Changelog\n\nAll notable changes to this project will be documented in this file.\n\n" ++
            "## [v2] - 2026-01-02\n\n## [v1] - 2026-01-01\n",
        written,
    );
}

test "loadFromFile reads a config file and returns null for a missing one" {
    // Tests run from the repository root, which holds this project's own chronicle.toml.
    var loaded = (try config.loadFromFile(testing.allocator, "chronicle.toml")).?;
    defer loaded.deinit();
    try testing.expect(loaded.repository.url != null);

    try testing.expect(try config.loadFromFile(testing.allocator, "no-such-file.toml") == null);
}

test "chronicle.toml links this project's changelog to its own repository" {
    var loaded = (try config.loadFromFile(testing.allocator, "chronicle.toml")).?;
    defer loaded.deinit();

    const repository = "https://github.com/PhilipLudington/Chronicle";
    try testing.expectEqualStrings(repository, loaded.repository.url.?);
    try testing.expectEqualStrings(repository ++ "/commit/", loaded.repository.commit_url_base.?);
    try testing.expectEqualStrings(repository ++ "/issues/", loaded.repository.issue_url_base.?);
}
