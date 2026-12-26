# The JSON output counts left-out commits by reason (2026-12-23)

**Decided by:** Philip, 2026-12-23 · **Status:** Decided
**Led to:** Bug CH-ERJK, DESIGN.md § Output Formats

## What prompted it
`generate --format json` always said that no commits were left out. While Bug CH-ERJK was being reviewed, the
documents turned out to disagree about what the JSON should say. DESIGN.md and one example in the skill
showed an `excluded_breakdown`, a count for each kind of left-out commit. README.md and the skill's other
example did not. No document said where a merge commit, or one with `[skip ci]`, would count.

## What we weighed
- **A breakdown by reason** — chosen. It says why each commit is missing from the changelog.
- **Only the totals, `included` and `excluded`** — recommended to Philip, who did not take it. It is the
  smallest change, but a reader cannot tell why commits are missing.
- **A breakdown by commit type** — simple names, but a feature left out by `[skip changelog]` would count
  under `feat`, which hides the reason.

## What we decided, and why
The JSON's `stats` holds `included`, `excluded` and `excluded_breakdown`. A commit left out for its type
counts under that type, such as `chore`, `test` or `ci`. The others count under one of three names:
- `merge`: a merge commit.
- `pattern`: a plain word such as `wip`, a skip marker such as `[skip ci]`, or one of the user's own patterns.
- `scope`: a scope named in `exclude_scopes`.

Some details were filled in while building:
- A commit with two reasons counts once, under the first that Chronicle checks: merge, pattern, scope, then
  type. So `chore: tidy [skip ci]` counts under `pattern`, and the numbers add up to `excluded`.
- The names are printed in that same order, and a reason with no commits is not printed.

## What it does not settle
- The terminal's own lines, and the Markdown and GitHub formats, print no breakdown.
- `generate --full` prints Markdown whatever format is asked for (Bug CH-TTJS).
