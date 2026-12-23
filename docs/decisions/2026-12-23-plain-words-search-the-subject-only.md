# The plain exclude words search only a commit's subject line (2026-12-23)

**Decided by:** Philip, 2026-12-23 · **Status:** Decided
**Led to:** Bug CH-7S32, Bug CH-A556, DESIGN.md § Filtering

## What prompted it
Chronicle leaves out a commit whose message holds `wip`, `fixup`, `squash`, `typo`, `[skip changelog]`
or `[skip ci]`. It searched the subject line and only the first 256 characters of the body, the text
under the subject. Bug CH-7S32 asked for that limit to go, because `[skip changelog]` at the end of a
long body did nothing. With the limit gone for every word, a real feature would vanish because its
description mentions a typo, or a swipe, which contains `wip`. Only the excluded count would show it.

## What we weighed
Where the four plain words search:
- **The subject line only** — chosen. No commit disappears over a word in its description. Some commits
  that were hidden are now listed.
- **The whole message** — one simple rule, but more real commits would disappear without a word.
- **The subject and the first 256 characters of the body, as before** — nothing changes, but the
  cut-off is arbitrary.

What an empty entry in `exclude_patterns` does. It used to hide every commit, because empty text is
found in any message:
- **Ignore it** — chosen.
- **Stop with an error that names the setting.**
- **Leave it as it was.**

## What we decided, and why
`wip`, `fixup`, `squash` and `typo` search the subject line only. They are ordinary words, so in a
description they rarely say anything about the commit itself. `[skip changelog]`, `[skip ci]` and the
user's own patterns are written on purpose, so they search the whole message, however long. An empty
entry in `exclude_patterns` is ignored, and the other entries still work.

## What it does not settle
- Part of a word still counts in a subject line, so `feat: add swipe gestures` is left out.
- The scope before the colon is searched only for `[skip changelog]` and `[skip ci]`. The plain words and
  the user's own patterns skip it, as before. The user's patterns skip the type too.
- Bug CH-A556 settled the type for the plain words: a commit is left out when its type is exactly one of
  them (`wip: …`), or when its subject starts with `fixup! ` or `squash! ` (`fixup! feat: …`). A longer
  type that holds one, such as `swipe: …` or `Squash migrations: …`, stays listed, because it is real work.
- `amend! …`, which `git commit --fixup=amend:<commit>` writes, stays listed. It is not among the words.
