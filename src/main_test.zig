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
            "--allow-empty", "--allow-empty-message",
            "--no-verify",   "-m",
            message,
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

test "generate --full gives a tag on a file or tree a placeholder date in any language git speaks" {
    var temp = try initLinkRepo();
    defer temp.deinit();
    // The real git, with every error message in other words, as a translated git prints them.
    try temp.expectShell("",
        \\mkdir ../bin
        \\printf '#!/bin/sh\n"%s" "$@" 2>/dev/null && exit 0\ncode=$?\necho "schwerwiegend: Fehler" >&2\nexit $code\n' "$(command -v git)" > ../bin/git
        \\chmod +x ../bin/git
    );
    try temp.expectShell("## [v3] - YYYY-MM-DD\n## [v2] - YYYY-MM-DD\n",
        \\git update-ref refs/tags/v2 "$(echo text | git hash-object -w --stdin)"
        \\git update-ref refs/tags/v3 "$(git rev-parse 'HEAD^{tree}')"
        \\PATH="$(cd .. && pwd)/bin:$PATH" "$CHRONICLE" generate --full --quiet && grep YYYY CHANGELOG.md
    );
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

test "a commit whose type is a plain word, or that git marks as a fixup or squash, is hidden" {
    try expectListed("- plain\n", "[]", &.{
        "feat: plain",
        "fixup! feat: add export",
        "squash! fix: mend import",
        "fixup! feat(ui)!: add export",
        "fixup! fixup! feat: add export",
        "squash! fixup! feat: add export",
        "fixup! amend! feat: add export",
        "Fixup! feat: add export",
        "wip: half a page",
        "WIP: half a page",
        "wip(ui): half a page",
        "wip!: half a page",
        "fixup: half a page",
        "squash: half a page",
        "typo: half a page",
    });
}

test "a plain word before the colon that is not the whole type does not hide a commit" {
    try expectListed(
        \\- (typo) add d
        \\- add a
        \\- add i"
        \\- amend! add h
        \\- add g
        \\- add f
        \\- add e
        \\- add c
        \\- add b
        \\
    , "[]", &.{
        "feat: add a",
        "swipe: add b",
        "typography: add c",
        "feat(typo)!: add d",
        "Squash migrations: add e",
        "Fix typo in README: add f",
        "amend! feat: add g",
        "amend! add h",
        "Revert \"fixup! feat: add i\"",
    });
}

test "lint accepts a fixup, squash or wip commit that has a type" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    for ([_][]const u8{ "fixup! feat: add export", "squash! fix: mend import", "wip: half a page" }) |message| {
        try temp.commit(message);
    }
    try temp.expectShell("OK (wip: half a page)\nOK (squash! fix: mend import)\nOK (fixup! feat: add export)\n", "\"$CHRONICLE\" lint | sed -n 's/^OK: *[0-9a-f]* /OK /p'");
}

test "an empty exclude pattern is ignored" {
    const messages = [_][]const u8{ "feat: plain", "feat: a zebra\n\nIts body." };
    try expectListed("- a zebra\n- plain\n", "[\"\"]", &messages);
    try expectListed("- plain\n", "[\"\", \"zebra\"]", &messages);
}

/// A commit with no message, as `TempRepo.commit` makes it.
const no_message = "";

test "preview lists a commit with no message wherever it stands, and the commits around it" {
    const cases = [_]struct { messages: []const []const u8, expected: []const u8 }{
        .{
            .messages = &.{no_message},
            .expected = "### Other\n- (no message)\n\nTotal: 1 commits (1 included, 0 excluded)\n",
        },
        .{
            .messages = &.{ no_message, "feat: a" },
            .expected = "### Added\n- a\n\n### Other\n- (no message)\n\nTotal: 2 commits (2 included, 0 excluded)\n",
        },
        .{
            .messages = &.{ "feat: a", no_message },
            .expected = "### Added\n- a\n\n### Other\n- (no message)\n\nTotal: 2 commits (2 included, 0 excluded)\n",
        },
        .{
            .messages = &.{ "feat: a", no_message, "feat: b" },
            .expected = "### Added\n- b\n- a\n\n### Other\n- (no message)\n\nTotal: 3 commits (3 included, 0 excluded)\n",
        },
        .{
            .messages = &.{ "feat: a", no_message, no_message, "feat: b" },
            .expected = "### Added\n- b\n- a\n\n### Other\n- (no message)\n- (no message)\n\nTotal: 4 commits (4 included, 0 excluded)\n",
        },
    };
    for (cases) |case| {
        var temp = try TempRepo.init();
        defer temp.deinit();
        for (case.messages) |message| try temp.commit(message);
        try temp.expectShell(case.expected, "\"$CHRONICLE\" preview --quiet");
    }
}

test "getCommits keeps every field of the commits around empty ones" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    const messages = [_][]const u8{ "feat: a\n\nBody a.", no_message, no_message, "fix: b", "feat: c\n\nBody c.\n\nMore c." };
    for (messages) |message| try temp.commit(message);
    // Git makes no commit without an author name when asked to commit, but reads one that has none.
    try temp.expectShell("",
        \\commit=$(printf 'tree %s\nparent %s\nauthor  <a@b> 1600000000 +0000\ncommitter  <a@b> 1600000000 +0000\n\nperf: d\n' \
        \\  "$(git rev-parse 'HEAD^{tree}')" "$(git rev-parse HEAD)" | git hash-object -t commit -w --stdin)
        \\git update-ref HEAD "$commit"
    );
    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();

    const commits = try repo.getCommits(null, "HEAD");
    defer {
        for (commits) |*commit| commit.deinit(testing.allocator);
        testing.allocator.free(commits);
    }
    const expected = [_]struct { author: []const u8, subject: []const u8, body: ?[]const u8 }{
        .{ .author = "", .subject = "perf: d", .body = null },
        .{ .author = "Test", .subject = "feat: c", .body = "Body c.\n\nMore c." },
        .{ .author = "Test", .subject = "fix: b", .body = null },
        .{ .author = "Test", .subject = "", .body = null },
        .{ .author = "Test", .subject = "", .body = null },
        .{ .author = "Test", .subject = "feat: a", .body = "Body a." },
    };
    try testing.expectEqual(expected.len, commits.len);
    for (expected, commits) |want, commit| {
        try testing.expectEqualStrings(want.author, commit.author);
        try testing.expectEqualStrings(want.subject, commit.subject);
        try testing.expectEqualDeep(want.body, commit.body);
        try testing.expect(std.mem.startsWith(u8, commit.hash, commit.short_hash));
        try testing.expectEqual(@as(u8, 'T'), commit.date[10]);
    }
    try testing.expectEqualStrings("2020-09-13", commits[0].date[0..10]);
}

test "generate lists a commit with no message under Other in every format, with the hash its settings ask for" {
    var temp = try initLinkRepo();
    defer temp.deinit();
    try temp.commit(no_message);
    try temp.run(&.{ "update-ref", "refs/tags/v2.0.0", "HEAD" });
    try temp.expectShell(
        \\### Other
        \\- (no message) (`HASH`)
        \\## Other Changes
        \\* (no message) (HASH) by @Test
        \\          "description": "(no message)",
        \\### Other
        \\- (no message) (`HASH`)
        \\### Other
        \\- (no message)
        \\
    ,
        \\show() { "$CHRONICLE" generate --quiet --dry-run "$@" | sed "s/$(git rev-parse --short HEAD)/HASH/"; }
        \\show | grep -A2 '^### Other' | grep .
        \\show --format github | grep -A2 '^## Other' | grep .
        \\show --format json | grep '"description"'
        \\show --full | grep -A2 '^### Other' | grep .
        \\printf '[format]\nshow_hashes = false\n' > chronicle.toml
        \\show | grep -A2 '^### Other' | grep .
    );
}

