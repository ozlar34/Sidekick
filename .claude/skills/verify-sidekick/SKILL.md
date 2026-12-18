---
name: verify-sidekick
description: Launch the Sidekick macOS notes panel (debug build) on a scratch notes folder, drive it through its in-app HTTP debug harness the way a user would (real key and mouse events), and capture proof (screenshots, editor state, saved .md files). Use to prove a user-facing change works, for /verify on this repo, or before a commit that touches the panel, editor, sidebar or note store.
---

# Verify Sidekick

Sidekick is a hotkey-summoned notes panel (Swift, SwiftUI + AppKit). Its debug build contains an HTTP control server (`Sources/Sidekick/Debug`, `#if DEBUG` only) on `127.0.0.1:4567`. All commands run from the repo root. The feature recipes are in [`features/`](features/README.md): read that index, then the file of the feature you verify.

Limits, read first:
- **Needs Xcode; check which Mac you are on.** Do not assume a machine: run `xcode-select -p` (it must point into Xcode.app). The Command Line Tools alone have no XCTest and no SwiftUI macros, so `swift build` and `swift test` fail without Xcode. The Mini (since 2026-12-16) and the work MacBook Air (since 2026-12-17) have Xcode 27.3; on both, `swift build`, `swift test`, `launch` and screenshots work. GitHub runs the full `swift test` after each push (`.github/workflows/test.yml`); check that run. The repo is public: never push a branch to GitHub only to get CI. *(Oguz, 2026-12-11; machine-neutral 2026-12-17)*
- **Headless by default: Oguz keeps his keyboard and screen.** `launch` starts the app with `--debug-headless` (`Sources/Sidekick/HeadlessMode.swift`): it opens in the background, never activates, the panel never becomes the system's key window (his typing keeps going to his own app), and every window it shows sits behind the desktop picture with clicks passing through. The harness hands its events to the windows directly, and window captures still work. `/state` says `"headless": true`; `doctor` fails if the app took focus. What headless cannot show: activation and focus behaviour (the summoned panel taking the first keystroke, `panelIsKey` from a real activation, the panel's level over other apps), real drags and the global hotkey. Run those with `launch --foreground`, and only after asking Oguz, because they take his keyboard, mouse or screen. *(Oguz, 2026-12-17)*
- **Needs an unlocked console and an awake display.** With a locked screen captures are blank. A sleeping display (the Mini has no monitor) makes every capture black: `launch` wakes it with `caffeinate -u -t 2`; if it sleeps again during a run, run that again. `launch` and `doctor` check both.
- **One debug instance at a time.** Port (4567), scratch bundle and notes copy are fixed. Do not start a second run in parallel.
- **The installed Sidekick may stay open.** The debug copy has its own bundle id (`com.oguzoral.SidekickDebug`), so its preferences are separate, and it runs on a copy of the notes. Never drive, stop or reconfigure `/Applications/Sidekick.app`.

## Launch

```bash
.claude/skills/verify-sidekick/sk-verify.sh launch          # headless; optional arg: another notes folder
.claude/skills/verify-sidekick/sk-verify.sh launch --foreground   # only for focus, drags, hotkey; ask Oguz first
```

It runs `swift build` (debug), then `Scripts/debug-harness/debug-launch.sh`, which copies `Scripts/debug-harness/fixtures` to `$TMPDIR/sidekick-debug/notes`, wraps `.build/debug/Sidekick` in `$TMPDIR/sidekick-debug/SidekickDebug.app` and opens it in the background (`open -g`) with `--debug-headless --debug-port 4567 --debug-notes-folder <copy>`. Ready is the line `READY pid=… url=… notes=…`: the harness answers and the store has loaded its notes (not only "the process is up"). The panel is still hidden: `curl -s -X POST localhost:4567/summon` shows it.

A folder outside the repo is used in place, not copied: pass only a throwaway folder (an empty one is valid and gives an app with no notes). Ready then means the store lists every `.md` file of that folder.

## Doctor

```bash
.claude/skills/verify-sidekick/sk-verify.sh doctor          # read-only; exit 0 = worth driving
```

Checks: screen unlocked; port 4567 is owned by the scratch debug bundle and by the pid `launch` recorded; the bundle binary is the current debug build; no source file is newer than the build; the notes folder is not inside the repo and not the real one; `/state` answers and lists every `.md` file of the folder. Run it first whenever something looks off. Any `FAIL` line says what to do (mostly: `launch` again).

## Drive

Python helper (`skv.py` in this folder, over `Scripts/debug-harness/sk.py`):

