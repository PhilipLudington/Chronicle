const std = @import("std");
const Allocator = std.mem.Allocator;

const changelog = @import("changelog.zig");
const Commit = changelog.Commit;

/// Configuration for monorepo support.
pub const MonorepoConfig = struct {
    /// Whether monorepo mode is enabled.
    enabled: bool = false,
    /// Prefixes that indicate a package scope (e.g., "packages/", "@org/").
    package_prefixes: []const []const u8 = &.{},
    /// Generate per-package changelogs.
    per_package_changelogs: bool = false,
    /// Strip prefix from package name in output.
    strip_prefix: bool = true,
};

/// Monorepo management engine for package detection and filtering.
pub const MonorepoManager = struct {
    allocator: Allocator,
    config: MonorepoConfig,

    const Self = @This();

    pub fn init(allocator: Allocator, config: MonorepoConfig) Self {
        return .{
            .allocator = allocator,
            .config = config,
        };
    }

    /// Extracts the package name from one name in a commit's scope (`packages` reads a whole scope).
    /// Returns null if the name is empty or doesn't match any package prefix.
    pub fn extractPackage(self: *const Self, scope: ?[]const u8) ?[]const u8 {
        const s = scope orelse return null;

        for (self.config.package_prefixes) |prefix| {
            if (std.ascii.startsWithIgnoreCase(s, prefix)) {
                // The name ends at the first / after the prefix, or with the scope.
                const end = std.mem.indexOfScalarPos(u8, s, prefix.len, '/') orelse s.len;
                if (end == prefix.len) return null;
                return if (self.config.strip_prefix) s[prefix.len..end] else s[0..end];
            }
        }

        // Check if scope itself looks like a package name without prefix
        // (e.g., just "cli" or "core" in a monorepo)
        if (self.config.package_prefixes.len == 0) {
            // If no prefixes defined, treat any scope as a potential package
            const end = std.mem.indexOfScalar(u8, s, '/') orelse s.len;
            return if (end == 0) null else s[0..end];
        }

        return null;
    }

    /// Lists the packages a commit's scope names: one, or several with commas between them.
    /// The names are slices of `scope`, in the letter case it has.
    pub fn packages(self: *const Self, scope: ?[]const u8) PackageIterator {
        return .{ .manager = self, .parts = std.mem.splitScalar(u8, scope orelse "", ',') };
    }

    /// Gets all unique packages from a list of commits, in small letters and sorted.
    /// Caller owns the returned slice and each name in it.
    pub fn getPackages(self: *const Self, commits: []const Commit) ![]const []const u8 {
        var names = PackageNames{};
        defer names.deinit(self.allocator);
        try names.addCommits(self, commits);
        return names.toOwnedSorted(self.allocator);
    }

    /// Filters commits to only include those belonging to a specific package.
    /// Returns a slice of commits (references to original commits, not cloned).
    /// Caller owns the returned slice array but not the commit data.
    pub fn filterByPackage(self: *const Self, commits: []const Commit, package: []const u8) ![]const Commit {
        var filtered = std.ArrayListUnmanaged(Commit).empty;
        errdefer filtered.deinit(self.allocator);

        for (commits) |commit| {
            if (self.scopeBelongsToPackage(commit.scope, package)) {
                try filtered.append(self.allocator, commit);
            }
        }

        return try filtered.toOwnedSlice(self.allocator);
    }

    /// Filters commits to exclude those belonging to any known package.
    /// This returns commits that are "shared" across all packages.
    /// Returns a slice of commits (references to original commits, not cloned).
    pub fn filterSharedCommits(self: *const Self, commits: []const Commit) ![]const Commit {
        var shared = std.ArrayListUnmanaged(Commit).empty;
        errdefer shared.deinit(self.allocator);

        for (commits) |commit| {
            var names = self.packages(commit.scope);
            if (names.next() == null) {
                try shared.append(self.allocator, commit);
            }
        }

        return try shared.toOwnedSlice(self.allocator);
    }

    /// Checks if a scope belongs to a specific package, in any letter case.
    pub fn scopeBelongsToPackage(self: *const Self, scope: ?[]const u8, package: []const u8) bool {
        var names = self.packages(scope);
        while (names.next()) |name| {
            if (std.ascii.eqlIgnoreCase(name, package)) return true;
        }
        return false;
    }
};

