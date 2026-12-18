import AppKit
import Combine
import SwiftUI

/// Coordinates are relative to the visible editor, with y increasing downwards.
struct SelectionBubblePlacement: Equatable {
    let frame: CGRect
    let tipX: CGFloat
    let below: Bool

    static func place(lines: [CGRect], viewport: CGSize, expanded: Bool) -> Self? {
        let width: CGFloat = 208
        let expandedHeight: CGFloat = 108
        let height: CGFloat = expanded ? expandedHeight : 38
        let margin: CGFloat = 8
        let gap: CGFloat = 8
        guard viewport.width >= width + 2 * margin, viewport.height >= height + 2 * margin else { return nil }
        let bounds = CGRect(origin: .zero, size: viewport)
        let visible = lines.map { $0.intersection(bounds) }.filter { !$0.isEmpty }
        guard let first = visible.first, let last = visible.last else { return nil }
        let aboveY = first.minY - height - gap
        let belowY = last.maxY + gap
        // Prefer a side that can fit More without moving the primary buttons.
        let below = first.minY < margin + expandedHeight + gap &&
            (belowY + expandedHeight <= viewport.height - margin ||
             (aboveY < margin && belowY + height <= viewport.height - margin))
        let anchor = below ? last : first
        let x = min(max(margin, (anchor.midX - width / 2).rounded()), viewport.width - width - margin)
        let y = below ? belowY : max(margin, aboveY)
        return Self(frame: CGRect(x: x, y: y.rounded(), width: width, height: height),
                    tipX: min(width - 16, max(16, anchor.midX - x)), below: below)
    }
}

/// Selection, storage and scroll notifications can all arrive in one editor command.
/// Read the settled selection once, after TextKit has finished its layout.
@MainActor
final class SelectionBubbleState: ObservableObject {
    @Published private(set) var placement: SelectionBubblePlacement?
    @Published private(set) var expanded = false
    private weak var editor: NoteTextView?
    private var viewportChanges: AnyCancellable?
    private var pending = false
    private var tracking = false
    private var selection: NSRange?

    func bind(to view: NoteTextView, clip: NSClipView) {
        editor = view
        view.selectionBubble = self
        clip.postsBoundsChangedNotifications = true
        viewportChanges = NotificationCenter.default.publisher(for: NSView.boundsDidChangeNotification, object: clip)
            .sink { [weak self] _ in
                self?.viewportChanged()
            }
    }

    func viewportChanged() {
        if selection != nil { schedule() }
    }

    func beginMouseSelection() {
        tracking = true
        dismiss()
    }

    func endMouseSelection() {
        tracking = false
        schedule()
    }

    func schedule() {
        guard !tracking, let editor, !editor.formatStateSuspended else { return }
        // AppKit selects the restored range on undo (for example a whole checklist row).
        // That automatic selection shouldn't summon a toolbar over the next row.
        if editor.undoManager?.isUndoing == true || editor.undoManager?.isRedoing == true {
            dismiss()
            return
        }
        guard !pending, selection != nil || editor.selectedRange().length > 0 else { return }
        pending = true
        DispatchQueue.main.async { [weak self] in
            guard let self, self.pending else { return }
            self.pending = false
            self.refresh()
        }
    }

    private func refresh() {
        guard let editor, editor.window?.firstResponder === editor,
              let clip = editor.enclosingScrollView?.contentView,
              editor.canShowSelectionBubble else { dismiss(); return }
        let range = editor.selectedRange()
        if selection != range && expanded { expanded = false }
        selection = range
        let lines = NoteTextEngine.rects(of: range, in: editor).map {
            editor.convert($0, to: clip).offsetBy(dx: -clip.bounds.minX, dy: -clip.bounds.minY)
        }
        let next = SelectionBubblePlacement.place(lines: lines, viewport: clip.bounds.size, expanded: expanded)
        if placement != next { placement = next }
    }

    func toggleMore() {
        guard placement != nil else { return }
        expanded.toggle()
        refresh()
    }

    @discardableResult
    func dismiss() -> Bool {
        let visible = placement != nil
        pending = false
        selection = nil
        if visible { placement = nil }
        if expanded { expanded = false }
        return visible
    }
}

extension NoteTextView {
    var canShowSelectionBubble: Bool {
        let range = selectedRange()
        guard isEditable, !isCovered, !isSearchPreview, !hasMarkedText(), linkField == nil,
              selectedRanges.count == 1, range.length > 0, let storage = textStorage,
              NSMaxRange(range) <= storage.length else { return false }
        var supported = false
        storage.enumerateAttributes(in: range) { attrs, part, stop in
            guard attrs[.attachment] == nil,
                  holdsMarks(NoteBuffer.kind(fromAttribute: attrs[.noteBlockKind])),
                  (storage.string as NSString).rangeOfCharacter(from: .whitespacesAndNewlines.inverted,
                                                                range: part).location != NSNotFound else { return }
            supported = true
            stop.pointee = true
        }
        return supported
    }
}

