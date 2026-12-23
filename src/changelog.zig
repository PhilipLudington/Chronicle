const std = @import("std");
const Allocator = std.mem.Allocator;

/// Represents a conventional commit type parsed from the commit message prefix.
pub const CommitType = enum {
    feat,
    fix,
    perf,
    refactor,
    docs,
    deprecate,
    remove,
    security,
    chore,
    @"test",
    ci,
    build,
    unknown,

    /// Maps a commit type to its default changelog section name.
    pub fn toSectionName(self: CommitType) []const u8 {
        return switch (self) {
            .feat => "Added",
            .fix => "Fixed",
            .perf => "Performance",
            .refactor => "Changed",
            .docs => "Documentation",
            .deprecate => "Deprecated",
            .remove => "Removed",
            .security => "Security",
            .chore => "Chore",
            .@"test" => "Tests",
            .ci => "CI",
            .build => "Build",
            .unknown => "Other",
        };
    }

    /// Parses a string prefix into a CommitType.
    pub fn fromString(str: []const u8) CommitType {
        const map = std.StaticStringMap(CommitType).initComptime(.{
            .{ "feat", .feat },
            .{ "fix", .fix },
            .{ "perf", .perf },
            .{ "refactor", .refactor },
            .{ "docs", .docs },
            .{ "deprecate", .deprecate },
            .{ "remove", .remove },
            .{ "security", .security },
            .{ "chore", .chore },
            .{ "test", .@"test" },
            .{ "ci", .ci },
            .{ "build", .build },
        });
        return map.get(str) orelse .unknown;
    }

    /// Returns true if this commit type is typically excluded from changelogs.
    pub fn isExcludedByDefault(self: CommitType) bool {
        return switch (self) {
            .chore, .@"test", .ci, .build => true,
            else => false,
        };
    }
};

/// Represents a parsed commit from the git history.
pub const Commit = struct {
    hash: []const u8,
    short_hash: []const u8,
    commit_type: CommitType,
    scope: ?[]const u8,
    description: []const u8,
    body: ?[]const u8,
    author: []const u8,
    date: []const u8,
    breaking: bool,
    issues: []const []const u8,
    /// The whole subject holds a skip marker. `description` lacks the type and scope, where one can stand.
    has_subject_skip_marker: bool = false,
    /// The words where the type goes mark unfinished work, as in `wip: …` or `fixup! feat: …`.
    has_excluded_type_name: bool = false,

    /// The words to print for this commit. Every output takes them from here.
    /// `description` stays empty for a commit with no message, so no filter can match words that are not
    /// the commit's own. Valid as long as the commit is.
    pub fn displayDescription(self: Commit) []const u8 {
        return if (self.description.len == 0) "(no message)" else self.description;
    }

    /// Creates a commit struct, duplicating all strings using the provided allocator.
    /// Caller owns the returned struct and must call deinit to free memory.
    pub fn clone(self: Commit, allocator: Allocator) !Commit {
        const hash = try allocator.dupe(u8, self.hash);
        errdefer allocator.free(hash);

        const short_hash = try allocator.dupe(u8, self.short_hash);
        errdefer allocator.free(short_hash);

        const description = try allocator.dupe(u8, self.description);
        errdefer allocator.free(description);

        const scope = if (self.scope) |s| try allocator.dupe(u8, s) else null;
        errdefer if (scope) |s| allocator.free(s);

        const body = if (self.body) |b| try allocator.dupe(u8, b) else null;
        errdefer if (body) |b| allocator.free(b);

        const author = try allocator.dupe(u8, self.author);
        errdefer allocator.free(author);

        const date = try allocator.dupe(u8, self.date);
        errdefer allocator.free(date);

        const issues = try allocator.alloc([]const u8, self.issues.len);
        errdefer allocator.free(issues);

        for (self.issues, 0..) |issue, i| {
            issues[i] = try allocator.dupe(u8, issue);
        }

        return Commit{
            .hash = hash,
            .short_hash = short_hash,
            .commit_type = self.commit_type,
            .scope = scope,
            .description = description,
            .body = body,
            .author = author,
            .date = date,
            .breaking = self.breaking,
            .issues = issues,
            .has_subject_skip_marker = self.has_subject_skip_marker,
            .has_excluded_type_name = self.has_excluded_type_name,
        };
    }

    /// Frees all memory owned by this commit.
    pub fn deinit(self: *Commit, allocator: Allocator) void {
        for (self.issues) |issue| {
            allocator.free(issue);
        }
        allocator.free(self.issues);

        allocator.free(self.hash);
        allocator.free(self.short_hash);
        allocator.free(self.description);
        allocator.free(self.author);
        allocator.free(self.date);

        if (self.scope) |s| allocator.free(s);
        if (self.body) |b| allocator.free(b);

        self.* = undefined;
    }
};