test "a user's pattern does not match the words shown for a commit with no message" {
    try expectListed("- (no message)\n", "[\"message\", \"no \", \"(\"]", &.{ "feat: a message board", no_message });
}

test "lint counts a commit with no message as invalid" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.commit("feat: a");
    try temp.commit(no_message);
    try temp.expectShell("INVALID: HASH ()\nLinted 2 commits: 1 valid, 1 invalid\n",
        \\"$CHRONICLE" lint 2>&1 | sed "s/$(git rev-parse --short HEAD)/HASH/" | grep -e INVALID -e Linted
    );
}

test "generate --full dates a tag on a commit with no message, plain or annotated" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.expectShell("## [v3] - 2022-03-04\n## [v2] - 2021-06-07\n## [v1] - 2020-01-02\n",
        \\export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
        \\export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
        \\commit() { git -c commit.gpgsign=false commit --quiet --allow-empty --allow-empty-message --no-verify "$@"; }
        \\commit --date=2020-01-02T12:00:00Z -m 'feat: first' && git update-ref refs/tags/v1 HEAD
        \\commit --date=2021-06-07T12:00:00Z -m '' && git update-ref refs/tags/v2 HEAD
        \\commit --date=2022-03-04T12:00:00Z -m '' && git -c tag.gpgsign=false tag -a -m 'Version 3' v3
        \\"$CHRONICLE" generate --full --quiet --dry-run | grep -a '^## '
    );
}

test "showCommit returns the tagged commit alone for an annotated tag" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.commit("feat: first");
    try temp.run(&.{ "-c", "user.name=Test", "-c", "user.email=test@example.com", "-c", "tag.gpgsign=false", "tag", "-a", "-m", "Version 1", "v1" });
    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();

    var commit = try repo.showCommit("v1");
    defer commit.deinit(testing.allocator);
    const head = try temp.read(&.{ "rev-parse", "HEAD" });
    defer testing.allocator.free(head);
    try testing.expectEqualStrings(std.mem.trim(u8, head, "\n"), commit.hash);
}

test "generate --full gives a tag on a small file with NUL bytes a placeholder date" {
    var temp = try initLinkRepo();
    defer temp.deinit();
    // Read as fields between NUL bytes, the file has the fields of a commit from 1999.
    try temp.expectShell("## [v2] - YYYY-MM-DD\n",
        \\file=$(printf 'a\0b\0c\0001999-01-01T00:00:00Z\0feat: d\0e\0\n' | git hash-object -w --stdin)
        \\git update-ref refs/tags/v2 "$file"
        \\"$CHRONICLE" generate --full --quiet --dry-run | grep -a '^## \[v2'
    );
}

test "a tag whose commit is missing is an error, not a tag with no date" {
    var temp = try initLinkRepo();
    defer temp.deinit();
    try temp.commit("fix: second");
    try temp.run(&.{ "update-ref", "refs/tags/v2.0.0", "HEAD" });
    try temp.expectShell("",
        \\hash=$(git rev-parse HEAD)
        \\rm -f ".git/objects/$(echo "$hash" | cut -c1-2)/$(echo "$hash" | cut -c3-)"
    );

    var repo = try git.Git.initWithPath(testing.allocator, temp.path());
    defer repo.deinit();
    try testing.expectError(error.CommandFailed, repo.showCommit("v2.0.0"));
    try testing.expectError(error.RefNotFound, repo.showCommit("no-such-tag"));
    try temp.expectShell("exit 1\n",
        \\"$CHRONICLE" generate --full --quiet --dry-run
        \\echo "exit $?"
    );
}

/// The part of the JSON output that is about counts.
const JsonCounts = struct {
    stats: struct {
        included: usize,
        excluded: usize,
        excluded_breakdown: std.json.ArrayHashMap(usize),
    },
};

