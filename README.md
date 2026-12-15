![Sidekick — hotkey-summoned, edge-anchored notes panel for macOS](docs/banner.png)

# Sidekick

Sidekick is a notes panel for macOS. Press a global shortcut and a panel slides in from the right edge of the screen. You write, then press the shortcut or Escape and it goes away. Each note is a plain `.md` file in a folder you choose, so any other app can open it. The idea is close to SideNotes; the difference is that your notes stay plain files.

![Sidekick edge panel summoned with the formatting toolbar and a sample note](docs/sidekick.png)

## Features

- A global shortcut shows and hides the panel. The panel floats at the screen edge and stays out of the way.
- A rich-text editor over plain markdown. Formatting shows as formatting, not as markers: bold, italic, underline, strikethrough, inline code, links, headings, lists, checklists, quotes, dividers, code blocks and tables.
- Your files stay as you wrote them. A block you did not touch is saved byte for byte, so your markdown keeps its spelling (`__bold__`, `*` bullets, CRLF line endings).
- One `.md` file per note, in a folder you choose. A note's title is its file name. Changes made by other apps show up in the panel.
- A sidebar to switch, pin and delete notes, and to drag them into the order you want.
- Folders, one level deep. Each one is a real folder on disk, so Finder and other apps show the same structure.
- Deleted notes go to the Trash, and Undo brings one back.
- Search all notes, and find in the open note.
- Native macOS app (Swift, SwiftUI and AppKit). No Electron, no web view.

What changed in each version, and what comes in the next one, is in [CHANGELOG.md](CHANGELOG.md).

## Install

Requires macOS 14 or later. The app is a universal build (Apple Silicon and Intel); it is tested on Apple Silicon only.

**Why macOS blocks it.** Sidekick is not notarized by Apple. Notarization needs a paid Apple Developer account, and this free project does not have one. So the first time you open the app, macOS says it cannot check it and does not open it. The source code is open: you can read it, or [build the app yourself](#build-from-source).

1. Download `Sidekick-<version>.zip` from the [latest release](https://github.com/ozlar34/Sidekick/releases/latest).
2. Unzip it and move `Sidekick.app` to your Applications folder.
3. Open `Sidekick.app`. macOS blocks it and shows “Sidekick” Not Opened. Click **Done**, not **Move to Trash**.
4. Open System Settings → Privacy & Security and scroll down to Security. Next to the message about Sidekick, click **Open Anyway**. Confirm, and enter your login password when asked. The button shows for about an hour after you tried to open the app.
5. Open Sidekick again. macOS remembers your choice, so later launches open normally.

On macOS 15 and later, Control-click → Open no longer gets past this block; use step 4.

If step 4 does not work, you can remove the download mark in Terminal instead, then open the app:

```
xattr -dr com.apple.quarantine /Applications/Sidekick.app
```

On first launch, a welcome window shows the global shortcut and where notes are saved.

## Use

Press **Control-Option-Command-N** (⌃⌥⌘N) to show or hide the panel. You can change this shortcut in Settings. A click on the Sidekick icon in the menu bar also shows the panel; a right-click shows Settings and Quit.

Notes are saved in `~/Library/Application Support/Sidekick` until you choose another folder in Settings.

### Keyboard shortcuts

| Action | Keys |
| --- | --- |
| Show or hide the panel (anywhere) | ⌃⌥⌘N |
| Hide the panel (first closes the find bar or clears a search) | Escape |
| New note | ⌘N or ⌘T |
| New folder | ⇧⌘N |
| Reload notes from the folder | ⌘R |
| Search all notes | ⇧⌘F |
| Find in note, next, previous | ⌘F, ⌘G, ⇧⌘G |
| Use selection for Find | ⌘E |
| Undo, redo | ⌘Z, ⇧⌘Z |
| Undo the last note delete (right after it) | ⌘Z |
| Bold, italic, underline | ⌘B, ⌘I, ⌘U |
| Strikethrough | ⇧⌘X |
| Inline code | ⌥⌘C |
| Link (add or edit) | ⌘K |
| Bulleted list, numbered list, quote | ⇧⌘8, ⇧⌘7, ⇧⌘9 |
| Checklist | ⇧⌘L |
| Heading 1, 2, 3, body text | ⌥⌘1, ⌥⌘2, ⌥⌘3, ⌥⌘0 |
| Open a link | ⌘-click |
| Move from the title to the note | Return or Tab |
| Insert a divider | type `/hr` or `/divider` on an empty line |
| Settings | ⌘, |

Cut, copy, paste and select all use the usual ⌘X, ⌘C, ⌘V and ⌘A. Deleting a note has no shortcut on purpose; use the Note menu or the sidebar.

## Privacy

- No account, no telemetry, no analytics, no crash reports.
- Your notes are files in your folder. Sidekick sends them nowhere.
- By default, Sidekick makes no network requests.
- One setting makes requests: "Show Site Icons in Links" (off by default). When you turn it on, Sidekick asks each linked site for `https://<site>/favicon.ico`, without cookies, and keeps the icon in your Caches folder (`~/Library/Caches`), not in your notes. Links to addresses on your local network never get an icon or a request.
- A ⌘-click on a link opens it in your default browser.

## Updating

Sidekick does not update itself. To update, download the new zip from [Releases](https://github.com/ozlar34/Sidekick/releases) and replace the app in your Applications folder. Your notes are not in the app, so they stay. To get a notice when a new version comes out, use **Watch → Custom → Releases** on the GitHub repository page. [CHANGELOG.md](CHANGELOG.md) lists what changed in each version.

## Build from source

Requires Xcode 15 or later (Swift 5.9 or later).

```
./build-and-run.sh
```

This builds a release app to `/Applications/Sidekick.app` and opens it.

To make the release zip: `Scripts/package.sh <version>` writes `dist/Sidekick-<version>.zip`.

How the code is laid out: [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md). Tests run with `swift test`; CI runs them on every push and pull request. Debug builds have a control server for automated UI tests: see [docs/DEBUG-HARNESS.md](docs/DEBUG-HARNESS.md).

Sidekick was built with the help of [Claude Code](https://claude.ai/code).

## Contributing

Bug reports, ideas and pull requests are welcome. See [CONTRIBUTING.md](CONTRIBUTING.md). To report a security problem, see [SECURITY.md](SECURITY.md).

## License

MIT. See [LICENSE](LICENSE).
