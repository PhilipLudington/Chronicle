# Chronicle Bugs
<!-- format: bug 1 -->

## [x] Bug CH-9V3R: README install steps clone a placeholder address that does not exist

**Status:** Fixed

**Reviewed:** 2026-12-23 cd3f1072 (gaps 0, Philip 0)

**System:** README install steps — `README.md` § Installation, Build from source

**Description:** `README.md` line 24 clones `https://github.com/your-username/chronicle.git`, a
placeholder that was never replaced, so the install steps fail at their first command. Change it to
`git clone https://github.com/PhilipLudington/Chronicle.git`, and line 25 to `cd Chronicle`. Leave
line 176 (`your-username/your-repo`) as it is: it is a configuration example. Reported by mail from
scratchpad, 2026-12-23 (`readme-clone-address`).

**Steps to reproduce:**
1. Open `README.md` § Installation, Build from source.
2. Run its first command, `git clone https://github.com/your-username/chronicle.git`.

**Expected:** The command clones this repository, and the following `cd` enters the folder it made.

**Actual:** The clone fails; the address returns 404 (checked 2026-12-23).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Fix:** `README.md:24` clones `https://github.com/PhilipLudington/Chronicle.git` and `README.md:25`
enters `Chronicle`, the folder that clone makes.

**Test:** none — documentation only; checked by running the two README lines in an empty folder.

---

## [x] Bug CH-FHGG: Chronicle's own changelog links every commit to a placeholder address

**Status:** Fixed

**Reviewed:** 2026-12-23 6dd3c85a (gaps 0, Philip 0)

**System:** repository config — `chronicle.toml` `[repository] url`

**Decided:** fixed now, not after the next release (Philip, 2026-12-23)

**Description:** `chronicle.toml` line 6 still holds the placeholder
`https://github.com/user/chronicle`, so the commit and issue links in this repository's generated
changelog point at a repository that does not exist. Set it to
`https://github.com/PhilipLudington/Chronicle`.

**Steps to reproduce:**
1. In a scratch clone, tag two commits: `git tag v0.0.1 HEAD~2`, then `git tag v0.0.2`.
2. Run `chronicle generate --dry-run`.

**Expected:** Commit links open the commit in `https://github.com/PhilipLudington/Chronicle`.

**Actual:** Commit links go to `https://github.com/user/chronicle/commit/…`, and that repository
returns 404 (checked 2026-12-23).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** /qa-review on fix/bug-ch-9v3r-readme-clone-address, 2026-12-23 — main loop; verified
by running the steps above.

**Fix:** `chronicle.toml:6` names `https://github.com/PhilipLudington/Chronicle`.

**Test:** `src/main_test.zig`

---

## [x] Bug CH-V35U: Chronicle does not build with Zig 0.16, though the README asks for 0.15 or newer

**Status:** Fixed

**Reviewed:** 2026-12-23 78fe7f3e (gaps 2, Philip 0)

**System:** build — `src/main.zig`, `build.zig`, `build.zig.zon`

**Decided:** fixed now, not after the next release (Philip, 2026-12-23)

**Description:** `README.md` line 21 says "Requires Zig 0.15+", but the source does not compile with
Zig 0.16.0. `src/main.zig:57` uses `std.heap.GeneralPurposeAllocator`, which 0.16 removed. The
compiler stops there, so later errors may be hidden behind it. `zig build test` still passes on 0.16,
because it does not compile that code, so the tests do not show the failure.

**Steps to reproduce:**
1. With Zig 0.16.0, run `zig build` in a fresh clone.

**Expected:** The build succeeds on every version `README.md` says is supported.

**Actual:** `src/main.zig:57:23: error: root source file struct 'heap' has no member named
'GeneralPurposeAllocator'`. The same tree builds with Zig 0.15.2 (both checked 2026-12-23).

**Verified by:** the steps to reproduce above, on Zig 0.15.2 and on 0.16.0 — answer key: **Expected**

**Supported versions:** the fix keeps 0.15 building and adds 0.16; the stated minimum does not move
(rule: CLAUDE.md § Project Overview, "Requires Zig 0.15+")

**Found by:** /ship-pr gates on fix/bug-ch-9v3r-readme-clone-address, 2026-12-23 — main loop;
verified by building `main` at 060fb2e.

**Fix:** `src/compat.zig` holds every file, child-process and clock call whose API differs between Zig
0.15 and 0.16, and the other files call it. `src/main.zig` picks the `main` each version expects, and
lists start from `.empty`, which both versions accept. `zig build test` now also runs the built program.

**Test:** `src/main_test.zig`

---

## [x] Bug CH-3BKZ: `generate --full` prints garbage dates in a Debug build

**Status:** Fixed

**Reviewed:** 2026-12-23 ce66dc43 (gaps 3, Philip 0)

**System:** full changelog — `src/main.zig` `runFullGenerate`

**Decided:** fixed now, not after the next release (Philip, 2026-12-23)

**Description:** `runFullGenerate` takes each version's date (`tag_date`, `src/main.zig:517`) as a
slice of the tag commit's text, and frees that commit before the date is used. A Debug build
overwrites freed memory, so the heading holds unreadable bytes. A ReleaseFast build reads the same
freed memory and is right only by luck. `runPreview` makes a similar mistake with `scope_buf`
(`src/main.zig:853`, `869`, `885`), a buffer read after its block has ended; no wrong output was seen
from it.

**`preview`:** fixed here as well, because the Description names it as the same mistake
(rule: this entry's Description)

**A scope too long for `preview`'s buffer:** shown whole; today one of 62 characters or more is left
out without a word (rule: DESIGN.md § Conventional Commit Parsing, "scope preserved"; code:
`src/main.zig:869`). A line of 512 bytes or more is shown whole too, where today it is missing
(rule: README.md § Usage, `preview`; code: `src/main.zig:872`)

**`containsAnyPattern`:** the third place that reads a buffer after its block has ended, so it is fixed
here too, with no change in what it matches (rule: this entry's Description; code:
`src/changelog.zig:546`)

**Steps to reproduce:**
1. Build with `zig build`, and tag two commits in a scratch clone.
2. Run `chronicle generate --full --dry-run`.

**Expected:** Each version heading shows the date of its tag's commit, e.g. `## [v0.0.2] - 2026-12-23`.

**Actual:** The heading's date is ten unreadable bytes (checked 2026-12-23 with Zig 0.15.2 and 0.16.0;
the 0.15.2 build of `main` at ce46359 does the same).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** the Builder on fix/bug-ch-v35u-zig-0-16, 2026-12-23, comparing the old and new builds'
output.

**Fix:** `runFullGenerate` in `src/main.zig` keeps the tag's commit until the changelog entry has copied
its date. `runPreview` prints its three sections through `writePreviewSection`, which needs no buffer.
`containsAnyPattern` in `src/changelog.zig` keeps its buffer for the whole function.

