# Panel, Settings, welcome window

The panel slides in at the right screen edge on the global hotkey and slides out again. Settings holds the hotkey, the notes folder and the Dock option. A welcome window shows once on a new install.

## Sub-features

- `panel-summon` the panel shows at the right edge of the screen, 8 pt inside the usable area, and takes key focus.
- `panel-dismiss` the panel hides, and pending edits are saved first.
- `panel-appearance` the panel reads well in light and in dark mode.
- `settings-open` ⌘, opens the "Sidekick Settings" window.
- `first-run` the "Welcome to Sidekick" window shows once, with the hotkey and the notes folder.

## How to get to it (user POV)

- Global hotkey (default ⌃⌥⌘N), or the menu bar icon > Toggle Sidekick Panel.
- Settings: ⌘, with the panel open, the gear button at the top of the sidebar, or the menu bar icon > Settings.
- Welcome window: first launch of an install with no saved state.

## Driving it with the debug harness

Preconditions:

- Baseline state. For `first-run`: before `launch`, run `defaults delete com.oguzoral.SidekickDebug firstRunSeen; defaults delete com.oguzoral.SidekickDebug panelWidth; defaults delete com.oguzoral.SidekickDebug lastSelectedNoteFilename` (an absent key gives an error line; ignore it).

- **Summon (`panel-summon`).** `sk.call("POST", "/summon")`, then `s = skv.wait(lambda s: s["panelVisible"] and s["panelIsKey"], "panel key")` (headless `panelIsKey` is true whenever the panel is shown; a real activation needs `--foreground`). `s["windowFrame"]` right edge (`x + w`) is 8 less than the right edge of one `s["screens"][i]["visible"]`. `sk.shot(E + "/1-summon.png")`.
- **Dismiss (`panel-dismiss`).** `skv.type_("x")` then at once `sk.call("POST", "/dismiss")`; `skv.wait(lambda s: not s["panelVisible"], "hidden")`. The note file already contains the `x` (flush on dismiss).
- **Appearance (`panel-appearance`).** `sk.call("POST", "/appearance", {"mode": "light"})`, screenshot; the same with `"dark"`; end with `"system"`. Both screenshots are readable (text against background, selected row visible).
- **Settings (`settings-open`).** `w = sk.call("POST", "/settings")["windowNumber"]`, then `sk.call("POST", "/screenshot", {"path": E + "/settings.png", "window": "settings"})`. The capture shows the hotkey recorder, the notes folder and the Dock option.
- **Welcome window (`first-run`).** After a launch with the three keys deleted: `sk.call("POST", "/screenshot", {"path": E + "/welcome.png", "window": "welcome"})` answers (it fails with "welcome window is not shown" otherwise). Its button: `sk.call("POST", "/key", {"key": "return", "window": "welcome"})`. After its button is clicked and the app is launched again, the window does not show.

## Gotchas

- Not run as journeys. Summon, dismiss, appearance and `/settings` answered as written in a probe on 2026-12-09; the welcome window showed on a launch with empty debug preferences.
- `/summon` calls the same toggle as the hotkey, but the hotkey registration itself is not driven. A real hotkey press may also toggle the installed Sidekick.
- `/settings` and `/appearance` have no user-path equivalent in the harness; `skv.key(",", "cmd")` is the user path for Settings.
- Do not change the Notes Folder or launch at login in the debug Settings (see `../SKILL.md`, Gotchas). The harness cannot focus a Settings control (Tab did not move focus headless on 2026-12-17): report a Settings change as not verified, or drive it with `--foreground` after asking Oguz.
- Headless the panel sits behind the desktop: for the panel against the screen edge, launch with `--foreground` (ask Oguz first) and use `screencapture -x -R x,y,w,h` (top-left origin; `windowFrame` is bottom-left).
- Deleting the three keys also re-runs the one-time file migration on the notes copy.