/// Fails unless `generate --format json` prints exactly `expected` as its stats, spaces aside, for these
/// commits, the numbers add up, and the line on the terminal gives the same ones.
fn expectStats(expected: []const u8, comptime filter_config: []const u8, messages: []const []const u8) !void {
    var temp = try TempRepo.init();
    defer temp.deinit();
    for (messages) |message| try temp.commit(message);
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    var result = try temp.shell("printf '[filter]\\n" ++ filter_config ++ "' > chronicle.toml\n" ++
        "\"$CHRONICLE\" generate --dry-run --format json");
    defer result.deinit(testing.allocator);
    errdefer std.debug.print("last message: {s}\nstdout: {s}\nstderr: {s}\n", .{ messages[messages.len - 1], result.stdout, result.stderr });
    try testing.expectEqual(@as(?u8, 0), result.exit_code);

    const start = std.mem.indexOf(u8, result.stdout, "\"stats\"") orelse return error.NoStats;
    var compact = std.ArrayListUnmanaged(u8).empty;
    defer compact.deinit(testing.allocator);
    for (result.stdout[start..]) |char| {
        if (!std.ascii.isWhitespace(char)) try compact.append(testing.allocator, char);
    }
    const expected_end = try std.fmt.allocPrint(testing.allocator, "\"stats\":{s}}}", .{expected});
    defer testing.allocator.free(expected_end);
    try testing.expectEqualStrings(expected_end, compact.items);

    const parsed = try std.json.parseFromSlice(JsonCounts, testing.allocator, result.stdout, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const stats = parsed.value.stats;
    var sum: usize = 0;
    for (stats.excluded_breakdown.map.values()) |count| sum += count;
    try testing.expectEqual(stats.excluded, sum);
    try testing.expectEqual(messages.len, stats.included + stats.excluded);

    const line = try std.fmt.allocPrint(testing.allocator, "Included {d} commits, excluded {d}\n", .{ stats.included, stats.excluded });
    defer testing.allocator.free(line);
    try testing.expect(std.mem.indexOf(u8, result.stderr, line) != null);
}

const exclude_zebra_and_deps = "exclude_scopes = [\"deps\"]\\nexclude_patterns = [\"zebra\"]\\n";

test "generate --format json counts the commits that are left out" {
    try expectStats(
        \\{"included":1,"excluded":2,"excluded_breakdown":{"docs":1,"chore":1}}
    , "", &.{ "feat: one", "chore: two", "docs: three" });
}

test "generate --format json counts a left-out commit under its type, or under merge, pattern or scope" {
    const cases = [_]struct { message: []const u8, reason: []const u8 }{
        .{ .message = "refactor: a", .reason = "refactor" },
        .{ .message = "docs: a", .reason = "docs" },
        .{ .message = "chore: a", .reason = "chore" },
        .{ .message = "test: a", .reason = "test" },
        .{ .message = "ci: a", .reason = "ci" },
        .{ .message = "build: a", .reason = "build" },
        .{ .message = "Merge branch 'a'", .reason = "merge" },
        .{ .message = "feat: a wip", .reason = "pattern" },
        .{ .message = "fixup! feat: a", .reason = "pattern" },
        .{ .message = "wip: a", .reason = "pattern" },
        .{ .message = "feat: a\n\n[skip changelog]", .reason = "pattern" },
        .{ .message = "feat: a zebra", .reason = "pattern" },
        .{ .message = "feat(deps): a", .reason = "scope" },
        // Two reasons or more: the first that the filter checks.
        .{ .message = "Merge branch 'wip'", .reason = "merge" },
        .{ .message = "chore: a [skip ci]", .reason = "pattern" },
        .{ .message = "feat(deps): a zebra", .reason = "pattern" },
        .{ .message = "chore(deps): a", .reason = "scope" },
        .{ .message = "chore(deps): a zebra", .reason = "pattern" },
    };
    for (cases) |case| {
        const expected = try std.fmt.allocPrint(testing.allocator, "{{\"included\":1,\"excluded\":1,\"excluded_breakdown\":{{\"{s}\":1}}}}", .{case.reason});
        defer testing.allocator.free(expected);
        try expectStats(expected, exclude_zebra_and_deps, &.{ "feat: plain", case.message });
    }
}

test "generate --format json lists the reasons in one order, whatever order the commits come in" {
    const messages = [_][]const u8{
        "build: a", "ci: a",         "test: a",           "chore: a",         "docs: a", "refactor: a",
        "ci: b",    "feat(deps): a", "feat: a [skip ci]", "Merge branch 'a'",
    };
    var reversed = messages;
    std.mem.reverse([]const u8, &reversed);
    const expected =
        \\{"included":0,"excluded":10,"excluded_breakdown":{"merge":1,"pattern":1,"scope":1,"refactor":1,"docs":1,"chore":1,"test":1,"ci":2,"build":1}}
    ;
    try expectStats(expected, exclude_zebra_and_deps, &messages);
    try expectStats(expected, exclude_zebra_and_deps, &reversed);
}

test "generate --format json prints an empty breakdown when no commit is left out" {
    // A commit with an unknown type, or with no message, is listed under Other.
    try expectStats(
        \\{"included":3,"excluded":0,"excluded_breakdown":{}}
    , "", &.{ "feat: a", "style: b", no_message });
}

test "generate --format json counts a merge commit by its other reasons when merges are listed" {
    try expectStats(
        \\{"included":1,"excluded":1,"excluded_breakdown":{"pattern":1}}
    , "include_merge_commits = true\\n", &.{ "Merge branch 'a'", "Merge branch 'wip'" });
}

test "refactor and docs commits are listed only when the setting for their type is on" {
    const cases = [_]struct { settings: []const u8, expected: []const u8 }{
        .{ .settings = "", .expected = "### Added\n- a\n" },
        .{ .settings = "include_refactor = true\\n", .expected = "### Added\n- a\n### Changed\n- b\n" },
        .{ .settings = "include_docs = true\\n", .expected = "### Added\n- a\n### Documentation\n- c\n" },
        .{
            .settings = "include_refactor = true\\ninclude_docs = true\\n",
            .expected = "### Added\n- a\n### Changed\n- b\n### Documentation\n- c\n",
        },
    };
    var temp = try TempRepo.init();
    defer temp.deinit();
    for ([_][]const u8{ "feat: a", "refactor: b", "docs: c" }) |message| try temp.commit(message);
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    for (cases) |case| {
        const script = try std.fmt.allocPrint(testing.allocator,
            \\printf '[format]\nshow_hashes = false\n[filter]\n{s}' > chronicle.toml
            \\"$CHRONICLE" generate --quiet --dry-run | grep -e '^###' -e '^- '
        , .{case.settings});
        defer testing.allocator.free(script);
        try temp.expectShell(case.expected, script);
    }
}

test "preview lists a breaking change of a type that is left out" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.commit("feat: one");
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    try temp.commit("refactor(api)!: remove the v1 endpoints");
    try temp.expectShell(
        \\### Other
        \\- (api) remove the v1 endpoints
        \\
        \\Total: 1 commits (1 included, 0 excluded)
        \\
    , "\"$CHRONICLE\" preview --quiet");
}

test "generate counts a breaking change as included, whatever its type and the type's setting" {
    const types = [_][]const u8{ "refactor", "docs", "chore", "test", "ci", "build" };
    // Each type marked in the subject, marked by a footer in either spelling, and not marked.
    comptime var messages: [types.len * 4][]const u8 = undefined;
    comptime for (types, 0..) |name, i| {
        messages[i * 4 ..][0..4].* = .{
            name ++ "!: a",
            name ++ ": b\n\nBREAKING CHANGE: c",
            name ++ ": d\n\nWhy.\n\nBREAKING-CHANGE: e",
            name ++ ": f",
        };
    };
    const all_messages = messages;
    const expected =
        \\{"included":18,"excluded":6,"excluded_breakdown":{"refactor":1,"docs":1,"chore":1,"test":1,"ci":1,"build":1}}
    ;
    try expectStats(expected, "", &all_messages);
    try expectStats(expected, "include_refactor = false\\ninclude_docs = false\\ninclude_chore = false\\n" ++
        "include_test = false\\ninclude_ci = false\\ninclude_build = false\\n", &all_messages);
}

test "every format lists a breaking change once, whatever its type, and marks it" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    for ([_][]const u8{
        "refactor(api)!: a", "docs!: b",  "chore!: c", "test!: d",                          "ci!: e",
        "build!: f",         "style!: g", "feat!: h",  "chore: i\n\nBREAKING CHANGE: gone", "chore: j",
    }) |message| try temp.commit(message);
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });

    const markdown =
        \\Added: - **BREAKING** h
        \\Build: - **BREAKING** f
        \\CI: - **BREAKING** e
        \\Changed: - **BREAKING** **api**: a
        \\Chore: - **BREAKING** c
        \\Chore: - **BREAKING** i
        \\Documentation: - **BREAKING** b
        \\Other: - **BREAKING** g
        \\Tests: - **BREAKING** d
        \\
    ;
    const json =
        \\Added h true
        \\Build f true
        \\CI e true
        \\Changed a true
        \\Chore c true
        \\Chore i true
        \\Documentation b true
        \\Other g true
        \\Tests d true
        \\
    ;
    const github =
        \\Breaking Changes: * **api:** a
        \\Breaking Changes: * b
        \\Breaking Changes: * c
        \\Breaking Changes: * d
        \\Breaking Changes: * e
        \\Breaking Changes: * f
        \\Breaking Changes: * g
        \\Breaking Changes: * h
        \\Breaking Changes: * i
        \\
    ;
    // Each listed commit with the section it stands in, sorted: the order of the sections is not the subject here.
    try temp.expectShell((markdown ++ json ++ github) ** 2,
        \\export LC_ALL=C
        \\for full in '' --full; do
        \\  generate() { "$CHRONICLE" generate --quiet --dry-run $full "$@"; }
        \\  generate | awk '/^### / { s = $2 } /^- / { sub(/ \(.*/, ""); print s ": " $0 }' | sort
        \\  generate --format json | tr -d '",' |
        \\    awk '$1 == "name:" { s = $2 } $1 == "description:" { d = $2 } $1 == "breaking:" { print s, d, $2 }' | sort
        \\  generate --format github | awk '/^## / { s = substr($0, 4) } /^\* / { sub(/ \(.*/, ""); print s ": " $0 }' | sort
        \\done
    );
}

