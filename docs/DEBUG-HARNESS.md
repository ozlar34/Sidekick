# Debug harness (for automated UI diagnosis)

The harness is compiled into debug builds only (`#if DEBUG`); a release build contains none of it.
Launch the debug binary with `--debug-port <n>` to start a localhost control
server that can summon the panel, open notes, synthesize real clicks and
keystrokes, dump caret and glyph geometry, and screenshot the panel window.
Pair it with `--debug-notes-folder <path>` so the run never touches your
real notes:

```
swift build
.build/debug/Sidekick --debug-port 4567 --debug-notes-folder /tmp/sidekick-fixtures
curl -X POST localhost:4567/summon
curl localhost:4567/state
curl -X POST localhost:4567/click -d '{"x":120,"y":10}'
curl -X POST localhost:4567/screenshot -d '{"path":"/tmp/panel.png","region":"editor"}'
```

Add `--debug-headless` and the app never activates and its windows sit behind the
desktop: the harness drives it while you keep using the Mac (`open -g` the bundle
so LaunchServices does not bring it forward either). `.claude/skills/verify-sidekick/sk-verify.sh launch`
does this by default.

`/state` reports the editor's `blocks` (block kinds), `markdown` and `lineCount`, and `/set` takes markdown.

With the panel shown, `GET /accessibility` returns the panel’s accessibility elements in tree order, with depth, role, label, value, help and state when available. It reads up to 512 elements at depths 0–31. It skips note body values. Labels, file paths and title fields can contain personal information, so use the fixture folder.

Compare `/state` fields `toolbarFocus`, `formattingFocus` and `settingsFocus` with the selected and enabled controls. For example, moving to a different style in Aa should leave the applied style selected. Headless checks cannot confirm VoiceOver speech or cursor movement.

Endpoints are listed at the top of `Sources/Sidekick/Debug/DebugHarness.swift`.
Without the flag the harness is inert.

`Scripts/debug-harness/` holds a bundle launcher (`debug-launch.sh <notes-folder>`),
a Python driver (`sk.py sweep <note title>` runs a geometric caret sweep that
clicks every glyph and reports caret mismatches), and fixture notes covering
links, lists, checklists, and dividers.
