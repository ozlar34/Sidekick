# Notes: create, rename, delete

A user makes a new note, names it with the title field (the title is the file name), deletes a note, and can take the delete back at once. Each note is one `.md` file in the notes folder.

## Sub-features

- `note-browse` ⌥⌘S moves keyboard focus to the list. Return opens a note and Escape restores the editor selection.
- `note-new` New Note makes `Untitled.md`, selects it and puts the caret in the body.
- `note-rename` editing the title renames the file.
- `note-title-focus` a rounded outline marks the title while it has keyboard focus.
- `note-delete` Delete asks for confirmation before moving the file to the Trash.
- `note-undo-delete` ⌘Z right after a delete (nothing typed since) brings the note and file back.
- `note-pin` Note > Pin keeps a note at the top.

- `note-drag` dragging a row changes its place: between notes (blue line), onto a folder (outline), onto the "Unsorted" heading (out of its folder), onto "Pinned" or a pinned note (pins it). A folder row drags over other folders.
- `folder-new` the folder button or ⇧⌘N makes `New Folder` on disk and opens its name field; Return renames, Escape keeps the name and the panel open.

## How to get to it (user POV)

- New: ⌘T, File > New Note, or the `+` button at the top of the sidebar.
- Rename: click the title above the text, or press ⇧Tab at the start of the body.
- Delete: middle-click a row or choose Delete from the row menu or Note menu. Confirm with Move to Trash, or cancel with Escape. Click Undo in the floating message, or press ⌘Z before editing text.
- Pin: Note > Pin / Unpin (no shortcut).

## Driving it with the debug harness

Preconditions:

- Baseline state, with a note shown (`/key` needs an editor): `skv.open_note("Heading one")`.
- No file `Untitled.md` in `skv.NOTES`.

- **Browse (`note-browse`).** Select a text range with `sk.select(2, 4)`. Send `skv.key("s", "cmd", "opt")`, then `sk.call("POST", "/key", {"key":"down","to":"focused"})`. Compare `libraryFocus` with `selectedNoteID`, checking that the draft and selection stay unchanged. Capture light and dark. Use the same focused endpoint for Escape and check the editor regains its selection. Repeat with Return to open the focused note. In a folder, Left goes to its heading, Left collapses it, Right expands it and Right enters the first row.
- **Unsorted.** The tray marks notes saved directly at the top level. With a real folder called Unsorted, create one note using ⌘T and one in the folder. Check both file paths and the two distinct labels in search results.
- **New note (`note-new`).** `count = len(sk.state()["notes"]); skv.key("t", "cmd")`, then `s = skv.wait(lambda s: len(s["notes"]) == count + 1 and s["selectedNoteID"] == skv.note("Untitled")["id"], "new note")`. The selected note has title `Untitled`, `filename` `Untitled.md`, `bodyLength` 0, and `Untitled.md` exists in `skv.NOTES`.
- **Write in it.** Wait for `s["editor"]["isFirstResponder"]` and an empty body. Use `sk.call("POST", "/type", {"text":"body of new note", "to":"focused"})` to preserve the actual focus, then `skv.wait_file("Untitled.md", lambda b: b == b"body of new note\n", "save")`. Check that the writing prompt disappears with the first character. In another new note, send `{"key":"tab", "mods":["shift"], "to":"focused"}` to `/key` to select the filename.
- **Delete (`note-delete`).** `sk.call("POST", "/menu", {"path":["Note","Delete"]})`. Check `pendingDeleteID` against the selected ID and verify the file still exists. Capture the prompt and its row with `sk.call("POST", "/screenshot", {"region":"confirmation","path":E+"/confirm.png"})` once `deleteAlpha` reaches 1. `skv.named("escape")` cancels. Repeat, then click Move to Trash with `sk.call("POST", "/click", {"window":"delete","space":"window","x":x,"y":y})` using the button center in popover points (bottom-left origin). Wait for `len(s["notes"]) == count`, verify the file is gone and capture the floating Undo message while `deleteToastID` is the deleted ID.
- **Middle-click (`note-delete`).** In split view, use `sk.call("POST", "/click", {"space":"window","x":x,"y":y,"button":"middle"})` on a different row. Verify `pendingDeleteID` is the clicked ID, the open note stays selected, and only confirmation moves the file.
- **Undo delete (`note-undo-delete`).** Click Undo in the floating message with `sk.call("POST", "/click", {"space":"window","x":s["windowFrame"]["w"]/2 + 50,"y":71})` in the editor. Repeat the delete, wait for `deleteToastID` to clear after three seconds, press `skv.key("z", "cmd")`, then `skv.wait(lambda s: len(s["notes"]) == count + 1, "restored")`. `Untitled.md` is back with the same body.
- **Title focus (`note-title-focus`).** Use `sk.select(0, 0)` and `skv.named("tab", "shift")`. Check the outline before typing, then send `sk.call("POST", "/key", {"key":"right","to":"focused"})`. Check the caret and outline with the selection cleared. Return or Tab should restore the body caret and remove the outline. Repeat by clicking the title and pressing ⌘F. Only Find should have an outline. Check both appearances, including a long title at 320 pt.
- **Rename (`note-rename`).** Focus the title as above, type with `sk.call("POST", "/type", {"text": "Verify title", "to": "focused"})` and send `sk.call("POST", "/key", {"key": "return", "to": "focused"})`. Wait for a note with title `Verify title` and for `Verify title.md` in `skv.NOTES`. The old path should be gone and the body bytes unchanged.
- **Proof.** Screenshot after each step, plus `sorted(os.listdir(skv.NOTES))` before and after, written to the evidence folder.

- **Drag (`note-drag`).** `/click` with `drag_to` does not do it: a drag session follows the real pointer. Needs `launch --foreground`: post `CGEvent`s (move, down, about 40 small drag steps, up) at screen points, and ask Oguz first, because this takes the mouse. A posted drag works over ssh on the MBP. `/screenshot` answers during the drag, so the mark can be captured before the release. Proof: `/state` (`folders`, order of `notes[].filename`), the file's new path, `.sidekick-order.json`.

## Gotchas
- A drag that starts but never marks a row: the bundle's `Info.plist` does not declare the type `com.oguzoral.sidekick.sidebar-row` (`UTExportedTypeDeclarations`).

- New, delete and undo-delete gave these results in a probe on 2026-12-09, without captured evidence. Rename and pin were not driven.
- `/type` and `/key` go to the note text unless `"to": "focused"`: that sends them to the title field's editor after `/focus`. Rename driven headless on 2026-12-17 (file renamed on disk), without a journey's evidence.
- `/delete` calls the same action as Note > Delete; the menu click itself is not driven.
- `note-pin` has no shortcut: `sk.call("POST", "/menu", {"path": ["Note", "Pin"]})` chooses Note > Pin (the menu is validated first, so the title is "Unpin" on a pinned note). Order and pins are stored in `.sidekick-order.json` in the notes folder.
- A delete you do not undo leaves the copy's file in `~/.Trash`.
- ⌘Z undoes the delete only when nothing was typed after it.