test "a breaking change of a type that is left out works with --group, --highlights and --package" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    for ([_][]const u8{ "feat(core): a", "chore(core)!: b", "chore(core)!: c", "chore(cli)!: d", "chore(core): e" }) |message| {
        try temp.commit(message);
    }
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    // Each line: the options, then the last word of every heading and every listed commit.
    try temp.expectShell(
        \\--group: Added a Chore **Core** c b d
        \\--package core: Added a Chore c b
        \\--package cli --highlights: Highlights d Chore d
        \\excluded_breakdown: { package: 1 chore: 1 }
        \\
    ,
        \\printf '[format]\nshow_hashes = false\n' > chronicle.toml
        \\for options in --group '--package core' '--package cli --highlights'; do
        \\  echo "$options:" $("$CHRONICLE" generate --quiet --dry-run $options | awk '/^### |^- |^\*\*/ { print $NF }')
        \\done
        \\echo $("$CHRONICLE" generate --quiet --dry-run --package core --format json |
        \\  sed -n '/"excluded_breakdown"/,/}/p' | tr -d '",')
    );
}

test "a plain word in the description hides a breaking change only when the user excludes it" {
    const messages = [_][]const u8{
        "feat!: remove swipe gestures", "chore(ui)!: a WIP", "feat!: fixup! b", "fix: squash c\n\nBREAKING CHANGE: d",
        "docs!: typo",                  "feat: a swipe",
    };
    try expectListed("- typo\n- squash c\n- fixup! b\n- (ui) a WIP\n- remove swipe gestures\n", "[]", &messages);
    const cases = .{
        .{ "", "{\"included\":5,\"excluded\":1,\"excluded_breakdown\":{\"pattern\":1}}" },
        .{ "exclude_patterns = [\"swipe\"]\\n", "{\"included\":4,\"excluded\":2,\"excluded_breakdown\":{\"pattern\":2}}" },
        .{ "exclude_patterns = [\"wip\"]\\n", "{\"included\":3,\"excluded\":3,\"excluded_breakdown\":{\"pattern\":3}}" },
    };
    inline for (cases) |case| try expectStats(case[1], case[0], &messages);
}

test "what hides any commit but its type or a plain word in its description still hides a breaking change" {
    const cases = [_]struct { message: []const u8, reason: []const u8 }{
        .{ .message = "refactor!: a [skip changelog]", .reason = "pattern" },
        .{ .message = "refactor!: a\n\n[skip changelog]", .reason = "pattern" },
        .{ .message = "chore!: a [skip ci]", .reason = "pattern" },
        .{ .message = "chore!: a zebra", .reason = "pattern" },
        .{ .message = "docs: a zebra\n\nBREAKING CHANGE: b", .reason = "pattern" },
        .{ .message = "wip!: a", .reason = "pattern" },
        .{ .message = "typo: a\n\nBREAKING CHANGE: b", .reason = "pattern" },
        .{ .message = "fixup! feat!: a", .reason = "pattern" },
        .{ .message = "squash! feat!: a", .reason = "pattern" },
        .{ .message = "fixup! a\n\nBREAKING CHANGE: b", .reason = "pattern" },
        .{ .message = "Squash! a\n\nBREAKING CHANGE: b", .reason = "pattern" },
        .{ .message = "chore(deps)!: a", .reason = "scope" },
        .{ .message = "Merge branch 'a'\n\nBREAKING CHANGE: b", .reason = "merge" },
    };
    for (cases) |case| {
        const expected = try std.fmt.allocPrint(testing.allocator, "{{\"included\":1,\"excluded\":1,\"excluded_breakdown\":{{\"{s}\":1}}}}", .{case.reason});
        defer testing.allocator.free(expected);
        try expectStats(expected, exclude_zebra_and_deps, &.{ "feat: plain", case.message });
    }
}

test "the file that init writes, and Chronicle's own, say that a breaking change is listed" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    const comment = "# A breaking change, such as refactor!: ..., is listed whatever its type\n";
    try temp.expectShell(comment ++ comment,
        \\"$CHRONICLE" init > /dev/null
        \\grep -h '^# A breaking change' chronicle.toml ../../../../chronicle.toml
    );
}

test "the file that init writes, and Chronicle's own, name every type that is left out by default" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    const comment = "# By default, refactor, docs, chore, test, ci, and build commits are excluded\n";
    // The tests run in the project's folder, and a test's repository is four folders below it.
    try temp.expectShell(comment ++ comment,
        \\"$CHRONICLE" init > /dev/null
        \\grep -h '^# By default' chronicle.toml ../../../../chronicle.toml
    );
}

test "the skill's command reads the refactor and docs settings as the program does" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    for ([_][]const u8{ "feat: a", "refactor: b", "docs: c" }) |message| try temp.commit(message);
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    // For each file: what the skill reads from it, then what the program lists because of it.
    try temp.expectShell(
        \\skill: | program:
        \\skill: | program:
        \\skill: | program:
        \\skill: | program:
        \\skill: | program:
        \\skill: | program:
        \\skill: refactor | program: refactor
        \\skill: docs | program: docs
        \\skill: refactor docs | program: refactor docs
        \\
    ,
        \\command=$(grep 'include_(refactor|docs)' ../../../../skill/SKILL.md)
        \\is_on() { sh -c "$command" | grep "include_$1" | tail -1 | grep -q '= *true' && printf ' %s' "$1"; }
        \\is_listed() { "$CHRONICLE" generate --quiet --dry-run | grep -q "^- $2" && printf ' %s' "$1"; }
        \\compare() { echo "skill:$(is_on refactor; is_on docs) | program:$(is_listed refactor b; is_listed docs c)"; }
        \\compare
        \\while IFS= read -r settings; do printf "$settings\n" > chronicle.toml; compare; done <<'END'
        \\include_docs = true
        \\[format]\ninclude_docs = true
        \\[filter]\n# include_docs = true
        \\[filter]\ninclude_docs = true\ninclude_docs = false
        \\[filter]\ninclude_docs = true\n[ filter ]\ninclude_docs = false\n[filter]\ninclude_docs = false
        \\[filter] # types\n  include_refactor = true # yes
        \\[format]\nshow_hashes = true\n[filter]\ninclude_docs=true
        \\[filter]\ninclude_refactor = true\ninclude_docs = true\n[format]\ninclude_docs = false
        \\END
    );
}

/// Commits and tags v1 (a feature), v2 (nothing to list) and v3 (a fix, and one commit left out).
const three_versions =
    \\export GIT_AUTHOR_NAME=Test GIT_AUTHOR_EMAIL=test@example.com
    \\export GIT_COMMITTER_NAME=Test GIT_COMMITTER_EMAIL=test@example.com
    \\commit() { git -c commit.gpgsign=false commit --quiet --allow-empty "$@"; }
    \\commit --date=2020-01-02T12:00:00Z -m 'feat: first' && git update-ref refs/tags/v1 HEAD
    \\commit --date=2021-06-07T12:00:00Z -m 'chore: second' && git update-ref refs/tags/v2 HEAD
    \\commit --date=2022-03-04T12:00:00Z -m 'docs: third'
    \\commit --date=2022-03-04T12:00:00Z -m 'fix(ui): fourth' && git update-ref refs/tags/v3 HEAD
;

/// A git that says it does not know the range of the versions in `skipped`, and is the real one otherwise.
/// Chronicle skips such a version.
const git_that_skips =
    \\mkdir ../bin
    \\cat > ../bin/git <<END
    \\#!/bin/sh
    \\case "\$1 \$*" in log*) for ref in \$skipped; do case " \$* " in *" \$ref "*|*"..\$ref "*)
    \\  echo "fatal: bad revision '\$ref'" >&2; exit 128;; esac; done;; esac
    \\exec "$(command -v git)" "\$@"
    \\END
    \\chmod +x ../bin/git
;