/// The packages one scope names. See `MonorepoManager.packages`.
pub const PackageIterator = struct {
    manager: *const MonorepoManager,
    parts: std.mem.SplitIterator(u8, .scalar),

    pub fn next(self: *PackageIterator) ?[]const u8 {
        while (self.parts.next()) |part| {
            if (self.manager.extractPackage(std.mem.trim(u8, part, " \t"))) |name| return name;
        }
        return null;
    }
};

/// The one package a changelog is for.
pub const PackageFilter = struct {
    manager: MonorepoManager,
    name: []const u8,

    pub fn contains(self: *const PackageFilter, commit: Commit) bool {
        return self.manager.scopeBelongsToPackage(commit.scope, self.name);
    }
};

/// Collects the packages that commits name, each once and in small letters.
pub const PackageNames = struct {
    names: std.StringHashMapUnmanaged(void) = .{},

    pub fn deinit(self: *PackageNames, allocator: Allocator) void {
        var iter = self.names.keyIterator();
        while (iter.next()) |name| allocator.free(name.*);
        self.names.deinit(allocator);
        self.* = undefined;
    }

    pub fn addCommits(self: *PackageNames, manager: *const MonorepoManager, commits: []const Commit) !void {
        const allocator = manager.allocator;
        for (commits) |commit| {
            var iter = manager.packages(commit.scope);
            while (iter.next()) |name| {
                const lower = try std.ascii.allocLowerString(allocator, name);
                errdefer allocator.free(lower);
                const gop = try self.names.getOrPut(allocator, lower);
                if (gop.found_existing) allocator.free(lower);
            }
        }
    }

    /// Moves the names out, sorted. Caller owns the returned slice and each name in it.
    fn toOwnedSorted(self: *PackageNames, allocator: Allocator) ![][]const u8 {
        const sorted = try allocator.alloc([]const u8, self.names.count());
        var iter = self.names.keyIterator();
        for (sorted) |*name| name.* = iter.next().?.*;
        self.names.clearRetainingCapacity();
        std.mem.sort([]const u8, sorted, {}, lessThan);
        return sorted;
    }

    fn lessThan(_: void, a: []const u8, b: []const u8) bool {
        return std.mem.lessThan(u8, a, b);
    }
};

/// Most package names an error lists, and most characters it prints of each.
const max_listed_names = 20;
const max_name_characters = 60;

/// The error for a package that no commit belongs to, with the names in `found`, which it empties.
/// `where` says which commits were read. Caller owns the returned string.
pub fn notFoundMessage(allocator: Allocator, package: []const u8, where: []const u8, found: *PackageNames) ![]u8 {
    const names = try found.toOwnedSorted(allocator);
    defer {
        for (names) |name| allocator.free(name);
        allocator.free(names);
    }

    var message = std.ArrayListUnmanaged(u8).empty;
    errdefer message.deinit(allocator);
    for ([_][]const u8{ "Error: No commit in ", where, " belongs to package " }) |part| try message.appendSlice(allocator, part);
    try appendPrintable(allocator, &message, package);
    try message.appendSlice(allocator, ", so nothing was written. ");
    if (names.len == 0) {
        try message.appendSlice(allocator, "No commit names a package.\n");
        return message.toOwnedSlice(allocator);
    }

    try message.appendSlice(allocator, "Packages found: ");
    const listed = @min(names.len, max_listed_names);
    for (names[0..listed], 0..) |name, i| {
        if (i > 0) try message.appendSlice(allocator, ", ");
        try appendPrintable(allocator, &message, name);
    }
    if (names.len > listed) {
        var buf: [48]u8 = undefined;
        try message.appendSlice(allocator, std.fmt.bufPrint(&buf, " and {d} more", .{names.len - listed}) catch " and more");
    }
    try message.appendSlice(allocator, ".\n");
    return message.toOwnedSlice(allocator);
}

