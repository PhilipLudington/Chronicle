//! Tests that compile the whole program, and run its git and file code for real.

const std = @import("std");
const testing = std.testing;

const main = @import("main.zig");
const compat = @import("compat.zig");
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

/// A git repository for one test: the folder `repo` in a temporary folder.
/// A test's files outside the repository go beside `repo`, so they are removed with it.
const TempRepo = struct {
    tmp: testing.TmpDir,
    path_buffer: [64]u8,
    path_len: usize,

    fn init() !TempRepo {
        var self = TempRepo{ .tmp = testing.tmpDir(.{}), .path_buffer = undefined, .path_len = 0 };
        errdefer self.tmp.cleanup();
        self.path_len = (try std.fmt.bufPrint(&self.path_buffer, ".zig-cache/tmp/{s}/repo", .{self.tmp.sub_path})).len;

        var parent = try git.Git.initWithPath(testing.allocator, std.fs.path.dirname(self.path()).?);
        defer parent.deinit();
        testing.allocator.free(try parent.runCommand(&.{ "init", "--quiet", "repo" }));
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

    /// Runs a shell script in the repository's folder, where `$CHRONICLE` is the built program.
    /// Caller must deinit the result.
    fn shell(self: *const TempRepo, script: []const u8) !compat.RunResult {
        const line = try std.fmt.allocPrint(testing.allocator, "cd '{s}' || exit 99\n{s}", .{ self.path(), script });
        defer testing.allocator.free(line);
        return compat.run(testing.allocator, &.{ "sh", "-c", line }, 1024 * 1024);
    }

    /// Fails unless the script prints exactly `expected` and exits 0.
    fn expectShell(self: *const TempRepo, expected: []const u8, script: []const u8) !void {
        var result = try self.shell(script);
        defer result.deinit(testing.allocator);
        errdefer std.debug.print("script: {s}\nstderr: {s}\n", .{ script, result.stderr });
        try testing.expectEqualStrings(expected, result.stdout);
        try testing.expectEqual(@as(?u8, 0), result.exit_code);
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

test "refExists and getCurrentBranch answer no only when git says no" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.commit("feat: first");
    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();

    try temp.run(&.{ "checkout", "--quiet", "-b", "topic" });
    const branch = (try repo.getCurrentBranch()).?;
    defer testing.allocator.free(branch);
    try testing.expectEqualStrings("topic", branch);
    try testing.expect(try repo.refExists("topic"));
    try testing.expect(!try repo.refExists("no-such-ref"));
    try temp.run(&.{ "checkout", "--quiet", "--detach" });
    try testing.expectEqual(@as(?[]const u8, null), try repo.getCurrentBranch());

    try temp.expectShell("", break_config);
    try testing.expectError(error.CommandFailed, repo.refExists("topic"));
    try testing.expectError(error.CommandFailed, repo.getCurrentBranch());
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

/// A repository with `feat: first` tagged v1.0.0, and the file `outside.md` beside it.
fn initLinkRepo() !TempRepo {
    var temp = try TempRepo.init();
    errdefer temp.deinit();
    try temp.commit("feat: first");
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    try temp.expectShell("", "echo original > ../outside.md");
    return temp;
}

const generate_commands = [_][]const u8{ "generate", "generate --full" };

test "generate refuses a path that a link in the repository leads outside" {
    const cases = [_]struct { setup: []const u8, options: []const u8 = "", names: []const u8 = "CHANGELOG.md" }{
        .{ .setup = "ln -s ../outside.md CHANGELOG.md" },
        .{ .setup = "ln -s \"$(cd .. && pwd)/outside.md\" CHANGELOG.md" },
        .{ .setup = "ln -s ../missing.md CHANGELOG.md" },
        .{ .setup = "ln -s hop CHANGELOG.md; ln -s ../outside.md hop" },
        .{ .setup = "ln -s .git/missing.md CHANGELOG.md" },
        .{ .setup = "ln -s ../outside.md CHANGELOG.md", .options = "-o ./CHANGELOG.md", .names = "./CHANGELOG.md" },
        .{ .setup = "ln -s ../outside.md CHANGELOG.md", .options = "-o \"$(pwd)/CHANGELOG.md\"" },
        .{ .setup = "ln -s .. docs", .options = "-o docs/outside.md", .names = "docs/outside.md" },
        // The user's own link, outside, leads to the repository's.
        .{
            .setup = "ln -s ../outside.md CHANGELOG.md; ln -s repo/CHANGELOG.md ../mine",
            .options = "-o ../mine",
            .names = "../mine",
        },
        // The repository's own folder, reached through a link outside it.
        .{
            .setup = "ln -s ../outside.md CHANGELOG.md; ln -s repo ../alias",
            .options = "-o ../alias/CHANGELOG.md",
            .names = "../alias/CHANGELOG.md",
        },
    };
    for (cases) |case| for (generate_commands) |command| {
        var temp = try initLinkRepo();
        defer temp.deinit();
        try temp.expectShell("", case.setup);

        const script = try std.fmt.allocPrint(testing.allocator, "\"$CHRONICLE\" {s} --quiet {s}", .{ command, case.options });
        defer testing.allocator.free(script);
        var result = try temp.shell(script);
        defer result.deinit(testing.allocator);
        errdefer std.debug.print("setup: {s}\nscript: {s}\nstderr: {s}\n", .{ case.setup, script, result.stderr });

        try temp.expectShell("original\n", "cat ../outside.md; ls .git/missing.md ../missing.md 2>/dev/null; true");
        try testing.expectEqual(@as(?u8, 1), result.exit_code);
        try testing.expect(std.mem.indexOf(u8, result.stderr, case.names) != null);
        try testing.expect(std.mem.indexOf(u8, result.stderr, "outside the repository") != null);
    };
}

test "generate writes through a link that stays in the repository" {
    const setups = [_][]const u8{
        "mkdir docs; echo '# Changelog' > docs/changes.md; ln -s docs/changes.md CHANGELOG.md",
        "mkdir docs; ln -s docs/changes.md CHANGELOG.md",
        "mkdir docs; ln -s \"$(pwd)/docs/changes.md\" CHANGELOG.md",
    };
    for (setups) |setup| for (generate_commands) |command| {
        var temp = try initLinkRepo();
        defer temp.deinit();
        try temp.expectShell("", setup);

        const script = try std.fmt.allocPrint(
            testing.allocator,
            "\"$CHRONICLE\" {s} --quiet && test -L CHANGELOG.md && grep -o '\\[v1.0.0\\]' docs/changes.md",
            .{command},
        );
        defer testing.allocator.free(script);
        try temp.expectShell("[v1.0.0]\n", script);
    };
}

test "generate in a subfolder writes through a link to the repository's top folder" {
    var temp = try initLinkRepo();
    defer temp.deinit();
    try temp.expectShell(
        "[v1.0.0]\n",
        \\mkdir package && cd package && ln -s ../CHANGELOG.md CHANGELOG.md
        \\"$CHRONICLE" generate --quiet && grep -o '\[v1.0.0\]' ../CHANGELOG.md
        ,
    );
}

test "generate follows a link that is outside the repository" {
    // Only `--full` can write to a pipe: the plain command reads the file first.
    const scripts = [_][]const u8{
        "\"$CHRONICLE\" generate --quiet -o ../mine && grep -o '\\[v1.0.0\\]' ../outside.md",
        "\"$CHRONICLE\" generate --full --quiet -o ../mine && grep -o '\\[v1.0.0\\]' ../outside.md",
        "\"$CHRONICLE\" generate --full --quiet -o /dev/stdout | grep -o '\\[v1.0.0\\]'",
    };
    for (scripts) |script| {
        var temp = try initLinkRepo();
        defer temp.deinit();
        try temp.expectShell("", "ln -s outside.md ../mine");
        try temp.expectShell("[v1.0.0]\n", script);
    }
}

test "generate still writes in a bare repository" {
    var temp = try initLinkRepo();
    defer temp.deinit();
    try temp.expectShell(
        "[v1.0.0]\n",
        \\git clone --quiet --bare . ../bare && cd ../bare
        \\"$CHRONICLE" generate --quiet && grep -o '\[v1.0.0\]' CHANGELOG.md
        ,
    );
}

test "init creates chronicle.toml once, and never through a link" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.expectShell(
        "Created chronicle.toml\n",
        \\ln -s ../missing.toml chronicle.toml
        \\"$CHRONICLE" init 2>&1 | grep -q 'already exists' || echo 'no refusal'
        \\ls ../missing.toml 2>/dev/null
        \\rm chronicle.toml
        \\"$CHRONICLE" init
        \\echo '# mine' >> chronicle.toml; cp chronicle.toml ../copy
        \\"$CHRONICLE" init 2>&1 | grep -q 'already exists' || echo 'no refusal'
        \\cmp chronicle.toml ../copy
        \\"$CHRONICLE" init 2>&1 | grep -e '--force'
        \\true
        ,
    );
}

/// Every command that reads the repository, each run where the tag v1.0.0 exists.
const git_commands = [_][]const u8{
    "generate",
    "generate --quiet",
    "generate --full",
    "generate --full --quiet",
    "generate --version-tag v1.0.0 --dry-run",
    "preview",
    "lint",
};

/// Makes git refuse every command in the repository.
const break_config = "echo '[broken' >> .git/config";

test "every command fails and names git when git is not installed" {
    for (git_commands) |command| {
        var temp = try initLinkRepo();
        defer temp.deinit();
        const script = try std.fmt.allocPrint(testing.allocator, "PATH=/nonexist \"$CHRONICLE\" {s}", .{command});
        defer testing.allocator.free(script);
        var result = try temp.shell(script);
        defer result.deinit(testing.allocator);
        errdefer std.debug.print("script: {s}\n", .{script});

        // The whole of stderr: a line such as "No tags found" before the error would be false.
        try testing.expectEqualStrings("Error: Git not found. Please install git and ensure it's in your PATH.\n", result.stderr);
        try testing.expectEqualStrings("", result.stdout);
        try testing.expectEqual(@as(?u8, 1), result.exit_code);
        try temp.expectShell("", "ls");
    }
}

test "every command fails when git starts and then fails" {
    const setups = [_][]const u8{
        break_config,
        // The commit HEAD names is gone.
        "rm -rf .git/objects/??",
        // What a Mac without the developer tools has for git: it exits 1, as git does for a plain "no".
        \\mkdir ../bin
        \\printf '#!/bin/sh\necho "xcrun: error: invalid active developer path" >&2\nexit 1\n' > ../bin/git
        \\chmod +x ../bin/git
        ,
    };
    for (setups) |setup| for (git_commands) |command| {
        var temp = try initLinkRepo();
        defer temp.deinit();
        try temp.expectShell("", setup);

        const script = try std.fmt.allocPrint(
            testing.allocator,
            "PATH=\"$(cd .. && pwd)/bin:$PATH\" \"$CHRONICLE\" {s}",
            .{command},
        );
        defer testing.allocator.free(script);
        var result = try temp.shell(script);
        defer result.deinit(testing.allocator);
        errdefer std.debug.print("setup: {s}\nscript: {s}\nstderr: {s}\n", .{ setup, script, result.stderr });

        try testing.expect(std.mem.indexOf(u8, result.stderr, "Error: Git command failed.") != null);
        try testing.expect(std.ascii.indexOfIgnoreCase(result.stderr, "no tags found") == null);
        try testing.expectEqualStrings("", result.stdout);
        try testing.expectEqual(@as(?u8, 1), result.exit_code);
        try temp.expectShell("", "ls");
    };
}

test "a damaged branch is an error, not a branch with no commits" {
    // Not `generate --full`, which reads only the tags.
    const commands = [_][]const u8{ "generate", "preview", "lint" };
    // An empty file is what a crash can leave.
    const contents = [_][]const u8{ "", "garbage" };
    for (contents) |content| for (commands) |command| {
        var temp = try initLinkRepo();
        defer temp.deinit();

        const script = try std.fmt.allocPrint(
            testing.allocator,
            "printf '{s}' > \".git/$(git symbolic-ref HEAD)\"; \"$CHRONICLE\" {s}",
            .{ content, command },
        );
        defer testing.allocator.free(script);
        var result = try temp.shell(script);
        defer result.deinit(testing.allocator);
        errdefer std.debug.print("script: {s}\nstderr: {s}\n", .{ script, result.stderr });

        try testing.expect(std.mem.indexOf(u8, result.stderr, "Error: Git command failed.") != null);
        try testing.expect(std.ascii.indexOfIgnoreCase(result.stderr, "no tags found") == null);
        try testing.expectEqual(@as(?u8, 1), result.exit_code);
    };
}

test "generate --full fails when git cannot show a tag's date" {
    var temp = try initLinkRepo();
    defer temp.deinit();
    // A git that fails at `show` and is the real one otherwise.
    try temp.expectShell("",
        \\mkdir ../bin
        \\printf '#!/bin/sh\n[ "$1" = show ] && exit 1\nexec "%s" "$@"\n' "$(command -v git)" > ../bin/git
        \\chmod +x ../bin/git
    );
    try temp.expectShell("exit 1\n",
        \\PATH="$(cd .. && pwd)/bin:$PATH" "$CHRONICLE" generate --full --quiet
        \\echo "exit $?"; ls
    );
}

// A Debug or ReleaseSafe build overwrites freed memory, so only those two show a date read too late.
test "generate --full heads each version with the date of its tag's commit" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.expectShell("## [v2] - 2021-06-07\n## [v1] - 2020-01-02\n",
        \\export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
        \\export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
        \\commit() { git -c commit.gpgsign=false commit --quiet --allow-empty --no-verify "$@"; }
        \\commit --date=2020-01-02T12:00:00Z -m 'feat: first' && git update-ref refs/tags/v1 HEAD
        \\commit --date=2021-06-07T12:00:00Z -m 'fix: second' && git update-ref refs/tags/v2 HEAD
        \\"$CHRONICLE" generate --full --quiet --dry-run | grep -a '^## '
    );
}

test "preview prints every included commit whole, with its scope" {
    const long_scope = "s" ** 70;
    const long_description = "d" ** 600;
    var temp = try TempRepo.init();
    defer temp.deinit();
    for ([_][]const u8{
        "feat(ui): add a",
        "feat(" ++ long_scope ++ "): add b",
        "feat: " ++ long_description,
        "fix(core): mend c",
        "perf(db): speed up d",
        "feat: WIP e",
    }) |message| try temp.commit(message);

    try temp.expectShell("### Added\n" ++
        "- " ++ long_description ++ "\n" ++
        "- (" ++ long_scope ++ ") add b\n" ++
        "- (ui) add a\n\n" ++
        "### Fixed\n- (core) mend c\n\n" ++
        "### Other\n- (db) speed up d\n\n" ++
        "Total: 6 commits (5 included, 1 excluded)\n", "\"$CHRONICLE\" preview --quiet");
}

test "generate --full gives a tag that names no commit a placeholder date" {
    var temp = try initLinkRepo();
    defer temp.deinit();
    try temp.expectShell("## [v4] - YYYY-MM-DD\n## [v3] - YYYY-MM-DD\n## [v2] - YYYY-MM-DD\n",
        \\git update-ref refs/tags/v2 "$(git hash-object -w -t blob /dev/null)"
        \\git update-ref refs/tags/v3 "$(echo text | git hash-object -w --stdin)"
        \\# Longer than the most output Chronicle reads from git.
        \\git update-ref refs/tags/v4 "$(head -c 11000000 /dev/zero | git hash-object -w --stdin)"
        \\"$CHRONICLE" generate --full --quiet && grep YYYY CHANGELOG.md
    );
}

test "a repository with no tag to find is no error" {
    const no_commits = "rm -rf .git && git init --quiet .";
    const no_tags = "git update-ref -d refs/tags/v1.0.0";
    // HEAD has no commit, though the repository has a tag.
    const new_branch = "git symbolic-ref HEAD refs/heads/fresh";
    const cases = [_]struct { setup: []const u8, command: []const u8, prints: []const u8 }{
        .{ .setup = no_commits, .command = "generate", .prints = "No tags found. Please specify --version-tag" },
        .{ .setup = no_commits, .command = "generate --full", .prints = "No tags found. Cannot generate full changelog." },
        .{ .setup = no_tags, .command = "generate", .prints = "No tags found. Please specify --version-tag" },
        .{ .setup = no_tags, .command = "generate --full", .prints = "No tags found. Cannot generate full changelog." },
        .{ .setup = no_tags, .command = "generate --version-tag v2 --to HEAD --dry-run", .prints = "- first" },
        .{ .setup = no_tags, .command = "preview", .prints = "Showing all commits (no tags found)" },
        .{ .setup = no_tags, .command = "lint", .prints = "Linted 1 commits: 1 valid, 0 invalid" },
        .{ .setup = new_branch, .command = "generate", .prints = "No tags found. Please specify --version-tag" },
        // The tag is on the first commit, so there is nothing before it.
        .{ .setup = "true", .command = "generate --dry-run", .prints = "- first" },
        // The version is not a tag yet.
        .{ .setup = "true", .command = "generate --version-tag v2 --to HEAD --dry-run", .prints = "- first" },
    };
    for (cases) |case| {
        var temp = try initLinkRepo();
        defer temp.deinit();
        try temp.expectShell("", case.setup);

        const script = try std.fmt.allocPrint(testing.allocator, "\"$CHRONICLE\" {s} 2>&1", .{case.command});
        defer testing.allocator.free(script);
        var result = try temp.shell(script);
        defer result.deinit(testing.allocator);
        errdefer std.debug.print("setup: {s}\nscript: {s}\noutput: {s}\n", .{ case.setup, script, result.stdout });
        try testing.expect(std.mem.indexOf(u8, result.stdout, case.prints) != null);
        try testing.expectEqual(@as(?u8, 0), result.exit_code);
    }
}

test "generate finds no previous tag when the only earlier commits have none" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.commit("feat: first");
    try temp.commit("fix: second");
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    try temp.expectShell("2\n", "\"$CHRONICLE\" generate --quiet --dry-run | grep -c '^- '");
}

