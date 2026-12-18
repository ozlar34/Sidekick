# Search

The search field finds text in the open note or searches the library. Replace applies only to the open note.

## Sub-features

- `search-find` the toolbar Find button toggles the bar. The field shows the current match and total. The paired arrows move between matches.
- `search-replace` the disclosure opens a replacement field. Replace changes the active match, and Replace all changes every match in the open note in one undo step.
- `search-filter` the list shows only matching notes.
- `search-empty` a query with no match shows an empty list state.
- `search-clear` clearing the query brings all notes back.
- `search-sidebar` the sidebar magnifying glass opens All notes and focuses the search field.
- `search-preview` hovering or pressing an arrow changes the read-only preview and preserves the open draft.
- `search-compact` Show all results switches from a full-width preview to the list in compact mode.

## How to get to it (user POV)

- Click Find below the note or use ⌘F. Type a query and use the paired arrows. Expand Replace to change one match or all matches.
- Click the magnifying glass at the top of the sidebar, or choose All notes in the search bar.
- Use ↑ and ↓ or hover to browse, Return to open, or Esc to cancel. Clearing the field keeps the search bar open.

## Driving it with the debug harness

Preconditions:

- Baseline state (five fixture notes). Only "Plain paragraph first" contains the word `numbered`.

- **Toolbar (`search-find`).** Open "Plain paragraph first". Set `s = sk.state()`, `w, h = s["windowFrame"]["w"], s["windowFrame"]["h"]` and `tap = lambda x, y: sk.call("POST", "/click", {"space":"window","x":x,"y":y})`. Use `tap(s["editor"]["scrollFrameInWindow"]["x"] + 150, 21)`. Wait for `search.focused`. Type `sk.call("POST", "/type", {"text":"bullet","to":"focused"})`. Expect two matches. Use `tap(w-27, h-63)` then `tap(w-57, h-63)`. Verify `search.index` moves from 0 to 1 and back and the field reads “1 of 2” again.
- **Replace (`search-replace`).** From the previous step, use `tap(181, h-63)` then type `item` with `to: "focused"`. At 320 pt click `tap(190, h-100)` for one match or `tap(265, h-100)` for both. Check the file with `skv.wait_file`. Close with Escape sent to the focused field and undo with ⌘Z. Compare saved bytes to the original. Repeat with the other button. Switching to All notes must hide Replace.
- **Filter (`search-filter`).** `sk.call("POST", "/search", {"query": "numbered"})`, then `sk.shot(E + "/1-filter.png")`. The sidebar lists "Plain paragraph first" and no other note.
- **No match (`search-empty`).** Search All notes for `volcano`. Check that Dash, Create and Clear search appear once. Return leaves the library unchanged. Clear search restores the list and keeps the field focused. Repeat the query and click Create. Check that `volcano.md` appears at the library root, search closes and typing saves to the new note. Check that This note never offers creation.
- **Clear (`search-clear`).** `sk.call("POST", "/search", {"query": ""})`, then a screenshot. All five notes are listed.
- **Sidebar search (`search-sidebar`).** Click the magnifying glass with `sk.call("POST", "/click", {"space":"window","x":76,"y":sk.state()["windowFrame"]["h"]-21})` for a 180 pt sidebar. Verify `search.scope` is `all` and `search.focused` is true. Type using `to: "focused"` and press Return to open the result.
- **Preview.** From a different note, search for `rule`. Send `sk.call("POST", "/key", {"key":"down","to":"focused"})` and check that `search.resultID` changes while `selectedNoteID` and the editor selection stay put. Send `sk.call("POST", "/click", {"space":"window","moveOnly":True,"x":64,"y":sk.state()["windowFrame"]["h"]-148})` in split mode to preview the first row. Press Escape and verify the original selection and draft.
- **Compact.** In a narrow panel with a matching query, click Show all results at x=60, y=height−92. Check `search.showingResultList` and the screenshot. Press ↓ to preview the next note.
- **Proof.** The screenshots, each named with its query.

## Gotchas

- The active result is in `search.resultID`. Inspect the screenshot to check the list, highlighted text and preview.
- `/search` sets the query directly. It is not proof that typing in the field works; for that, `sk.call("POST", "/focus", {"target": "search"})`, then `sk.call("POST", "/type", {"text": "rule", "to": "focused"})` (`{"key": "return", "to": "focused"}` opens the first match).
- Selecting a note that is not in the results clears the query (`SidebarView.swift`).
