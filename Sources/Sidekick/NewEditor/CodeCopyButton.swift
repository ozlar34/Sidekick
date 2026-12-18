import AppKit

/// One native control per code block. Read the current paragraph on click so edits
/// and soft wrapping never introduce extra line breaks into the copied text.
final class CodeCopyButton: NSButton {
    private(set) var paragraph = NSRange()
    private var reset: Task<Void, Never>?
    private static let testClipboard = NSPasteboard.withUniqueName()

    init() {
        super.init(frame: .zero)
        isBordered = false
        imagePosition = .imageOnly
        refusesFirstResponder = true
        symbolConfiguration = .init(pointSize: 12, weight: .medium)
        target = self
        action = #selector(copyBlock)
        setAccessibilityLabel("Copy code")
        showFeedback(false)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func configure(for range: NSRange) {
        guard paragraph != range else { return }
        paragraph = range
        if let reset {
            reset.cancel()
            self.reset = nil
            showFeedback(false)
        }
    }

    private func showFeedback(_ copied: Bool) {
        image = NSImage(systemSymbolName: copied ? "checkmark" : "doc.on.doc", accessibilityDescription: nil)
        contentTintColor = copied ? .systemGreen : .secondaryLabelColor
        toolTip = copied ? "Copied" : "Copy code"
    }

    @objc private func copyBlock() {
        guard let view = superview as? NoteTextView, let storage = view.textStorage,
              paragraph.length > 0, NSMaxRange(paragraph) <= storage.length else { return }
        var code = (storage.string as NSString).substring(with: paragraph)
        if code.hasSuffix("\n") { code.removeLast() }
        code = code.replacingOccurrences(of: "\u{2028}", with: "\n", options: .literal)
        guard !code.isEmpty else { return }
        let board = HeadlessMode.isOn ? Self.testClipboard : view.clipboard
        board.clearContents()
        guard board.setString(code, forType: .string) else { return }
        reset?.cancel()
        showFeedback(true)
        reset = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(1.3)) } catch { return }
            self?.showFeedback(false)
            self?.reset = nil
        }
    }
}
