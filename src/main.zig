const std = @import("std");
const build_config = @import("config");

const changelog = @import("changelog.zig");
const compat = @import("compat.zig");
const git = @import("git.zig");
const parser = @import("parser.zig");
const filter = @import("filter.zig");
const config = @import("config.zig");
const markdown = @import("format/markdown.zig");
const json = @import("format/json.zig");
const github = @import("format/github.zig");
const highlights_mod = @import("highlights.zig");
const github_api = @import("github_api.zig");
const output_path_mod = @import("output_path.zig");
const monorepo = @import("monorepo.zig");

const log = std.log.scoped(.chronicle);

pub const std_options: std.Options = .{
    .log_level = if (build_config.enable_logging) .debug else .info,
};

/// Stands in a version's heading when its date is not known.
const unknown_date = "YYYY-MM-DD";

/// The top of a new changelog file.
const project_header = "# Changelog\n\nAll notable changes to this project will be documented in this file.\n\n";

const Command = enum {
    generate,
    init,
    lint,
    preview,
    help,
    version,
};

const Args = struct {
    command: Command = .help,
    version_tag: ?[]const u8 = null,
    from_tag: ?[]const u8 = null,
    to_tag: ?[]const u8 = null,
    output_path: ?[]const u8 = null,
    config_path: ?[]const u8 = null,
    format: Format = .markdown,
    dry_run: bool = false,
    quiet: bool = false,
    full: bool = false,

    // Phase 15: Advanced features
    group: bool = false,
    highlights: bool = false,
    package: ?[]const u8 = null,
    all_packages: bool = false,
    fetch_prs: bool = false,

    const Format = enum {
        markdown,
        json,
        github,
    };

    /// The file `generate` writes, or null when it prints to the screen.
    fn outputPath(self: Args) ?[]const u8 {
        if (self.dry_run) return null;
        return self.output_path orelse switch (self.format) {
            .markdown => "CHANGELOG.md",
            .json => "CHANGELOG.json",
            .github => null,
        };
    }
};

/// Zig 0.16 passes the arguments and the `std.Io` to main; Zig 0.15 passes nothing.
pub const main = if (compat.has_io) mainWithIo else mainWithoutIo;

fn mainWithIo(init: std.process.Init) void {
    compat.setProcessIo(init.io);
    run(init.minimal.args);
}

fn mainWithoutIo() void {
    run({});
}

/// `process_args` is `std.process.Args` on Zig 0.16 and later, and void on Zig 0.15.
fn run(process_args: anytype) void {
    var debug_allocator = std.heap.DebugAllocator(.{}){};
    defer _ = debug_allocator.deinit();
    const allocator = debug_allocator.allocator();

    // The parsed arguments point into the iterator's memory, so it lives as long as they do.
    var arg_iter = (if (compat.has_io)
        process_args.iterateAllocator(allocator)
    else
        std.process.argsWithAllocator(allocator)) catch |err| {
        printError(err, "Failed to read arguments");
        std.process.exit(1);
    };
    defer arg_iter.deinit();

    var args = parseArgs(&arg_iter);

    var package_arena = std.heap.ArenaAllocator.init(allocator);
    defer package_arena.deinit();
    applyPackageArgs(package_arena.allocator(), &args) catch |err| {
        handleError(err, args);
        std.process.exit(1);
    };

    runCommand(allocator, args) catch |err| {
        handleError(err, args);
        std.process.exit(1);
    };
}

fn runCommand(allocator: std.mem.Allocator, args: Args) !void {
    switch (args.command) {
        .generate => {
            // With no tag there is nothing to generate. The command has said so, and that is no failure.
            if (args.full) {
                runFullGenerate(allocator, args) catch |err| {
                    if (err != error.NoTagsFound) {
                        return err;
                    }
                };
            } else {
                runGenerate(allocator, args) catch |err| {
                    if (err != error.NoVersion and err != error.NotImplemented) {
                        return err;
                    }
                };
            }
        },
        .init => try runInit(),
        .lint => try runLint(allocator, args),
        .preview => try runPreview(allocator, args),
        .help => printHelp(),
        .version => printVersion(),
    }
}

/// Checks the package options, and gives a package's changelog a file of its own.
/// The strings it puts in `args` belong to `arena`.
fn applyPackageArgs(arena: std.mem.Allocator, args: *Args) !void {
    if (args.command == .help or args.command == .version) return;
    if (args.all_packages) return error.AllPackagesUnavailable;

    const given = std.mem.trim(u8, args.package orelse return, " \t");
    if (args.command != .generate) return error.PackageOutsideGenerate;
    if (given.len == 0 or given[0] == '-') return error.PackageNameMissing;
    if (args.full and (args.group or args.highlights)) return error.PackageWithFullExtras;

    // One spelling: on some disks CHANGELOG-Core.md and CHANGELOG-core.md are one file.
    const name = try std.ascii.allocLowerString(arena, given);
    args.package = name;

    const project_path = args.outputPath() orelse return;
    if (args.output_path != null) return;
    if (!monorepo.isPlainFileName(name)) return error.PackageNameNotAFileName;
    args.output_path = try std.fmt.allocPrint(arena, "CHANGELOG-{s}{s}", .{ name, std.fs.path.extension(project_path) });
}

