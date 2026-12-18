# Changelog

All notable changes to Sidekick are listed here, newest first.
The format follows [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

## [1.7.0-rc.1] - 2026-12-18

### Added
- Press ⌥⌘T in a note to focus the toolbar. Arrow keys move the outline and show each tool’s name and shortcut. Press Return to use a tool or Escape to keep writing.
- Navigate Settings and the Aa menu with Tab or the arrow keys. A blue outline follows the highlighted control. Press ⇧⌘F in a note to open Aa and Escape to close it without changing your selection.
- Press ⌥⌘S to browse notes. The blue highlight follows the arrow keys while the color stripe stays on the open note. Return opens the highlighted note and Escape takes you back to your text.
- Copy a code block with one click. The button briefly shows a checkmark, and the copied text keeps indentation and line breaks.
- When All notes finds no matches, create a note in Unsorted using the search text as its title, or clear the search to see all notes again.
- Start writing on first launch, change the global shortcut in the welcome card, or open Discover Sidekick. Reopen the guide from Help or by right-clicking the menu bar icon.
- Checklists show a progress ring and count for each section. Completed tasks get a green check and dimmed text. Any strikethrough you apply stays intact.
- Select text to format it in a floating toolbar. Click … for more styles or press Escape to dismiss it without losing the selection.
- Middle-click a note in the sidebar to request deletion. A confirmation appears beside the note before it moves to the Trash, including when you use either menu.
- Folders. A folder in the sidebar is a real folder in your notes folder, one level deep: folders you already have there show up, and Shift+Cmd+N makes a new one. Deleting a folder keeps its notes.
- Drag a note to change its place, to put it in a folder or take it out, or to pin it. Drag a folder to change its place.

### Changed
- Screen readers can identify the note title and toolbar, read shortcut help in Aa, and get the width and folder state in Settings. Hidden notes and controls behind menus stay out of the way.
- A rounded outline shows when you’re editing the note title. Press Tab or Return to go back to the note.
- The bottom toolbar now labels Find and groups the formatting buttons. The search field shows the match count, with larger arrows below it and an expandable Replace row for the open note.
- Links have a soft blue tint. Tables and code blocks have rounded edges, with subtle row separators and a thin line between sections.
- The sidebar now slides over the compact editor. Follow a note as it moves into Pinned, and see the checklist count turn green when you finish the last task. Reduce Motion skips the movement.
- Settings opens inside the panel. Expand Notes folder to move notes into an empty folder or open a different library.
- New installs default to `~/Sidekick`. The welcome card offers On My Mac, iCloud Drive and Choose Folder. Updating keeps existing libraries in place.
- Sidekick’s new icon is a masked note with a red-orange cape. The mask also appears in the menu bar.
- Notes have more space between lines, smaller headings and an opening quotation mark beside each block quote.
- New Note uses ⌘T only. New Folder still uses ⇧⌘N.
- New notes open with the cursor in the body. Click the title or press ⇧Tab at the start of the note to rename it.
- After a delete, Undo floats above the toolbar for three seconds. Hovering pauses the countdown. ⌘Z still works after the message fades until you edit text.
- The note title is smaller, so a longer title fits before it ends in "…", and it no longer competes with a heading in the note. Point at a cut title to read it in full.
- The sidebar groups notes into cards for Pinned, folders and Unsorted. Unsorted holds notes outside folders. Each title has the last edit time or date underneath it. The selected note uses its folder’s color. Text previews appear in search results.
- Under the note title, a line says when the note was last edited and which folder it is in. The title and toolbar area has the same white as the text.
- "No Note Selected" has a New Note button. The tooltip of the + button shows Cmd+T.
- When the panel appears, you can type into the open note straight away, without clicking it first.
- A new note scrolls into view in the sidebar, and so does the selected note when you clear a search.
- Opening a search result with Return or a click scrolls the note to the first match and puts the cursor after it.
- If the panel's display goes away while the panel is open, the panel moves onto a screen you have.
- All notes search previews the highlighted result as you hover or use the arrow keys. Esc returns to your draft. Results show highlighted matches and the folder or Unsorted.
- The sidebar magnifying glass opens search across all notes, even in compact mode.
- Notes whose titles start with the same long words show the word that tells them apart, such as "Winter… agenda". Point at one to read the full title.
- An open, empty folder has a "New note here" button.
- The "File changed on disk" notice explains both choices, and its buttons say "Keep My Edits" and "Reload from Disk".

### Fixed
- Edits from another app now appear automatically when it writes directly into a note or restores an earlier version of its text.
- If an edit is still unsaved when you quit, Sidekick offers to reopen the note for review before you lose your changes. If another app moved or removed the original, you can save a copy in Unsorted.

## [1.6.0] - 2026-12-15

### Added
- Rich text pasted from a web page or a mail keeps its links.
- Pasting an address onto selected text makes it a link, and Cmd+K on selected text fills the Address field with an address you copied.
- A link or tab dragged in from a browser becomes a link on the page title.
- Search also finds a note by the address of a link in it.
- Links can show the site's icon (Settings, off by default). Addresses on your local network never get an icon or a request.
- Cmd+T makes a new note, like Cmd+N.

### Fixed
- The downloaded app shows Sidekick's own menu bar icon instead of a generic symbol.
- A rich link pasted into a code block or a table cell goes in as plain text.

## [1.5.2] - 2026-12-10

### Fixed
- The universal (Apple Silicon and Intel) download builds again. Version 1.5.1 was never published because its build failed, so this is the first download with its changes: the new link card, the typed-address and list-marker fixes, and Reload Notes updating the open note.

## [1.5.1] - 2026-12-10

### Changed
- Links have one look and one card: a link is a chip in the link color that never runs past its line, and Cmd+K or a click on a link opens a card with Text and Address fields and Open, Copy and Remove.

### Fixed
- A web address typed with nothing after it becomes a link when the caret leaves it; a link you removed or undid stays plain text.
- The checkbox, bullet or number of an empty list line no longer jumps when you start typing, and no longer disappears from the last line.
- Reload Notes (Cmd+R) also updates the open note when another app changed its file.

## [1.5.0] - 2026-12-04

### Added
- Install without Xcode: a universal app is attached to each GitHub release, and a welcome window on first launch shows the shortcut and where notes are saved.
- Search all notes (Shift+Cmd+F) and find in the open note (Cmd+F, Cmd+G).
- A deleted note can be brought back with Undo in the bar under the editor or with Cmd+Z.
- Plain addresses such as example.com, www.example.com or a mail address look like links and open with Cmd+click.

### Changed
- A new editor: markdown you did not touch is saved exactly as you wrote it, and it handles lists, checklists, quotes, code blocks, tables, copy, paste and drag and drop.
- Notes are just the files in your folder, and a note's title is its file name. Existing notes move over once, on first launch.
- The panel floats off the screen edge with all four corners rounded; Panel Width is a slider; sidebar rows show the time and the first line of each note.

### Fixed
- Many caret and arrow-key fixes around dividers, checklists, links and hidden formatting; Cmd+Z undoes typing again; press-and-hold accents work.

## [1.4] - 2026-05-31

### Added
- Type /hr to insert a divider.
- Bold, italic and the other inline styles can be turned on with no selection and apply to what you type next.

### Changed
- A note changed by another app reloads by itself when you have no unsaved edits; otherwise a clearer banner asks what to do.

### Fixed
- The caret no longer gets stuck on a divider, and a --- inside a code block stays text.
- A failed read no longer empties a note or the note list.

## [1.3] - 2026-05-23

### Added
- A separate title field above each note.
- Apple Notes-style checklists, a formatting popover and a Heading menu; quotes, dividers (---) and tables show as formatted.
- Long web addresses show as compact link chips.
- A Show in Dock setting, and a sidebar you can widen by dragging.

### Changed
- New look: the Geist font, stronger headings, a redesigned toolbar and rounded panel corners.
- Notes are saved in ~/Library/Application Support/Sidekick by default.
- The panel stays open until you press the shortcut or Escape; a click on the menu bar icon opens it, and a right-click shows Settings and Quit.

## [1.2] - 2026-04-20

### Changed
- Formatting shows in place as you write: markdown markers are hidden, and the separate preview mode is gone.

### Added
- Cmd+click opens a link.
- Toolbar format buttons turn a style off again when it is already on.

## [1.1] - 2026-04-19

### Added
- First release: a global shortcut slides a notes panel in from the side of the screen, and Escape hides it.
- Notes are plain .md files in a folder you choose, and changes made by other apps show up in the panel.
- A sidebar to switch, pin, reorder and delete notes (deleted notes go to the Trash), and a resizable panel.
- A formatting toolbar, a Format menu with shortcuts, a menu bar icon and a Settings window for the shortcut.

[Unreleased]: https://github.com/ozlar34/Sidekick/compare/v1.6.0...HEAD
[1.6.0]: https://github.com/ozlar34/Sidekick/compare/v1.5.2...v1.6.0
[1.5.2]: https://github.com/ozlar34/Sidekick/compare/v1.5.1...v1.5.2
[1.5.1]: https://github.com/ozlar34/Sidekick/compare/v1.5.0...v1.5.1
[1.5.0]: https://github.com/ozlar34/Sidekick/compare/v1.4...v1.5.0
[1.4]: https://github.com/ozlar34/Sidekick/compare/v1.3...v1.4
[1.3]: https://github.com/ozlar34/Sidekick/compare/v1.2...v1.3
[1.2]: https://github.com/ozlar34/Sidekick/compare/v1.1...v1.2
[1.1]: https://github.com/ozlar34/Sidekick/releases/tag/v1.1
