import AppKit
import SwiftUI

/// Bridge handle for `TitleField`. Holds a weak reference to the underlying
/// NSTextField so EditorPaneView can focus the title on Shift-Tab from the body.
@MainActor
final class TitleFieldController: ObservableObject {
    weak var textField: NSTextField?
    @Published private(set) var hasFocus = false

    /// AppKit transfers focus to a shared field editor. Check its owner after the
    /// handoff so moving straight to Find doesn't leave two outlines visible.
    fileprivate nonisolated func refreshFocus() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            let focused = textField?.window?.isKeyWindow == true && textField?.currentEditor() != nil
            if hasFocus != focused { hasFocus = focused }
        }
    }

    /// Make the title field first responder. No-op if the field isn't in a
    /// window yet (e.g. called before view mount).
    func focus() {
        guard let tf = textField else { return }
        tf.window?.makeFirstResponder(tf)
    }
}

/// AppKit extends a borderless field's scrolling editor past the trailing edge.
/// Leave the insertion point room even at the end of a long filename.
private final class TitleCell: NSTextFieldCell {
    private func editingRect(_ rect: NSRect) -> NSRect {
        var frame = rect
        frame.size.width = max(0, rect.width - 7)
        return frame
    }

    override func select(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?,
                         start: Int, length: Int) {
        super.select(withFrame: editingRect(rect), in: view, editor: editor,
                     delegate: delegate, start: start, length: length)
    }

    override func edit(withFrame rect: NSRect, in view: NSView, editor: NSText, delegate: Any?, event: NSEvent?) {
        super.edit(withFrame: editingRect(rect), in: view, editor: editor, delegate: delegate, event: event)
    }
}

/// Begin-editing notifications can wait for the first change to the text.
/// The outline must also appear when Shift-Tab simply selects the title.
private final class TitleTextField: NSTextField {
    weak var controller: TitleFieldController?

    override func becomeFirstResponder() -> Bool {
        let accepted = super.becomeFirstResponder()
        if accepted { controller?.refreshFocus() }
        return accepted
    }

    override func textDidEndEditing(_ notification: Notification) {
        super.textDidEndEditing(notification)
        controller?.refreshFocus()
    }
}

/// SwiftUI wrapper around NSTextField that exposes a Tab callback.
///
/// Why this exists: `.onKeyPress(.tab)` on a SwiftUI TextField does not fire
/// on macOS. The underlying NSTextField uses a shared field editor, and the
/// field editor intercepts Tab as `insertTab:` to drive focus traversal
/// (`selectNextKeyView:`) before SwiftUI's gesture layer sees the keystroke.
/// Wrapping NSTextField directly lets us hook `control(_:textView:doCommandBy:)`
/// and route Tab to a callback.
struct TitleField: NSViewRepresentable {
    @Binding var text: String
    let placeholder: String
    let font: NSFont
    let textColor: NSColor
    let controller: TitleFieldController
    var onTab: () -> Void = {}
    var onSubmit: () -> Void = {}
    /// The edit is finished: Return, Tab or focus left the field. The title is the filename, so this is
    /// where the rename happens (not per keystroke).
    var onCommit: () -> Void = {}

    func makeCoordinator() -> Coordinator {
        Coordinator(text: $text, onTab: onTab, onSubmit: onSubmit, onCommit: onCommit)
    }

    func makeNSView(context: Context) -> NSTextField {
        let tf = TitleTextField()
        tf.cell = TitleCell(textCell: "")
        tf.isEditable = true
        tf.controller = controller
        tf.setAccessibilityLabel("Note title")
        tf.setAccessibilityHelp("Renames the note file. Press Tab or Return to go back to the note.")
        tf.isBordered = false
        tf.drawsBackground = false
        // Keep the horizontally scrolling field editor inside the focus outline.
        tf.clipsToBounds = true
        tf.focusRingType = .none
        tf.placeholderString = placeholder
        tf.font = font
        tf.textColor = textColor
        tf.delegate = context.coordinator
        tf.target = context.coordinator
        tf.action = #selector(Coordinator.submit(_:))
        // Keep both ends of a long filename visible so notes with a shared prefix remain distinct.
        // While editing, the field editor still scrolls to the caret.
        tf.cell?.wraps = false
        tf.cell?.usesSingleLineMode = true
        tf.cell?.isScrollable = false
        tf.cell?.lineBreakMode = .byTruncatingMiddle
        tf.cell?.truncatesLastVisibleLine = true
        tf.stringValue = text
        controller.textField = tf
        context.coordinator.watchWindowFocus(of: tf)
        return tf
    }