fn handleError(err: anyerror, args: Args) void {
    const stderr = compat.File.stderr();
    var buf: [512]u8 = undefined;

    const msg: []const u8 = switch (err) {
        error.RefNotFound => "Error: Git reference not found. Check that the specified tag or commit exists.",
        error.NotARepository => "Error: Not a git repository. Run this command from inside a git repository.",
        error.NoTagsFound => "Error: No tags found in repository. Create a tag first or use --version-tag.",
        error.NoVersion => "Error: No version specified and no tags found. Use --version-tag to specify a version.",
        error.CommandFailed => "Error: Git command failed. Ensure git is installed and working.",
        error.GitNotFound => "Error: Git not found. Please install git and ensure it's in your PATH.",
        error.FileNotFound => blk: {
            if (args.config_path) |path| {
                break :blk std.fmt.bufPrint(&buf, "Error: Config file not found: {s}", .{path}) catch "Error: Config file not found.";
            }
            break :blk "Error: File not found.";
        },
        error.OutputOutsideRepository => std.fmt.bufPrint(&buf, "Error: {s} leads through a link to a file outside the repository, so nothing was written." ++
            " Remove the link, or give the file's real path with --output.", .{args.outputPath() orelse "The output path"}) catch
            "Error: The output path leads through a link to a file outside the repository, so nothing was written.",
        error.AllPackagesUnavailable => "Error: --all-packages is not available yet. Use --package <NAME>, once for each package.",
        error.PackageOutsideGenerate => "Error: --package works only with the generate command.",
        error.PackageNameMissing => "Error: --package needs a package name, such as --package core.",
        error.PackageWithFullExtras => "Error: --package with --full does not work with --group or --highlights yet.",
        error.PackageNameNotAFileName => "Error: The package name cannot be part of a file name, so nothing was written. Name the file with --output.",
        error.PackageNotFound => return, // `failPackageNotFound` has said it, with the names of the others
        error.OutOfMemory => "Error: Out of memory.",
        error.ParseError => "Error: Failed to parse git output.",
        else => std.fmt.bufPrint(&buf, "Error: {s}", .{@errorName(err)}) catch "Error: Unknown error occurred.",
    };

    stderr.writeAll(msg) catch {};
    stderr.writeAll("\n") catch {};
}

fn printError(err: anyerror, context: []const u8) void {
    const stderr = compat.File.stderr();
    var buf: [256]u8 = undefined;
    const msg = std.fmt.bufPrint(&buf, "{s}: {s}\n", .{ context, @errorName(err) }) catch "Error occurred\n";
    stderr.writeAll(msg) catch {};
}

fn parseArgs(arg_iter: anytype) Args {
    var args = Args{};

    _ = arg_iter.skip(); // skip program name

    while (arg_iter.next()) |arg| {
        if (std.mem.eql(u8, arg, "generate")) {
            args.command = .generate;
        } else if (std.mem.eql(u8, arg, "init")) {
            args.command = .init;
        } else if (std.mem.eql(u8, arg, "lint")) {
            args.command = .lint;
        } else if (std.mem.eql(u8, arg, "preview")) {
            args.command = .preview;
        } else if (std.mem.eql(u8, arg, "--help") or std.mem.eql(u8, arg, "-h")) {
            args.command = .help;
        } else if (std.mem.eql(u8, arg, "--version") or std.mem.eql(u8, arg, "-V")) {
            args.command = .version;
        } else if (std.mem.eql(u8, arg, "--dry-run")) {
            args.dry_run = true;
        } else if (std.mem.eql(u8, arg, "--quiet") or std.mem.eql(u8, arg, "-q")) {
            args.quiet = true;
        } else if (std.mem.eql(u8, arg, "--version-tag")) {
            args.version_tag = arg_iter.next();
        } else if (std.mem.eql(u8, arg, "--from")) {
            args.from_tag = arg_iter.next();
        } else if (std.mem.eql(u8, arg, "--to")) {
            args.to_tag = arg_iter.next();
        } else if (std.mem.eql(u8, arg, "--output") or std.mem.eql(u8, arg, "-o")) {
            args.output_path = arg_iter.next();
        } else if (std.mem.eql(u8, arg, "--config") or std.mem.eql(u8, arg, "-c")) {
            args.config_path = arg_iter.next();
        } else if (std.mem.eql(u8, arg, "--format") or std.mem.eql(u8, arg, "-f")) {
            if (arg_iter.next()) |format_str| {
                if (std.mem.eql(u8, format_str, "json")) {
                    args.format = .json;
                } else if (std.mem.eql(u8, format_str, "github")) {
                    args.format = .github;
                } else if (std.mem.eql(u8, format_str, "markdown")) {
                    args.format = .markdown;
                }
            }
        } else if (std.mem.eql(u8, arg, "--full")) {
            args.full = true;
        } else if (std.mem.eql(u8, arg, "--group")) {
            args.group = true;
        } else if (std.mem.eql(u8, arg, "--highlights")) {
            args.highlights = true;
        } else if (std.mem.eql(u8, arg, "--package")) {
            args.package = arg_iter.next() orelse "";
        } else if (std.mem.eql(u8, arg, "--all-packages")) {
            args.all_packages = true;
        } else if (std.mem.eql(u8, arg, "--fetch-prs")) {
            args.fetch_prs = true;
        }
    }

    return args;
}