```python
import sys; sys.path.insert(0, ".claude/skills/verify-sidekick"); import skv; from skv import sk
sk.call("POST", "/summon")                      # show the panel
n = skv.open_note("Plain paragraph first")      # select by title (case and hyphens ignored), waits for the editor
skv.type_("text\n")                             # one real key event per character; "\n" is Return
sk.call("POST", "/focus", {"target": "title"})  # or "search"; then type into that field:
sk.call("POST", "/type", {"text": "New title", "to": "focused"})
sk.call("POST", "/menu", {"path": ["Note", "Pin"]})                     # choose a menu item
skv.key("b", "cmd")                             # menu shortcut; mods: cmd, shift, opt, ctrl
skv.named("left", "shift")                      # return tab space delete forwarddelete escape left right up down home end
sk.select(0, 5)                                 # set the selection (location, length)
s = skv.wait(lambda s: s["panelVisible"], "panel visible")              # poll /state, never a fixed sleep
b = skv.wait_file(n["filename"], lambda b: b and b"text" in b, "save")  # poll the saved file under skv.NOTES
sk.shot("/abs/path/out.png")                    # PNG of the panel window; region="editor" crops to the text
```

Harness endpoints (JSON; full list at the top of `Sources/Sidekick/Debug/DebugHarness.swift`):

| Call | Does |
|---|---|
| `GET /state` | `notes[]` (`id`, `title`, `filename`, `bodyLength`), `selectedNoteID`, `selectedNoteBody`, `panelVisible`, `panelIsKey`, `windowFrame`, `windowNumber`, `editor` (`text`, `markdown`, `blocks`, `selection`, `lineCount`, `caretRect`) or `null` when no note is shown |
| `GET /glyphs` | per character: `index`, `x`, `fragment` (line rect), `hidden`; text-container coordinates for `/click` |
| `POST /summon`, `/dismiss` | show or hide the panel (same path as the global hotkey) |
| `POST /open {"id"}` or `{"none": true}` | select a note, or none |
| `POST /key {"chars","mods"}` or `{"key","mods"}` | one real key press; with `cmd` it goes through the main menu; returns `route` (`menu`, `menu-headless`, `event`) |
| `POST /type {"text"}` | real key presses into the editor |
| `/key`, `/type` with `"to": "focused"` | to the field that has the caret (title or search after `/focus`) instead of the editor |
| `/key`, `/type` with `"window": "settings"` or `"welcome"` | to that window's first responder (welcome: `{"key": "return"}` presses Start writing) |
| `POST /menu {"path": ["Note", "Pin"]}` | chooses a main-menu item; refuses a disabled one |
| `POST /click {"x","y","count","mods","drag_to"}` | editor click, or `"space":"window","button":"middle"` on a sidebar row. Use `"window":"delete","space":"window"` for its popover buttons |
| `POST /select {"location","length"}` | set the selection directly (setup only, not a user path) |
| `POST /set {"text"}` | replace the body with markdown (setup only) |
| `POST /search {"query"}` | set the sidebar search text |
| `POST /focus {"target":"title"}` or `{"target":"search"}` | caret into the title field, or the search field (as Find > Search Notes) |
| `POST /delete` | Requests confirmation for the selected note. Check `pendingDeleteID` in `/state` |
| `POST /settings` | open Settings inside the panel and return the panel’s `windowNumber` |
| `POST /appearance {"mode"}` | `light`, `dark` or `system`, for this app only |
| `POST /screenshot {"path","region","window"}` | PNG of the panel (`region`: `confirmation` includes the delete popover and row, or `window`: `delete`, `settings`, `guide`, `welcome`); `path` must be absolute; returns `inkFraction` (0 = nothing painted) |

Click a character: `g = {i["index"]: i for i in sk.glyphs()["glyphs"] if "fragment" in i}`, then `sk.click(g[21]["x"] + 1.5, g[21]["fragment"]["y"] + g[21]["fragment"]["h"] / 2)`. `sk.py sweep "<title>"` clicks every glyph of a note and reports caret mismatches.

Use `/screenshot` with `"window": "settings"` for the panel while `showingSettings` is true. The separate `"welcome"` window draws with inactive title-bar buttons headless. The panel against the screen edge needs `--foreground`: `screencapture -x -R x,y,w,h out.png` (top-left origin; `windowFrame` is bottom-left origin); headless the screen shows the desktop there.

Drive rules:
- `/key` and `/type` go to the note editor unless `to`/`window` says otherwise. Never use System Events keystrokes, `cliclick` or posted `CGEvent`s in a headless run: they go to whatever app Oguz has in front. They are for `--foreground` runs only, after asking him, and after checking the debug pid is frontmost.
- Headless, a ⌘ shortcut whose menu item acts on the first responder (Undo, Copy, Select All…) has no key window to act on, so the harness walks the panel's responder chain to the target, validates the item there and sends its action (`route: "menu-headless"`). Items with a fixed target (Format, Note, File) go through the main menu as usual.
- ⌘C, ⌘X and ⌘V use the real system pasteboard, headless or not: they replace what Oguz copied.
- `/select`, `/set`, `/search`, `/open` set state directly. Use them for setup. The behavior under proof must come from `/key`, `/type` or `/click`.
- Check every visual change in `light` and `dark`.