/// Reason why a commit was highlighted.
pub const HighlightReason = enum {
    breaking_change,
    major_feature,
    security_fix,
    performance_improvement,
    deprecation,
};

/// Highlight for major releases.
pub const Highlight = struct {
    commit: ?Commit,
    reason: HighlightReason,
    summary: ?[]const u8,

    pub fn deinit(self: *Highlight, allocator: Allocator) void {
        if (self.commit) |*commit| {
            var c = commit.*;
            c.deinit(allocator);
        }
        if (self.summary) |s| allocator.free(s);
        self.* = undefined;
    }

    /// Creates a clone of this highlight with owned memory.
    pub fn clone(self: Highlight, allocator: Allocator) !Highlight {
        const cloned_commit = if (self.commit) |c| try c.clone(allocator) else null;
        errdefer if (cloned_commit) |*cc| {
            var mc = cc.*;
            mc.deinit(allocator);
        };

        const cloned_summary = if (self.summary) |s| try allocator.dupe(u8, s) else null;

        return Highlight{
            .commit = cloned_commit,
            .reason = self.reason,
            .summary = cloned_summary,
        };
    }
};

/// PR information from GitHub.
pub const PRInfo = struct {
    number: u32,
    title: []const u8,
    body: ?[]const u8,
    labels: []const []const u8,

    pub fn deinit(self: *PRInfo, allocator: Allocator) void {
        allocator.free(self.title);
        if (self.body) |b| allocator.free(b);
        for (self.labels) |label| {
            allocator.free(label);
        }
        allocator.free(self.labels);
        self.* = undefined;
    }

    /// Creates a clone of this PRInfo with owned memory.
    pub fn clone(self: PRInfo, allocator: Allocator) !PRInfo {
        const title = try allocator.dupe(u8, self.title);
        errdefer allocator.free(title);

        const body = if (self.body) |b| try allocator.dupe(u8, b) else null;
        errdefer if (body) |b| allocator.free(b);

        const labels = try allocator.alloc([]const u8, self.labels.len);
        errdefer allocator.free(labels);

        for (self.labels, 0..) |label, i| {
            labels[i] = try allocator.dupe(u8, label);
        }

        return PRInfo{
            .number = self.number,
            .title = title,
            .body = body,
            .labels = labels,
        };
    }
};

/// A group of related commits within a section (grouped by scope).
pub const CommitGroup = struct {
    name: []const u8,
    label: ?[]const u8,
    commits: std.ArrayListUnmanaged(Commit) = .empty,

    pub fn deinit(self: *CommitGroup, allocator: Allocator) void {
        for (self.commits.items) |*commit| {
            commit.deinit(allocator);
        }
        self.commits.deinit(allocator);
        // name and label are not owned (references to scope strings from commits)
        self.* = undefined;
    }

    pub fn addCommit(self: *CommitGroup, allocator: Allocator, commit: Commit) !void {
        try self.commits.append(allocator, commit);
    }
};