const filler = "x" ** 300;

/// Fails unless `preview` lists exactly `expected`, newest commit first, under these exclude patterns.
fn expectListed(expected: []const u8, comptime exclude_patterns: []const u8, messages: []const []const u8) !void {
    var temp = try TempRepo.init();
    defer temp.deinit();
    for (messages) |message| try temp.commit(message);
    try temp.expectShell(expected, "printf '[filter]\\nexclude_patterns = " ++ exclude_patterns ++ "\\n' > chronicle.toml\n" ++
        "\"$CHRONICLE\" preview --quiet | grep '^- ' || true");
}

test "a skip marker or a user's pattern hides a commit wherever it stands in the message" {
    try expectListed("- plain\n", "[\"zebra\"]", &.{
        "feat: plain",
        "feat: early changelog marker\n\n[skip changelog]",
        "feat: early ci marker\n\n[skip ci]",
        "feat: early pattern\n\nzebra",
        "feat: late changelog marker\n\n" ++ filler ++ " [Skip Changelog]",
        "feat: late ci marker\n\n" ++ filler ++ " [skip ci]",
        "feat: late pattern\n\n" ++ filler ++ " zebra",
        "feat: " ++ filler ++ " [skip changelog]",
        "[skip ci] feat: marker before the type",
        "fix(ui)[Skip Changelog]: marker after the scope",
        "feat: " ++ filler ++ " zebra",
    });
}

