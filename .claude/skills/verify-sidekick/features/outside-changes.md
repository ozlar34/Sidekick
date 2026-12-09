# Outside changes

The note files are the truth. When another program changes a note file, Sidekick shows the new content, and it never overwrites an outside change silently.

## Sub-features

- `outside-atomic` a file replaced by another program (temp file + rename, as editors save) appears in the open editor within about a second.
- `outside-reload-command` File > Reload Notes (⌘R) shows a change the watcher missed.
- `outside-new-file` a new `.md` file in the folder appears in the list.
- `outside-conflict` an outside change to a note with unsaved edits raises the conflict banner; nothing is overwritten.

## How to get to it (user POV)

- Edit or add a `.md` file in the notes folder with another program while Sidekick runs.
- Press ⌘R or choose File > Reload Notes.

## Driving it with the debug harness

Preconditions:

- Baseline state. `n = skv.open_note("Heading one"); p = f"{skv.NOTES}/{n['filename']}"`.

- **Atomic replace (`outside-atomic`).** `open(p + ".tmp", "w").write(open(p).read() + "Atomic outside line.\n"); os.replace(p + ".tmp", p)`, then `skv.wait(lambda s: "Atomic outside line." in s["editor"]["text"], "reload")`. The editor shows the line; screenshot.
- **Reload command (`outside-reload-command`).** `open(p, "a").write("In place line.\n")`, then `skv.key("r", "cmd")`, then `skv.wait(lambda s: "In place line." in s["editor"]["text"], "reload after cmd+R")`. The editor shows the line; screenshot.
- **New file (`outside-new-file`).** Write `f"{skv.NOTES}/Made outside.md"` with some text, then `skv.wait(lambda s: any(x["title"] == "Made outside" for x in s["notes"]), "new file listed")`.
- **Conflict (`outside-conflict`).** `skv.type_("unsaved")` and at once replace the file atomically with other content (inside the 500 ms debounce). Screenshot: the conflict banner shows. The file still holds the outside content.
- **Proof.** Screenshots plus the file content after each step.

## Gotchas

- `outside-reload-command` failed on 2026-12-09 (the store had the new text, the open editor did not) and was fixed the same day: `NoteStore.reload()` now calls `externalChange()` on every open note. Before ⌘R, assert that the editor does NOT yet show the in-place line; otherwise the watcher did the work and the step proves nothing.
- The watcher looks at the folder, not at file contents: an in-place write (`open(p, "a")`) raises no event. Use an atomic replace to test the watcher.
- `outside-atomic` passed in a probe on 2026-12-09 without captured evidence. `outside-new-file` and `outside-conflict` were not driven.
- The conflict step is a race against the 500 ms save debounce. If the save wins, report the step as not verified and run it again; do not lengthen the journey with `/set`.