/// Statistics about commit processing.
pub const Stats = struct {
    included: usize = 0,
    excluded: usize = 0,
    excluded_by_type: std.StringHashMapUnmanaged(usize) = .{},

    pub fn deinit(self: *Stats, allocator: Allocator) void {
        self.excluded_by_type.deinit(allocator);
        self.* = undefined;
    }

    /// Records an excluded commit by its type.
    pub fn recordExclusion(self: *Stats, allocator: Allocator, commit_type: CommitType) !void {
        self.excluded += 1;
        const type_name = commit_type.toSectionName();
        const gop = try self.excluded_by_type.getOrPut(allocator, type_name);
        if (gop.found_existing) {
            gop.value_ptr.* += 1;
        } else {
            gop.value_ptr.* = 1;
        }
    }

    /// Records an included commit.
    pub fn recordInclusion(self: *Stats) void {
        self.included += 1;
    }
};

/// A section in the changelog (e.g., "Added", "Fixed").
pub const Section = struct {
    name: []const u8,
    commits: std.ArrayListUnmanaged(Commit) = .empty,
    /// Groups of commits organized by scope. Only populated when grouping is enabled.
    groups: std.StringHashMapUnmanaged(CommitGroup) = .{},
    /// Whether this section has been grouped.
    grouped: bool = false,

    pub fn deinit(self: *Section, allocator: Allocator) void {
        for (self.commits.items) |*commit| {
            commit.deinit(allocator);
        }
        self.commits.deinit(allocator);

        var group_iter = self.groups.valueIterator();
        while (group_iter.next()) |group| {
            group.deinit(allocator);
        }
        self.groups.deinit(allocator);

        self.* = undefined;
    }

    pub fn addCommit(self: *Section, allocator: Allocator, commit: Commit) !void {
        try self.commits.append(allocator, commit);
    }

    /// Organizes commits into groups by scope.
    /// After calling this, commits with a scope are moved to groups,
    /// and only ungrouped commits remain in the flat commits list.
    pub fn groupByScope(self: *Section, allocator: Allocator, min_group_size: usize) !void {
        if (self.grouped) return;

        // Count commits per scope
        var scope_counts = std.StringHashMapUnmanaged(usize){};
        defer scope_counts.deinit(allocator);

        for (self.commits.items) |commit| {
            if (commit.scope) |scope| {
                const gop = try scope_counts.getOrPut(allocator, scope);
                if (gop.found_existing) {
                    gop.value_ptr.* += 1;
                } else {
                    gop.value_ptr.* = 1;
                }
            }
        }

        // Create groups for scopes meeting minimum size
        var ungrouped = std.ArrayListUnmanaged(Commit).empty;
        errdefer ungrouped.deinit(allocator);

        for (self.commits.items) |commit| {
            const scope_qualifies = if (commit.scope) |scope|
                (scope_counts.get(scope) orelse 0) >= min_group_size
            else
                false;

            if (scope_qualifies) {
                const scope = commit.scope.?;
                const gop = try self.groups.getOrPut(allocator, scope);
                if (!gop.found_existing) {
                    gop.value_ptr.* = CommitGroup{
                        .name = scope,
                        .label = null,
                    };
                }
                try gop.value_ptr.addCommit(allocator, commit);
            } else {
                try ungrouped.append(allocator, commit);
            }
        }

        // Replace commits list with ungrouped commits
        // Note: we don't deinit the old items as they were moved to groups
        self.commits.deinit(allocator);
        self.commits = ungrouped;
        self.grouped = true;
    }
};

