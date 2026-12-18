/// `FormattingToolbarView` — the formatting toolbar and its popover. It only shows the active styles and calls
/// the closures it is given (`EditorPaneView` wires them to `NoteTextView.perform(_:)`); the edits themselves are the
/// editor view's format commands (`NoteTextView+Format.swift`).

import AppKit
import SwiftUI

/// Formatting toolbar shown as a bar under the note text. Buttons call `perform` (provided by EditorPaneView), which hands the
/// command to the editor view; the active styles come from the editor view's format state.
struct FormattingToolbarView: View {
    /// Inline styles the toolbar shows as active (bold, italic, code, strikethrough, underline).
    internal enum InlineKind { case bold, italic, code, strikethrough, underline }

    /// Block kind of the caret's line that the popover shows as active. A line is exactly one of these or none;
    /// headings have their own value (`activeHeadingLevel`).
    internal enum LinePrefix { case bullet, numbered, checklist, blockquote }

    @ObservedObject var panelState: PanelState
    let perform: (NoteFormatCommand) -> Void
    let checklistActive: Bool
    let toggleFormatting: (Bool) -> Void
    let link: () -> Void
    let canLink: Bool
    let layout: PanelState.Layout
    let toggleSidebar: () -> Void
    let addNote: () -> Void
    let toggleSearch: () -> Void

    @AccessibilityFocusState private var accessible: EditorTool?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var order: [EditorTool] { EditorTool.order(layout: layout, canLink: canLink) }