/// The parts of `generate --full --format json` that name a version and count its commits.
const JsonVersions = struct {
    versions: []const struct {
        version: []const u8,
        date: []const u8,
        stats: struct { included: usize, excluded: usize, excluded_breakdown: std.json.ArrayHashMap(usize) },
    },
};

test "generate --full --format json prints one document that holds every version" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.expectShell("", three_versions);
    var result = try temp.shell("\"$CHRONICLE\" generate --full --quiet --dry-run --format json");
    defer result.deinit(testing.allocator);
    errdefer std.debug.print("stdout: {s}\n", .{result.stdout});
    try testing.expectEqual(@as(?u8, 0), result.exit_code);

    const parsed = try std.json.parseFromSlice(JsonVersions, testing.allocator, result.stdout, .{ .ignore_unknown_fields = true });
    defer parsed.deinit();
    const wanted = [_]struct { version: []const u8, date: []const u8, included: usize, excluded: usize, reason: []const u8 }{
        .{ .version = "v3", .date = "2022-03-04", .included = 1, .excluded = 1, .reason = "docs" },
        .{ .version = "v2", .date = "2021-06-07", .included = 0, .excluded = 1, .reason = "chore" },
        .{ .version = "v1", .date = "2020-01-02", .included = 1, .excluded = 0, .reason = "" },
    };
    try testing.expectEqual(wanted.len, parsed.value.versions.len);
    for (wanted, parsed.value.versions) |want, got| {
        try testing.expectEqualStrings(want.version, got.version);
        try testing.expectEqualStrings(want.date, got.date);
        try testing.expectEqual(want.included, got.stats.included);
        try testing.expectEqual(want.excluded, got.stats.excluded);
        try testing.expectEqual(want.excluded, got.stats.excluded_breakdown.map.get(want.reason) orelse 0);
    }
}

test "generate --full --format json lists each version as the plain command prints it" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.expectShell("", three_versions);
    // Only the date differs: the plain command gives today's.
    try temp.expectShell("same\n",
        \\no_date() { sed 's/^  "date": .*/  "date": X/'; }
        \\one() { "$CHRONICLE" generate --quiet --dry-run --format json --version-tag "$1" | no_date; }
        \\printf '{\n  "versions": [\n%s,\n%s,\n%s\n  ]\n}\n' "$(one v3)" "$(one v2)" "$(one v1)" > ../wanted
        \\"$CHRONICLE" generate --full --quiet --dry-run --format json | no_date | diff ../wanted - && echo same
    );
}

