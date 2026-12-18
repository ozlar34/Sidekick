# Sidekick design plan

Review one area at a time. Show all options side by side in a new Orca tab with matching sample notes, light and dark appearances and the relevant panel widths. Include PNGs in chat. Try the interactions before approving each change.

## Current direction

- Keep the panel quick to summon and ready for typing. Use Unsorted for notes outside folders.
- Give new users a short welcome card with a customizable shortcut. Keep the full guide available in Discover Sidekick.
- Keep Settings inside the panel. Use a local Markdown folder by default. Make moving notes and opening another library separate choices.
- Show the last edit time or date under note titles. Reserve text snippets for search results.
- Keep “New note here” in empty folders. When All notes finds nothing, show Dash and offer to create a note in Unsorted from the query or clear the search.
- Use Glide for short, 180 ms transitions. Keep the editor in place while the compact library slides over it. Let the completion ring turn green with a small pulse when the last task is checked. Respect Reduce Motion.
- Use Soft for tinted links, rounded tables and code. Pair it with Airy’s plain divider. Give each code block a copy button that briefly turns into a checkmark.
- Use Soft focus for keyboard browsing. Keep the open note’s color stripe while a blue outline and Return cue mark the keyboard target.
- Group formatting tools beside a labeled Find button. Keep the count in the search field, pair the result arrows and show Replace only for the open note.
- Show a rounded outline while the note title has focus. Keep the edit date and folder visible, and leave the text in place.
- Outline the focused row in Settings and Aa. Keep the current style checked while browsing formatting commands. Open Aa with ⇧⌘F.
- Show the tool name and shortcut above the focused button. Keep the buttons in place. Press ⌥⌘T to start and skip unavailable actions as the outline moves.
- Group the editor, toolbar and notes list for assistive navigation. Expose shortcut names and current values once. Keep controls behind Settings and Aa out of the accessibility tree.

## Release candidate

Test 1.7.0-rc.1 in daily use before starting sync. Check the first keystroke after the global shortcut, real drag and drop, and the Review Edits prompt when quitting with a conflict. Use disposable notes for conflict tests.

## Next review

**Live VoiceOver check.** The headless review covered labels, shortcuts, selected styles, values and hidden controls at 320, 420, 480 and 560 pt. A live session is still needed to check the spoken announcements and VoiceOver cursor when opening Aa, switching to Settings and returning to a selection.

## Product priorities

Keep Sidekick Mac-only. Plan features that work without a paid Apple Developer Program membership.

1. **Sync between Macs.** Evaluate using the same user-chosen Markdown folder in iCloud Drive on both Macs. Keep local storage as the default. Review setup on a second Mac, offline access, conflicting edits and recovery before committing to a sync design.

**On hold — Personal knowledge across sessions.** Explore how a compatible assistant could recall decisions from user-selected notes, cite the source, and propose updates as plans change. Review the experience before building it. Consider Simply and other AI tools.