    var body: some View {
        HStack(spacing: 4) {
            HStack(spacing: 3) {
                button(.formatting, selected: panelState.formatting != nil) {
                    Text("Aa").font(.system(size: 15, weight: .semibold)).frame(width: 34)
                }
                button(.checklist, selected: checklistActive) {
                    Image(systemName: "checklist").frame(width: 31)
                }
                button(.link) { Image(systemName: "link").frame(width: 31) }
                    .disabled(!canLink)
            }

            Divider().frame(height: 16).padding(.horizontal, 4)

            button(.find, selected: panelState.searchVisible) {
                HStack(spacing: 5) {
                    Image(systemName: "magnifyingglass")
                    Text("Find").font(.system(size: 12, weight: .medium))
                }
                .padding(.horizontal, 8)
            }

            Spacer(minLength: 0)
            if layout != .split {
                button(.newNote) { Image(systemName: "plus").frame(width: 31) }
            }
            if layout.sidebarAction != nil {
                button(.sidebar, selected: layout == .focused) {
                    Image(systemName: "sidebar.left").frame(width: 31)
                }
            }
        }
        .font(.system(size: 13, weight: .medium))
        .padding(.horizontal, 10)
        .frame(maxWidth: .infinity, minHeight: 42)
        .background(PanelBarSurface())
        .overlay(alignment: .top) { Divider() }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Editor toolbar")
        .accessibilityHint("Press Option Command T to browse tools. Escape returns to the note.")
        .overlayPreferenceValue(ToolAnchor.self) { anchor in
            if let anchor, let tool = panelState.toolbarFocus {
                GeometryReader { proxy in
                    let center = proxy[anchor].midX
                    let width = proxy.size.width
                    hint(tool)
                        .visualEffect { content, geometry in
                            let size = geometry.size
                            let x = EditorTool.hintOrigin(center: center, width: size.width, available: width)
                            return content.offset(x: x, y: -size.height - 7)
                        }
                        .id(tool)
                        .transition(.opacity.combined(with: .offset(y: 3)))
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
                .animation(Glide.animation(reduceMotion: reduceMotion), value: tool)
            }
        }
        .onReceive(panelState.toolbarKeys, perform: navigate)
        .onChange(of: panelState.toolbarFocus) { _, tool in accessible = tool }
        .onChange(of: order) { _, tools in
            if let focus = panelState.toolbarFocus, !tools.contains(focus) { panelState.toolbarFocus = nil }
        }
    }

    private func button<Label: View>(_ tool: EditorTool, selected: Bool = false,
                                     @ViewBuilder label: () -> Label) -> some View {
        let focused = panelState.toolbarFocus == tool
        let info = tool.info(layout: layout, searching: panelState.searchVisible)
        return Button(action: { activate(tool, keyboard: false) }, label: label)
            .buttonStyle(PanelButtonStyle(selected: selected, prominent: tool == .newNote))
            .accessibilityLabel(info.name)
            .accessibilityFocused($accessible, equals: tool)
            .help(help(for: tool, info: info))
            .accessibilityHint(accessibleHelp(for: tool, info: info))
            .controlOutline(focused)
            .anchorPreference(key: ToolAnchor.self, value: .bounds) { focused ? $0 : nil }
    }

    private func help(for tool: EditorTool, info: EditorTool.Info) -> String {
        switch tool {
        case .link: canLink ? "Edit link (⌘K)" : "Select text or place the caret in a link"
        case .find: panelState.searchVisible ? "Close Find (Esc)" : "Find (⌘F or ⌃F)"
        default: info.help
        }
    }

    private func accessibleHelp(for tool: EditorTool, info: EditorTool.Info) -> String {
        if tool == .link && !canLink { return help(for: tool, info: info) }
        if tool == .find && panelState.searchVisible { return "Closes the search bar." }
        return info.shortcut.map(shortcutHint) ?? ""
    }

    private func hint(_ tool: EditorTool) -> some View {
        let info = tool.info(layout: layout, searching: panelState.searchVisible)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        return HStack(spacing: 11) {
            Text(info.name)
            if let shortcut = info.shortcut {
                Text(shortcut).foregroundStyle(.primary.opacity(0.75)).tracking(1)
            }
        }
        .font(.system(size: 12, weight: .medium))
        .fixedSize()
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(.regularMaterial, in: shape)
        .overlay(shape.strokeBorder(.primary.opacity(0.13)))
        .shadow(color: .black.opacity(0.14), radius: 4, y: 2)
        .accessibilityElement(children: .ignore)
        .accessibilityHidden(true)
    }

    private func navigate(_ key: ControlKey) {
        guard let current = panelState.toolbarFocus else { return }
        let target = key.target(in: order, from: current)
        if key == .activate {
            guard let target else { panelState.toolbarFocus = nil; return }
            activate(target, keyboard: true)
        } else {
            panelState.toolbarFocus = target
        }
    }

    private func activate(_ tool: EditorTool, keyboard: Bool) {
        // Assistive actions can activate a button without a preceding mouse down.
        if panelState.toolbarFocus != nil { panelState.toolbarFocus = nil }
        switch tool {
        case .formatting: toggleFormatting(keyboard)
        case .checklist: perform(.checklist)
        case .link: link()
        case .find: toggleSearch()
        case .newNote: addNote()
        case .sidebar: toggleSidebar()
        }
    }
}

private struct ToolAnchor: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        if let anchor = nextValue() { value = anchor }
    }
}

extension Color {
    /// Preserve the user's accent while keeping small labels readable on a tinted surface.
    static func panelAction(in colorScheme: ColorScheme) -> Color {
        let accent = NSColor.controlAccentColor
        let dark = colorScheme == .dark
        return Color(accent.blended(withFraction: dark ? 0.45 : 0.2, of: dark ? .white : .black) ?? accent)
    }
}

/// A subtle shared surface for the two bars framing the note.
struct PanelBarSurface: View {
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Color(.textBackgroundColor).overlay(Color.primary.opacity(scheme == .dark ? 0.045 : 0.035))
    }
}