**Test:** `src/main_test.zig`. The date test is red without the fix only in Debug and ReleaseSafe builds.
For `containsAnyPattern`: none — the old code gave the right answer in every build, so no test can be red

---

## [x] Bug CH-7PWX: `generate` reports success when git cannot be run

**Status:** Fixed

**Reviewed:** 2026-12-23 e6e9cd84 (gaps 5, Philip 0)

**System:** git errors — `src/git.zig` `getTags`, `src/main.zig` `runCommand`

**Decided:** fixed now, not after the next release (Philip, 2026-12-23)

**Description:** `getTags` (`src/git.zig:128`) turns every `CommandFailed` into an empty list of tags,
including when git is not installed. `runCommand` (`src/main.zig:98`, `104`) then ignores the
`NoTagsFound` or `NoVersion` error that follows, so the program exits 0 having done nothing. A script or
CI job reads that as success.

**Plain `generate`:** fixed as `--full` is; `getLatestTag` has the same defect
(rule: this entry's title and its `NoVersion`; code: `src/git.zig:172`, `src/main.zig:108`)

**Git that starts and then fails:** an error too, as when it refuses a folder another user owns, because
the defect is "every `CommandFailed`" (rule: this entry's Description)

**A repository with no tags:** unchanged. `generate` says so and exits 0, because git ran and answered,
and the defect is "when git cannot be run" (rule: this entry's title; code: `src/main.zig:102`, `108`)

**Messages:** the two that exist, "Git not found…" when git cannot be started and "Git command failed…"
when it starts and fails (code: `src/main.zig:131`, `132`)

**`preview`, `lint` and `generate --version-tag`:** they stop at the first git call that fails, so no
"no tags found" line comes before the error (rule: this entry's Expected; code: `src/git.zig:172`, `199`)

**Steps to reproduce:**
1. In a repository with a tag, run `PATH=/nonexist <path to>/chronicle generate --full`.
2. Print the exit code.

**Expected:** An error saying git could not be run, and a non-zero exit code.

**Actual:** Exit code 0, and no changelog.

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** /qa-review on fix/bug-ch-v35u-zig-0-16, 2026-12-23 — code-reviewer; reviewer's evidence
(a probe; the old 0.15.2 build does the same), not re-read. Confirmed by the Builder, 2026-12-23.

**Fix:** `runCommand` in `src/git.zig` returns `GitNotFound` when git is not installed. `getTags` passes
every error on. `getLatestTag` and `getPreviousTag` share `nearestTag`, which returns "no tag" only
after git has confirmed it. `refExists` and `getCurrentBranch` take "no" only from git's exit code 1.
In `src/main.zig`, `lint` no longer hides a failed tag lookup, and `generate --full` prints a
placeholder date only for a tag that names no commit. `README.md` states the exit codes.

**Test:** `src/main_test.zig`

---

## [x] Bug CH-K27K: A tag named like a git option makes `generate` overwrite a file outside the repository

**Status:** Fixed

**Reviewed:** 2026-12-23 72075ec9 (gaps 2, Philip 0)

**System:** git arguments — `src/git.zig` `getCommits`, `showCommit`, `getCommitDiff`, `getPreviousTag`

**Decided:** fixed now, not after the next release (Philip, 2026-12-23)

**Description:** A tag name is passed to `git log` and `git show` (`src/git.zig:204`, `218`) in a place
where git still reads options. A tag named `--output=<path>` makes git write its log over that file, and
the repository's author chose the commit messages in it. `git clone` copies such a tag. `showCommit`
then panics, because git printed no commit. Putting `--end-of-options` before the revision, or refusing
a ref that starts with `-`, closes the hole.

**Hostile tag's entry:** the tag stays a version like any other and gets its heading, so the fix is
`--end-of-options`, not a refusal (rule: DESIGN.md line 62, `--full` covers "all tags")

**Empty git output:** `showCommit` returns `RefNotFound` when git prints no commit, whatever the tag
(a tag on an empty file reaches the same panic), and the heading's date is `YYYY-MM-DD`
(code: `src/git.zig:234`, `src/main.zig:518`)

**Steps to reproduce:**
1. In a scratch repository with one commit, run `git update-ref 'refs/tags/--output=/tmp/pwned' HEAD`.
2. Run `chronicle generate --full --dry-run`.

**Expected:** No file is written outside the repository, and the program does not panic.

**Actual:** `/tmp/pwned` holds the commit log, and the program panics at `src/git.zig:228` (exit 134).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** /qa-review on fix/bug-ch-v35u-zig-0-16, 2026-12-23 — security-checker; verified by running
the steps above with a scratch path.

**Fix:** every call in `src/git.zig` that takes a ref goes through `runOnRevision`, which puts
`--end-of-options` before it. `showCommit` checks for an empty result before it reads one. The
raw git fallback in `skill/SKILL.md` passes the option too. `README.md` now names git 2.30, the first
release whose `git rev-parse` accepts it.

**Test:** `src/main_test.zig`

---

## [x] Bug CH-FEH5: `generate` writes through a symlinked `CHANGELOG.md` to a file outside the repository

**Status:** Fixed

**Reviewed:** 2026-12-23 94a9813a (gaps 8, Philip 0)

**System:** changelog writing — `src/main.zig` `writeChangelog`, `runFullGenerate`

**Decided:** fixed now, not after the next release (Philip, 2026-12-23)

**Description:** The default output file is opened through symlinks (`src/main.zig:555`, `586`). A
repository that commits `CHANGELOG.md` as a link to a file elsewhere gets commit text written into that
file, and `--full` replaces the whole file. When the target is a shell start-up file, that text can run
as commands.

**The rule:** a path that goes through a link inside the repository must end inside the repository.
Otherwise the program writes nothing and exits 1.

**Link that stays inside the repository:** written through as today, because the defect is the write
"to a file outside the repository" (rule: this entry's title). The `.git` folder counts as outside: no
commit holds it, and git runs programs from it (builder's choice)

**File named with `--output`:** the same rule, because `CHANGELOG.md` is that option's default and
`-o CHANGELOG.md` names the same file (rule: README.md § Usage, `-o`). A link outside the repository,
such as `/dev/stdout`, is not the repository author's, so it is followed as today

**Parent folder that is a link:** the same rule, so `-o docs/CHANGELOG.md` is refused when the
repository's `docs` leads outside (rule: this entry's title)

**Link to a missing file:** the same rule: plain `generate` would create the file outside
(code: `src/main.zig:572`)

**Message:** one line that names the path, the reason and the way out, like the others in `handleError`
(code: `src/main.zig:123`)

**`chronicle init`:** `chronicle.toml` as a link to a missing file has the same hole, and gets the
answer any existing `chronicle.toml` gets, "already exists" (code: `src/main.zig:612`, `682`)

**The skill:** `skill/SKILL.md` writes `CHANGELOG.md` itself, so it makes the same check before it
reads or writes the file (code: `skill/SKILL.md` Steps 1 and 7)

**Where the check sits:** just before the file is read or written; the repository's author cannot swap
the link in between (builder's choice)

**Steps to reproduce:**
1. In a scratch repository with one tagged `feat:` commit, run
   `echo original > /tmp/victim && ln -s /tmp/victim CHANGELOG.md`.
2. Run `chronicle generate --full`, then `cat /tmp/victim`.

**Expected:** The program refuses to write, and `/tmp/victim` still reads `original`.

**Actual:** `/tmp/victim` holds the changelog, and `original` is gone.

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** /qa-review on fix/bug-ch-v35u-zig-0-16, 2026-12-23 — security-checker; verified by running
the steps above with a scratch path.

**Fix:** both `generate` commands take the output path from `checkedOutputPath` in `src/main.zig`. It
asks `src/output_path.zig` to follow the path one link at a time, and returns
`OutputOutsideRepository` when a link in the repository leads outside. `init` creates `chronicle.toml`
only when nothing has that name. `skill/SKILL.md` checks the link before it reads or writes the file.

**Test:** `src/main_test.zig`

---

## [x] Bug CH-7S32: Exclude patterns miss text past 256 characters, and patterns with capital letters

**Status:** Fixed

**Reviewed:** 2026-12-23 8aa57170 (gaps 4, Philip 2)

**Decided:** fixed now, not after the next release (Philip, 2026-12-23)

**System:** commit filter — `src/changelog.zig` `containsAnyPattern`

**Description:** `containsAnyPattern` looks at the first 256 bytes of a commit's description, and of its
body, so `[skip changelog]` at the end of a long body does nothing. It also turns the text into small
letters but not the pattern, so an `exclude_patterns` entry with a capital letter never matches. The
file `chronicle init` writes calls the match "case-insensitive".

**Where each pattern looks:** `wip`, `fixup`, `squash` and `typo` search the subject line only.
`[skip changelog]`, `[skip ci]` and the `exclude_patterns` entries search the whole message
(Philip, 2026-12-23)

**An empty entry in `exclude_patterns`:** ignored; the other entries still work (Philip, 2026-12-23)

**The type and scope of a subject:** searched only for the two skip markers, so `[skip ci] feat: …` is
left out. `feat(wip): …` stays listed, as today (code: `src/filter.zig:142`, `src/parser.zig:103`)

**Letters other than A to Z:** matched as written, as today; every other match here that ignores letter
case does the same (code: `src/filter.zig:173`, `src/changelog.zig:547`)

**The same fault in two more places:** `containsMajorFeatureKeyword` (`src/highlights.zig:137`) and
`findKeywordMatch` (`src/grouper.zig:181`) cut the text at 512 bytes and do not lower the keyword. They
are fixed here through one shared matcher. No setting reaches either of them today (builder's choice)

**Steps to reproduce:**
1. In a scratch repository, commit `feat: long body` with a body of 300 characters that ends in
   `[skip changelog]`, and commit `feat: capital Zebra pattern`.
2. Write `chronicle.toml` with `[filter]` and `exclude_patterns = ["Zebra"]`.
3. Run `chronicle preview`.

**Expected:** Neither commit is listed.

**Actual:** Both are listed (checked 2026-12-23 with Zig 0.16.0).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** the Builder on fix/bug-ch-3bkz-full-dates, 2026-12-23, by running the steps above.

**Fix:** `containsAnyPattern` in `src/changelog.zig` searches the whole text, ignores the letter case of
both sides, and skips an empty pattern. `src/highlights.zig` and `src/grouper.zig` now call it.
`matchesExclusionPattern` in `src/filter.zig` searches a body only for the two skip markers and the
user's patterns. `parseRawCommit` in `src/parser.zig` notes a skip marker anywhere in the subject.
`README.md`, `DESIGN.md`, `chronicle.toml` and `skill/SKILL.md` say where each looks.

**Test:** `src/main_test.zig`, `src/highlights.zig`, `src/grouper.zig`

---

## [x] Bug CH-5ABH: One commit with an empty message makes every command that reads it fail

**Status:** Fixed

**Reviewed:** 2026-12-23 37b3ae25 (gaps 3, Philip 1)

**Decided:** fixed now, not after the next release (Philip, 2026-12-23)

**System:** git log parsing — `src/git.zig` `parseCommits`, `parseCommitRecord`

**Description:** `parseCommits` trims the NUL bytes from the end of each commit's record. They are also the
separators between its fields, so a commit with no message loses its subject field, and
`parseCommitRecord` returns `ParseError`. The whole command then stops, whatever the other commits hold.
`showCommit` uses the same parser.

**What `preview` and `generate` show for it:** the commit is listed under "Other" with the words
`(no message)` and its hash, in every format and in `generate --full` (Philip, 2026-12-23)

**Its hash:** shown where that output shows hashes: not in `preview`, and not when `show_hashes` is off
(code: `src/main.zig` `writePreviewSection`, `src/format/markdown.zig` `appendCommit`)

**Exclude patterns:** match the commit's own text, never the words Chronicle adds
(rule: README.md § Configuration, "match in the description and the body")

**How records are told apart:** by count. Every record is the same six fields, each ended by one NUL, so
an empty field anywhere (author name, subject, body) is just an empty field. Git prints no NUL inside a
field, so no commit text can be taken for a separator (builder's choice)

**A tag on a commit with no message:** `generate --full` shows that commit's date
(rule: Bug CH-3BKZ, **Expected**). A tag on a file or a tree keeps the placeholder date, a small file
with NUL bytes in it included, which today is read as a commit; a git that fails is still an error
(code: `src/main.zig` `runFullGenerate`; rule: README.md § Usage)

**`lint`:** counts the commit as invalid, and prints its line in the usual form with nothing between the
parentheses: `INVALID: 5168b31 ()` (code: `src/parser.zig` "parseConventionalCommit returns null for
invalid format", `src/main.zig` `runLint`)

**Steps to reproduce:**
1. In a scratch repository with one tagged commit, run
   `git commit --allow-empty --allow-empty-message -m ''`.
2. Run `chronicle preview`, then `chronicle lint`.

**Expected:** Both commands read the commit as one with no message, and `preview` lists the others.

**Actual:** Both print "Error: Failed to parse git output." and exit 1 (checked 2026-12-23 with Zig
0.16.0).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** /qa-review on fix/bug-ch-3bkz-full-dates, 2026-12-23 — code-reviewer; verified by running
the steps above.

**Fix:** `parseCommits` in `src/git.zig` finds the end of a record by counting its six fields, and
`getCommits` and `showCommit` ask git for the same format. `showCommit` asks for the commit a tag names,
so a tagged file is never read as one. `Commit.displayDescription` in `src/changelog.zig` holds the words
`(no message)`, and `preview` and every format print from it. `DESIGN.md`, `README.md` and
`skill/SKILL.md` say how such a commit is listed.

**Test:** `src/main_test.zig`

---

## [x] Bug CH-A556: A `fixup!` or `squash!` commit is listed when its subject has a type

**Status:** Fixed

**Reviewed:** 2026-12-23 83c6a79a (gaps 4, Philip 0)

**Decided:** fixed now, not after the next release (Philip, 2026-12-23)

**System:** commit filter — `src/filter.zig` `matchesExclusionPattern`, `src/parser.zig`
`parseConventionalCommit`

**Description:** `git commit --fixup` writes `fixup! ` before the subject of the commit it mends. When that
subject has a type, as in `fixup! feat: add export`, the parser takes `fixup! feat` as the type, and the
filter searches only the text after the colon. The commit is listed under "Other". `squash! …` and
`wip: …` do the same.

**Which subjects are left out:** those whose type is one of the four plain words and nothing else, with or
without a scope or `!` (`wip: …`, `WIP(ui): …`), and those that start with `fixup! ` or `squash! `, however
many of these are stacked. `typo: …` is one of them, because the four words are one list
(rule: `docs/decisions/2026-12-23-plain-words-search-the-subject-only.md` § What we decided)

**Which stay listed, as today:** a plain word in the scope, inside a longer type or sentence before the
colon, or as part of a type: `feat(wip): …`, `Squash migrations: …`, `Fix typo in README: …`, `swipe: …`
(rule: DESIGN.md § Filtering, the plain words are searched "after the type and scope")

**`amend! …`:** stays listed, as today, with a type or without one; `amend` is not among the four words
(rule: DESIGN.md § Filtering)

**`lint`:** prints what it prints today for these subjects (code: `src/main.zig` `runLint`)

**Steps to reproduce:**
1. In a scratch repository, commit `fixup! feat: add export`, `squash! fix: mend import` and
   `wip: half a page`.
2. Run `chronicle preview`.

**Expected:** None of the three is listed.

**Actual:** All three are listed under "Other" (checked 2026-12-23 with Zig 0.16.0).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** the Builder on Bug CH-7S32, 2026-12-23, by running the steps above.

**Fix:** `parseConventionalCommit` in `src/parser.zig` also returns the type as written.
`isExcludedTypeName` in `src/changelog.zig` says whether that type is one of the four plain words, or starts
with `fixup! ` or `squash! `, and `matchesExclusionPattern` in `src/filter.zig` leaves such a commit out.
`DESIGN.md`, `skill/SKILL.md` and the decision record say so.

**Test:** `src/main_test.zig`

---

## [x] Bug CH-ERJK: The JSON output always says that no commits were excluded

**Status:** Fixed

**Reviewed:** 2026-12-25 0b34aa8a (gaps 5, Philip 1)

**Decided:** fixed now, not after the next release (Philip, 2026-12-23)

**System:** changelog stats — `src/main.zig` `runGenerate`, `src/changelog.zig` `ChangelogEntry`

**Description:** `runGenerate` counts the excluded commits in a `FilterStats` of its own and never passes the
count to the changelog entry. The JSON formatter prints the entry's count, which stays 0. DESIGN.md's
example also has an `excluded_breakdown`, which the JSON does not print.

**One count:** the JSON prints the numbers the filter counted, the same ones the terminal line prints, and
the entry's own second count goes away (builder's choice). So the two agree for every reason a commit is
left out, and when every commit is. The filter gives each commit one reason, so a commit is counted once,
a merge commit included (code: `src/filter.zig` `shouldInclude`)

**Other outputs:** `preview` already prints the filter's count, and the Markdown and GitHub formats print
none (code: `src/main.zig` `runPreview`)

**`total`:** not printed. Only `skill/SKILL.md` shows it, and its two examples drop it
(rule: DESIGN.md § Output Formats; README.md § JSON)

**`excluded_breakdown`:** the JSON prints it, and it counts by reason. A commit left out for its type counts
under that type, such as `chore`. The others count under `merge`, `pattern` or `scope`; the plain words, the
skip markers and the user's patterns are all `pattern` (Philip, 2026-12-23)

**A commit with two reasons:** counts once, under the first one the filter checks: merge, pattern, scope,
type. So the numbers add up to `excluded` (code: `src/filter.zig` `shouldInclude`)

**Names and order:** a type is spelled as the JSON's own `type` field spells it. The keys come in the order
the filter checks, then the types in the order of `CommitType`. A reason with no commits is not printed, and
the breakdown is `{}` when nothing was left out (builder's choice)

**Steps to reproduce:**
1. In a scratch repository, commit `feat: one`, `chore: two` and `docs: three`, and tag the last commit.
2. Run `chronicle generate --dry-run --format json`.

**Expected:** `"stats"` has `"included": 1` and `"excluded": 2`.

**Actual:** `"excluded": 0`, while the same run prints "Included 1 commits, excluded 2" (checked
2026-12-23 with Zig 0.16.0).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** /qa-review on plan-review/bug-ch-7s32, 2026-12-23 — code-reviewer; verified by running
the steps above.

**Fix:** `runGenerate` in `src/main.zig` hands the filter's `FilterStats` to `formatEntry` in
`src/format/json.zig`, which prints the counts and the breakdown. The second count in `src/changelog.zig`
is gone. `DESIGN.md`, `README.md` and `skill/SKILL.md` show the same three fields and say how a commit with
two reasons counts.

**Test:** `src/main_test.zig`

---

## [x] Bug CH-TTJS: `generate --full` ignores `--format` and always prints Markdown

**Status:** Fixed

**Reviewed:** 2026-12-25 27290ea8 (gaps 8, Philip 3)

**Decided:** fixed now, not after the next release (Philip, 2026-12-25)

**System:** full changelog — `src/main.zig` `runFullGenerate`

**Description:** `runFullGenerate` calls the Markdown formatter whatever `--format` says, and prints no
warning. DESIGN.md § 2 "Run Chronicle CLI" tells the skill to run `--format json` together with `--full`.

**JSON for every version:** one object that holds a list, `{"versions": [ … ]}`. Each item is what
`generate --format json` prints for one version, newest first, with its own `stats` (Philip, 2026-12-25)

**Where JSON goes:** without `-o` and `--dry-run`, to `CHANGELOG.json`, with and without `--full`. The file
holds only the new output, and `CHANGELOG.md` is not touched (Philip, 2026-12-25)

**Where the GitHub format goes:** to the screen, and to a file only when `-o` names one (builder's choice;
Philip was not asked again)

**GitHub format for every version:** newest first, each under its own heading, such as
`# v1.1.0 - 2026-12-25`. A version with nothing to list says `_No significant changes in this release._`
(Philip, 2026-12-25)

**`-o` with JSON or the GitHub format:** the named file is replaced, so a JSON file is valid (builder's choice)

**Markdown:** every byte and every behavior stays, `-o` included (rule:
`docs/decisions/2026-12-25-json-goes-to-its-own-file.md`)

**Tags that are skipped or have no date:** as today, in every format (code: `src/main.zig` `runFullGenerate`)

**A link that leads outside the repository:** refused for `CHANGELOG.json` too (rule: README.md § Usage)

**`--group` and `--highlights`:** not part of this bug (Bug CH-JR5Z)

**Steps to reproduce:**
1. In a scratch repository, commit `feat: one` and tag it `v1.0.0`.
2. Run `chronicle generate --full --dry-run --format json`.

**Expected:** JSON, as `--format json` asks.

**Actual:** A Markdown changelog that starts with `# Changelog` (checked 2026-12-23 with Zig 0.16.0).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** the Builder on Bug CH-ERJK, 2026-12-23, by running the steps above.

**Fix:** `runGenerate` and `runFullGenerate` in `src/main.zig` both format a version through `formatEntry`,
which goes by `--format`, and `Args.outputPath` says where each format goes. `src/format/github.zig` can put a
heading above a version. `README.md`, `DESIGN.md`, `skill/SKILL.md` and the `--help` text say what each format
does with `--full`.

**Test:** `src/main_test.zig`

---

## [x] Bug CH-9EBH: `--package` and `--all-packages` do nothing

**Status:** Fixed

**Reviewed:** 2026-12-25 961c4189 (gaps 19, Philip 8)

**Decided:** fixed now, not after the next release (Philip, 2026-12-25)

**System:** monorepo filtering — `src/main.zig` argument parsing, `src/monorepo.zig`

**Description:** `src/main.zig` reads both options into `args.package` and `args.all_packages`, and nothing
uses them. No command calls `src/monorepo.zig`'s filtering. README.md § Monorepo Support says `--package`
filters commits to one package.

**How much now:** `--package` works. `--all-packages` is an error that says it is not available yet, whatever
else is given, and Bug CH-QXGD keeps it (Philip, 2026-12-25)

**Where it writes:** without `-o`, to `CHANGELOG-<name>.md` or `CHANGELOG-<name>.json`; GitHub notes go to the
screen. A name with anything but letters, digits, `.`, `_` and `-` is an error that asks for `-o` (Philip,
2026-12-25). With `--dry-run` or GitHub notes no file name is needed, so any name will do (builder's choice)

**With `-o`:** the named file, where Markdown adds the new version above the older ones (builder's choice)

**A commit with no package:** left out (Philip, 2026-12-25)

**Counting:** every commit that is not the package's counts as excluded under `package`, a reason checked before
the others (Philip, 2026-12-25)

**No commit of the package in the range:** an error that lists the package names found, nothing written, exit
code 1 (Philip, 2026-12-25). With `--full`, only when no version has one. A commit that another rule leaves
out, such as `chore(core): …`, still counts as the package's, so a version with only such commits says that it
has no significant changes (builder's choices)

**The list of names in that error:** sorted, at most 20 names, each cut at 60 characters, with control
characters shown as `?` (builder's choice)

**Which scopes are `core`:** `core`, `Core`, `core/utils`, and `core,cli`, which belongs to both packages
(Philip, 2026-12-25). Spaces and empty parts around the commas are ignored. With `package_prefixes`, each part
needs its own prefix. A prefix also matches in any letter case (builder's choices)

**Letter case of the name:** `--package Core` and `--package core` give one file, one title and one `package`
value, in small letters (builder's choice)

**Package tags such as `core-v2.0.0`:** not in this change. README.md says to name them with `--version-tag` and
`--from`, and that `--full` goes through every tag (Philip, 2026-12-25)

**Refused with an error:** `--package` with `preview`, `lint` or `init`; with no name; with `--full` and `--group`
or `--highlights`, until Bug CH-JR5Z is fixed (Philip, 2026-12-25). An empty name, and one that starts with `-`,
count as no name (builder's choice)

**What names the package:** the JSON's `package` field, and the title `# Changelog: core` of a new Markdown file.
Version headings stay as they are (builder's choice)

**With `--full`:** a version without the package's commits still appears (builder's choice)

**The settings `enabled` and `per_package_changelogs`:** they go on doing nothing, and README.md says so
(builder's choice)

**Without the two options:** every byte of output stays (rule: README.md § Output Formats)

**Steps to reproduce:**
1. In a scratch repository, commit `feat(core): one` and `feat(cli): two`, and tag the last commit.
2. Run `chronicle generate --dry-run --package core`.

**Expected:** Only the `core` commit is listed.

**Actual:** Both commits are listed.

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** the Builder on Bug CH-ERJK, 2026-12-23, by running the steps above.

**Fix:** `applyPackageArgs` in `src/main.zig` checks the options and names the package's file. The filter
(`src/filter.zig`) asks `src/monorepo.zig` whether a commit belongs to the package before any other rule, and
counts one that does not under `package`. `README.md`, `DESIGN.md`, `skill/SKILL.md` and the `--help` text say
what `--package` does.

**Test:** `src/main_test.zig`, `src/monorepo.zig`

---

## [x] Bug CH-8HQR: `refactor:` and `docs:` commits are left out, though DESIGN.md says they are listed

**Status:** Fixed

**Reviewed:** 2026-12-25 eacc6ef4 (gaps 3, Philip 0)

**Decided:** fixed now, not after the next release. The program keeps leaving both types out by default, and
the documents change to say so (Philip, 2026-12-25)

**System:** commit filter defaults — `src/filter.zig` `FilterConfig`, `isExcludedType`

**Description:** The program leaves out `refactor:` and `docs:` commits unless `include_refactor` or
`include_docs` is set. README.md § Supported Types says so too. DESIGN.md § Filtering does not name them
among the types left out by default, and its example settings say `include_refactor` is on by default.
`skill/SKILL.md` lists both types when the program is not installed. The comment in `chronicle.toml`, the
same comment in the file `chronicle init` writes, and README.md § Features name only chore, test, ci and
build.

**Behavior:** the program does not change. `refactor:` and `docs:` commits are left out by default, and
`include_refactor` and `include_docs` each turn one type on (Philip, 2026-12-25)

**Section names:** when their setting is on, `refactor:` commits are listed under "Changed" and `docs:`
commits under "Documentation" (code: `src/changelog.zig` `CommitType`)

**The skill without the program:** for these two types it does what the program does. It leaves both out and
counts them in `excluded_breakdown` under `refactor` and `docs` (rule:
`docs/decisions/2026-12-23-count-excluded-commits-by-reason.md`). One difference is Bug CH-P7AS: the program
takes `refactor: Merge the parsers` for a merge commit, and the skill does not.

**The two settings, without the program:** the skill reads `include_refactor` and `include_docs` from
`chronicle.toml` and lists a type whose setting is `true` (rule:
`docs/decisions/2026-12-25-leave-out-refactor-and-docs-commits.md`)

**A commit with no type that changes only documents:** not part of this bug. The skill goes on listing it
under "Documentation" (rule: README.md § Supported Types, a commit with no type is listed)

**A second list of the types:** `CommitType.isExcludedByDefault` in `src/changelog.zig` lacks both types, and
only its own test calls it. It goes away (builder's choice)

**Steps to reproduce:**
1. In a scratch repository, commit `feat: one` and tag it, then commit `refactor: two`.
2. Run `chronicle preview`.
3. Compare its last line with DESIGN.md § Filtering and § Configuration, README.md § Supported Types,
   `skill/SKILL.md` § Step F4, `chronicle.toml` and the file `chronicle init` writes.

**Expected:** "Total: 1 commits (0 included, 1 excluded)", and every document says that `refactor:` and
`docs:` commits are left out by default.

**Actual:** The program prints that line (checked 2026-12-25 with Zig 0.16.0). Of the documents, only
README.md § Supported Types agrees with it.

**Verified by:** the steps to reproduce above — answer key: Philip's decision,
`docs/decisions/2026-12-25-leave-out-refactor-and-docs-commits.md`

**Found by:** the Builder on Bug CH-ERJK, 2026-12-25, by running the steps above.

**Fix:** DESIGN.md, README.md § Features, `skill/SKILL.md`, `chronicle.toml` and the file that `chronicle init`
writes (`src/main.zig`) say that both types are left out by default. The skill reads the two settings when the
program is not installed. `CommitType.isExcludedByDefault` is gone, so `src/filter.zig` holds the only list.

**Test:** `src/main_test.zig`

---

## [x] Bug CH-EWNC: A breaking change is left out of the changelog when its type is

**Status:** Fixed

**Reviewed:** 2026-12-25 c758933d (gaps 5, Philip 0)

**Decided:** fixed now, not after the next release. A breaking change is always listed (Philip, 2026-12-25)

**System:** breaking changes — `src/filter.zig` `shouldInclude`, `isExcludedType`

**Description:** The filter looks at a commit's type and never at its breaking mark. So `refactor!: …` or
`chore!: …` is left out like any other commit of its type, and only the count of left-out commits hints at it.
README.md § Features says Chronicle detects breaking changes, and DESIGN.md gives them a section. No document
says what happens to a breaking commit of a left-out type. `skill/SKILL.md` § Step F4 does as the program does,
so it changes with it.

**Behavior:** a breaking change is listed whatever its type, and whatever the setting for that type says.
`[skip changelog]` and the user's own patterns still hide one (Philip, 2026-12-25)

**The four plain words:** `wip`, `fixup`, `squash` and `typo` in the description do not hide one, so
`feat!: remove swipe gestures` is listed. A commit whose type is one of them (`wip!: …`), or whose subject starts
with `fixup! ` or `squash! `, stays hidden (Philip, 2026-12-26)

**What else still hides one:** `[skip ci]`, `exclude_scopes`, being a merge commit, and with `--package` another
package's commit (rule: DESIGN.md § Filtering)

**Which commits are breaking:** those the program already marks, by `!` or by a footer in the body
(code: `src/parser.zig` `parseRawCommit`, `hasBreakingChangeFooter`)

**Where it is listed:** under its type's section, such as "Changed" or "Chore", marked `**BREAKING**` in Markdown
and `"breaking": true` in JSON. The GitHub format puts it under "Breaking Changes"
(code: `src/changelog.zig` `addCommit`, `src/format/github.zig` `appendBreakingChanges`)

**The skill without the program:** it lists the same commits, and knows the same footers as the program
(builder's choice)

**Steps to reproduce:**
1. In a scratch repository, commit `feat: one` and tag it, then commit `refactor(api)!: remove the v1 endpoints`.
2. Run `chronicle preview`.

**Expected:** The breaking change is listed.

**Actual:** "Total: 1 commits (0 included, 1 excluded)" (checked 2026-12-25 with Zig 0.16.0).

**Verified by:** the steps to reproduce above — answer key: Philip's decision

**Found by:** the Builder on Bug CH-8HQR, 2026-12-25, by running the steps above.

**Fix:** `shouldInclude` in `src/filter.zig` checks the type only of a commit that is not breaking, and
`matchesExclusionPattern` searches only such a commit's description for the four words. `src/parser.zig` also marks
a subject that starts with `fixup! ` or `squash! ` and has no type, so it stays hidden. The formats, the counts, `preview`, `--full` and `--package` all follow from it. README.md, DESIGN.md, `skill/SKILL.md` and the
comments in `chronicle.toml` and in the file `chronicle init` writes say so. The skill's command in Step F5 now
finds the same footers as the program.

**Test:** `src/main_test.zig`

---

## [ ] Bug CH-85R9: Without the program, the skill ignores most settings in `chronicle.toml`

**Status:** Open

**Deferred:** after the next release — it needs a project with its own settings and no program installed

**System:** skill without the program — `skill/SKILL.md` § Fallback: Raw Git Mode

**Description:** When the program is not installed, `skill/SKILL.md` § Step F4 reads only `include_refactor` and
`include_docs`. It never reads the other `include_…` settings, `exclude_scopes` or `exclude_patterns`, and its
list of reasons for `excluded_breakdown` has no `scope`. So it can list commits that the program leaves out.

**Steps to reproduce:**
1. In a scratch repository, write `exclude_scopes = ["deps"]` under `[filter]` in `chronicle.toml`, then commit
   `feat: one` and `feat(deps): two`.
2. Follow `skill/SKILL.md` § Fallback: Raw Git Mode.

**Expected:** Only `one` is listed, as the program does.

**Actual:** Both commits are listed (read from the skill's text on 2026-12-25; not run).

**Verified by:** the steps to reproduce above — answer key: what the program lists for the same repository

**Found by:** the Builder on Bug CH-8HQR, 2026-12-25, by reading § Fallback: Raw Git Mode.

---

## [ ] Bug CH-P7AS: A commit such as `fix: Merge duplicate rows` is left out as if it were a merge commit

**Status:** Open

**Deferred:** after the next release — it needs a description that starts with a capital "Merge"; nothing in git is lost

**System:** merge commits — `src/changelog.zig` `isMergeCommit`, `src/filter.zig` `shouldInclude`

**Description:** The filter calls a commit a merge when its description starts with `Merge ` or `Merge:`. The
description is the text after the type and scope, so real work with a type is left out too. DESIGN.md
§ Filtering says only "Merge commits". Without the program, `skill/SKILL.md` § Step F4 looks at the start of
the whole subject, so it lists such a commit. A breaking change is hidden the same way: `refactor!: Merge the two
parsers` is left out, although a breaking change is always listed since Bug CH-EWNC (/qa-review on
fix/bug-ch-ewnc, 2026-12-26, by a probe).

**Steps to reproduce:**
1. In a scratch repository, commit `feat: one` and tag it, then commit `fix: Merge duplicate rows into one`.
2. Run `chronicle preview`.

**Expected:** The fix is listed under "Fixed".

**Actual:** The fix is left out, counted as a merge (checked 2026-12-25 with the installed program).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** /qa-review on fix/bug-ch-8hqr, 2026-12-25 — code-reviewer; verified by running the steps above.

---

## [ ] Bug CH-5NFJ: A setting with the wrong kind of value crashes the program

**Status:** Open

**Deferred:** after the next release — it needs a mistake in `chronicle.toml`; a release build then writes the
changelog from a setting it misread

**System:** settings file — `src/config.zig` `applyFilterConfig` and the other functions that apply a section

**Description:** The functions that apply a setting read the value as the kind they expect, without checking
it. A setting that takes `true` or `false` and is given a string stops a debug build with a panic. A release
build (`ReleaseFast`) has no such check and goes on with whatever it reads.

**Steps to reproduce:**
1. In a scratch repository with one commit, write `include_docs = "true"` under `[filter]` in `chronicle.toml`.
2. Run `chronicle preview` with a debug build (`zig build`).

**Expected:** An error that names the setting, and exit code 1.

**Actual:** A panic, "access of union field 'boolean' while field 'string' is active". A release build
printed the changelog as if nothing were wrong (both checked 2026-12-25).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** /qa-review on fix/bug-ch-8hqr, 2026-12-25 — code-reviewer; verified by running the steps above.

---

## [ ] Bug CH-JR5Z: `generate --full` ignores `--group` and `--highlights`

**Status:** Open

**Deferred:** after the next release — both are extras, off by default, and every commit is still listed

**System:** full changelog — `src/main.zig` `runFullGenerate`

**Description:** `runGenerate` groups commits by scope and adds highlights when asked. `runFullGenerate` does
neither, and prints no warning. The settings for both in `chronicle.toml` are ignored in the same way.

**Steps to reproduce:**
1. In a scratch repository, commit `feat!: big` and tag it.
2. Run `chronicle generate --dry-run --highlights`, then the same with `--full`.

**Expected:** Both print a "Highlights" section.

**Actual:** Only the first does. `--full --group` prints the same as `--full` alone (both checked 2026-12-25).

**Verified by:** the steps to reproduce above — answer key: what plain `generate` prints for the same version

**Found by:** the Builder on Bug CH-TTJS, 2026-12-25, by running the steps above.

---

## [ ] Bug CH-MX23: The GitHub format leaves out chore, test, ci and build commits that a setting lists

**Status:** Open

**Deferred:** after the next release — it needs a setting that is off by default; the other formats list the commits

**System:** GitHub format — `src/format/github.zig` `GitHubFormatter.format`

**Description:** The GitHub format prints the types it knows under fixed sections, and `chore`, `test`, `ci`
and `build` are in none of them. With `include_chore = true`, Markdown lists a `chore:` commit and the GitHub
format does not. A breaking one is listed. Under `--full`, a version with only such commits says that it has
no significant changes.

**Steps to reproduce:**
1. In a scratch repository, commit `chore: tidy` and tag it.
2. Write `include_chore = true` under `[filter]` in `chronicle.toml`.
3. Run `chronicle generate --dry-run --format github`.

**Expected:** The commit is listed.

**Actual:** It is not (checked 2026-12-25), and Markdown lists it under "Chore".

**Verified by:** the steps to reproduce above — answer key: the commits that Markdown lists

**Found by:** the Builder on Bug CH-TTJS, 2026-12-25, by running the steps above.

---

## [ ] Bug CH-ZD5F: `generate --full` puts a pre-release above its release, and lists its commits under the release

**Status:** Open

**Deferred:** after the next release — it needs a pre-release tag or a release from another branch; no commit is lost

**System:** version order — `src/git.zig` `getTags`, `getPreviousTag`, `src/main.zig` `runFullGenerate`

**Description:** `--full` sorts the tags with git's `version:refname`, which puts `v1.0.0-rc1` above `v1.0.0`.
It then starts each version at the next tag in that list. So the pre-release is empty, and its commits are
listed under the release. Plain `generate` starts at the nearest earlier tag in the history instead, so the
two can disagree. A hotfix release from another branch also makes them disagree (reported by the reviewer).
README.md § JSON says that the two can differ. This holds in every format, and is older than Bug CH-TTJS.

**Steps to reproduce:**
1. In a scratch repository, commit `feat: a` and tag it `v0.9.0`, commit `feat: b` and tag it `v1.0.0-rc1`, then
   commit `fix: c` and tag it `v1.0.0`.
2. Run `chronicle generate --full --dry-run`.
3. Run `chronicle generate --version-tag v1.0.0 --dry-run`.

**Expected:** `v1.0.0` comes first and lists `c`, as step 3 prints it. `v1.0.0-rc1` comes next and lists `b`.

**Actual:** `v1.0.0-rc1` comes first with no changes, and `v1.0.0` lists `b` and `c` (checked 2026-12-25).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** /qa-review on fix/bug-ch-ttjs, 2026-12-25 — code-reviewer; verified by running the steps above.

---

## [ ] Bug CH-QXGD: `--all-packages` does not work yet

**Status:** Open

**Deferred:** after the next release — `--package`, once for each package, gives the same changelogs

**System:** monorepo filtering — `src/main.zig` argument parsing, `src/monorepo.zig`

**Description:** `--all-packages` was meant to generate the changelogs of all packages at once. Before Bug
CH-9EBH's fix it was accepted and did nothing; since then it stops with an error that says it is not available
yet. README.md and the `--help` text say the same.

**Questions still open** (for Philip, before it is built):
1. Does it write one file for each package, as `--package` does, or one file with a part for each package?
2. What does `-o` mean with several packages: refused, or a folder?
3. What do `--dry-run`, and the GitHub format, print to tell the packages apart?
4. What shape has the JSON, on the screen and with `--full`?
5. Where do commits with no package go: nowhere, into each package's changelog, or into a part of their own?
6. Does a package get a changelog when a rule leaves out all of its commits?
7. What does it do when no commit names a package, and with a package name that cannot be a file name?
8. Does the setting `per_package_changelogs` turn it on?

**Steps to reproduce:**
1. In a scratch repository, commit `feat(core): one` and `feat(cli): two`, and tag the last commit.
2. Run `chronicle generate --all-packages`.

**Expected:** A changelog for `core` and one for `cli`.

**Actual:** Nothing is generated.

**Verified by:** for each package, what `--package <name>` prints — answer key: that output, and Philip's
answers to the questions above

**Found by:** the plan review of Bug CH-9EBH, 2026-12-25; Philip chose to build it later.

---

## [ ] Bug CH-JPCH: `--group` and `--highlights` together leave out highlights

**Status:** Open

**Deferred:** after the next release — both are extras, off by default, and every commit is still listed

**System:** highlights — `src/highlights.zig` `generateHighlights`, `src/changelog.zig` `groupByScope`

**Description:** `runGenerate` groups the commits first, which moves them out of the list the highlights are made
from. A breaking change that ends up in a group gets no highlight.

**Steps to reproduce:**
1. In a scratch repository, commit `feat(core)!: big` and `feat(core): small`, and tag the last commit.
2. Run `chronicle generate --dry-run --highlights`, then the same with `--group`.

**Expected:** Both print a "Highlights" section with `big`.

**Actual:** Only the first does (checked 2026-12-25).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** the Builder on Bug CH-9EBH, 2026-12-25, by running the steps above.

---

## [ ] Bug CH-WTZR: A highlight in Markdown says **BREAKING** twice

**Status:** Open

**Deferred:** after the next release — highlights are off by default, and only a word is repeated

**System:** highlights — `src/highlights.zig` `generateSummary`, `src/format/markdown.zig` `appendHighlights`

**Description:** `generateSummary` puts the label in front of the text, and `appendHighlights` puts it there again.
The code does the same for security fixes, deprecations and performance.

**Steps to reproduce:**
1. In a scratch repository, commit `feat(core)!: big` and tag it.
2. Run `chronicle generate --dry-run --highlights`.

**Expected:** `- **BREAKING** core: big`

**Actual:** `- **BREAKING** **BREAKING** core: big` (checked 2026-12-25).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** the Builder on Bug CH-9EBH, 2026-12-25, by running the steps above.

---

## [ ] Bug CH-CTPA: An option that Chronicle does not know is ignored without a word

**Status:** Open

**Deferred:** after the next release — it needs a typing mistake, and git can restore a committed changelog

**System:** argument parsing — `src/main.zig` `parseArgs`

**Description:** `parseArgs` skips every argument it does not know. So `--package=core`, with an equals sign, and
`--pakage core` do what `generate` does without the option: they add every package's commits to the project's
`CHANGELOG.md` and exit with 0. A misspelled `--dry-run` writes the file. This holds for every command.

**Steps to reproduce:**
1. In a scratch repository, commit `feat(core): one` and `feat(cli): two`, and tag the last commit.
2. Run `chronicle generate --package=core`.

**Expected:** An error that names the option, nothing written, and exit code 1.

**Actual:** `CHANGELOG.md` is written with both commits, and the exit code is 0 (checked 2026-12-25).

**Verified by:** the steps to reproduce above — answer key: **Expected**

**Found by:** /qa-review on fix/bug-ch-9ebh, 2026-12-25 — code-reviewer; verified by running the steps above.

---

## [ ] Bug CH-VYCM: `--group` leaves grouped commits out of the GitHub format

**Status:** Open

**Deferred:** after the next release — grouping is off by default, and the other formats list the commits

**System:** GitHub format — `src/format/github.zig` `appendBreakingChanges`, `appendSection`

**Description:** With `--group`, two or more commits of one section with the same scope move into a group. The
GitHub format reads only the commits outside the groups, so it leaves the others out without a word, breaking
changes included. `included` in the terminal's line still counts them.

**Steps to reproduce:**
1. In a scratch repository, commit `feat(core)!: big`, `feat(core): small` and `fix: lone`, and tag the last commit.
2. Run `chronicle generate --dry-run --group --format github`.

**Expected:** All three commits are listed.

**Actual:** Only `lone` is (checked 2026-12-25). Markdown and JSON list all of them.

**Verified by:** the steps to reproduce above — answer key: the commits that Markdown lists

**Found by:** the Builder on Bug CH-EWNC, 2026-12-25, by running the steps above.

---

## [ ] Bug CH-UDF6: A line of text that starts with "BREAKING CHANGE" marks a commit as breaking

**Status:** Open

**Deferred:** after the next release — it needs a body that writes about breaking changes in capital letters

**System:** breaking changes — `src/parser.zig` `hasBreakingChangeFooter`

**Description:** The program takes a line of the body for a footer when `BREAKING CHANGE` or `BREAKING-CHANGE` is
followed by a colon or by a space. The Conventional Commits specification asks for a colon and a space, or a space
and `#`. So a sentence that happens to wrap before those words marks its commit as breaking. A `docs:` commit with
such a sentence is also listed, since a breaking change is listed whatever its type. The skill's command in
`skill/SKILL.md` § Step F5 does the same, so it changes with the program.

**Steps to reproduce:**
1. In a scratch repository, make a commit with the subject `docs: explain`, whose body has a line that starts with
   `BREAKING CHANGE footer`, and tag it.
2. Run `chronicle generate --dry-run`.

**Expected:** The commit is not marked as breaking, so it is left out like any other `docs:` commit.

**Actual:** It is listed as `**BREAKING** explain` (checked 2026-12-25).

**Verified by:** the steps to reproduce above — answer key: the footer rules at conventionalcommits.org

**Found by:** the Builder on Bug CH-EWNC, 2026-12-25, by running the steps above.

---

## [ ] Bug CH-7GGZ: DESIGN.md gives breaking changes a section of their own in Markdown, and the program does not

**Status:** Open

**Deferred:** after the next release — every breaking change is listed and marked; only its place differs

**System:** Markdown format — `src/format/markdown.zig` `format`, DESIGN.md § Conventional Commit Parsing

**Description:** DESIGN.md's table puts `feat!:` under "Breaking Changes", and its Markdown example shows that
section. The program lists a breaking change under its type's section, marked `**BREAKING**`. Only the GitHub format
has the section. Which of the two is right for Markdown is for Philip to say.

**Steps to reproduce:**
1. In a scratch repository, commit `feat!: new config format` and tag it.
2. Run `chronicle generate --dry-run`.

**Expected:** DESIGN.md and the program agree on where the commit is listed.

**Actual:** It is under "Added" (checked 2026-12-25), and DESIGN.md says "Breaking Changes".

**Verified by:** the steps to reproduce above — answer key: Philip's decision

**Found by:** the plan review of Bug CH-EWNC, 2026-12-25; verified by reading DESIGN.md and running the program.