/// Represents a complete changelog entry for a single version.
pub const ChangelogEntry = struct {
    allocator: Allocator,
    version: []const u8,
    date: []const u8,
    sections: std.StringHashMapUnmanaged(Section) = .{},
    stats: Stats = .{},

    /// Highlights for this release (breaking changes, security fixes, etc.).
    highlights: std.ArrayListUnmanaged(Highlight) = .empty,

    /// Package filter for monorepo support. Null means all packages.
    package_filter: ?[]const u8 = null,

    /// PR metadata keyed by commit hash.
    pr_metadata: std.StringHashMapUnmanaged(PRInfo) = .{},

    pub fn init(allocator: Allocator, version: []const u8, date: []const u8) !ChangelogEntry {
        const owned_version = try allocator.dupe(u8, version);
        errdefer allocator.free(owned_version);

        const owned_date = try allocator.dupe(u8, date);

        return ChangelogEntry{
            .allocator = allocator,
            .version = owned_version,
            .date = owned_date,
        };
    }

    pub fn deinit(self: *ChangelogEntry) void {
        var section_iter = self.sections.valueIterator();
        while (section_iter.next()) |section| {
            section.deinit(self.allocator);
        }
        self.sections.deinit(self.allocator);
        self.stats.deinit(self.allocator);

        // Clean up highlights
        for (self.highlights.items) |*highlight| {
            highlight.deinit(self.allocator);
        }
        self.highlights.deinit(self.allocator);

        // Clean up PR metadata
        var pr_iter = self.pr_metadata.valueIterator();
        while (pr_iter.next()) |pr_info| {
            pr_info.deinit(self.allocator);
        }
        self.pr_metadata.deinit(self.allocator);

        // Clean up package filter
        if (self.package_filter) |pf| self.allocator.free(pf);

        self.allocator.free(self.version);
        self.allocator.free(self.date);

        self.* = undefined;
    }

    /// Adds a commit to the appropriate section based on its type.
    /// Clones the commit, so the caller retains ownership of the original.
    pub fn addCommit(self: *ChangelogEntry, commit: Commit) !void {
        const section_name = commit.commit_type.toSectionName();
        const gop = try self.sections.getOrPut(self.allocator, section_name);

        if (!gop.found_existing) {
            gop.value_ptr.* = Section{ .name = section_name };
        }

        const cloned = try commit.clone(self.allocator);
        try gop.value_ptr.addCommit(self.allocator, cloned);
        self.stats.recordInclusion();
    }

    /// Records an excluded commit in the stats.
    pub fn recordExclusion(self: *ChangelogEntry, commit_type: CommitType) !void {
        try self.stats.recordExclusion(self.allocator, commit_type);
    }

    /// Returns section names in the standard Keep-a-Changelog order.
    pub fn getSectionOrder() []const []const u8 {
        return &[_][]const u8{
            "Added",
            "Changed",
            "Deprecated",
            "Removed",
            "Fixed",
            "Security",
            "Performance",
            "Documentation",
            "Other",
        };
    }

    /// Adds a highlight to this changelog entry.
    /// Clones the highlight, so the caller retains ownership of the original.
    pub fn addHighlight(self: *ChangelogEntry, highlight: Highlight) !void {
        const cloned = try highlight.clone(self.allocator);
        try self.highlights.append(self.allocator, cloned);
    }

    /// Adds PR metadata for a commit hash.
    /// Clones the PRInfo, so the caller retains ownership of the original.
    pub fn addPRMetadata(self: *ChangelogEntry, hash: []const u8, pr_info: PRInfo) !void {
        const owned_hash = try self.allocator.dupe(u8, hash);
        errdefer self.allocator.free(owned_hash);

        const cloned = try pr_info.clone(self.allocator);
        try self.pr_metadata.put(self.allocator, owned_hash, cloned);
    }

    /// Sets the package filter for monorepo support.
    pub fn setPackageFilter(self: *ChangelogEntry, package: []const u8) !void {
        if (self.package_filter) |pf| self.allocator.free(pf);
        self.package_filter = try self.allocator.dupe(u8, package);
    }

    /// Groups all sections by scope.
    pub fn groupAllSections(self: *ChangelogEntry, min_group_size: usize) !void {
        var iter = self.sections.valueIterator();
        while (iter.next()) |section| {
            try section.groupByScope(self.allocator, min_group_size);
        }
    }

    /// Returns true if this entry has any highlights.
    pub fn hasHighlights(self: *const ChangelogEntry) bool {
        return self.highlights.items.len > 0;
    }
};

// String utilities for commit parsing

/// Extracts issue references (e.g., #123, #456) from text.
/// Returns a slice of issue strings. Caller owns the returned memory.
pub fn extractIssues(allocator: Allocator, text: []const u8) ![]const []const u8 {
    var issues = std.ArrayListUnmanaged([]const u8).empty;
    errdefer {
        for (issues.items) |issue| {
            allocator.free(issue);
        }
        issues.deinit(allocator);
    }

    var i: usize = 0;
    while (i < text.len) : (i += 1) {
        if (text[i] == '#') {
            const start = i;
            i += 1;
            // Consume digits
            while (i < text.len and std.ascii.isDigit(text[i])) : (i += 1) {}
            // Must have at least one digit
            if (i > start + 1) {
                const issue = try allocator.dupe(u8, text[start..i]);
                try issues.append(allocator, issue);
            }
        }
    }

    return try issues.toOwnedSlice(allocator);
}

