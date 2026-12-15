# Notes: create, rename, delete

A user makes a new note, names it with the title field (the title is the file name), deletes a note, and can take the delete back at once. Each note is one `.md` file in the notes folder.

## Sub-features

- `note-new` New Note makes `Untitled.md`, selects it and puts the caret in the text.
- `note-rename` editing the title renames the file.
- `note-delete` Delete removes the note from the list and moves the file to the Trash.
- `note-undo-delete` ⌘Z right after a delete (nothing typed since) brings the note and file back.
- `note-pin` Note > Pin keeps a note at the top.

- `note-drag` dragging a row changes its place: between notes (blue line), onto a folder (outline), onto the "Notes" heading (out of its folder), onto "Pinned" or a pinned note (pins it). A folder row drags over other folders.
- `folder-new` the folder button or ⇧⌘N makes `New Folder` on disk and opens its name field; Return renames, Escape keeps the name and the panel open.

## How to get to it (user POV)

- New: ⌘N, File > New Note, or the `+` button at the top of the sidebar.
- Rename: click the large title above the text and type.
- Delete: Note > Delete (no shortcut). Undo: ⌘Z, or the undo bar that shows after a delete.
- Pin: Note > Pin / Unpin (no shortcut).

## Driving it with the debug harness

Preconditions:

- Baseline state, with a note shown (`/key` needs an editor): `skv.open_note("Heading one")`.
- No file `Untitled.md` in `skv.NOTES`.

- **New note (`note-new`).** `count = len(sk.state()["notes"]); skv.key("n", "cmd")`, then `s = skv.wait(lambda s: len(s["notes"]) == count + 1, "new note")`. The selected note has title `Untitled`, `filename` `Untitled.md`, `bodyLength` 0, and `Untitled.md` exists in `skv.NOTES`.
- **Write in it.** `skv.type_("body of new note")`, then `skv.wait_file("Untitled.md", lambda b: b and b"body of new note" in b, "save")`.
- **Delete (`note-delete`).** `sk.call("POST", "/delete")`, then `skv.wait(lambda s: len(s["notes"]) == count, "deleted")`. `Untitled.md` is gone from `skv.NOTES` and another note is selected. Screenshot: the undo bar shows.
- **Undo delete (`note-undo-delete`).** `skv.key("z", "cmd")`, then `skv.wait(lambda s: len(s["notes"]) == count + 1, "restored")`. `Untitled.md` is back with the same body.
- **Rename (`note-rename`).** `sk.call("POST", "/focus", {"target": "title"})`, then type the title with System Events (`osascript -e 'tell application "System Events" to keystroke "Verify title"'`), only after the frontmost check below. Wait for a note with title `Verify title` and for `Verify title.md` in `skv.NOTES`; `Untitled.md` must be gone.
- **Proof.** Screenshot after each step, plus `sorted(os.listdir(skv.NOTES))` before and after, written to the evidence folder.

- **Drag (`note-drag`).** `/click` with `drag_to` does not do it: a drag session follows the real pointer. Post `CGEvent`s (move, down, about 40 small drag steps, up) at screen points, and ask Oguz first, because this takes the mouse. A posted drag works over ssh on the MBP. `/screenshot` answers during the drag, so the mark can be captured before the release. Proof: `/state` (`folders`, order of `notes[].filename`), the file's new path, `.sidekick-order.json`.

## Gotchas
- A drag that starts but never marks a row: the bundle's `Info.plist` does not declare the type `com.oguzoral.sidekick.sidebar-row` (`UTExportedTypeDeclarations`).

- New, delete and undo-delete gave these results in a probe on 2026-12-09, without captured evidence. Rename and pin were not driven.
- `/type` and `/key` go to the note text only, so the title needs System Events keystrokes. Those go to the frontmost app. First check `osascript -e 'tell application "System Events" to get unix id of first process whose frontmost is true'` equals the pid in `$TMPDIR/sidekick-debug/verify.pid` and `sk.state()["panelIsKey"]` is true. If not, report `note-rename` as not verified; do not type.
- `/delete` calls the same action as Note > Delete; the menu click itself is not driven.
- `note-pin` has no shortcut and no harness call. It needs a System Events menu click (Note > Pin) with the same frontmost check. Order is stored in `.sidekick-order.json` in the notes folder.
- A delete you do not undo leaves the copy's file in `~/.Trash`.
- ⌘Z undoes the delete only when nothing was typed after it.
