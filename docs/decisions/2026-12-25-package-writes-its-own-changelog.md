# `--package` lists one package's commits, in a changelog of its own (2026-12-25)

**Decided by:** Philip, 2026-12-25, except where a line below says otherwise · **Status:** Decided
**Follows:** 2026-12-23-count-excluded-commits-by-reason.md, 2026-12-25-json-goes-to-its-own-file.md
**Led to:** Bug CH-9EBH, Bug CH-QXGD, README.md § Monorepo Support, DESIGN.md § Packages

## What prompted it
A monorepo is one repository that holds several packages. Chronicle takes a commit's package from its scope,
so `feat(core): …` belongs to `core`. `--package` and `--all-packages` were accepted and did nothing. Fixing
that raised questions no document answered: what a package's changelog is, and which commits belong in it.

## What we weighed
Philip chose the recommended option each time. The others are what he turned down.
- **How much to build now** — `--package` only, and an error for `--all-packages`. Not: both at once, which
  needs several more decisions.
- **Where the output goes without `-o`** — `CHANGELOG-core.md` or `CHANGELOG-core.json`; GitHub notes go to the
  screen. Not: the screen for all. Not: `CHANGELOG.md`, where two packages would mix, and where `--full` would
  replace the whole project's changelog with one package's.
- **A commit with no package** — left out. Not: listed for every package.
- **Counting** — other commits count as excluded, under a new reason, `package`. Not: counting only the
  package's own commits, which hides how many others there were.
- **No commit of the package** — an error that lists the packages found, nothing written, exit code 1. Not:
  exit code 0. Not: an empty entry, which makes a typing mistake look like a result.
- **Which scopes are `core`** — `core`, `Core`, `core/utils`, and `core,cli`, which belongs to both. Not: only
  the exact text.
- **Tags such as `core-v2.0.0`** — not understood yet. The user names the versions with `--version-tag` and
  `--from`. Not: choosing them automatically now.

## What we decided, and why
A package's changelog is a document of its own, so it never damages the project's. The reason `package` is
checked before the others, so the numbers add up to every commit in the range. A name with anything but
letters, digits, `.`, `_` and `-` needs `-o`, so no name can lead the file out of the folder.

Philip also agreed that only `generate` takes `--package`, that a missing name is an error, and that
`--package` with `--full` and `--group` or `--highlights` is refused until Bug CH-JR5Z is fixed.

**The session building the fix chose these, not Philip:**
- A name is written in small letters everywhere, so `--package Core` and `--package core` give one file, one
  title and one `package` value.
- A new Markdown file is titled `# Changelog: core`. With `-o`, a new version goes above the older ones in the
  named file, as without `--package`. Version headings do not name the package.
- A commit that another rule leaves out, such as `chore(core): …`, is still a commit of the package. A version
  with only such commits says that it has no significant changes; it is no error.
- With `--full`, a version without the package's commits still appears. The error comes only when no version
  has any.
- In `core, cli` and `core,`, spaces and empty parts are ignored. With `package_prefixes`, each part needs its
  own prefix: `packages/core,cli` belongs to `core` only.
- The name is needed to be plain only when it becomes a file name, so not with `--dry-run` or GitHub notes.
- The settings `enabled` and `per_package_changelogs` go on doing nothing. `package_prefixes` works.

## What it does not settle
- Everything about `--all-packages` (Bug CH-QXGD).
- `--full` goes through every tag, other packages' tags included.
- Capital letters outside A to Z are not matched to small ones.
