# Chronicle Implementation Plan

A changelog generator with a Zig CLI core and Claude Code skill wrapper.

## Phase 1: Project Setup

- [x] CH-47MS Create build.zig with standard Zig 0.13+ configuration
- [x] CH-4ZX5 Create build.zig.zon with project metadata
- [x] CH-M6MU Set up source directory structure (src/, src/format/)
- [x] CH-5VMC Create main.zig entry point with CLI argument parsing skeleton
- [x] CH-572G Add .gitignore for Zig build artifacts (zig-out/, zig-cache/)

## Phase 2: Core Types and Data Structures

- [x] CH-GGGE Create changelog.zig with core types (Commit, CommitType enum, ChangelogEntry, Stats)
- [x] CH-YC4M Implement memory management patterns (allocators, arena allocation)
- [x] CH-V2J5 Add string utilities for commit parsing

## Phase 3: Git Integration

- [x] CH-CJXD Create git.zig module
- [x] CH-R5ZE Implement runCommand helper to shell out to git
- [x] CH-B6ZR Implement getTags() to list version tags sorted by version
- [x] CH-N8SJ Implement getCommits(from, to) to get commit range
- [x] CH-GF5Q Implement getLatestTag() for default version detection
- [x] CH-9MPQ Implement getPreviousTag(tag) for determining commit range
- [x] CH-3C8H Add git show wrapper for reading individual commits

## Phase 4: Conventional Commit Parser