test "a user's pattern ignores letter case in the pattern and in the message" {
    try expectListed("- plain\n", "[\"Zebra\", \"[NO LOG]\"]", &.{
        "feat: plain",
        "feat: a zebra",
        "feat: a Zebra",
        "feat: a ZEBRA",
        "feat: marked\n\n[no log]",
    });
}

test "wip, fixup, squash and typo hide a commit only from its subject" {
    for ([_][]const u8{ "wip", "fixup", "squash", "typo", "Typo", "swipe" }) |word| {
        var arena = std.heap.ArenaAllocator.init(testing.allocator);
        defer arena.deinit();
        const allocator = arena.allocator();
        errdefer std.debug.print("word: {s}\n", .{word});
        try expectListed("- (ui) late in body\n- early in body\n", "[]", &.{
            try std.fmt.allocPrint(allocator, "feat: about {s} here", .{word}),
            try std.fmt.allocPrint(allocator, "feat: {s} {s}", .{ filler, word }),
            try std.fmt.allocPrint(allocator, "feat: early in body\n\nAbout {s} here.", .{word}),
            try std.fmt.allocPrint(allocator, "feat(ui): late in body\n\n{s} {s}", .{ filler, word }),
        });
    }
}

test "a plain word in the scope of a subject does not hide a commit" {
    try expectListed("- (wip) add a\n", "[]", &.{"feat(wip): add a"});
}

test "an empty exclude pattern is ignored" {
    const messages = [_][]const u8{ "feat: plain", "feat: a zebra\n\nIts body." };
    try expectListed("- a zebra\n- plain\n", "[\"\"]", &messages);
    try expectListed("- plain\n", "[\"\", \"zebra\"]", &messages);
}