/// Trims whitespace from both ends of a string.
pub fn trimWhitespace(str: []const u8) []const u8 {
    return std.mem.trim(u8, str, " \t\n\r");
}

/// Splits a string by a delimiter, returning an array of slices.
/// Caller owns the returned slice array (but not the string data).
pub fn splitLines(allocator: Allocator, text: []const u8) ![]const []const u8 {
    var lines = std.ArrayListUnmanaged([]const u8).empty;
    errdefer lines.deinit(allocator);

    var iter = std.mem.splitScalar(u8, text, '\n');
    while (iter.next()) |line| {
        const trimmed = trimWhitespace(line);
        if (trimmed.len > 0) {
            try lines.append(allocator, trimmed);
        }
    }

    return try lines.toOwnedSlice(allocator);
}

/// Checks if the whole text contains any of the given patterns, ignoring the case of A to Z.
/// An empty pattern matches nothing.
pub fn containsAnyPattern(text: []const u8, patterns: []const []const u8) bool {
    for (patterns) |pattern| {
        if (pattern.len > 0 and std.ascii.indexOfIgnoreCase(text, pattern) != null) {
            return true;
        }
    }
    return false;
}

/// Words that exclude a commit when its subject holds one.
/// They are ordinary words, so in a body they rarely say anything about the commit itself.
const subject_exclude_words = [_][]const u8{
    "wip",
    "fixup",
    "squash",
    "typo",
};

/// What `git commit --fixup` and `--squash` write before the subject of the commit they mend.
const autosquash_prefixes = [_][]const u8{
    "fixup! ",
    "squash! ",
};

/// Markers that exclude a commit wherever they stand in its message.
const skip_markers = [_][]const u8{
    "[skip changelog]",
    "[skip ci]",
};

/// Checks if a commit's subject indicates it should be excluded.
/// For its body, use `hasSkipMarker`.
pub fn shouldExcludeByMessage(subject: []const u8) bool {
    return containsAnyPattern(subject, &subject_exclude_words) or hasSkipMarker(subject);
}

/// Checks if the type of a subject, without its scope and `!`, excludes the commit.
/// A word inside a longer type does not: `swipe: …` and `Squash migrations: …` are real work.
pub fn isExcludedTypeName(type_name: []const u8) bool {
    for (autosquash_prefixes) |prefix| {
        if (std.ascii.startsWithIgnoreCase(type_name, prefix)) return true;
    }
    const trimmed = trimWhitespace(type_name);
    for (subject_exclude_words) |word| {
        if (std.ascii.eqlIgnoreCase(trimmed, word)) return true;
    }
    return false;
}

/// Checks if a text holds a marker that excludes its commit.
pub fn hasSkipMarker(text: []const u8) bool {
    return containsAnyPattern(text, &skip_markers);
}

/// Checks if a commit is a merge commit based on message prefix.
pub fn isMergeCommit(message: []const u8) bool {
    return std.mem.startsWith(u8, message, "Merge ") or
        std.mem.startsWith(u8, message, "Merge:");
}

// Tests
test "CommitType.fromString parses valid types" {
    try std.testing.expectEqual(CommitType.feat, CommitType.fromString("feat"));
    try std.testing.expectEqual(CommitType.fix, CommitType.fromString("fix"));
    try std.testing.expectEqual(CommitType.@"test", CommitType.fromString("test"));
    try std.testing.expectEqual(CommitType.unknown, CommitType.fromString("invalid"));
}

test "CommitType.isExcludedByDefault returns correct values" {
    try std.testing.expect(CommitType.chore.isExcludedByDefault());
    try std.testing.expect(CommitType.@"test".isExcludedByDefault());
    try std.testing.expect(CommitType.ci.isExcludedByDefault());
    try std.testing.expect(CommitType.build.isExcludedByDefault());
    try std.testing.expect(!CommitType.feat.isExcludedByDefault());
    try std.testing.expect(!CommitType.fix.isExcludedByDefault());
}

