# A commit with no message is listed as "(no message)" (2026-12-23)

**Decided by:** Philip, 2026-12-23 · **Status:** Decided
**Led to:** Bug CH-5ABH, DESIGN.md § Conventional Commit Parsing

## What prompted it
Git can save a commit with no message at all. One such commit stopped every Chronicle command that read it
with an error. Bug CH-5ABH fixes that, but no document said what the changelog should then show. With no
rule, it would hold a line with a commit hash and no words.

## What we weighed
- **List it under "Other" with the words `(no message)` and its hash** — chosen. Nothing is hidden. The
  cost is a line in the published changelog that says little.
- **Leave it out, and count it as excluded** — recommended to Philip, who did not take it. A reader learns
  nothing from the line, but only a count would show that a commit was left out.
- **List it under "Other" with only its hash** — needs no rule, but the line looks like a mistake.

## What we decided, and why
Chronicle lists the commit under "Other" as `(no message)`, in `preview`, in every format of `generate`, and
in `generate --full`, so that no commit disappears from the changelog. The hash follows the rule of each
output. Markdown shows it unless `show_hashes` is off, GitHub and JSON always do, and `preview` never does.

Chronicle adds the words when it prints. They are not part of the commit, so a pattern in
`exclude_patterns` does not match them.

## What it does not settle
- `lint` still counts such a commit as invalid.
- The skill may still suggest better words from the commit's changes, as it does for any vague
  description.