## Evidence

```bash
E=$(.claude/skills/verify-sidekick/sk-verify.sh evidence <slug>)    # .scratch/verify-evidence/<date>-<slug>/ (gitignored)
```

A proof holds, per journey: a screenshot before and after the action; the `/state` fields that show the result (`editor.markdown`, `editor.blocks`, `notes[]`); and for anything that saves, the file from `$TMPDIR/sidekick-debug/notes` copied before and after. Standards:
- Exercise the user path (keys, clicks, menu shortcuts), not `/set` or `/select`.
- Capture the action and the resulting state, not only the last screen. Look at each screenshot; `inkFraction` near 0 means a blank capture.
- Verify the side effect on disk: saves are debounced 500 ms, so poll with `skv.wait_file`. The file is the truth in this app; `/state` alone is not proof of a save.
- No mocks. The only stand-in is the notes folder (a copy of the fixtures), which the app's own `--debug-notes-folder` flag isolates.
- Report the feature file and sub-feature id with the artifacts. Report a path you could not drive as not verified; do not replace it with another entry point.

## Cleanup

```bash
.claude/skills/verify-sidekick/sk-verify.sh cleanup
```

Stops the pid that `launch` recorded (only if it still runs the scratch bundle; never by process name), then removes `$TMPDIR/sidekick-debug` (bundle and notes copy; a notes folder you passed yourself is yours to remove). Evidence in `.scratch/verify-evidence/` stays. Run it after a failed run too. Copy any saved note you need as proof into the evidence folder before cleanup.

## Gotchas

- Fixture titles change with a local-only file: with `Scripts/debug-harness/fixtures/.index.json` present (gitignored), the app's one-time migration renames the copies to their titles (`Heading one.md`); without it they keep `heading-one.md`. `skv.note()` accepts both. The links fixture gets a long title from its first line: select it with `[n for n in sk.state()["notes"] if n["bodyLength"] == 262][0]`.
- Fixture notes: "Above the rule" (dividers and italics), "Above the rule 2" (dividers), "Heading one" (heading, italic, code, link, checklist), "Plain paragraph first" (bullets, checklist, numbers, quote), the links note.
- For All notes search, compare `search.resultID` with `selectedNoteID` in `/state`. Capture the results list and preview together. Use `/click` with `"moveOnly":true` for pointer movement within the debug window.
- The welcome card (or a welcome window with existing notes) shows on launch when the debug preferences have none of `firstRunSeen`, `panelWidth`, `lastSelectedNoteFilename`. To force it: `defaults delete com.oguzoral.SidekickDebug firstRunSeen` (same for the other two keys), then `launch`. This also re-runs the one-time file migration, on the copy.
- Do not change **Notes Folder** in the debug copy's Settings: that key lives in a suite shared with the installed app (`com.oguzoral.Sidekick.shared`) and would move the real app's folder. Do not toggle launch at login there either.
- The debug copy registers a global hotkey too, possibly the same one as the installed app. Use `/summon`, not the hotkey.
- Redo is `sk.call("POST", "/key", {"chars": "Z", "mods": ["cmd", "shift"]})`, with a capital `Z`. `skv.key("z", "cmd", "shift")` matches Undo (⌘Z) in the menu, so it undoes a second time and looks like a redo that deletes text.
- Delete moves the file to the system Trash. Undo it (`skv.key("z", "cmd")` right after) or expect a file of the copy in `~/.Trash`.
- `--debug-port 0` is rejected. NSLog lines of the bundle launch do not reach `log show`: to read them run `.build/debug/Sidekick --debug-port 4567 --debug-notes-folder <scratch folder> 2>&1 | tee log.txt` (then stop that process by its pid).
- `swift test` puts its editor windows behind the desktop too (`HeadlessMode.moveBehindDesktop`), so it does not show windows on Oguz's screen or take his keyboard. A new test that shows a window does the same.
- `swift test` covers the note document, editor, open note and store without a screen. This skill proves the assembled app; it does not replace the tests.

## Helpers

- `sk-verify.sh launch [--foreground] [notes-folder] | doctor | cleanup | evidence <slug>`: instance lifetime and the evidence folder (invocations above).
- `skv.py`: `note`, `open_note`, `wait`, `wait_file`, `key`, `named`, `type_`, `NOTES`, and `sk` (the raw driver: `call`, `state`, `glyphs`, `click`, `select`, `shot`).