/// Appends a name that a commit's author chose. A `?` stands in for each character that could steer the
/// terminal or turn the text around, and for each byte that is no UTF-8.
fn appendPrintable(allocator: Allocator, output: *std.ArrayListUnmanaged(u8), name: []const u8) !void {
    var rest = name;
    var character_count: usize = 0;
    while (rest.len > 0) : (character_count += 1) {
        if (character_count == max_name_characters) return output.appendSlice(allocator, "...");
        const len = printableLength(rest);
        try output.appendSlice(allocator, if (len) |n| rest[0..n] else "?");
        rest = rest[len orelse unprintableLength(rest) ..];
    }
}

/// The length in bytes of the first character of `text`, or null when it must not be printed.
fn printableLength(text: []const u8) ?usize {
    const character = decodeFirst(text) orelse return null;
    return switch (character) {
        0...0x1f, 0x7f...0x9f => null, // control characters
        0x061c, 0x200e, 0x200f, 0x2028...0x202e, 0x2066...0x2069 => null, // text direction and line ends
        else => std.unicode.utf8CodepointSequenceLength(character) catch null,
    };
}

/// The length in bytes of the character that one `?` stands in for.
fn unprintableLength(text: []const u8) usize {
    const character = decodeFirst(text) orelse return 1;
    return std.unicode.utf8CodepointSequenceLength(character) catch 1;
}

/// Returns the first character of `text`, or null when it does not start with valid UTF-8.
fn decodeFirst(text: []const u8) ?u21 {
    const len = std.unicode.utf8ByteSequenceLength(text[0]) catch return null;
    if (len > text.len) return null;
    return std.unicode.utf8Decode(text[0..len]) catch null;
}

/// Tells whether a package's name can be part of a file name on every system, and lead to no other folder.
pub fn isPlainFileName(package: []const u8) bool {
    for (package) |char| switch (char) {
        'a'...'z', 'A'...'Z', '0'...'9', '.', '_', '-' => {},
        else => return false,
    };
    return package.len > 0;
}

/// Formats a package name for display (e.g., as a section header).
pub fn formatPackageName(package: []const u8) []const u8 {
    // For now, just return as-is
    // Could be enhanced to title-case or add formatting
    return package;
}

// Tests

test "MonorepoManager extracts package from scope with prefix" {
    const allocator = std.testing.allocator;

    const prefixes = [_][]const u8{"packages/"};

    var manager = MonorepoManager.init(allocator, .{
        .enabled = true,
        .package_prefixes = &prefixes,
        .strip_prefix = true,
    });

    // Should extract "cli" from "packages/cli"
    try std.testing.expectEqualStrings("cli", manager.extractPackage("packages/cli").?);

    // Should extract "core" from "packages/core/utils"
    try std.testing.expectEqualStrings("core", manager.extractPackage("packages/core/utils").?);

    // Should return null for non-matching scope
    try std.testing.expect(manager.extractPackage("ui") == null);

    // Should return null for null scope
    try std.testing.expect(manager.extractPackage(null) == null);
}

test "MonorepoManager extracts package without stripping prefix" {
    const allocator = std.testing.allocator;

    const prefixes = [_][]const u8{"@org/"};

    var manager = MonorepoManager.init(allocator, .{
        .enabled = true,
        .package_prefixes = &prefixes,
        .strip_prefix = false,
    });

    // Should keep prefix when strip_prefix is false
    try std.testing.expectEqualStrings("@org/cli", manager.extractPackage("@org/cli").?);
}

