---
name: verify-sidekick
description: Launch the Sidekick macOS notes panel (debug build) on a scratch notes folder, drive it through its in-app HTTP debug harness the way a user would (real key and mouse events), and capture proof (screenshots, editor state, saved .md files). Use to prove a user-facing change works, for /verify on this repo, or before a commit that touches the panel, editor, sidebar or note store.
---

# Verify Sidekick

Sidekick is a hotkey-summoned notes panel (Swift, SwiftUI + AppKit). Its debug build contains an HTTP control server (`Sources/Sidekick/Debug`, `#if DEBUG` only) on `127.0.0.1:4567`. All commands run from the repo root. The feature recipes are in [`features/`](features/README.md): read that index, then the file of the feature you verify.

Limits, read first:
- **Needs Xcode; check which Mac you are on.** Do not assume a machine: run `xcode-select -p` (it must point into Xcode.app). The Command Line Tools alone have no XCTest and no SwiftUI macros, so `swift build` and `swift test` fail without Xcode. The Mini (since 2026-12-16) and the work MacBook Air (since 2026-12-17) have Xcode 27.3; on both, `swift build`, `swift test`, `launch` and screenshots work. GitHub runs the full `swift test` after each push (`.github/workflows/test.yml`); check that run. The repo is public: never push a branch to GitHub only to get CI. *(Oguz, 2026-12-11; machine-neutral 2026-12-17)*
- **Needs an unlocked console and an awake display.** With a locked screen the app cannot activate and captures are blank. A sleeping display (the Mini has no monitor) makes every capture black: `launch` wakes it with `caffeinate -u -t 2`; if it sleeps again during a run, run that again. `launch` and `doctor` check both.
- **One debug instance at a time.** Port (4567), scratch bundle and notes copy are fixed. Do not start a second run in parallel.
- **The installed Sidekick may stay open.** The debug copy has its own bundle id (`com.oguzoral.SidekickDebug`), so its preferences are separate, and it runs on a copy of the notes. Never drive, stop or reconfigure `/Applications/Sidekick.app`.

## Launch

```bash
.claude/skills/verify-sidekick/sk-verify.sh launch          # optional arg: another notes folder
```

It runs `swift build` (debug), then `Scripts/debug-harness/debug-launch.sh`, which copies `Scripts/debug-harness/fixtures` to `$TMPDIR/sidekick-debug/notes`, wraps `.build/debug/Sidekick` in `$TMPDIR/sidekick-debug/SidekickDebug.app` and opens it with `--debug-port 4567 --debug-notes-folder <copy>`. Ready is the line `READY pid=… url=… notes=…`: the harness answers and the store has loaded its notes (not only "the process is up"). The panel is still hidden: `curl -s -X POST localhost:4567/summon` shows it.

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
| `POST /key {"chars","mods"}` or `{"key","mods"}` | one real key press; with `cmd` it goes through the main menu |
| `POST /type {"text"}` | real key presses into the editor |
| `POST /click {"x","y","count","mods","drag_to"}` | real mouse click in the editor; returns the new `selection` |
| `POST /select {"location","length"}` | set the selection directly (setup only, not a user path) |
| `POST /set {"text"}` | replace the body with markdown (setup only) |
| `POST /search {"query"}` | set the sidebar search text |
| `POST /focus {"target":"title"}` | caret into the title field |
| `POST /delete` | Note > Delete on the selected note |
| `POST /settings` | open Settings, returns its `windowNumber` |
| `POST /appearance {"mode"}` | `light`, `dark` or `system`, for this app only |
| `POST /screenshot {"path","region"}` | PNG of the panel; returns `inkFraction` (0 = nothing painted) |

Click a character: `g = {i["index"]: i for i in sk.glyphs()["glyphs"] if "fragment" in i}`, then `sk.click(g[21]["x"] + 1.5, g[21]["fragment"]["y"] + g[21]["fragment"]["h"] / 2)`. `sk.py sweep "<title>"` clicks every glyph of a note and reports caret mismatches.

Other windows (Settings, the welcome window): capture with `screencapture -x -l <windowNumber> out.png`. The panel against the screen edge: `screencapture -x -R x,y,w,h out.png` (top-left origin; `windowFrame` is bottom-left origin).

Drive rules:
- `/key` and `/type` always go to the note editor and need a shown note. Text for another field (title, search, Settings) needs System Events keystrokes, and those go to the frontmost app: first confirm the debug pid is frontmost and `panelIsKey` is true, otherwise do not type.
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
- Search results are not in `/state`. Prove search with a screenshot of the sidebar plus `selectedNoteID`.
- The welcome window ("Welcome to Sidekick") shows on launch when the debug preferences have none of `firstRunSeen`, `panelWidth`, `lastSelectedNoteFilename`. To force it: `defaults delete com.oguzoral.SidekickDebug firstRunSeen` (same for the other two keys), then `launch`. This also re-runs the one-time file migration, on the copy.
- Do not change **Notes Folder** in the debug copy's Settings: that key lives in a suite shared with the installed app (`com.oguzoral.Sidekick.shared`) and would move the real app's folder. Do not toggle launch at login there either.
- The debug copy registers a global hotkey too, possibly the same one as the installed app. Use `/summon`, not the hotkey.
- Redo is `sk.call("POST", "/key", {"chars": "Z", "mods": ["cmd", "shift"]})`, with a capital `Z`. `skv.key("z", "cmd", "shift")` matches Undo (⌘Z) in the menu, so it undoes a second time and looks like a redo that deletes text.
- Delete moves the file to the system Trash. Undo it (`skv.key("z", "cmd")` right after) or expect a file of the copy in `~/.Trash`.
- `--debug-port 0` is rejected. NSLog lines of the bundle launch do not reach `log show`: to read them run `.build/debug/Sidekick --debug-port 4567 --debug-notes-folder <scratch folder> 2>&1 | tee log.txt` (then stop that process by its pid).
- `swift test` covers the note document, editor, open note and store without a screen. This skill proves the assembled app; it does not replace the tests.

## Helpers

- `sk-verify.sh launch [notes-folder] | doctor | cleanup | evidence <slug>`: instance lifetime and the evidence folder (invocations above).
- `skv.py`: `note`, `open_note`, `wait`, `wait_file`, `key`, `named`, `type_`, `NOTES`, and `sk` (the raw driver: `call`, `state`, `glyphs`, `click`, `select`, `shot`).