- [x] CH-TGR5 Create parser.zig module
- [x] CH-EXJB Implement parseConventionalCommit() to extract type, scope, description, breaking flag
- [x] CH-R6EF Implement parseCommitType() to map prefixes to CommitType enum
- [x] CH-4JG2 Handle scope parsing (parentheses)
- [x] CH-S63B Handle breaking change indicator (!)
- [x] CH-33XN Extract issue references from commit messages (#123 patterns)
- [x] CH-9RQQ Parse commit body for BREAKING CHANGE footer

## Phase 5: Filtering Logic

- [x] CH-NNS6 Create filter.zig module
- [x] CH-NZAC Implement default exclusion rules (chore, test, ci, build, merge commits)
- [x] CH-AAQP Implement pattern-based exclusion (wip, fixup, squash, typo, [skip changelog])
- [x] CH-APG7 Implement scope-based exclusion
- [x] CH-9QW8 Implement shouldInclude() predicate combining all rules
- [x] CH-JX2A Track exclusion stats by category

## Phase 6: Markdown Output

- [x] CH-8JA7 Create format/markdown.zig module
- [x] CH-ERSA Implement section grouping (Added, Fixed, Changed, etc.)
- [x] CH-DNW4 Generate standard Keep-a-Changelog format
- [x] CH-3S9N Support commit hash linking
- [x] CH-93YV Support issue linking (#123 → GitHub URL)
- [x] CH-24HQ Handle empty sections gracefully

## Phase 7: Generate Command

- [x] CH-9SXC Wire up `chronicle generate` in main.zig
- [x] CH-6HKK Implement --dry-run (stdout output)
- [x] CH-YUWA Implement --version flag
- [x] CH-AN36 Implement --from and --to flags
- [x] CH-8E6Y Implement --output flag
- [x] CH-9DHS Implement file writing (prepend to existing CHANGELOG.md)
- [x] CH-4ST2 Add --quiet flag for suppressing info messages

## Phase 8: JSON Output Format

- [x] CH-PE3U Create format/json.zig module
- [x] CH-AEEY Output structured JSON matching design spec
- [x] CH-RM73 Include version, date, sections, stats
- [x] CH-ADJ7 Include commit metadata (hash, scope, author, issues)
- [x] CH-ZGFN Add --format json flag to generate command

## Phase 9: GitHub Releases Format

- [x] CH-A6JP Create format/github.zig module
- [x] CH-ATCG Generate GitHub-flavored markdown ("What's Changed" format)
- [x] CH-JQ9U Include PR/issue links
- [x] CH-DBUW Add "Full Changelog" comparison link
- [x] CH-QEXB Add --format github flag to generate command

## Phase 10: Configuration System

- [x] CH-VZQV Create config.zig module
- [x] CH-VC7V Implement TOML parser (minimal, for chronicle.toml subset)
- [x] CH-VA6S Load configuration from chronicle.toml if present
- [x] CH-P575 Support section name customization
- [x] CH-85YC Support filter configuration (include_refactor, include_docs, exclude_scopes, exclude_patterns)
- [x] CH-JQBU Support format options (show_hashes, hash_length, show_authors, link_commits, link_issues)
- [x] CH-ZH75 Implement --config flag for custom config path

## Phase 11: Additional CLI Commands

- [x] CH-KMDU Implement `chronicle init` - create default chronicle.toml
- [x] CH-8B9Y Implement `chronicle lint` - validate commit message format
- [x] CH-3VP2 Implement `chronicle preview` - show unreleased changes
- [x] CH-B474 Add --full flag for full changelog regeneration
- [x] CH-5AZF Implement --help with usage documentation

## Phase 12: Claude Code Skill (Basic)

- [x] CH-5EBD Create ~/.claude/skills/changelog.md skill file
- [x] CH-ZSGJ Implement CLI detection (which chronicle)
- [x] CH-PUJW Call chronicle generate --format json --dry-run
- [x] CH-A8RC Parse JSON output for structured data
- [x] CH-KSMZ Format basic output for user review

## Phase 13: Skill Enhancement Features

- [x] CH-ASP8 Read existing CHANGELOG.md to detect style
- [x] CH-48YW Read diffs for vague commit messages (git show)
- [x] CH-WPDY Enhance descriptions with context from diffs
- [x] CH-G2AK Match formatting style to existing changelog
- [x] CH-G7G9 Present draft with stats for user approval
- [x] CH-PH26 Handle user feedback and revisions
- [x] CH-XX9Z Write final output via Edit tool

## Phase 14: Skill Edge Cases

- [x] CH-4A7A Implement fallback to raw git when CLI unavailable
- [x] CH-QAVQ Handle non-conventional commit projects
- [x] CH-V5GY Handle ambiguous commits with user prompts
- [x] CH-8X6S Handle large releases (50+ commits) with grouping suggestions

## Phase 15: Advanced Features

- [x] CH-V3DC Implement related commit grouping (grouper.zig, --group flag)
- [x] CH-6CK2 Generate highlights section for major releases (highlights.zig, --highlights flag)
- [x] CH-GPBM Add monorepo support (monorepo.zig, --package/--all-packages flags)
- [x] CH-F9UG Fetch GitHub PR descriptions for enhanced context (github_api.zig, --fetch-prs flag)

## Phase 16: Testing and Polish

- [x] CH-HXAA Test CLI with various conventional commit formats
- [x] CH-HM6U Test edge cases (no tags, no commits, malformed commits)
- [x] CH-RAQZ Test all output formats
- [x] CH-947B Test configuration loading
- [x] CH-EPSB Add error messages for common failure cases
- [x] CH-3VTK Document usage in README.md

---

## Implementation Notes

**Dependencies:**
- Zig 0.13+ standard library only (no external dependencies)
- Shells out to `git` binary (no libgit2)
- Skill requires Chronicle CLI in PATH or falls back to raw git

**Key Design Decisions:**
- Arena allocator for per-request memory management
- Shell out to git rather than linking libgit2 for simplicity
- Minimal TOML parser (only parse what we need)
- JSON output designed for skill consumption

**File Structure:**
```
chronicle/
├── src/
│   ├── main.zig           # Entry point, CLI parsing
│   ├── git.zig            # Git operations
│   ├── parser.zig         # Conventional commit parser
│   ├── filter.zig         # Commit filtering logic
│   ├── changelog.zig      # Core data structures
│   ├── config.zig         # TOML config loading
│   ├── grouper.zig        # Commit grouping by scope (Phase 15)
│   ├── highlights.zig     # Highlight detection (Phase 15)
│   ├── monorepo.zig       # Package filtering (Phase 15)
│   ├── github_api.zig     # GitHub PR fetching (Phase 15)
│   └── format/
│       ├── markdown.zig   # Markdown output
│       ├── json.zig       # JSON output
│       └── github.zig     # GitHub releases format
├── build.zig
├── build.zig.zon
├── chronicle.toml         # Example config
└── README.md
```