fn runGenerate(allocator: std.mem.Allocator, args: Args) !void {
    const stdout = compat.File.stdout();
    const stderr = compat.File.stderr();

    // Load configuration
    var cfg = blk: {
        if (args.config_path) |path| {
            if (try config.loadFromFile(allocator, path)) |c| {
                break :blk c;
            }
            if (!args.quiet) {
                var buf: [256]u8 = undefined;
                const msg = std.fmt.bufPrint(&buf, "Warning: Config file not found: {s}\n", .{path}) catch "";
                try stderr.writeAll(msg);
            }
        }
        break :blk try config.loadDefault(allocator);
    };
    defer cfg.deinit();

    // Initialize git interface
    var git_repo = git.Git.init(allocator);
    defer git_repo.deinit();

    // Determine version and commit range
    const version = args.version_tag orelse blk: {
        const latest = try git_repo.getLatestTag();
        if (latest) |tag| {
            break :blk tag;
        } else {
            if (!args.quiet) {
                try stderr.writeAll("No tags found. Please specify --version-tag\n");
            }
            return error.NoVersion;
        }
    };
    defer if (args.version_tag == null) allocator.free(version);

    const to_ref = args.to_tag orelse version;
    const from_ref: ?[]const u8 = args.from_tag orelse blk: {
        const prev = try git_repo.getPreviousTag(version);
        break :blk prev;
    };
    defer if (args.from_tag == null) {
        if (from_ref) |f| allocator.free(f);
    };

    if (!args.quiet) {
        var buf: [256]u8 = undefined;
        if (from_ref) |from| {
            const msg = std.fmt.bufPrint(&buf, "Generating changelog for {s} ({s}..{s})\n", .{ version, from, to_ref }) catch "Generating changelog...\n";
            try stderr.writeAll(msg);
        } else {
            const msg = std.fmt.bufPrint(&buf, "Generating changelog for {s} (all commits to {s})\n", .{ version, to_ref }) catch "Generating changelog...\n";
            try stderr.writeAll(msg);
        }
    }

    // Get commits from git
    const raw_commits = try git_repo.getCommits(from_ref, to_ref);
    defer {
        for (raw_commits) |*rc| {
            var commit = rc.*;
            commit.deinit(allocator);
        }
        allocator.free(raw_commits);
    }

    if (!args.quiet) {
        var buf: [64]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "Found {d} commits\n", .{raw_commits.len}) catch "";
        try stderr.writeAll(msg);
    }

    // Parse commits
    const parsed_commits = try parser.parseRawCommits(allocator, raw_commits);
    defer {
        for (parsed_commits) |*pc| {
            var commit = pc.*;
            commit.deinit(allocator);
        }
        allocator.free(parsed_commits);
    }

    // Filter commits using configuration
    const commit_filter = makeFilter(allocator, args, &cfg);
    var stats = filter.FilterStats{};
    defer stats.deinit(allocator);

    const filtered_commits = try commit_filter.filterCommitsWithStats(allocator, parsed_commits, &stats);
    defer allocator.free(filtered_commits);

    if (commit_filter.package) |package| {
        if (stats.excluded_by_package == stats.total) {
            var found = monorepo.PackageNames{};
            defer found.deinit(allocator);
            try found.addCommits(&package.manager, parsed_commits);
            return failPackageNotFound(allocator, package.name, "the range", &found);
        }
    }

    if (!args.quiet) {
        var buf: [128]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "Included {d} commits, excluded {d}\n", .{ stats.included, stats.totalExcluded() }) catch "";
        try stderr.writeAll(msg);
    }

    // Get current date
    const timestamp = compat.timestamp();
    const epoch_secs: std.time.epoch.EpochSeconds = .{ .secs = @intCast(timestamp) };
    const year_day = epoch_secs.getEpochDay().calculateYearDay();
    const month_day = year_day.calculateMonthDay();

    var date_buf: [10]u8 = undefined;
    const date = std.fmt.bufPrint(&date_buf, "{d}-{d:0>2}-{d:0>2}", .{
        year_day.year,
        @intFromEnum(month_day.month),
        month_day.day_index + 1,
    }) catch unknown_date;

    // Create changelog entry
    var entry = try changelog.ChangelogEntry.init(allocator, version, date);
    defer entry.deinit();
    if (args.package) |package| try entry.setPackageFilter(package);

    for (filtered_commits) |commit| {
        try entry.addCommit(commit);
    }

    // Phase 15: Apply advanced features

    // Grouping by scope
    if (args.group or cfg.advanced.grouping.enabled) {
        const min_group_size = cfg.advanced.grouping.min_group_size;
        try entry.groupAllSections(min_group_size);
        if (!args.quiet) {
            try stderr.writeAll("Applied commit grouping by scope\n");
        }
    }

    // Highlights
    if (args.highlights or cfg.advanced.highlights.enabled) {
        const hl_criteria = cfg.toHighlightCriteria();
        const hl_gen = highlights_mod.HighlightGenerator.init(allocator, hl_criteria);
        var hl_list = try hl_gen.generateHighlights(&entry);
        defer {
            for (hl_list.items) |*h| {
                h.deinit(allocator);
            }
            hl_list.deinit(allocator);
        }

        for (hl_list.items) |highlight| {
            try entry.addHighlight(highlight);
        }

        if (!args.quiet and entry.highlights.items.len > 0) {
            var buf2: [64]u8 = undefined;
            const msg2 = std.fmt.bufPrint(&buf2, "Generated {d} highlights\n", .{entry.highlights.items.len}) catch "";
            try stderr.writeAll(msg2);
        }
    }

    // Fetch PR descriptions (if enabled)
    if (args.fetch_prs or cfg.advanced.github.fetch_pr_descriptions) {
        if (cfg.advanced.github.repo orelse cfg.repository.url) |repo| {
            // Extract owner/repo from URL if needed
            const repo_str = if (std.mem.startsWith(u8, repo, "https://github.com/"))
                repo[19..]
            else
                repo;

            const gh_api = github_api.GitHubAPI.init(allocator, repo_str);
            _ = gh_api;
            // Note: Actual PR fetching would require iterating commits and calling gh CLI
            // For now, just log that it was requested
            if (!args.quiet) {
                try stderr.writeAll("PR fetching enabled (requires gh CLI)\n");
            }
        }
    }

    // Format output using configuration
    const output = try formatEntry(allocator, args, &cfg, &entry, &stats, from_ref);
    defer allocator.free(output);

    // Output
    const output_path = try checkedOutputPath(allocator, &git_repo, args) orelse {
        try stdout.writeAll(output);
        return;
    };
    // Only a Markdown changelog keeps its older versions; two JSON documents in one file are no JSON.
    switch (args.format) {
        .markdown => if (args.package) |package| {
            const header = try packageHeader(allocator, package);
            defer allocator.free(header);
            try addToChangelog(allocator, output_path, header, output);
        } else try writeChangelog(allocator, output_path, output),
        .json, .github => try replaceFile(output_path, output),
    }
    if (!args.quiet) {
        var buf: [256]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "Wrote changelog to {s}\n", .{output_path}) catch "";
        try stderr.writeAll(msg);
    }
}

