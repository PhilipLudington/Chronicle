# Chronicle

A changelog generator for projects using [Conventional Commits](https://www.conventionalcommits.org/). Written in Zig with zero external dependencies.

## Features

- Parses conventional commit messages (`feat:`, `fix:`, `docs:`, etc.)
- Outputs [Keep a Changelog](https://keepachangelog.com/) format
- Multiple output formats: Markdown, JSON, GitHub Releases
- Configurable via `chronicle.toml`
- Filters noise commits (refactor, docs, chore, test, ci, build, merge commits)
- Lists breaking changes whatever their type (`!` suffix or `BREAKING CHANGE:` footer)
- Commit grouping by scope
- Highlights generation for notable changes
- Monorepo support: a changelog for one package

## Installation

### Build from source

Requires [Zig 0.15+](https://ziglang.org/download/) and git 2.30 or newer:

```bash
git clone https://github.com/PhilipLudington/Chronicle.git
cd Chronicle
zig build -Doptimize=ReleaseFast
# Binary is at ./zig-out/bin/chronicle
```

### Add to PATH

```bash
sudo cp ./zig-out/bin/chronicle /usr/local/bin/
```

## Quick Start

```bash
# Initialize configuration file
chronicle init

# Preview unreleased changes
chronicle preview

# Generate changelog for the latest tag
chronicle generate

# Preview without writing to file
chronicle generate --dry-run

# Generate for a specific version
chronicle generate --version-tag v1.0.0

# Regenerate full changelog from all tags
chronicle generate --full
```

## Usage

```
chronicle <COMMAND> [OPTIONS]

COMMANDS:
    generate    Generate changelog from commits (default)
    init        Create default chronicle.toml configuration file
    lint        Validate commit messages against conventional format
    preview     Show unreleased changes since last tag

GLOBAL OPTIONS:
    -h, --help          Print help information
    -V, --version       Print version information
    -q, --quiet         Suppress informational messages
    -c, --config <PATH> Use custom config file (default: chronicle.toml)

GENERATE OPTIONS:
    --version-tag <TAG>  Version for the changelog entry
    --from <TAG>         Start of commit range (exclusive)
    --to <TAG>           End of commit range (default: latest tag)
    -o, --output <PATH>  Output file (default: CHANGELOG.md, or CHANGELOG.json for json;
                         github prints to stdout)
    -f, --format <FMT>   Output format: markdown, json, github
    --dry-run            Print to stdout instead of writing to file
    --full               Regenerate full changelog from all tags, in any format

ADVANCED OPTIONS:
    --group              Group commits by scope within sections
    --highlights         Generate highlights section for notable changes
    --package <NAME>     Only the commits of one package, such as core for feat(core): ...
                         (generate only; default output: CHANGELOG-<NAME>.md or .json)
    --all-packages       Not available yet: use --package, once for each package
    --fetch-prs          Fetch PR descriptions from GitHub (requires gh CLI)
```

`generate` does not write through a link in the repository that leads outside it, or into its `.git`
folder. It stops with an error instead, whether the path is the default or comes from `--output`.

A command that fails, for example because git is missing or cannot read the repository, prints an error
and exits with code 1. A repository with no tags is not a failure: `generate` says so and exits with
code 0.

## Output Formats

| Format | Written to, without `--output` | An existing file | With `--full` |
|--------|--------------------------------|------------------|---------------|
| `markdown` | `CHANGELOG.md` | The new version is added above the older ones; `--full` replaces the file | Every version |
| `json` | `CHANGELOG.json` | Replaced | One object with a `versions` list |
| `github` | The screen | With `--output`, replaced | Every version, each under a heading |

With `--package core`, the files are `CHANGELOG-core.md` and `CHANGELOG-core.json` instead
([Monorepo Support](#monorepo-support)).

`--dry-run` prints any format to the screen and writes nothing. No setting in `chronicle.toml` changes
where the output goes.

### Markdown (default)

Standard [Keep a Changelog](https://keepachangelog.com/) format:

```bash
chronicle generate --dry-run
```

```markdown
## [v1.0.0] - 2024-01-15

### Added

- Add user authentication ([`abc1234`](https://github.com/user/repo/commit/abc1234))
- Add password reset flow ([`def5678`](https://github.com/user/repo/commit/def5678))

### Fixed

- Fix login timeout issue ([`ghi9012`](https://github.com/user/repo/commit/ghi9012))
```

### JSON

Structured output for programmatic consumption:

```bash
chronicle generate --dry-run --format json
```

```json
{
  "version": "v1.0.0",
  "date": "2024-01-15",
  "sections": [
    {
      "name": "Added",
      "commits": [
        {
          "hash": "abc1234...",
          "type": "feat",
          "scope": null,
          "description": "Add user authentication",
          "breaking": false
        }
      ]
    }
  ],
  "stats": {
    "included": 5,
    "excluded": 3,
    "excluded_breakdown": {
      "merge": 1,
      "chore": 2
    }
  }
}
```

`excluded_breakdown` says why commits were left out. A commit left out for its type counts under that type,
such as `chore`; the others count under `merge`, `pattern` (words such as `wip`, skip markers and
`exclude_patterns`) or `scope`. Each commit counts once, under the first that applies: merge, pattern,
scope, type. A reason with no commits is not printed. With `--package`, every commit that is not the
package's counts under `package`, which comes before the others.

With `--full`, the output is one object that lists every version, newest first. Each item has the shape
above, with its own `stats` and the date of its tag's commit:

```json
{
  "versions": [
    { "version": "v1.0.0", "date": "2024-01-15", "sections": [...], "stats": {...} },
    { "version": "v0.9.0", "date": "2023-12-01", "sections": [...], "stats": {...} }
  ]
}
```

In every format, `--full` starts each version at the next lower version number, and plain `generate` starts
it at the nearest earlier tag in its history. After a pre-release or a release from another branch, the two
can list different commits for one version.

Without `--dry-run`, JSON goes to `CHANGELOG.json`, which then holds only the new output. So
`generate --format json` replaces a file that `--full` wrote with one version, in the first shape above. Run
`--full` again to get every version back.

### GitHub Releases

Format suitable for GitHub release notes:

```bash
chronicle generate --dry-run --format github
```

```markdown
## Features

* Add user authentication ([abc1234](https://github.com/user/repo/commit/abc1234)) by @username

**Full Changelog**: https://github.com/user/repo/compare/v0.9.0...v1.0.0
```

The notes are printed to the screen, and written to a file only when `--output` names one. With `--full`,
every version is printed, newest first, under a heading such as `# v1.0.0 - 2024-01-15`. A version with
nothing to list says `_No significant changes in this release._`.

## Configuration

Create a `chronicle.toml` file in your project root:

```bash
chronicle init
```

### Example Configuration

```toml
[repository]
url = "https://github.com/your-username/your-repo"

[filter]
# Include commit types that are excluded by default
# A breaking change, such as refactor!: ..., is listed whatever its type
include_refactor = false
include_docs = false
include_chore = false
include_test = false
include_ci = false
include_build = false
include_merge_commits = false

# Exclude specific scopes
exclude_scopes = ["internal", "deps"]

# Exclude by pattern (case-insensitive substring match in the description and the body)
# Always excluded: wip, fixup, squash and typo in the subject line, but not in a breaking change's description;
# [skip changelog] and [skip ci] anywhere in the message
exclude_patterns = ["experiment", "temp"]

[format]
show_hashes = true
hash_length = 7
show_authors = false
show_breaking = true
show_scope = true
link_commits = true
link_issues = true

[sections]
# Customize section names
feat = "Added"
fix = "Fixed"
perf = "Performance"
```

## Conventional Commits

Chronicle expects commits to follow the [Conventional Commits](https://www.conventionalcommits.org/) specification:

```
<type>[(scope)][!]: <description>

[body]

[footer]
```

### Supported Types

| Type | Section | Included by default |
|------|---------|---------------------|
| `feat` | Added | Yes |
| `fix` | Fixed | Yes |
| `perf` | Performance | Yes |
| `refactor` | Changed | No |
| `docs` | Documentation | No |
| `deprecate` | Deprecated | Yes |
| `remove` | Removed | Yes |
| `security` | Security | Yes |
| `chore` | - | No |
| `test` | - | No |
| `ci` | - | No |
| `build` | - | No |

A commit with any other type, or with none, is listed under Other. One with no message at all is listed
there as `(no message)`.

A breaking change is listed whatever its type, even when the setting for that type is `false`. Mark one with `!`,
as in `chore!: drop Node 16`, or with a line in the body that starts with `BREAKING CHANGE:`. Markdown marks it
`**BREAKING**` under its type's section, which is Chore, Tests, CI or Build for the last four types above. The
GitHub format lists it under Breaking Changes. The words `wip`, `fixup`, `squash` and `typo` in its description do
not leave it out. As its type they do, as in `wip!: …`, and so does a subject that starts with `fixup! ` or
`squash! `. The other rules still leave one out too: the exclude patterns, the skip markers, `exclude_scopes`, and
the rule for merge commits.

### Examples

```bash
feat: add user authentication
feat(auth): add OAuth2 support
fix(parser): handle empty input gracefully
feat!: change API response format  # Breaking change
```

### Lint Commit Messages

Validate that commits follow the conventional format:

```bash
chronicle lint
# Or specify a range
chronicle lint --from v1.0.0 --to HEAD
```

## Advanced Features

### Commit Grouping

Group commits by scope within sections:

```bash
chronicle generate --group
```

### Highlights

Generate a highlights section for notable changes:

```bash
chronicle generate --highlights
```

### Monorepo Support

Generate the changelog of one package in a repository that holds several:

```bash
chronicle generate --package core
```

This writes `CHANGELOG-core.md`, or `CHANGELOG-core.json` with `--format json`. GitHub notes go to the screen.
`--output` names another file. A package name that holds anything but letters, digits, `.`, `_` and `-` needs it.

**Which commits are the package's.** The scope tells. These all belong to `core`, and the last one to `cli` too:
`feat(core): …`, `feat(Core): …`, `feat(core/utils): …`, `feat(core,cli): …`. A commit with no scope belongs to
no package, so it is left out. When no commit in the range belongs to the package, Chronicle writes nothing,
lists the package names it found, and exits with code 1. When the package's only commits are ones Chronicle
leaves out, such as `chore(core): …`, the entry says `_No significant changes in this release._`.

When scopes hold a path, name its start in `chronicle.toml`. Then `feat(packages/core): …` belongs to `core`,
and a scope without one of the prefixes belongs to no package:

```toml
[advanced.monorepo]
package_prefixes = ["packages/", "@org/"]
```

The other two settings of that section, `enabled` and `per_package_changelogs`, do nothing yet.

**Versions.** Chronicle does not know which package a tag such as `core-v2.0.0` belongs to. Name the versions:

```bash
chronicle generate --package core --version-tag core-v2.0.0 --from core-v1.0.0
```

`--full` goes through every tag, those of other packages included. A version with nothing of the package to list
says `_No significant changes in this release._`.

`--package` works only with `generate`, and not yet with `--full` together with `--group` or `--highlights`.
`--all-packages` is not available yet. Run `--package` once for each package instead.

## Claude Code Integration

Chronicle includes a Claude Code skill for AI-assisted changelog generation. The skill can:

- Enhance vague commit descriptions using git diffs
- Match the style of existing changelogs
- Suggest groupings for large releases
- Fall back to raw git when CLI is unavailable

### Install the Skill

Copy the skill to your Claude Code skills directory:

```bash
mkdir -p ~/.claude/skills/changelog
cp skill/SKILL.md ~/.claude/skills/changelog/
```

### Usage

Once installed, invoke the skill in Claude Code:

```
/changelog                # Generate changelog for latest release
/changelog v1.2.0         # Generate for specific version
/changelog --full         # Regenerate entire changelog
```

See `skill/SKILL.md` for the full skill definition.

## Development

```bash
# Build
zig build

# Run tests
zig build test

# Format code
zig fmt src/

# Build with debug logging
zig build -Dlog=true

# Release build
zig build -Doptimize=ReleaseFast
```

## License

MIT
