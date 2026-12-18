# Outside changes

The note files are the truth. When another program changes a note file, Sidekick shows the new content, and it never overwrites an outside change silently.

## Sub-features

- `outside-in-place` writes to existing files appear automatically, including after an atomic replacement.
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

- **In place (`outside-in-place`).** Append a unique line to the open file and wait for it in the editor without reloading. Repeat after atomic replacement, then write the original text back and check the editor follows.
- **Atomic replace (`outside-atomic`).** `open(p + ".tmp", "w").write(open(p).read() + "Atomic outside line.\n"); os.replace(p + ".tmp", p)`, then `skv.wait(lambda s: "Atomic outside line." in s["editor"]["text"], "reload")`. The editor shows the line; screenshot.
- **Reload command (`outside-reload-command`).** `open(p, "a").write("In place line.\n")`, then `skv.key("r", "cmd")`, then `skv.wait(lambda s: "In place line." in s["editor"]["text"], "reload after cmd+R")`. The editor shows the line; screenshot.
- **New file (`outside-new-file`).** Write `f"{skv.NOTES}/Made outside.md"` with some text, then `skv.wait(lambda s: any(x["title"] == "Made outside" for x in s["notes"]), "new file listed")`.
- **Conflict (`outside-conflict`).** `skv.type_("unsaved")` and at once replace the file atomically with other content (inside the 500 ms debounce). Screenshot: the conflict banner shows. The file still holds the outside content.
- **Quit with a conflict.** Switch to a different note, then use `/menu` with `["Sidekick", "Quit Sidekick"]`. In headless mode the app takes the safe Review Edits path without showing an alert. Wait for the original draft to reopen and verify the external file remains intact.
- **Proof.** Screenshots plus the file content after each step.

## Gotchas

- The watcher also sees in-place edits. To isolate ⌘R, check that the new text is absent just before reloading. The store test `testReloadNotesReachesOpenNotes` runs without a watcher.
- The conflict step is a race against the 500 ms save debounce. If the save wins, report the step as not verified and run it again; do not lengthen the journey with `/set`.