test "Stats tracks inclusions and exclusions" {
    var stats = Stats{};
    defer stats.deinit(std.testing.allocator);

    stats.recordInclusion();
    stats.recordInclusion();
    try stats.recordExclusion(std.testing.allocator, .chore);
    try stats.recordExclusion(std.testing.allocator, .chore);
    try stats.recordExclusion(std.testing.allocator, .@"test");

    try std.testing.expectEqual(@as(usize, 2), stats.included);
    try std.testing.expectEqual(@as(usize, 3), stats.excluded);
    try std.testing.expectEqual(@as(usize, 2), stats.excluded_by_type.get("Chore").?);
    try std.testing.expectEqual(@as(usize, 1), stats.excluded_by_type.get("Tests").?);
}

test "ChangelogEntry lifecycle" {
    var entry = try ChangelogEntry.init(std.testing.allocator, "1.0.0", "2026-01-19");
    defer entry.deinit();

    const commit = Commit{
        .hash = "abc123def456",
        .short_hash = "abc123d",
        .commit_type = .feat,
        .scope = "ui",
        .description = "Add dark mode toggle",
        .body = null,
        .author = "developer",
        .date = "2026-01-19",
        .breaking = false,
        .issues = &[_][]const u8{"#123"},
    };

    try entry.addCommit(commit);

    try std.testing.expectEqual(@as(usize, 1), entry.stats.included);
    try std.testing.expect(entry.sections.contains("Added"));

    const section = entry.sections.get("Added").?;
    try std.testing.expectEqual(@as(usize, 1), section.commits.items.len);
    try std.testing.expectEqualStrings("Add dark mode toggle", section.commits.items[0].description);
}

test "extractIssues finds issue references" {
    const issues = try extractIssues(std.testing.allocator, "Fix bug #123 and #456");
    defer {
        for (issues) |issue| {
            std.testing.allocator.free(issue);
        }
        std.testing.allocator.free(issues);
    }

    try std.testing.expectEqual(@as(usize, 2), issues.len);
    try std.testing.expectEqualStrings("#123", issues[0]);
    try std.testing.expectEqualStrings("#456", issues[1]);
}

test "extractIssues handles no issues" {
    const issues = try extractIssues(std.testing.allocator, "No issues here");
    defer std.testing.allocator.free(issues);

    try std.testing.expectEqual(@as(usize, 0), issues.len);
}

test "extractIssues ignores invalid patterns" {
    const issues = try extractIssues(std.testing.allocator, "# not an issue #abc #");
    defer std.testing.allocator.free(issues);

    try std.testing.expectEqual(@as(usize, 0), issues.len);
}

test "splitLines splits and trims" {
    const text = "line1\n  line2  \n\nline3\n";
    const lines = try splitLines(std.testing.allocator, text);
    defer std.testing.allocator.free(lines);

    try std.testing.expectEqual(@as(usize, 3), lines.len);
    try std.testing.expectEqualStrings("line1", lines[0]);
    try std.testing.expectEqualStrings("line2", lines[1]);
    try std.testing.expectEqualStrings("line3", lines[2]);
}

test "shouldExcludeByMessage detects exclude patterns" {
    try std.testing.expect(shouldExcludeByMessage("WIP: working on feature"));
    try std.testing.expect(shouldExcludeByMessage("fixup! previous commit"));
    try std.testing.expect(shouldExcludeByMessage("fix typo in readme"));
    try std.testing.expect(shouldExcludeByMessage("chore: update [skip changelog]"));
    try std.testing.expect(!shouldExcludeByMessage("feat: add new feature"));
}

test "isMergeCommit detects merge commits" {
    try std.testing.expect(isMergeCommit("Merge branch 'feature' into main"));
    try std.testing.expect(isMergeCommit("Merge pull request #123"));
    try std.testing.expect(!isMergeCommit("feat: merge two lists"));
}
