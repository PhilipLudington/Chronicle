# Commits typed `refactor:` and `docs:` stay out of the changelog by default (2026-12-25)

**Decided by:** Philip, 2026-12-25 · **Status:** Decided
**Led to:** Bug CH-8HQR, DESIGN.md § Filtering

## What prompted it
The program leaves out `refactor:` and `docs:` commits, and README.md says so. DESIGN.md did not name them
among the types left out, and its example settings said that `refactor:` commits are listed by default. The
`/changelog` skill, when the program is not installed, listed both. So the same commits gave a different
changelog depending on whether the program was there.

## What we weighed
- **Leave them out** — chosen. The program keeps its default, and the documents and the skill are corrected.
- **List both types by default** — this follows DESIGN.md's example for `refactor:`. It would have made
  changelogs longer.

## What we decided, and why
Philip chose "Leave them out". Nothing changes for someone who already uses the program. A project that
wants these commits listed sets `include_refactor = true` or `include_docs = true` in `chronicle.toml`; each
setting turns on one type. `refactor:` commits are then listed under "Changed" and `docs:` commits under
"Documentation".

## What it does not settle
- Whether a commit of a left-out type should be listed when it is marked as a breaking change, such as
  `refactor!: …`.