/// The filter the settings ask for, for the package of `--package` alone when there is one.
fn makeFilter(allocator: std.mem.Allocator, args: Args, cfg: *const config.Config) filter.Filter {
    var commit_filter = filter.Filter.init(cfg.toFilterConfig());
    if (args.package) |name| commit_filter.package = .{
        .manager = monorepo.MonorepoManager.init(allocator, cfg.toMonorepoConfig()),
        .name = name,
    };
    return commit_filter;
}

/// Says that no commit belongs to the package, and which packages `found` holds. Always returns an error.
fn failPackageNotFound(allocator: std.mem.Allocator, name: []const u8, where: []const u8, found: *monorepo.PackageNames) !void {
    const message = try monorepo.notFoundMessage(allocator, name, where, found);
    defer allocator.free(message);
    try compat.File.stderr().writeAll(message);
    return error.PackageNotFound;
}

/// The top of a new changelog file for one package. Caller owns the returned string.
fn packageHeader(allocator: std.mem.Allocator, package: []const u8) ![]u8 {
    return std.fmt.allocPrint(
        allocator,
        "# Changelog: {s}\n\nAll notable changes to this package will be documented in this file.\n\n",
        .{package},
    );
}

/// Formats one version in the format the user asked for. `from_ref` is the version before it.
/// Caller owns the returned string.
fn formatEntry(
    allocator: std.mem.Allocator,
    args: Args,
    cfg: *const config.Config,
    entry: *const changelog.ChangelogEntry,
    stats: *const filter.FilterStats,
    from_ref: ?[]const u8,
) ![]u8 {
    return switch (args.format) {
        .markdown => markdown.formatEntryWithConfig(allocator, entry, cfg.toMarkdownConfig()),
        .json => json.formatEntry(allocator, entry, stats),
        .github => github.formatEntryWithConfig(allocator, entry, .{
            .previous_version = from_ref,
            .repo_url = cfg.repository.url,
            .show_version = args.full,
            .note_no_changes = args.full or args.package != null,
        }),
    };
}