/// Selection and emphasis are independent. New Note is tinted but never a selected tool.
struct PanelButtonStyle: ButtonStyle {
    var selected = false
    var prominent = false
    var height: CGFloat = 30
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    func makeBody(configuration: Configuration) -> some View {
        let tinted = selected || prominent
        let fill = tinted ? Color.accentColor : Color.primary
        let feedback = configuration.isPressed ? 0.13 : (hovered && enabled ? 0.07 : 0)
        let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
        configuration.label
            .foregroundStyle(tinted ? Color.panelAction(in: colorScheme) : Color.primary)
            .frame(height: height)
            .background(fill.opacity((tinted ? 0.13 : 0) + feedback), in: shape)
            .overlay(shape.strokeBorder(fill.opacity(selected ? 0.2 : 0)))
            .opacity(enabled ? 1 : 0.38)
            .contentShape(Rectangle())
            .animation(Glide.animation(reduceMotion: reduceMotion), value: hovered)
            .onHover { hovered = $0 }
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Compact button for the formatting popover and floating selection toolbar — 28×28 hit target with rounded-rect background that
/// shows hover (subtle gray) and active (accent-tinted) states. Plain button
/// style so the background is fully under our control; borderless was leaving
/// the button feeling dead with no hover affordance, which hurt discoverability.
struct FormatButton: View {
    let systemName: String
    let tooltip: String
    let accessibilityLabel: String
    let isActive: Bool
    let action: () -> Void

    @State private var isHovered = false

    var body: some View {
        Button(action: action) {
            Image(systemName: systemName)
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                .frame(width: 28, height: 28)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(backgroundColor)
                        .animation(.easeOut(duration: 0.12), value: isHovered)
                )
                .contentShape(RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
        .help(tooltip)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .onHover { isHovered = $0 }
    }

    private var backgroundColor: Color {
        if isActive { return Color.accentColor.opacity(0.18) }
        if isHovered { return Color.primary.opacity(0.07) }
        return .clear
    }
}

/// The keyboard and the visible rows share this order. A checkmark continues to
/// describe the document while the user moves the outline between commands.
struct FormattingMenuState: Equatable {
    static let inline: [NoteFormatCommand] = [.bold, .italic, .underline, .strikethrough, .code]
    static let headings: [NoteFormatCommand] = [.heading(1), .heading(2), .heading(3), .heading(nil)]
    static let blocks: [NoteFormatCommand] = [.bullet, .numbered, .quote, .checklist, .rule]
    static let order = inline + headings + blocks
    var focus: NoteFormatCommand?

    mutating func move(_ key: ControlKey) {
        focus = key.target(in: Self.order, from: focus)
    }
}

extension NoteFormatCommand {
    var shortcut: String? {
        switch self {
        case .bold: "⌘B"
        case .italic: "⌘I"
        case .underline: "⌘U"
        case .strikethrough: "⇧⌘X"
        case .code: "⌥⌘C"
        case .heading(let level): "⌥⌘\(level ?? 0)"
        case .bullet: "⇧⌘8"
        case .numbered: "⇧⌘7"
        case .quote: "⇧⌘9"
        case .checklist: "⇧⌘L"
        case .rule: nil
        }
    }

    var accessibilityHint: String {
        shortcut.map(shortcutHint) ?? "Insert a divider between paragraphs."
    }
}

private extension NoteFormatCommand {
    var label: String {
        switch self {
        case .bold: "Bold"
        case .italic: "Italic"
        case .underline: "Underline"
        case .strikethrough: "Strikethrough"
        case .code: "Inline Code"
        case .heading(1): "Heading"
        case .heading(2): "Subheading"
        case .heading(nil): "Body"
        case .heading: "Heading 3"
        case .bullet: "Bulleted List"
        case .numbered: "Numbered List"
        case .quote: "Block Quote"
        case .checklist: "Checklist"
        case .rule: "Horizontal Rule"
        }
    }

    var prefix: String {
        switch self {
        case .bullet: "•  "
        case .numbered: "1.  "
        case .quote: "❘  "
        case .checklist: "□  "
        case .rule: "—  "
        default: ""
        }
    }

    var font: Font {
        switch self {
        case .heading(1): .system(size: 17, weight: .semibold)
        case .heading(2): .system(size: 15, weight: .semibold)
        case .heading(3): .system(size: 14, weight: .medium)
        default: .system(size: 13)
        }
    }
}

/// Keep the editor as first responder while browsing, so commands retain its selection and undo stack.
struct FormattingPopoverView: View {
    @ObservedObject var editor: EditorController
    let focus: NoteFormatCommand?
    let choose: (NoteFormatCommand) -> Void
    @AccessibilityFocusState private var accessible: NoteFormatCommand?

    var body: some View {
        ScrollViewReader { reader in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 2) {
                        ForEach(FormattingMenuState.inline, id: \.self) { command in
                            inlineButton(command)
                                .controlOutline(focus == command)
                                .accessibilityFocused($accessible, equals: command)
                        }
                    }
                    .padding(.horizontal, 8).padding(.top, 8).padding(.bottom, 6)
                    Divider()
                    rows(FormattingMenuState.headings)
                    Divider()
                    rows(FormattingMenuState.blocks)
                }
            }
            .scrollBounceBehavior(.basedOnSize)
            .onChange(of: focus, initial: true) { _, value in
                accessible = value
                if let value { reader.scrollTo(value) }
            }
        }
        .frame(width: 240)
        .frame(maxHeight: 340)
        .background(.regularMaterial)
        .clipShape(RoundedRectangle(cornerRadius: 13))
        .overlay(RoundedRectangle(cornerRadius: 13).strokeBorder(.primary.opacity(0.1)))
        .background(alignment: .bottomLeading) {
            Rectangle().fill(.regularMaterial).frame(width: 13, height: 13)
                .rotationEffect(.degrees(45)).offset(x: 12, y: 6)
        }
        .shadow(color: .black.opacity(0.17), radius: 9, y: 4)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Formatting")
        .accessibilityHint("Use the arrow keys to browse styles. Return applies a style. Escape returns to the note.")
    }