    func updateNSView(_ nsView: NSTextField, context: Context) {
        // A covered editor remains mounted to preserve its draft. Skip it in the Tab loop.
        if nsView.isEnabled != context.environment.isEnabled { nsView.isEnabled = context.environment.isEnabled }
        // Only push the binding value into the field when it actually
        // diverges — otherwise re-assigning stringValue on every SwiftUI
        // update would clobber the user's mid-edit cursor.
        if nsView.stringValue != text {
            nsView.stringValue = text
        }
        if nsView.font != font { nsView.font = font }
        if nsView.textColor != textColor { nsView.textColor = textColor }
        if nsView.placeholderString != placeholder { nsView.placeholderString = placeholder }
        // Keep callbacks fresh — SwiftUI struct closures are recreated each
        // body re-evaluation, so the coordinator must capture the latest.
        context.coordinator.onTab = onTab
        context.coordinator.onSubmit = onSubmit
        context.coordinator.onCommit = onCommit
        context.coordinator.binding = $text
        // Re-bind controller in case the parent recreated it on note switch.
        if controller.textField !== nsView {
            controller.textField = nsView
            (nsView as? TitleTextField)?.controller = controller
        }
    }

    final class Coordinator: NSObject, NSTextFieldDelegate {
        var binding: Binding<String>
        var onTab: () -> Void
        var onSubmit: () -> Void
        var onCommit: () -> Void

        init(text: Binding<String>,
             onTab: @escaping () -> Void,
             onSubmit: @escaping () -> Void,
             onCommit: @escaping () -> Void = {}) {
            self.binding = text
            self.onTab = onTab
            self.onSubmit = onSubmit
            self.onCommit = onCommit
        }

        func controlTextDidEndEditing(_ obj: Notification) {
            onCommit()
        }

        private var windowObservers: [NSObjectProtocol] = []

        /// Hiding the panel can leave the field editor attached. Commit on dismissal
        /// and refresh the outline when the same panel comes back.
        fileprivate func watchWindowFocus(of field: TitleTextField) {
            windowObservers = [NSWindow.didResignKeyNotification, NSWindow.didBecomeKeyNotification].map { name in
                NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self, weak field] note in
                    guard let field, let window = field.window, note.object as? NSWindow === window else { return }
                    if name == NSWindow.didResignKeyNotification { self?.onCommit() }
                    field.controller?.refreshFocus()
                }
            }
        }

        deinit {
            for observer in windowObservers { NotificationCenter.default.removeObserver(observer) }
        }

        func controlTextDidChange(_ obj: Notification) {
            if let tf = obj.object as? NSTextField {
                binding.wrappedValue = tf.stringValue
            }
        }

        /// Field-editor command interception. Called for every NSResponder
        /// command the field editor cannot resolve itself. We claim Tab and
        /// Return to drive the title→body handoff; everything else falls
        /// through to standard NSTextField behavior.
        func control(_ control: NSControl,
                     textView: NSTextView,
                     doCommandBy commandSelector: Selector) -> Bool {
            if commandSelector == #selector(NSResponder.insertTab(_:)) {
                onTab()
                return true
            }
            if commandSelector == #selector(NSResponder.insertNewline(_:)) {
                onSubmit()
                return true
            }
            return false
        }

        @objc func submit(_ sender: Any?) { onSubmit() }
    }
}