/// A single outline keeps the arrow and card joined in both appearances.
private struct BubbleShape: Shape {
    let tipX: CGFloat
    let below: Bool

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: 11, y: 0))
        path.addLine(to: CGPoint(x: rect.width - 11, y: 0))
        path.addQuadCurve(to: CGPoint(x: rect.width, y: 11), control: CGPoint(x: rect.width, y: 0))
        path.addLine(to: CGPoint(x: rect.width, y: rect.height - 11))
        path.addQuadCurve(to: CGPoint(x: rect.width - 11, y: rect.height), control: CGPoint(x: rect.width, y: rect.height))
        path.addLine(to: CGPoint(x: tipX + 6, y: rect.height))
        path.addLine(to: CGPoint(x: tipX + 1, y: rect.height + 5))
        path.addQuadCurve(to: CGPoint(x: tipX - 1, y: rect.height + 5), control: CGPoint(x: tipX, y: rect.height + 6))
        path.addLine(to: CGPoint(x: tipX - 6, y: rect.height))
        path.addLine(to: CGPoint(x: 11, y: rect.height))
        path.addQuadCurve(to: CGPoint(x: 0, y: rect.height - 11), control: CGPoint(x: 0, y: rect.height))
        path.addLine(to: CGPoint(x: 0, y: 11))
        path.addQuadCurve(to: CGPoint(x: 11, y: 0), control: .zero)
        path.closeSubpath()
        return below ? path.applying(CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: rect.height)) : path
    }
}

struct SelectionBubble: View {
    @ObservedObject var state: SelectionBubbleState
    @ObservedObject var controller: EditorController
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let p = state.placement {
                let shape = BubbleShape(tipX: p.tipX, below: p.below)
                VStack(spacing: 0) {
                    if state.expanded && !p.below { extra }
                    primary.frame(height: 38)
                    if state.expanded && p.below { extra }
                }
                .frame(width: p.frame.width, height: p.frame.height)
                .background {
                    shape.fill(scheme == .dark ? Color(white: 0.235) : .white)
                        .shadow(color: .black.opacity(0.15), radius: 8, y: 3)
                        .shadow(color: .black.opacity(0.10), radius: 1, y: 1)
                        .overlay(shape.stroke(Color.primary.opacity(0.14), lineWidth: 0.75))
                }
                .contentShape(Rectangle())
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Format selection")
                .animation(reduceMotion ? nil : .easeOut(duration: 0.14), value: state.expanded)
                .offset(x: p.frame.minX, y: p.frame.minY)
                .transition(.opacity)
            }
        }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.13), value: state.placement != nil)
    }

    private func apply(_ command: NoteFormatCommand) {
        guard state.placement != nil, let tv = controller.textView, tv.canShowSelectionBubble else { return }
        tv.perform(command)
    }

    private var primary: some View {
        HStack(spacing: 3) {
            FormatButton(systemName: "bold", tooltip: "Bold (⌘B)", accessibilityLabel: "Bold",
                         isActive: controller.activeInlineKinds.contains(.bold)) { apply(.bold) }
            FormatButton(systemName: "italic", tooltip: "Italic (⌘I)", accessibilityLabel: "Italic",
                         isActive: controller.activeInlineKinds.contains(.italic)) { apply(.italic) }
            FormatButton(systemName: "underline", tooltip: "Underline (⌘U)", accessibilityLabel: "Underline",
                         isActive: controller.activeInlineKinds.contains(.underline)) { apply(.underline) }
            FormatButton(systemName: "chevron.left.forwardslash.chevron.right", tooltip: "Inline Code (⌥⌘C)",
                         accessibilityLabel: "Inline Code", isActive: controller.activeInlineKinds.contains(.code)) { apply(.code) }
            Divider().frame(height: 17).padding(.horizontal, 2)
            FormatButton(systemName: "link", tooltip: "Edit Link (⌘K)", accessibilityLabel: "Link", isActive: false) {
                state.dismiss()
                controller.textView?.beginLinkEdit()
            }
            .disabled(!controller.canLink).opacity(controller.canLink ? 1 : 0.4)
            FormatButton(systemName: "ellipsis", tooltip: "More formats", accessibilityLabel: "More formats",
                         isActive: state.expanded) { state.toggleMore() }
        }
    }

    private var extra: some View {
        VStack(spacing: 3) {
            HStack(spacing: 4) {
                FormatButton(systemName: "strikethrough", tooltip: "Strikethrough (⇧⌘X)", accessibilityLabel: "Strikethrough",
                             isActive: controller.activeInlineKinds.contains(.strikethrough)) { apply(.strikethrough) }
                ForEach(0...3, id: \.self) { level in
                    let value: Int? = level == 0 ? nil : level
                    Button { apply(.heading(value)) } label: {
                        Text(level == 0 ? "Body" : "H\(level)")
                            .font(.system(size: 12, weight: .semibold))
                            .frame(width: level == 0 ? 44 : 30, height: 28)
                            .background(controller.activeHeadingLevel == value && controller.activeLinePrefix == nil
                                        ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help(level == 0 ? "Body (⌥⌘0)" : "Heading \(level) (⌥⌘\(level))")
                }
            }
            HStack(spacing: 15) {
                FormatButton(systemName: "list.bullet", tooltip: "Bulleted List (⇧⌘8)", accessibilityLabel: "Bulleted List",
                             isActive: controller.activeLinePrefix == .bullet) { apply(.bullet) }
                FormatButton(systemName: "list.number", tooltip: "Numbered List (⇧⌘7)", accessibilityLabel: "Numbered List",
                             isActive: controller.activeLinePrefix == .numbered) { apply(.numbered) }
                FormatButton(systemName: "checklist", tooltip: "Checklist (⇧⌘L)", accessibilityLabel: "Checklist",
                             isActive: controller.activeLinePrefix == .checklist) { apply(.checklist) }
                FormatButton(systemName: "text.quote", tooltip: "Block Quote (⇧⌘9)", accessibilityLabel: "Block Quote",
                             isActive: controller.activeLinePrefix == .blockquote) { apply(.quote) }
            }
        }
        .frame(height: 70)
    }
}
