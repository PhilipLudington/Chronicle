# A breaking change is listed whatever its type (2026-12-25)

**Decided by:** Philip, 2026-12-25 · **Status:** Decided
**Follows:** 2026-12-25-leave-out-refactor-and-docs-commits.md
**Led to:** Bug CH-EWNC, DESIGN.md § Filtering

## What prompted it
Chronicle leaves out commits of six types by default, such as `refactor:` and `chore:`. It did the same when such
a commit was marked as a breaking change, for example `refactor(api)!: remove the v1 endpoints`. Only the count of
left-out commits hinted at it. The earlier record left this question open.

## What we weighed
- **Always list it** — chosen. Readers need to know about breaking changes most.
- **Keep leaving it out** — the type alone decides, and authors must write `feat!:` or `fix!:` to have a breaking
  change listed.

## What we decided, and why
Philip was asked whether a breaking change should always be listed, whatever its type. He chose "Yes, always list
it". He was told that `[skip changelog]` and a project's own exclude patterns would still hide one. A setting such
as `include_chore = false`, written out, does not hide one either.

The rest was the Builder's choice, not Philip's: only the check of the type changes. So these also hide a breaking
change, as they hide any other commit:
- `[skip ci]`
- the words `wip`, `fixup`, `squash` and `typo` in the subject line
- a scope in `exclude_scopes`
- being a merge commit, or with `--package` another package's commit

## What it does not settle
- Whether the four words should hide a breaking change. Part of a word counts, so `feat!: remove swipe gestures`
  is left out, because "swipe" holds "wip".
- Whether Markdown should have a "Breaking Changes" section, as DESIGN.md's example shows. The program lists a
  breaking change under its type's section and marks it `**BREAKING**`.