test "generate --full --format github prints every version under its own heading" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.expectShell("", three_versions);
    const script =
        \\"$CHRONICLE" generate --full --quiet --dry-run --format github |
        \\  sed -e "s/$(git rev-parse v3)/LONG/; s/$(git rev-parse --short v3)/HASH/; s/$(git rev-parse v1)/LONG/; s/$(git rev-parse --short v1)/HASH/"
    ;
    try temp.expectShell(
        \\# v3 - 2022-03-04
        \\
        \\## Bug Fixes
        \\
        \\* **ui:** fourth (HASH) by @Test
        \\
        \\# v2 - 2021-06-07
        \\
        \\_No significant changes in this release._
        \\
        \\# v1 - 2020-01-02
        \\
        \\## Features
        \\
        \\* first (HASH) by @Test
        \\
    , script);

    try temp.expectShell("", "printf '[repository]\\nurl = \"https://example.com/r\"\\n' > chronicle.toml");
    try temp.expectShell(
        \\# v3 - 2022-03-04
        \\
        \\## Bug Fixes
        \\
        \\* **ui:** fourth ([HASH](https://example.com/r/commit/LONG)) by @Test
        \\
        \\
        \\**Full Changelog**: https://example.com/r/compare/v2...v3
        \\
        \\# v2 - 2021-06-07
        \\
        \\_No significant changes in this release._
        \\
        \\**Full Changelog**: https://example.com/r/compare/v1...v2
        \\
        \\# v1 - 2020-01-02
        \\
        \\## Features
        \\
        \\* first ([HASH](https://example.com/r/commit/LONG)) by @Test
        \\
    , script);
}

test "generate --format github prints no version heading for one version" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.expectShell("", three_versions);
    try temp.expectShell("## Features\n\n\n",
        \\"$CHRONICLE" generate --quiet --dry-run --format github --version-tag v1 | grep -v '^\*'
        \\"$CHRONICLE" generate --quiet --dry-run --format github --version-tag v2
    );
}

test "generate --full leaves a skipped version out of every format, wherever it stands" {
    const cases = [_]struct { skipped: []const u8, listed: []const []const u8 }{
        .{ .skipped = "v3", .listed = &.{ "v2", "v1" } },
        .{ .skipped = "v2", .listed = &.{ "v3", "v1" } },
        .{ .skipped = "v1", .listed = &.{ "v3", "v2" } },
        .{ .skipped = "v1 v2 v3", .listed = &.{} },
    };
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.expectShell("", three_versions);
    try temp.expectShell("", git_that_skips);
    for (cases) |case| {
        const full = try std.fmt.allocPrint(
            testing.allocator,
            "export skipped='{s}'; PATH=\"$(cd .. && pwd)/bin:$PATH\" \"$CHRONICLE\" generate --full --quiet --dry-run --format",
            .{case.skipped},
        );
        defer testing.allocator.free(full);
        errdefer std.debug.print("skipped: {s}\n", .{case.skipped});

        const json_script = try std.fmt.allocPrint(testing.allocator, "{s} json", .{full});
        defer testing.allocator.free(json_script);
        var result = try temp.shell(json_script);
        defer result.deinit(testing.allocator);
        const parsed = try std.json.parseFromSlice(JsonVersions, testing.allocator, result.stdout, .{ .ignore_unknown_fields = true });
        defer parsed.deinit();
        try testing.expectEqual(case.listed.len, parsed.value.versions.len);
        for (case.listed, parsed.value.versions) |want, got| try testing.expectEqualStrings(want, got.version);

        const headings = try std.mem.join(testing.allocator, "\n", case.listed);
        defer testing.allocator.free(headings);
        const expected = try std.fmt.allocPrint(testing.allocator, "{s}{s}", .{ headings, if (case.listed.len > 0) "\n" else "" });
        defer testing.allocator.free(expected);
        const github_script = try std.fmt.allocPrint(testing.allocator, "{s} github | sed -n 's/^# \\(v.\\) - .*/\\1/p'", .{full});
        defer testing.allocator.free(github_script);
        try temp.expectShell(expected, github_script);
        const markdown_script = try std.fmt.allocPrint(testing.allocator, "{s} markdown | sed -n 's/^## \\[\\(v.\\)\\] - .*/\\1/p'", .{full});
        defer testing.allocator.free(markdown_script);
        try temp.expectShell(expected, markdown_script);
    }
}

test "generate --full gives a tag on a file the placeholder date in JSON and in the GitHub format" {
    var temp = try initLinkRepo();
    defer temp.deinit();
    try temp.expectShell("  \"date\": \"YYYY-MM-DD\",\n# v2 - YYYY-MM-DD\n",
        \\git update-ref refs/tags/v2 "$(echo text | git hash-object -w --stdin)"
        \\for format in json github; do "$CHRONICLE" generate --full --quiet --dry-run --format $format | grep YYYY; done
    );
}

test "generate --full prints and writes the same Markdown as ever" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.expectShell("", three_versions);
    try temp.expectShell(
        \\# Changelog
        \\
        \\All notable changes to this project will be documented in this file.
        \\
        \\## [v3] - 2022-03-04
        \\
        \\### Fixed
        \\
        \\- **ui**: fourth
        \\
        \\## [v2] - 2021-06-07
        \\
        \\_No significant changes in this release._
        \\
        \\## [v1] - 2020-01-02
        \\
        \\### Added
        \\
        \\- first
        \\
        \\
    ,
        \\printf '[format]\nshow_hashes = false\n' > chronicle.toml
        \\echo old > CHANGELOG.md; echo old > ../named.md
        \\"$CHRONICLE" generate --full --quiet --dry-run
        \\"$CHRONICLE" generate --full --quiet && "$CHRONICLE" generate --full --quiet -o ../named.md
        \\"$CHRONICLE" generate --full --quiet --dry-run --format markdown | cmp - CHANGELOG.md && cmp CHANGELOG.md ../named.md
    );
}

test "generate --format json writes only CHANGELOG.json, and replaces what it held" {
    for (generate_commands) |command| {
        var temp = try initLinkRepo();
        defer temp.deinit();
        const script = try std.fmt.allocPrint(testing.allocator,
            \\echo mine > CHANGELOG.md; echo '{{"old": 1}}' > CHANGELOG.json
            \\"$CHRONICLE" {s} --format json 2>&1 | grep -o 'to CHANGELOG.*'
            \\"$CHRONICLE" {s} --format json --quiet --dry-run | cmp - CHANGELOG.json
            \\cat CHANGELOG.md; ls
            \\rm CHANGELOG.*; "$CHRONICLE" {s} --format json --quiet; ls
        , .{ command, command, command });
        defer testing.allocator.free(script);
        try temp.expectShell("to CHANGELOG.json\nmine\nCHANGELOG.json\nCHANGELOG.md\nCHANGELOG.json\n", script);
    }
}

test "generate --format github prints to the screen and writes no file" {
    for (generate_commands) |command| {
        var temp = try initLinkRepo();
        defer temp.deinit();
        const script = try std.fmt.allocPrint(testing.allocator,
            \\echo mine > CHANGELOG.md
            \\"$CHRONICLE" {s} --format github > ../printed 2> ../messages
            \\grep -o 'first' ../printed; grep Wrote ../messages
            \\"$CHRONICLE" {s} --format github --quiet --dry-run | cmp - ../printed
            \\cat CHANGELOG.md; ls
        , .{ command, command });
        defer testing.allocator.free(script);
        try temp.expectShell("first\nmine\nCHANGELOG.md\n", script);
    }
}

test "generate -o replaces the named file with JSON or GitHub notes alone" {
    for (generate_commands) |command| for ([_][]const u8{ "json", "github" }) |format| {
        var temp = try initLinkRepo();
        defer temp.deinit();
        const script = try std.fmt.allocPrint(testing.allocator,
            \\echo old > notes
            \\"$CHRONICLE" {s} --format {s} -o notes 2>&1 | grep -o 'to notes'
            \\"$CHRONICLE" {s} --format {s} --quiet --dry-run | cmp - notes; ls
        , .{ command, format, command, format });
        defer testing.allocator.free(script);
        try temp.expectShell("to notes\nnotes\n", script);
    };
}

test "generate refuses to write JSON or GitHub notes through a link that leads outside the repository" {
    const cases = [_]struct { file: []const u8, options: []const u8 }{
        .{ .file = "CHANGELOG.json", .options = "--format json" },
        .{ .file = "notes", .options = "--format json -o notes" },
        .{ .file = "notes", .options = "--format github -o notes" },
    };
    for (cases) |case| for (generate_commands) |command| {
        var temp = try initLinkRepo();
        defer temp.deinit();
        const script = try std.fmt.allocPrint(testing.allocator,
            \\ln -s ../outside.md {s}
            \\"$CHRONICLE" {s} --quiet {s} 2>&1 | grep -o '^Error: .* outside the repository'
            \\cat ../outside.md
        , .{ case.file, command, case.options });
        defer testing.allocator.free(script);
        const expected = try std.fmt.allocPrint(
            testing.allocator,
            "Error: {s} leads through a link to a file outside the repository\noriginal\n",
            .{case.file},
        );
        defer testing.allocator.free(expected);
        try temp.expectShell(expected, script);
    };
}

/// A repository whose newest version, v2.0.0, has commits of the packages `core` and `cli`, and one of no
/// package. Commit hashes are off, and the file `outside.md` is beside it.
fn initPackageRepo() !TempRepo {
    var temp = try TempRepo.init();
    errdefer temp.deinit();
    for ([_][]const u8{ "feat(core): one", "feat(cli): two" }) |message| try temp.commit(message);
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    for ([_][]const u8{
        "feat(core): three", "fix(core/utils): four", "feat(Core): five", "fix(core,cli): six",
        "feat: seven",       "chore(core): eight",    "feat(cli): nine",
    }) |message| try temp.commit(message);
    try temp.run(&.{ "update-ref", "refs/tags/v2.0.0", "HEAD" });
    try temp.expectShell("", "echo original > ../outside.md; printf '[format]\\nshow_hashes = false\\n' > chronicle.toml");
    return temp;
}

/// What `--package core` lists for v2.0.0 in `initPackageRepo`, without the date.
const core_entry =
    \\## [v2.0.0]
    \\
    \\### Added
    \\
    \\- **Core**: five
    \\- **core**: three
    \\
    \\### Fixed
    \\
    \\- **core,cli**: six
    \\- **core/utils**: four
    \\
;

/// Cuts the date from every version heading.
const no_dates = "sed '/^#.* - 2/s/ - 2.*//'";

test "generate --package lists only that package's commits" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.commit("feat(core): one");
    try temp.commit("feat(cli): two");
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    try temp.expectShell("- **core**: one\n", "\"$CHRONICLE\" generate --quiet --dry-run --package core | grep '^- ' | sed 's/ (.*//'");
}

test "generate --package takes a name in any letter case, and a package's subfolders and shared commits" {
    var temp = try initPackageRepo();
    defer temp.deinit();
    for ([_][]const u8{ "core", "Core", "CORE" }) |name| {
        const script = try std.fmt.allocPrint(testing.allocator, "\"$CHRONICLE\" generate --quiet --dry-run --package {s} | " ++ no_dates, .{name});
        defer testing.allocator.free(script);
        try temp.expectShell(core_entry, script);
    }
}

test "generate --package reads the packages from a scope, by the prefixes when there are any" {
    const cases = [_]struct { scope: []const u8, name: []const u8 = "core", prefixes: []const u8 = "", listed: bool }{
        .{ .scope = "core, cli", .name = "cli", .listed = true },
        .{ .scope = " core ,cli", .listed = true },
        .{ .scope = "core,", .listed = true },
        .{ .scope = ",core", .listed = true },
        .{ .scope = "cli/core", .listed = false },
        .{ .scope = "core2", .listed = false },
        .{ .scope = "/core", .listed = false },
        .{ .scope = "packages/core", .listed = false },
        .{ .scope = "packages/core", .prefixes = "\"packages/\"", .listed = true },
        .{ .scope = "Packages/Core/utils", .prefixes = "\"packages/\"", .listed = true },
        .{ .scope = "@org/core", .prefixes = "\"packages/\", \"@org/\"", .listed = true },
        .{ .scope = "core", .prefixes = "\"packages/\"", .listed = false },
        .{ .scope = "packages/cli, packages/core", .prefixes = "\"packages/\"", .listed = true },
        .{ .scope = "packages/cli,core", .prefixes = "\"packages/\"", .listed = false },
    };
    for (cases) |case| {
        var temp = try TempRepo.init();
        defer temp.deinit();
        const message = try std.fmt.allocPrint(testing.allocator, "feat({s}): wanted", .{case.scope});
        defer testing.allocator.free(message);
        try temp.commit(message);
        try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
        errdefer std.debug.print("scope: {s}, prefixes: {s}\n", .{ case.scope, case.prefixes });
        const script = try std.fmt.allocPrint(testing.allocator,
            \\[ -z '{s}' ] || printf '[advanced.monorepo]\npackage_prefixes = [{s}]\n' > chronicle.toml
            \\"$CHRONICLE" generate --quiet --dry-run --package {s} 2>/dev/null | grep -c wanted || true
        , .{ case.prefixes, case.prefixes, case.name });
        defer testing.allocator.free(script);
        try temp.expectShell(if (case.listed) "1\n" else "0\n", script);
    }
}

