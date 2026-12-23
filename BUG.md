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
