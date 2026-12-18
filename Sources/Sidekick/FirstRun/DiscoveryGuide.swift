import SwiftUI
import KeyboardShortcuts

enum GuideTopic: String, CaseIterable {
    case basics = "Basics", organize = "Organize", writing = "Writing", find = "Search", files = "Files"

    struct Tip {
        let title: String
        let detail: String
        let keys: String?
        init(_ title: String, _ detail: String, _ keys: String? = nil) {
            self.title = title
            self.detail = detail
            self.keys = keys
        }
    }

    var tips: [Tip] {
        switch self {
        case .basics: [
            Tip("Show or hide Sidekick", "Choose a shortcut below or click the menu bar icon."),
            Tip("Start a note", "Type right away. Your note saves automatically.", "⌘T"),
            Tip("Give it a title", "At the start of the note, jump to the title. Return takes you back.", "⇧Tab"),
            Tip("Make room", "Drag the left edge to resize. Use the sidebar button to hide the list, or click Notes in a narrow panel."),
            Tip("Hide the panel", "Escape closes an open search or formatting bubble first.", "Esc")
        ]
        case .organize: [
            Tip("Browse notes", "Move with ↑ and ↓. Use ← and → for folders, Return to open, or Esc to go back.", "⌥⌘S"),
            Tip(NoteRowFormatting.unsorted, "Notes outside folders appear here. Drag a note here to take it out of a folder."),
            Tip("Create a folder", "Use the folder button above the list, then drag notes into the folder.", "⇧⌘N"),
            Tip("Pin and reorder", "Right-click a note to pin it at the top. Drag notes or folders to rearrange them."),
            Tip("Move to Trash", "Middle-click a note or choose Delete from its menu. Check the title before confirming."),
            Tip("Restore a deleted note", "Click Undo or use the shortcut before your next edit.", "⌘Z")
        ]
        case .writing: [
            Tip("Focus the toolbar", "Use ← and → to see each tool’s shortcut. Press Return to use it or Esc to go back to writing.", "⌥⌘T"),
            Tip("Format a selection", "Select text for the floating toolbar. Open Aa for more styles.", "⇧⌘F"),
            Tip("Bold, italic, underline", "Apply a style to the selection.", "⌘B   ⌘I   ⌘U"),
            Tip("Strikethrough and code", "Cross out text or mark it as inline code.", "⇧⌘X   ⌥⌘C"),
            Tip("Headings", "Use levels 1–3. Return to body text with ⌥⌘0.", "⌥⌘1–3"),
            Tip("Bullets, numbers, quotes", "Apply a style to the current paragraph.", "⇧⌘8   ⇧⌘7   ⇧⌘9"),
            Tip("Make a checklist", "Click a circle or press ⌘Return to check a task. Headings group tasks into sections with their own progress rings.", "⇧⌘L"),
            Tip("Add a link", "Select text to link it. Command-click a link to open it.", "⌘K"),
            Tip("Insert a divider", "Type /hr or /divider on a blank line."),
            Tip("Type Markdown", "Start a line with # for a heading, - for a bullet or > for a quote, then press Space. Undo a conversion with ⌘Z."),
            Tip("Code blocks and tables", "Type three backticks on an empty line to start a code block. Sidekick also displays tables in Markdown files.")
        ]
        case .find: [
            Tip("Find in this note", "Open Find and enter a phrase. Use ⌘E to search for selected text.", "⌘F"),
            Tip("Jump between matches", "Go to the next or previous match.", "⌘G   ⇧⌘G"),
            Tip("Search all notes", "Choose All notes in Find or click the magnifying glass above the notes list."),
            Tip("Preview a result", "Hover over a match or use the arrow keys. Your original note stays open.", "↑   ↓"),
            Tip("Open or go back", "Press Return to open a result or Escape to go back to your note.", "↩   Esc")
        ]
        case .files: [
            Tip("Markdown files", "Each note is a .md file. Changing its title renames the file. Folders are real subfolders on your Mac."),
            Tip("Find your files", "Open Settings and choose Reveal in Finder under Notes Folder.", "⌘,"),
            Tip("Change folders", "Open another folder leaves existing notes in place. Move my notes transfers them to an empty folder."),
            Tip("Reload from disk", "External changes appear automatically. You can also reload the notes folder manually.", "⌘R"),
            Tip("Site icons", "Optional in Settings. When enabled, Sidekick contacts linked sites to fetch their icons."),
            Tip("Startup and Dock", "In Settings, choose whether Sidekick opens at login and appears in the Dock.")
        ]
        }
    }
}

private struct DiscoveryGuide: View {
    @State private var topic = GuideTopic.basics

    var body: some View {
        VStack(spacing: 0) {
            Picker("Topic", selection: $topic) {
                ForEach(GuideTopic.allCases, id: \.self) { category in
                    Text(category.rawValue).tag(category)
                }
            }
            .labelsHidden().pickerStyle(.segmented).padding(18)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 17) {
                    ForEach(Array(topic.tips.enumerated()), id: \.offset) { index, tip in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Text(tip.title).font(.system(size: 14, weight: .semibold))
                                Spacer()
                                if let keys = tip.keys { ShortcutLabel(keys: keys) }
                            }
                            Text(tip.detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            if topic == .basics && index == 0 {
                                KeyboardShortcuts.Recorder(for: .togglePanel)
                                    .accessibilityLabel("Global shortcut").padding(.top, 4)
                            }
                        }
                    }
                }
                .padding(22)
            }
            .id(topic)
            .background(Color(.textBackgroundColor))
            Divider()
            HStack {
                Button("Settings…") { (NSApp.delegate as? AppDelegate)?.openSettings() }
                Spacer()
                Button("Done") { (NSApp.delegate as? AppDelegate)?.closeGuide() }
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 18).padding(.vertical, 12)
        }
        .frame(width: 494, height: 496)
    }
}

final class GuideWindowController: NSWindowController {
    convenience init() {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled, .closable], backing: .buffered, defer: false)
        window.title = "Discover Sidekick"
        window.level = .floating
        window.isReleasedWhenClosed = false
        let hosting = NSHostingView(rootView: DiscoveryGuide())
        window.contentView = hosting
        window.setContentSize(hosting.fittingSize)
        window.center()
        self.init(window: window)
    }

    func show() {
        HeadlessMode.hideIfOn(window)
        window?.makeKeyAndOrderFront(nil)
        if !HeadlessMode.isOn { NSApp.activate(ignoringOtherApps: true) }
    }
}
