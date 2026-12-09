# Write and format

A user types in the note editor, formats text with shortcuts or typed markdown, and the note file on disk follows within about a second. Lines the user did not edit keep their exact bytes.

## Sub-features

- `edit-type` typed text appears at the caret.
- `edit-bold` ⌘B makes the next typed text (or the selection) bold; the same pattern covers ⌘I, ⌘U, ⌘⇧X (strikethrough), ⌘⌥C (inline code).
- `edit-typed-bullet` typing `- ` at a line start turns the line into a bullet.
- `edit-blocks` ⌘⇧8 bulleted list, ⌘⇧7 numbered list, ⌘⇧9 block quote, ⌘⇧L checklist, ⌘⌥1/2/3 headings, ⌘⌥0 body.
- `edit-link` ⌘K opens the link card (Text and Address fields; Open, Copy, Remove for a link that exists). A click on a pill shows the same card and leaves the focus in the note. A right-click on a link has Open, Copy, Edit and Remove. A web address pasted on selected text makes the text a link. A URL typed with no blank after it becomes a pill when the caret or the focus leaves it.
- `edit-save` the file is saved after the 500 ms debounce, and untouched lines are byte for byte the old ones.
- `edit-undo` ⌘Z / ⌘⇧Z undo and redo an edit.

## How to get to it (user POV)

- Summon the panel, select a note in the sidebar, click in the text and type.
- Press a shortcut, or use the Format menu, or the `Aa` and checklist buttons above the text.

## Driving it with the debug harness

Preconditions:

- Baseline state. The note "Plain paragraph first" is unchanged (9 blocks, last block `p`).

- **Open the note.** `n = skv.open_note("Plain paragraph first"); before = open(f"{skv.NOTES}/{n['filename']}", "rb").read(); sk.shot(E + "/1-before.png")`. `sk.state()["editor"]["blocks"]` is `['p','bullet','bullet','todo','checked','numbered','numbered','quote','p']`.
- **Type at the end (`edit-type`).** `sk.select(sk.state()["editor"]["length"]); skv.type_("\nverify run ")`. `editor.text` ends with `verify run `.
- **Bold (`edit-bold`).** `skv.key("b", "cmd"); skv.type_("bold words"); skv.key("b", "cmd"); skv.type_(" end")`. `editor.markdown` contains `verify run **bold words** end`.
- **Typed bullet (`edit-typed-bullet`).** `skv.type_("\n- typed bullet")`. `editor.blocks` ends with `'p', 'p', 'bullet'` and `editor.markdown` ends with `- typed bullet\n`.
- **Save (`edit-save`).** `after = skv.wait_file(n["filename"], lambda b: b and b"**bold words**" in b, "save")`. `after.startswith(before)` is true and `after` ends with `\nverify run **bold words** end\n- typed bullet\n`.
- **Proof.** `sk.shot(E + "/2-after.png")`; write `before` and `after` to `E/note.before.md` and `E/note.after.md`, and `editor.markdown` and `editor.blocks` to `E/state-after.json`. The screenshot shows "verify run **bold words** end" with bold words in bold and a bullet "typed bullet" with no visible `-` or `**`.
- **Other shortcuts (`edit-blocks`, `edit-link`, `edit-undo`).** Same pattern: `skv.key("8", "cmd", "shift")` and so on, then read `editor.blocks` / `editor.markdown` and the saved file. Not run yet.

## Gotchas

- The editor text ends with a newline, so a caret at `editor.length` is on an empty last line. A leading `"\n"` in `type_` then leaves one blank paragraph before the new text (`'p', 'p'` in `blocks`).
- `editor.text` has no markers; assert formatting on `editor.markdown` and on the file.
- Do not assert on the file before `wait_file` returns: the save is debounced.
- `/set` and `/select` are not proof of typing. Use them only to place the caret.
- Format commands do nothing in a code block, a table or on a divider line.