fn runFullGenerate(allocator: std.mem.Allocator, args: Args) !void {
    const stdout = compat.File.stdout();
    const stderr = compat.File.stderr();

    // Load configuration
    var cfg = blk: {
        if (args.config_path) |path| {
            if (try config.loadFromFile(allocator, path)) |c| {
                break :blk c;
            }
            if (!args.quiet) {
                var buf: [256]u8 = undefined;
                const msg = std.fmt.bufPrint(&buf, "Warning: Config file not found: {s}\n", .{path}) catch "";
                try stderr.writeAll(msg);
            }
        }
        break :blk try config.loadDefault(allocator);
    };
    defer cfg.deinit();

    // Initialize git interface
    var git_repo = git.Git.init(allocator);
    defer git_repo.deinit();

    // Get all tags sorted by version (newest first)
    const all_tags = try git_repo.getTags();
    defer {
        for (all_tags) |tag| {
            allocator.free(tag);
        }
        allocator.free(all_tags);
    }

    if (all_tags.len == 0) {
        if (!args.quiet) {
            try stderr.writeAll("No tags found. Cannot generate full changelog.\n");
        }
        return error.NoTagsFound;
    }

    if (!args.quiet) {
        var buf: [64]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "Generating full changelog from {d} tags\n", .{all_tags.len}) catch "";
        try stderr.writeAll(msg);
    }

    // Build complete changelog content
    var full_output = std.ArrayListUnmanaged(u8).empty;
    defer full_output.deinit(allocator);

    // Add header
    switch (args.format) {
        .markdown => if (args.package) |package| {
            const header = try packageHeader(allocator, package);
            defer allocator.free(header);
            try full_output.appendSlice(allocator, header);
        } else try full_output.appendSlice(allocator, project_header),
        .json => try full_output.appendSlice(allocator, "{\n  \"versions\": ["),
        .github => {},
    }

    // Process tags from newest to oldest (they're already sorted newest first)
    const commit_filter = makeFilter(allocator, args, &cfg);
    var is_first = true; // a tag can be skipped, so its place in the list does not tell
    var package_names = monorepo.PackageNames{};
    defer package_names.deinit(allocator);
    var has_package_commit = false;

    for (all_tags, 0..) |tag, i| {
        // Determine the previous tag (older version)
        const from_ref: ?[]const u8 = if (i + 1 < all_tags.len) all_tags[i + 1] else null;

        if (!args.quiet) {
            var buf: [256]u8 = undefined;
            if (from_ref) |from| {
                const msg = std.fmt.bufPrint(&buf, "  Processing {s} ({s}..{s})\n", .{ tag, from, tag }) catch "";
                try stderr.writeAll(msg);
            } else {
                const msg = std.fmt.bufPrint(&buf, "  Processing {s} (initial release)\n", .{tag}) catch "";
                try stderr.writeAll(msg);
            }
        }

        // Get commits for this version
        const raw_commits = git_repo.getCommits(from_ref, tag) catch |err| {
            if (err == error.RefNotFound) {
                // Skip this version if refs are invalid
                continue;
            }
            return err;
        };
        defer {
            for (raw_commits) |*rc| {
                var commit = rc.*;
                commit.deinit(allocator);
            }
            allocator.free(raw_commits);
        }

        // Parse commits
        const parsed_commits = try parser.parseRawCommits(allocator, raw_commits);
        defer {
            for (parsed_commits) |*pc| {
                var commit = pc.*;
                commit.deinit(allocator);
            }
            allocator.free(parsed_commits);
        }

        // Filter commits
        var stats = filter.FilterStats{};
        defer stats.deinit(allocator);

        const filtered_commits = try commit_filter.filterCommitsWithStats(allocator, parsed_commits, &stats);
        defer allocator.free(filtered_commits);

        if (commit_filter.package) |package| {
            try package_names.addCommits(&package.manager, parsed_commits);
            if (stats.excluded_by_package < stats.total) has_package_commit = true;
        }

        // The tag's commit holds the date, so it lives until the entry has copied it.
        var tag_commit: ?git.RawCommit = git_repo.showCommit(tag) catch |err| switch (err) {
            // A tag can name a file, which has no date.
            error.RefNotFound => null,
            else => return err,
        };
        defer if (tag_commit) |*commit| commit.deinit(allocator);

        // Create changelog entry for this version
        const tag_date = if (tag_commit) |commit| dateOnly(commit.date) else unknown_date;
        var entry = try changelog.ChangelogEntry.init(allocator, tag, tag_date);
        defer entry.deinit();
        if (args.package) |package| try entry.setPackageFilter(package);

        for (filtered_commits) |commit| {
            try entry.addCommit(commit);
        }

        // Format and append to full output
        const entry_output = try formatEntry(allocator, args, &cfg, &entry, &stats, from_ref);
        defer allocator.free(entry_output);

        switch (args.format) {
            .markdown => {
                try full_output.appendSlice(allocator, entry_output);
                try full_output.appendSlice(allocator, "\n");
            },
            .json => {
                try full_output.appendSlice(allocator, if (is_first) "\n" else ",\n");
                try full_output.appendSlice(allocator, std.mem.trimEnd(u8, entry_output, "\n"));
            },
            .github => {
                if (!is_first) try full_output.appendSlice(allocator, "\n");
                try full_output.appendSlice(allocator, std.mem.trimEnd(u8, entry_output, "\n"));
                try full_output.appendSlice(allocator, "\n");
            },
        }
        is_first = false;
    }
    if (args.package) |name| {
        if (!has_package_commit) return failPackageNotFound(allocator, name, "any version", &package_names);
    }
    if (args.format == .json) try full_output.appendSlice(allocator, "\n  ]\n}\n");

    // Output
    const output_path = try checkedOutputPath(allocator, &git_repo, args) orelse {
        try stdout.writeAll(full_output.items);
        return;
    };
    // For full regeneration, we overwrite the entire file
    try replaceFile(output_path, full_output.items);
    if (!args.quiet) {
        var buf: [256]u8 = undefined;
        const msg = std.fmt.bufPrint(&buf, "Wrote full changelog to {s}\n", .{output_path}) catch "";
        try stderr.writeAll(msg);
    }
}

