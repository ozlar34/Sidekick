# Search

A user types in the sidebar search field and the note list shows only the notes whose title or text match.

## Sub-features

- `search-filter` the list shows only matching notes.
- `search-empty` a query with no match shows an empty list state.
- `search-clear` clearing the query brings all notes back.
- `search-shortcut` ⌘⇧F (Edit > Search All Notes) puts the caret in the search field.

## How to get to it (user POV)

- Click the "Search Notes" field at the top of the sidebar and type.
- Press ⌘⇧F.
- Click the clear button in the field to end the search.

## Driving it with the debug harness

Preconditions:

- Baseline state (five fixture notes). Only "Plain paragraph first" contains the word `numbered`.

- **Filter (`search-filter`).** `sk.call("POST", "/search", {"query": "numbered"})`, then `sk.shot(E + "/1-filter.png")`. The sidebar lists "Plain paragraph first" and no other note.
- **No match (`search-empty`).** `sk.call("POST", "/search", {"query": "volcano"})`, then a screenshot. The list is empty or shows the no-results state.
- **Clear (`search-clear`).** `sk.call("POST", "/search", {"query": ""})`, then a screenshot. All five notes are listed.
- **Shortcut (`search-shortcut`).** `skv.key("f", "cmd", "shift")`, then a screenshot. The search field shows the focus ring; `sk.state()["firstResponder"]` is not `NoteTextView`.
- **Proof.** The screenshots, each named with its query.

## Gotchas

- Not run yet. The expected results come from reading `SidebarView.swift` and `NoteSearch.swift`.
- Search results are not in `/state`: the proof is the screenshot. Read it, do not only save it.
- `/search` sets the query directly. It is not proof that typing in the field works; for that, `sk.call("POST", "/focus", {"target": "search"})`, then `sk.call("POST", "/type", {"text": "rule", "to": "focused"})` (`{"key": "return", "to": "focused"}` opens the first match).
- Selecting a note that is not in the results clears the query (`SidebarView.swift`).