test "generate --package counts the other commits as excluded, for the package before any other reason" {
    var temp = try initPackageRepo();
    defer temp.deinit();
    for ([_][]const u8{ "docs(core): a", "feat(core): a wip", "docs(cli): a", "feat(cli): a wip", "Merge branch 'a'" }) |message| {
        try temp.commit(message);
    }
    try temp.expectShell(
        \\  "package": "core",
        \\  "stats": {
        \\    "included": 4,
        \\    "excluded": 8,
        \\    "excluded_breakdown": {
        \\      "package": 5,
        \\      "pattern": 1,
        \\      "docs": 1,
        \\      "chore": 1
        \\    }
        \\  }
        \\}
        \\Included 4 commits, excluded 8
        \\
    ,
        \\"$CHRONICLE" generate --dry-run --format json --package Core --version-tag v3 --from v1.0.0 --to HEAD 2> ../messages |
        \\  sed -n '/^  "package"/p; /^  "stats"/,$p'
        \\grep Included ../messages
    );
}

test "generate --package writes a file of its own, and leaves the project's changelog alone" {
    var temp = try initPackageRepo();
    defer temp.deinit();
    try temp.expectShell("# Changelog: core\n\nAll notable changes to this package will be documented in this file.\n\n" ++
        core_entry ++ "\n## [v1.0.0]\n\n### Added\n\n- **core**: one\n" ++
        \\CHANGELOG-core.json
        \\CHANGELOG-core.md
        \\CHANGELOG.json
        \\CHANGELOG.md
        \\chronicle.toml
        \\mine
        \\mine
        \\
    ,
        \\echo mine > CHANGELOG.md; echo mine > CHANGELOG.json
        \\"$CHRONICLE" generate --quiet --package core --version-tag v1.0.0 || exit
        \\"$CHRONICLE" generate --quiet --package Core || exit
        \\"$CHRONICLE" generate --quiet --package Core --format json || exit
        \\"$CHRONICLE" generate --quiet --package core --format json --dry-run | cmp - CHANGELOG-core.json
        \\"$CHRONICLE" generate --quiet --package core --format github | cmp -s - /dev/null && echo nothing printed
    ++ "\n" ++ no_dates ++ " CHANGELOG-core.md; ls; cat CHANGELOG.md CHANGELOG.json");
}

test "generate --full --package writes every version of the package, and says when one has nothing to list" {
    var temp = try initPackageRepo();
    defer temp.deinit();
    try temp.commit("feat(cli): ten");
    try temp.run(&.{ "update-ref", "refs/tags/v3.0.0", "HEAD" });
    const wanted = "# Changelog: core\n\nAll notable changes to this package will be documented in this file.\n\n" ++
        "## [v3.0.0]\n\n_No significant changes in this release._\n\n" ++
        core_entry ++ "\n## [v1.0.0]\n\n### Added\n\n- **core**: one\n\n";
    try temp.expectShell(wanted ++ "\"core\"\n\"core\"\n\"core\"\nCHANGELOG-core.md\nchronicle.toml\n",
        \\echo old > CHANGELOG-core.md; "$CHRONICLE" generate --full --quiet --package Core || exit
    ++ "\n" ++ no_dates ++ " CHANGELOG-core.md\n" ++
        \\"$CHRONICLE" generate --full --quiet --dry-run --package Core | cmp - CHANGELOG-core.md
        \\"$CHRONICLE" generate --full --quiet --dry-run --package Core --format json | sed -n 's/^  "package": \(.*\),$/\1/p'; ls
    );
}

test "generate --package -o writes the named file, with a new version above the older ones" {
    var temp = try initPackageRepo();
    defer temp.deinit();
    try temp.expectShell("# Mine\n\n" ++ core_entry ++ "\n## [v1.0.0]\n" ++ "chronicle.toml\nnotes.md\n",
        \\printf '# Mine\n\n## [v1.0.0]\n' > notes.md
        \\"$CHRONICLE" generate --quiet --package core -o notes.md
    ++ "\n" ++ no_dates ++ " notes.md; ls");
}

test "generate --package works with --group and --highlights" {
    var temp = try initPackageRepo();
    defer temp.deinit();
    try temp.commit("feat(core)!: big");
    try temp.commit("feat(cli)!: bigger");
    try temp.expectShell("**Core**\ncore: big\n",
        \\core() { "$CHRONICLE" generate --quiet --dry-run --package core --version-tag v3 --from v1.0.0 --to HEAD "$1"; }
        \\core --group | grep '^\*\*'; core --highlights | grep -o 'c[a-z]*: big.*'
    );
}

test "generate --package refuses a name that is no plain file name, unless -o names the file" {
    for ([_][]const u8{ "../x", "/x", ".git/x", "../outside", "a/../../x", "a b", "a\\b", "a:b", "é", "$(date)" }) |name| {
        for (generate_commands) |command| for ([_][]const u8{ "markdown", "json" }) |format| {
            var temp = try TempRepo.init();
            defer temp.deinit();
            const message = try std.fmt.allocPrint(testing.allocator, "feat({s}): a", .{name});
            defer testing.allocator.free(message);
            try temp.commit(message);
            try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
            const script = try std.fmt.allocPrint(testing.allocator,
                \\ls -a . .. .git > ../../before
                \\"$CHRONICLE" {s} --quiet --format {s} --package '{s}' 2>&1; echo $?
                \\ls -a . .. .git | cmp - ../../before; rm ../../before
            , .{ command, format, name });
            defer testing.allocator.free(script);
            try temp.expectShell("Error: The package name cannot be part of a file name, so nothing was written." ++
                " Name the file with --output.\n1\n", script);
        };
    }
}

test "generate --package keeps the file of a package named like a folder in the repository's folder" {
    for ([_][]const u8{ "..", ".", ".git" }) |name| {
        var temp = try TempRepo.init();
        defer temp.deinit();
        const message = try std.fmt.allocPrint(testing.allocator, "feat({s}): a", .{name});
        defer testing.allocator.free(message);
        try temp.commit(message);
        try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
        const script = try std.fmt.allocPrint(testing.allocator, "\"$CHRONICLE\" generate --quiet --package {s}; ls; ls ..", .{name});
        defer testing.allocator.free(script);
        const expected = try std.fmt.allocPrint(testing.allocator, "CHANGELOG-{s}.md\nrepo\n", .{name});
        defer testing.allocator.free(expected);
        try temp.expectShell(expected, script);
    }
}