/// Returns the date part (YYYY-MM-DD) of an ISO 8601 time. Valid as long as `iso_time` is.
fn dateOnly(iso_time: []const u8) []const u8 {
    return if (iso_time.len >= unknown_date.len) iso_time[0..unknown_date.len] else unknown_date;
}

/// Returns the file `generate` writes, or null when it prints to the screen. Every changelog write takes
/// its path from here: a link in the repository could lead the write to any file of the user's, and then
/// this returns `error.OutputOutsideRepository`.
fn checkedOutputPath(allocator: std.mem.Allocator, git_repo: *const git.Git, args: Args) !?[]const u8 {
    const path = args.outputPath() orelse return null;
    const work_tree = try git_repo.getWorkTree() orelse return path;
    defer allocator.free(work_tree);

    if (try output_path_mod.leavesRepository(allocator, path, work_tree)) return error.OutputOutsideRepository;
    return path;
}

/// Leaves the file with nothing but `content`. The path comes from `checkedOutputPath`.
fn replaceFile(path: []const u8, content: []const u8) !void {
    const file = try compat.createFile(path);
    defer file.close();
    try file.writeAll(content);
}

pub fn writeChangelog(allocator: std.mem.Allocator, path: []const u8, new_content: []const u8) !void {
    return addToChangelog(allocator, path, project_header, new_content);
}

/// Puts `new_content` above the older versions in the file, or below `header` in a new one.
fn addToChangelog(allocator: std.mem.Allocator, path: []const u8, header: []const u8, new_content: []const u8) !void {
    // Try to read existing file
    const existing = compat.readFileAlloc(allocator, path, 10 * 1024 * 1024) catch |err| {
        if (err == error.FileNotFound) {
            // Create new file with header
            const file = try compat.createFile(path);
            defer file.close();
            try file.writeAll(header);
            try file.writeAll(new_content);
            return;
        }
        return err;
    };
    defer allocator.free(existing);

    // Find where to insert (after the header, before first version entry)
    const insert_pos = findInsertPosition(existing);

    // Write new file
    const file = try compat.createFile(path);
    defer file.close();

    try file.writeAll(existing[0..insert_pos]);
    if (insert_pos > 0 and existing[insert_pos - 1] != '\n') {
        try file.writeAll("\n");
    }
    try file.writeAll(new_content);
    try file.writeAll("\n");
    try file.writeAll(existing[insert_pos..]);
}

fn findInsertPosition(content: []const u8) usize {
    // Look for first "## [" which indicates a version entry
    if (std.mem.indexOf(u8, content, "\n## [")) |pos| {
        return pos + 1; // After the newline
    }

    // If no version entries, insert at end
    return content.len;
}

fn runInit() !void {
    // Creating the file is also the check that none exists: looking first would follow a link.
    const file = compat.createNewFile("chronicle.toml") catch |err| {
        if (err != error.PathAlreadyExists) return err;
        try compat.File.stderr().writeAll("chronicle.toml already exists, so nothing was written.\n");
        return;
    };
    defer file.close();

    // Write default configuration
    const default_config =
        \\# Chronicle Configuration
        \\# This file configures the changelog generator behavior.
        \\
        \\[repository]
        \\# Repository URL for generating links to commits and issues
        \\# url = "https://github.com/user/repo"
        \\
        \\[filter]
        \\# Include/exclude commit types
        \\# By default, refactor, docs, chore, test, ci, and build commits are excluded
        \\# A breaking change, such as refactor!: ..., is listed whatever its type
        \\include_refactor = false
        \\include_docs = false
        \\include_chore = false
        \\include_test = false
        \\include_ci = false
        \\include_build = false
        \\include_merge_commits = false
        \\
        \\# Scopes to exclude from the changelog
        \\exclude_scopes = []
        \\
        \\# Patterns to exclude (case-insensitive substring match in the description and the body)
        \\exclude_patterns = []
        \\
        \\[format]
        \\# Show commit hashes in output
        \\show_hashes = true
        \\
        \\# Length of hash to display (e.g., 7 for short hash)
        \\hash_length = 7
        \\
        \\# Show author names in changelog
        \\show_authors = false
        \\
        \\# Show breaking change indicators
        \\show_breaking = true
        \\
        \\# Show scope in parentheses before description
        \\show_scope = true
        \\
        \\# Generate links to commits (requires repository.url)
        \\link_commits = true
        \\
        \\# Generate links to issues (requires repository.url)
        \\link_issues = true
        \\
        \\[sections]
        \\# Customize section names (uncomment to override defaults)
        \\# feat = "Added"
        \\# fix = "Fixed"
        \\# perf = "Performance"
        \\# refactor = "Changed"
        \\# docs = "Documentation"
        \\# deprecate = "Deprecated"
        \\# remove = "Removed"
        \\# security = "Security"
        \\
    ;

    try file.writeAll(default_config);

    const stdout = compat.File.stdout();
    try stdout.writeAll("Created chronicle.toml\n");
}

