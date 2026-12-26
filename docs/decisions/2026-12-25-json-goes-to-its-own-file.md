# JSON goes to CHANGELOG.json, never into CHANGELOG.md (2026-12-25)

**Decided by:** Philip, 2026-12-25, except where a line below says otherwise · **Status:** Decided
**Led to:** Bug CH-TTJS, DESIGN.md § Output Formats

## What prompted it
`generate --full` printed Markdown whatever `--format` said. Fixing that raised three questions no document
answered: what JSON for every version looks like, where it is written, and how GitHub release notes for
several versions are told apart. Until then every format went to `CHANGELOG.md`. Plain
`generate --format json` put JSON in the middle of the Markdown, and a fixed `--full --format json` would have
replaced a whole Markdown changelog with JSON.

## What we weighed
**What the JSON looks like**
- **An object that holds a list, `{"versions": [ … ]}`** — chosen. Other facts can be added beside the list
  later without breaking a program that reads it.
- **A plain list** — slightly shorter, but nothing can ever be added beside the versions.

**Where output goes without `-o` and `--dry-run`**
- **To the screen** — not chosen for JSON.
- **Stop with an error that asks for `-o` or `--dry-run`** — not chosen.
- **Keep writing to `CHANGELOG.md`** — not chosen: it destroys or spoils a Markdown changelog.
- **To a file of its own** — Philip's own answer, for JSON.

**GitHub release notes with `--full`**
- **Every version under its own heading** — chosen.
- **Stop with an error, since GitHub notes are for one release** — not chosen.

## What we decided, and why
Philip's answer on JSON was his own: "Write json to a CHANGELOG.json file, right?" So `--format json` writes
`CHANGELOG.json`, with and without `--full`. The file holds only the new output, so it is always valid JSON,
and `CHANGELOG.md` is never touched.

He did not say where the GitHub format goes. **The session building the fix chose that, not Philip:** it
prints to the screen, and writes a file only when `-o` names one. Release notes are pasted or piped into a
GitHub release, and no file name is usual for them. The same session chose that `-o` with either of the two
formats replaces the named file.

With `--full`, the GitHub format prints every version, newest first, each under a heading such as
`# v1.1.0 - 2026-12-25`. A version with nothing to list says so in the same words as the Markdown format.

Markdown does not change in any way.

## What it does not settle
- Whether the GitHub format should have a file of its own. Philip can still choose one.
- Plain `generate --format json` replaces a `CHANGELOG.json` that `--full` wrote, and leaves one version in
  another shape. README.md says so. The full file can be made again from git.