test "generate --package takes any name when it needs no file name" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    try temp.commit("feat(a b): wanted");
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    for ([_][]const u8{ "--dry-run", "--format github", "-o ../notes && cat ../notes" }) |options| {
        const script = try std.fmt.allocPrint(testing.allocator, "\"$CHRONICLE\" generate --quiet --package 'a b' {s} | grep -c wanted", .{options});
        defer testing.allocator.free(script);
        try temp.expectShell("1\n", script);
    }
}

test "generate --package refuses to write through a link that leads outside the repository" {
    for ([_][]const u8{ "md", "json" }) |extension| for (generate_commands) |command| {
        var temp = try initPackageRepo();
        defer temp.deinit();
        const script = try std.fmt.allocPrint(testing.allocator,
            \\ln -s ../outside.md CHANGELOG-core.{s}
            \\"$CHRONICLE" {s} --quiet --package core --format {s} 2>&1 | grep -o '^Error: .* outside the repository'
            \\cat ../outside.md
        , .{ extension, command, if (extension.len == 2) "markdown" else "json" });
        defer testing.allocator.free(script);
        const expected = try std.fmt.allocPrint(
            testing.allocator,
            "Error: CHANGELOG-core.{s} leads through a link to a file outside the repository\noriginal\n",
            .{extension},
        );
        defer testing.allocator.free(expected);
        try temp.expectShell(expected, script);
    };
}

test "generate --package fails and lists the packages when no commit belongs to the package" {
    const cases = [_]struct { options: []const u8, expected: []const u8 }{
        .{
            .options = "--package croe",
            .expected = "Error: No commit in the range belongs to package croe, so nothing was written. Packages found: cli, core.\n",
        },
        .{
            .options = "--full --package croe --format json",
            .expected = "Error: No commit in any version belongs to package croe, so nothing was written. Packages found: cli, core.\n",
        },
        .{
            .options = "--package core --version-tag v9 --from v2.0.0 --to v2.0.0",
            .expected = "Error: No commit in the range belongs to package core, so nothing was written. No commit names a package.\n",
        },
    };
    for (cases) |case| {
        var temp = try initPackageRepo();
        defer temp.deinit();
        const script = try std.fmt.allocPrint(testing.allocator, "\"$CHRONICLE\" generate --quiet {s} 2>&1; echo $?; ls", .{case.options});
        defer testing.allocator.free(script);
        const expected = try std.fmt.allocPrint(testing.allocator, "{s}1\nchronicle.toml\n", .{case.expected});
        defer testing.allocator.free(expected);
        try temp.expectShell(expected, script);
    }
}

test "the list of packages found is safe to print, and short" {
    var temp = try TempRepo.init();
    defer temp.deinit();
    // An escape, a C1 control character, and a mark that turns text around.
    try temp.commit("feat(a\x1b[2Jb): a");
    try temp.commit("feat(b\u{9b}2Jb): a");
    try temp.commit("feat(c\u{202e}d): a");
    try temp.commit("feat(é" ++ "é" ** 70 ++ "): a");
    try temp.run(&.{ "update-ref", "refs/tags/v1.0.0", "HEAD" });
    try temp.expectShell("Packages found: a?[2jb, b?2jb, c?d, " ++ "é" ** 60 ++ "....\n",
        \\"$CHRONICLE" generate --quiet --package x 2>&1 | grep -o 'Packages found.*'
    );

    for (0..18) |i| {
        var buf: [32]u8 = undefined;
        try temp.commit(try std.fmt.bufPrint(&buf, "feat(p{d:0>2}): a", .{i}));
    }
    try temp.run(&.{ "update-ref", "refs/tags/v2.0.0", "HEAD" });
    try temp.expectShell("p16 and 2 more.\n",
        \\"$CHRONICLE" generate --full --quiet --package x 2>&1 | grep -o 'p16.*'
    );
}

test "the package options are refused where they do not work" {
    const missing = "Error: --package needs a package name, such as --package core.\n";
    const only_generate = "Error: --package works only with the generate command.\n";
    const with_full = "Error: --package with --full does not work with --group or --highlights yet.\n";
    const all_packages = "Error: --all-packages is not available yet. Use --package <NAME>, once for each package.\n";
    const cases = [_]struct { options: []const u8, expected: []const u8 }{
        .{ .options = "generate --package", .expected = missing },
        .{ .options = "generate --package ''", .expected = missing },
        .{ .options = "generate --package ' '", .expected = missing },
        .{ .options = "generate --package --dry-run", .expected = missing },
        .{ .options = "generate --package -o x", .expected = missing },
        .{ .options = "preview --package core", .expected = only_generate },
        .{ .options = "lint --package core", .expected = only_generate },
        .{ .options = "init --package core", .expected = only_generate },
        .{ .options = "generate --package core --full --group", .expected = with_full },
        .{ .options = "generate --highlights --full --package core", .expected = with_full },
        .{ .options = "generate --all-packages", .expected = all_packages },
        .{ .options = "generate --all-packages --dry-run --full", .expected = all_packages },
        .{ .options = "generate --all-packages --package core", .expected = all_packages },
        .{ .options = "preview --all-packages", .expected = all_packages },
        .{ .options = "init --all-packages", .expected = all_packages },
    };
    var temp = try initLinkRepo();
    defer temp.deinit();
    for (cases) |case| {
        const script = try std.fmt.allocPrint(testing.allocator, "\"$CHRONICLE\" {s} 2>&1; echo $?; ls", .{case.options});
        defer testing.allocator.free(script);
        const expected = try std.fmt.allocPrint(testing.allocator, "{s}1\n", .{case.expected});
        defer testing.allocator.free(expected);
        try temp.expectShell(expected, script);
    }
}

test "generate without --package lists every package's commits, and names no package" {
    var temp = try initPackageRepo();
    defer temp.deinit();
    try temp.expectShell(
        \\# Changelog
        \\
        \\All notable changes to this project will be documented in this file.
        \\
        \\## [v2.0.0]
        \\
        \\### Added
        \\
        \\- **cli**: nine
        \\- seven
        \\- **Core**: five
        \\- **core**: three
        \\
        \\### Fixed
        \\
        \\- **core,cli**: six
        \\- **core/utils**: four
        \\  "package": null,
        \\  "stats": {
        \\    "included": 6,
        \\    "excluded": 1,
        \\    "excluded_breakdown": {
        \\      "chore": 1
        \\    }
        \\  }
        \\}
        \\
    , "\"$CHRONICLE\" generate --quiet; " ++ no_dates ++ " CHANGELOG.md\n" ++
        \\"$CHRONICLE" generate --quiet --dry-run --format json | sed -n '/^  "package"/p; /^  "stats"/,$p'
    );
}

test "generate --package says so in every format when another rule leaves out all the package's commits" {
    var temp = try initPackageRepo();
    defer temp.deinit();
    for ([_][]const u8{ "chore(core): ten", "chore(cli): eleven" }) |message| try temp.commit(message);
    try temp.run(&.{ "update-ref", "refs/tags/v3.0.0", "HEAD" });
    const note = "_No significant changes in this release._\n";
    try temp.expectShell("## [v3.0.0]\n\n" ++ note ++ "github:\n" ++ note ++ "\"included\": 0,\nall packages:\n",
        \\generate() { "$CHRONICLE" generate --quiet --dry-run "$@" || echo "exit $?"; }
    ++ "\ngenerate --package core | " ++ no_dates ++ "\n" ++
        \\echo github:; generate --package core --format github
        \\generate --package core --format json | grep -o '"included": 0,'
        \\echo 'all packages:'; generate --format github
    );
}
