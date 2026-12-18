import AppKit
import SwiftUI

/// Panel-local navigation. Leave text input, composition and shortcuts to AppKit.
enum ControlKey: Equatable {
    case previous, next, left, right, activate, first, last

    init?(_ event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .option, .control, .shift])
        if event.keyCode == 48, modifiers == .shift { self = .previous; return }
        guard modifiers.isEmpty else { return nil }
        switch event.keyCode {
        case 48, 125: self = .next
        case 126: self = .previous
        case 123: self = .left
        case 124: self = .right
        case 115: self = .first
        case 119: self = .last
        case 36, 76, 49: self = .activate
        default: return nil
        }
    }

    func target<Item: Equatable>(in items: [Item], from current: Item?) -> Item? {
        guard !items.isEmpty else { return nil }
        switch self {
        case .activate: return current.flatMap { items.contains($0) ? $0 : nil }
        case .first: return items.first
        case .last: return items.last
        case .previous, .left, .next, .right:
            let back = self == .previous || self == .left
            guard let current, let index = items.firstIndex(of: current) else {
                return back ? items.last : items.first
            }
            return items[(index + (back ? items.count - 1 : 1)) % items.count]
        }
    }
}

enum SettingsItem: String, Hashable {
    case back, guide, shortcut, login, dock, reset, width, folder, reveal, move, open, icons

    static func order(expanded: Bool, width: Double) -> [Self] {
        var items: [Self] = [.back, .guide, .shortcut, .login, .dock]
        if width != PanelSizes.defaultPanelWidth { items.append(.reset) }
        items += [.width, .folder]
        if expanded { items += [.reveal, .move, .open] }
        return items + [.icons]
    }
}

/// A focus outline is separate from the checkmark or switch showing the current value.
private struct ControlOutline: ViewModifier {
    let visible: Bool
    let x: CGFloat
    let y: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.overlay {
            let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
            let accent = Color.panelAction(in: scheme)
            shape.fill(Color.accentColor.opacity(scheme == .dark ? 0.1 : 0.055))
                .overlay(shape.strokeBorder(accent, lineWidth: 2))
                .padding(.horizontal, x).padding(.vertical, y)
                .opacity(visible ? 1 : 0)
                .animation(Glide.animation(reduceMotion: reduceMotion), value: visible)
                .accessibilityHidden(true).allowsHitTesting(false)
        }
    }
}

extension View {
    func controlOutline(_ visible: Bool, x: CGFloat = 0, y: CGFloat = 0) -> some View {
        modifier(ControlOutline(visible: visible, x: x, y: y))
    }
}

enum EditorTool: String, Hashable {
    case formatting, checklist, link, find, newNote, sidebar

    static func order(layout: PanelState.Layout, canLink: Bool) -> [Self] {
        var tools: [Self] = [.formatting, .checklist]
        if canLink { tools.append(.link) }
        tools.append(.find)
        if layout != .split { tools.append(.newNote) }
        if layout.sidebarAction != nil { tools.append(.sidebar) }
        return tools
    }

    struct Info {
        let name: String
        let shortcut: String?
        var help: String { shortcut.map { "\(name) (\($0))" } ?? name }
    }

    func info(layout: PanelState.Layout, searching: Bool) -> Info {
        switch self {
        case .formatting: Info(name: "Formatting", shortcut: "⇧⌘F")
        case .checklist: Info(name: "Checklist", shortcut: NoteFormatCommand.checklist.shortcut)
        case .link: Info(name: "Link", shortcut: "⌘K")
        case .find: searching ? Info(name: "Close Find", shortcut: nil) : Info(name: "Find", shortcut: "⌘F")
        case .newNote: Info(name: "New Note", shortcut: "⌘T")
        case .sidebar: Info(name: layout.sidebarAction ?? "Sidebar", shortcut: nil)
        }
    }

    /// The bar already excludes the sidebar. Keep both edges of the hint inside the editor.
    static func hintOrigin(center: CGFloat, width: CGFloat, available: CGFloat) -> CGFloat {
        max(9, min(center - width / 2, available - width - 9))
    }
}

/// Spell out the modifier symbols used in Sidekick’s on-screen shortcuts.
func shortcutHint(_ keys: String) -> String {
    keys.map { character in
        switch character {
        case "⌘": "Command"
        case "⌥": "Option"
        case "⇧": "Shift"
        case "⌃": "Control"
        default: String(character)
        }
    }.joined(separator: " ")
}