    private func inlineButton(_ command: NoteFormatCommand) -> some View {
        let item: (String, FormattingToolbarView.InlineKind)
        switch command {
        case .bold: item = ("bold", .bold)
        case .italic: item = ("italic", .italic)
        case .underline: item = ("underline", .underline)
        case .strikethrough: item = ("strikethrough", .strikethrough)
        default: item = ("chevron.left.forwardslash.chevron.right", .code)
        }
        let tooltip = command.shortcut.map { "\(command.label) (\($0))" } ?? command.label
        return FormatButton(systemName: item.0, tooltip: tooltip,
                            accessibilityLabel: command.label, isActive: editor.activeInlineKinds.contains(item.1)) {
            choose(command)
        }
        .accessibilityHint(command.accessibilityHint)
    }

    private func rows(_ commands: [NoteFormatCommand]) -> some View {
        VStack(spacing: 2) {
            ForEach(commands, id: \.self) { command in
                ParagraphStyleRow(command: command, isActive: isActive(command)) { choose(command) }
                    .controlOutline(focus == command)
                    .accessibilityFocused($accessible, equals: command)
            }
        }
        .padding(6)
    }

    private func isActive(_ command: NoteFormatCommand) -> Bool {
        switch command {
        case .heading(let level): editor.activeHeadingLevel == level && editor.activeLinePrefix == nil
        case .bullet: editor.activeLinePrefix == .bullet
        case .numbered: editor.activeLinePrefix == .numbered
        case .quote: editor.activeLinePrefix == .blockquote
        case .checklist: editor.activeLinePrefix == .checklist
        default: false
        }
    }
}

private struct ParagraphStyleRow: View {
    let command: NoteFormatCommand
    let isActive: Bool
    let action: () -> Void
    @State private var hovered = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.tint).opacity(isActive ? 1 : 0).frame(width: 12)
                Text(command.prefix + command.label).font(command.font)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 28)
            .background(.primary.opacity(hovered ? 0.07 : 0), in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(command.label)
        .accessibilityHint(command.accessibilityHint)
        .accessibilityAddTraits(isActive ? .isSelected : [])
        .onHover { hovered = $0 }
    }
}