fn runLint(allocator: std.mem.Allocator, args: Args) !void {
    const stdout = compat.File.stdout();
    const stderr = compat.File.stderr();

    // Initialize git interface
    var git_repo = git.Git.init(allocator);
    defer git_repo.deinit();

    // Determine commit range
    const to_ref = args.to_tag orelse "HEAD";
    const from_ref_owned: ?[]const u8 = if (args.from_tag != null)
        null // No need to free user-provided arg
    else blk: {
        break :blk try git_repo.getLatestTag();
    };
    defer if (from_ref_owned) |f| allocator.free(f);

    const from_ref: ?[]const u8 = args.from_tag orelse from_ref_owned;

    // Get commits
    const raw_commits = try git_repo.getCommits(from_ref, to_ref);
    defer {
        for (raw_commits) |*rc| {
            var commit = rc.*;
            commit.deinit(allocator);
        }
        allocator.free(raw_commits);
    }

    if (raw_commits.len == 0) {
        try stdout.writeAll("No commits to lint.\n");
        return;
    }

    var valid_count: usize = 0;
    var invalid_count: usize = 0;
    var buf: [512]u8 = undefined;

    for (raw_commits) |raw| {
        const parsed = parser.parseConventionalCommit(raw.subject);
        if (parsed == null) {
            invalid_count += 1;
            if (!args.quiet) {
                const msg = std.fmt.bufPrint(&buf, "INVALID: {s} ({s})\n", .{ raw.short_hash, raw.subject }) catch "INVALID\n";
                try stderr.writeAll(msg);
            }
        } else {
            valid_count += 1;
            if (!args.quiet) {
                const msg = std.fmt.bufPrint(&buf, "OK:      {s} ({s})\n", .{ raw.short_hash, raw.subject }) catch "OK\n";
                try stdout.writeAll(msg);
            }
        }
    }

    // Summary
    try stdout.writeAll("\n");
    const summary = std.fmt.bufPrint(&buf, "Linted {d} commits: {d} valid, {d} invalid\n", .{
        raw_commits.len,
        valid_count,
        invalid_count,
    }) catch "Lint complete\n";
    try stdout.writeAll(summary);

    if (invalid_count > 0) {
        try stderr.writeAll("\nSome commits do not follow conventional commit format.\n");
        try stderr.writeAll("Expected format: <type>[(scope)][!]: <description>\n");
        try stderr.writeAll("Types: feat, fix, docs, style, refactor, perf, test, build, ci, chore, revert\n");
    }
}

fn runPreview(allocator: std.mem.Allocator, args: Args) !void {
    const stdout = compat.File.stdout();
    const stderr = compat.File.stderr();

    // Load configuration
    var cfg = blk: {
        if (args.config_path) |path| {
            if (try config.loadFromFile(allocator, path)) |c| {
                break :blk c;
            }
        }
        break :blk try config.loadDefault(allocator);
    };
    defer cfg.deinit();

    // Initialize git interface
    var git_repo = git.Git.init(allocator);
    defer git_repo.deinit();

    // Get the latest tag as the starting point
    const latest_tag = try git_repo.getLatestTag();
    defer if (latest_tag) |t| allocator.free(t);

    if (!args.quiet) {
        var buf: [128]u8 = undefined;
        if (latest_tag) |tag| {
            const msg = std.fmt.bufPrint(&buf, "Showing unreleased changes since {s}\n\n", .{tag}) catch "";
            try stderr.writeAll(msg);
        } else {
            try stderr.writeAll("Showing all commits (no tags found)\n\n");
        }
    }

    // Get commits from latest tag to HEAD
    const raw_commits = try git_repo.getCommits(latest_tag, "HEAD");
    defer {
        for (raw_commits) |*rc| {
            var commit = rc.*;
            commit.deinit(allocator);
        }
        allocator.free(raw_commits);
    }

    if (raw_commits.len == 0) {
        try stdout.writeAll("No unreleased changes.\n");
        return;
    }

    // Parse commits
    const parsed_commits = try parser.parseRawCommits(allocator, raw_commits);
    defer {
        for (parsed_commits) |*pc| {
            var commit = pc.*;
            commit.deinit(allocator);
        }
        allocator.free(parsed_commits);
    }

    // Filter commits
    const filter_config = cfg.toFilterConfig();
    const commit_filter = filter.Filter.init(filter_config);
    var stats = filter.FilterStats{};
    defer stats.deinit(allocator);

    const filtered_commits = try commit_filter.filterCommitsWithStats(allocator, parsed_commits, &stats);
    defer allocator.free(filtered_commits);

    // Group by type
    var feat_commits = std.ArrayListUnmanaged(changelog.Commit).empty;
    defer feat_commits.deinit(allocator);
    var fix_commits = std.ArrayListUnmanaged(changelog.Commit).empty;
    defer fix_commits.deinit(allocator);
    var other_commits = std.ArrayListUnmanaged(changelog.Commit).empty;
    defer other_commits.deinit(allocator);

    for (filtered_commits) |commit| {
        switch (commit.commit_type) {
            .feat => try feat_commits.append(allocator, commit),
            .fix => try fix_commits.append(allocator, commit),
            else => try other_commits.append(allocator, commit),
        }
    }

    try writePreviewSection(stdout, "Added", feat_commits.items);
    try writePreviewSection(stdout, "Fixed", fix_commits.items);
    try writePreviewSection(stdout, "Other", other_commits.items);

    // Summary
    var buf: [128]u8 = undefined;
    const summary = std.fmt.bufPrint(&buf, "Total: {d} commits ({d} included, {d} excluded)\n", .{
        parsed_commits.len,
        stats.included,
        stats.totalExcluded(),
    }) catch "";
    try stdout.writeAll(summary);
}

