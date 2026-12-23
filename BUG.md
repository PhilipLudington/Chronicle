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

## [ ] Bug CH-FHGG: Chronicle's own changelog links every commit to a placeholder address

**Status:** Open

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