test "MonorepoManager filters commits by package" {
    const allocator = std.testing.allocator;

    const prefixes = [_][]const u8{"packages/"};

    var manager = MonorepoManager.init(allocator, .{
        .enabled = true,
        .package_prefixes = &prefixes,
    });

    const commits = [_]Commit{
        makeTestCommit("packages/cli", "add command"),
        makeTestCommit("packages/core", "add util"),
        makeTestCommit("packages/cli", "fix bug"),
        makeTestCommit("ui", "update style"),
    };

    const filtered = try manager.filterByPackage(&commits, "cli");
    defer allocator.free(filtered);

    try std.testing.expectEqual(@as(usize, 2), filtered.len);
}

test "MonorepoManager gets all packages" {
    const allocator = std.testing.allocator;

    const prefixes = [_][]const u8{"packages/"};

    var manager = MonorepoManager.init(allocator, .{
        .enabled = true,
        .package_prefixes = &prefixes,
    });

    const commits = [_]Commit{
        makeTestCommit("packages/cli", "add command"),
        makeTestCommit("packages/core", "add util"),
        makeTestCommit("packages/cli", "fix bug"),
        makeTestCommit("ui", "update style"),
    };

    const packages = try manager.getPackages(&commits);
    defer {
        for (packages) |pkg| {
            allocator.free(pkg);
        }
        allocator.free(packages);
    }

    try std.testing.expectEqual(@as(usize, 2), packages.len);

    // Check that both packages are present
    var has_cli = false;
    var has_core = false;
    for (packages) |pkg| {
        if (std.mem.eql(u8, pkg, "cli")) has_cli = true;
        if (std.mem.eql(u8, pkg, "core")) has_core = true;
    }
    try std.testing.expect(has_cli);
    try std.testing.expect(has_core);
}

test "MonorepoManager filters shared commits" {
    const allocator = std.testing.allocator;

    const prefixes = [_][]const u8{"packages/"};

    var manager = MonorepoManager.init(allocator, .{
        .enabled = true,
        .package_prefixes = &prefixes,
    });

    const commits = [_]Commit{
        makeTestCommit("packages/cli", "add command"),
        makeTestCommit("packages/core", "add util"),
        makeTestCommit("ui", "update style"),
        makeTestCommit(null, "general change"),
    };

    const shared = try manager.filterSharedCommits(&commits);
    defer allocator.free(shared);

    // Should get "ui" and null-scoped commits
    try std.testing.expectEqual(@as(usize, 2), shared.len);
}

test "MonorepoManager gets each package once, sorted, in small letters" {
    const allocator = std.testing.allocator;
    const manager = MonorepoManager.init(allocator, .{});
    const commits = [_]Commit{ makeTestCommit("core, Cli", "a"), makeTestCommit("Core/utils", "b"), makeTestCommit(",/", "c") };

    const names = try manager.getPackages(&commits);
    defer {
        for (names) |name| allocator.free(name);
        allocator.free(names);
    }
    try std.testing.expectEqual(@as(usize, 2), names.len);
    try std.testing.expectEqualStrings("cli", names[0]);
    try std.testing.expectEqualStrings("core", names[1]);

    const shared = try manager.filterSharedCommits(&commits);
    defer allocator.free(shared);
    try std.testing.expectEqual(@as(usize, 1), shared.len);
}

test "notFoundMessage prints a question mark for each byte that is no UTF-8" {
    const allocator = std.testing.allocator;
    const manager = MonorepoManager.init(allocator, .{});
    var found = PackageNames{};
    defer found.deinit(allocator);
    try found.addCommits(&manager, &.{ makeTestCommit("a\xffb", "a"), makeTestCommit("b\xe2\x82", "b") });

    const message = try notFoundMessage(allocator, "x\x1b\r", "the range", &found);
    defer allocator.free(message);
    try std.testing.expectEqualStrings(
        "Error: No commit in the range belongs to package x??, so nothing was written. Packages found: a?b, b??.\n",
        message,
    );
}

fn makeTestCommit(scope: ?[]const u8, description: []const u8) Commit {
    return Commit{
        .hash = "abc123",
        .short_hash = "abc",
        .commit_type = .feat,
        .scope = scope,
        .description = description,
        .body = null,
        .author = "test",
        .date = "2026-01-19",
        .breaking = false,
        .issues = &.{},
    };
}