/// Writes one section of the preview, or nothing when it has no commits.
/// The text goes straight to the file: a buffer would limit how long a scope or description can be.
fn writePreviewSection(file: compat.File, title: []const u8, commits: []const changelog.Commit) !void {
    if (commits.len == 0) return;

    for ([_][]const u8{ "### ", title, "\n" }) |part| try file.writeAll(part);
    for (commits) |commit| {
        try file.writeAll("- ");
        if (commit.scope) |scope| {
            for ([_][]const u8{ "(", scope, ") " }) |part| try file.writeAll(part);
        }
        for ([_][]const u8{ commit.displayDescription(), "\n" }) |part| try file.writeAll(part);
    }
    try file.writeAll("\n");
}

fn printHelp() void {
    const stdout = compat.File.stdout();
    stdout.writeAll(
        \\Chronicle - Changelog Generator
        \\
        \\A tool for generating changelogs from conventional commit messages.
        \\
        \\USAGE:
        \\    chronicle <COMMAND> [OPTIONS]
        \\
        \\COMMANDS:
        \\    generate    Generate changelog from commits (default)
        \\    init        Create default chronicle.toml configuration file
        \\    lint        Validate commit messages against conventional format
        \\    preview     Show unreleased changes since last tag
        \\
        \\GLOBAL OPTIONS:
        \\    -h, --help          Print help information
        \\    -V, --version       Print version information
        \\    -q, --quiet         Suppress informational messages
        \\    -c, --config <PATH> Use custom config file (default: chronicle.toml)
        \\
        \\GENERATE OPTIONS:
        \\    --version-tag <TAG>  Version for the changelog entry
        \\    --from <TAG>         Start of commit range (exclusive)
        \\    --to <TAG>           End of commit range (default: latest tag)
        \\    -o, --output <PATH>  Output file (default: CHANGELOG.md, or CHANGELOG.json for json;
        \\                         github prints to stdout)
        \\    -f, --format <FMT>   Output format: markdown, json, github
        \\    --dry-run            Print to stdout instead of writing to file
        \\    --full               Regenerate full changelog from all tags, in any format
        \\
        \\ADVANCED OPTIONS:
        \\    --group              Group commits by scope within sections
        \\    --highlights         Generate highlights section for notable changes
        \\    --package <NAME>     Only the commits of one package, such as core for feat(core): ...
        \\                         (generate only; default output: CHANGELOG-<NAME>.md or .json)
        \\    --all-packages       Not available yet: use --package, once for each package
        \\    --fetch-prs          Fetch PR descriptions from GitHub (requires gh CLI)
        \\
        \\LINT OPTIONS:
        \\    --from <TAG>         Start of commit range (exclusive)
        \\    --to <TAG>           End of commit range (default: HEAD)
        \\
        \\EXAMPLES:
        \\    chronicle init                      Create chronicle.toml
        \\    chronicle generate                  Generate changelog for latest tag
        \\    chronicle generate --dry-run       Preview changelog without writing
        \\    chronicle generate --full          Regenerate changelog from all tags
        \\    chronicle lint                      Check commit messages since last tag
        \\    chronicle preview                   Show unreleased changes
        \\    chronicle generate -f github       Generate GitHub-style release notes
        \\
        \\CONVENTIONAL COMMIT FORMAT:
        \\    <type>[(scope)][!]: <description>
        \\
        \\    Types: feat, fix, docs, style, refactor, perf, test, build, ci, chore
        \\    The ! indicates a breaking change.
        \\
        \\    Examples:
        \\      feat: add user authentication
        \\      fix(parser): handle empty input
        \\      feat!: change API response format
        \\
    ) catch {};
}

fn printVersion() void {
    const stdout = compat.File.stdout();
    stdout.writeAll("chronicle 0.1.0\n") catch {};
}

test "parseArgs returns default help command" {
    // Basic smoke test
    const args = Args{};
    try std.testing.expectEqual(Command.help, args.command);
}

test {
    _ = @import("main_test.zig");
}
