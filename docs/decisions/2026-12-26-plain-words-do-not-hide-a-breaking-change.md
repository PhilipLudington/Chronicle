# A plain word in its description does not hide a breaking change (2026-12-26)

**Decided by:** Philip, 2026-12-26 · **Status:** Decided
**Follows:** 2026-12-25-always-list-a-breaking-change.md, 2026-12-23-plain-words-search-the-subject-only.md
**Led to:** Bug CH-EWNC, DESIGN.md § Filtering

## What prompted it
Chronicle leaves out a commit with `wip`, `fixup`, `squash` or `typo` in its subject line, also as part of a word.
So `feat!: remove swipe gestures` was left out, because "swipe" holds "wip". The day before, Philip had decided
that a breaking change is always listed, whatever its type. That record left the four words open.

## What we weighed
Should one of the four words still hide a breaking change?
- **No, list it** — chosen. Commits that mark unfinished work stay hidden.
- **Yes, keep hiding it** — only the count of left-out commits would show it.

## What we decided, and why
Philip chose "No, list it". The words no longer hide a breaking change by standing in its description, whether `!`
or a line in the body marks it as breaking. Readers need to know about breaking changes most, and an ordinary word
says little about the commit.

These still hide one:
- a type that is one of the words, such as `wip!: …`
- a subject that starts with `fixup! ` or `squash! `, which git writes for a commit that mends another
- `[skip changelog]`, `[skip ci]`, and a project's own exclude patterns, even one equal to a plain word

## What it does not settle
- An ordinary commit is still hidden by part of a word: `feat: add swipe gestures` is left out.
- A scope in `exclude_scopes`, being a merge commit, and with `--package` being another package's commit also hide
  a breaking change. That was the Builder's choice, not Philip's.
