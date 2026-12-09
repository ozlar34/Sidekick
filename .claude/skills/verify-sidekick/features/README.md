# Sidekick verification map

The maintained source for verifying Sidekick's user-facing behavior. Read this index, then use the matching feature file as the recipe. Launch, doctor, the driver and cleanup are in [`../SKILL.md`](../SKILL.md).

## Baseline preconditions

- `.claude/skills/verify-sidekick/sk-verify.sh launch` printed `READY`, and `sk-verify.sh doctor` exits 0.
- The notes folder is the fresh fixture copy at `$TMPDIR/sidekick-debug/notes` (`skv.NOTES`). Each `launch` makes a new copy, so every recipe starts from the same five notes.
- The panel is shown: `sk.call("POST", "/summon")`, then `skv.wait(lambda s: s["panelVisible"], "panel")`.
- Never drive an instance that `doctor` does not accept.

## Driving conventions

- Every recipe starts with `import sys; sys.path.insert(0, ".claude/skills/verify-sidekick"); import skv; from skv import sk`, run from the repo root.
- Select notes with `skv.open_note("<title>")`. Wait with `skv.wait` / `skv.wait_file`, not with fixed sleeps.
- The behavior under proof comes from `/key`, `/type` or `/click`. `/select`, `/set`, `/open` and `/search` are setup.
- Relaunch between features that change notes; do not repair the copy by hand.

## Proof and skip reporting

- Evidence folder: `E=$(sk-verify.sh evidence <feature-slug>)`.
- Each journey keeps a before and an after screenshot (`sk.shot`), the `/state` fields that show the result, and for a save the note file before and after.
- Name the feature file, sub-feature id and entry point with every artifact.
- An entry point you could not drive is reported as not verified, with the reason. Do not count another entry point for it.

## Feature entry contract

Each feature file has an H1, one paragraph on the user-visible behavior, then four H2s in this order: `Sub-features`, `How to get to it (user POV)`, `Driving it with the debug harness` (starts with `Preconditions:`; each bullet pairs a user action with an exact command and the observable result), `Gotchas`.

## Features

Status is kept here only: `proved <date>`, `not proved`, or `known-fail` (reason in the feature's Gotchas). A recipe that is not `proved` gives a first run, not proof.

| Feature | Covers | Status |
|---|---|---|
| [Write and format](./write-and-format.md) | typing, format shortcuts, typed markdown, save to the `.md` file | proved 2026-12-09 (`edit-type`, `edit-bold`, `edit-typed-bullet`, `edit-save`; other sub-features not proved) |
| [Notes: create, rename, delete](./notes.md) | New Note, title rename, Delete, undo delete, pin | not proved |
| [Search](./search.md) | sidebar search, Search All Notes | not proved |
| [Outside changes](./outside-changes.md) | a file changed by another program, Reload Notes, conflict | proved 2026-12-09 (`outside-reload-command`; other sub-features not proved) |
| [Panel, Settings, welcome window](./panel.md) | summon and dismiss, light and dark, Settings, first run | not proved |
