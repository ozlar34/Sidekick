import AppKit
import NoteDocument

/// Typed markdown in the new editor: the rule table lives in the note document module (`TypedMarkdown`); this file
/// reads the caret's paragraph from the buffer, asks the table, and applies the answer as ONE undo step of its own, so
/// that Cmd+Z right after a conversion gives back the characters as typed. Those stay literal: a trigger fires only
/// when the character just typed completes it, and the document writes literal text escaped.
///
/// Nothing converts in a code block, a table or on a divider (the rule table refuses those kinds), nor in inline code.
extension NoteTextView {
    /// The caret's paragraph as the note document would see it.
    private func model(of para: NSRange) -> NoteBuffer.Paragraph? {
        guard let storage = textStorage else { return nil }
        let whole = NSRange(location: para.location, length: para.length + (hasTerminator(para) ? 1 : 0))
        return NoteBuffer.paragraphs(in: storage.attributedSubstring(from: whole), tailKind: tailKind).first
    }

    /// Visible-text offset (a pill counts as its address) of buffer position `location` inside `para`.
    private func runOffset(of location: Int, in para: NSRange) -> Int {
        guard let storage = textStorage else { return location - para.location }
        var n = 0
        for i in para.location..<location {
            if storage.attribute(.attachment, at: i, effectiveRange: nil) != nil,
               let address = (storage.attribute(.noteStyle, at: i, effectiveRange: nil) as? NoteRunStyle)?.pillText { n += address.utf16.count }
            else { n += 1 }
        }
        return n
    }

    /// Buffer length of the first `offset` visible-text units of `runs` (a pill is one character).
    private func bufferLength(of offset: Int, in runs: [Run]) -> Int {
        var left = offset, n = 0
        for r in runs where left > 0 {
            let len = r.text.utf16.count
            if r.pill != nil { n += 1; left -= len; continue }
            let take = min(left, len)
            n += take; left -= take
        }
        return n
    }

    /// Called after a single plain character was typed.
    func applyTypedMarkdown(typed ch: Character, typedAttributes: [NSAttributedString.Key: Any]) {
        let sel = selectedRange()
        guard sel.length == 0, let (index, para) = paragraph(at: sel.location), para.length > 0, let m = model(of: para),
              let c = TypedMarkdown.convert(kind: m.kind, runs: m.runs, caret: runOffset(of: sel.location, in: para), typed: ch) else { return }
        apply(c, to: para, index: index, typedAttributes: typedAttributes)
    }

    /// Enter completes a bare URL at the end of a line (its own undo step, before the Enter's).
    func completeURLBeforeEnter() {
        let sel = selectedRange()
        guard sel.length == 0, let (index, para) = paragraph(at: sel.location), para.length > 0, sel.location == NSMaxRange(para),
              let m = model(of: para),
              let c = TypedMarkdown.convert(kind: m.kind, runs: m.runs, caret: runOffset(of: sel.location, in: para), typed: "\n") else { return }
        apply(c, to: para, index: index, typedAttributes: typingAttributes)
        splitUndoGroup()
    }

    /// Makes the bare URL at `location` a pill (its own undo step) if the user is typing it, and keeps the selection on
    /// the same text. Used when the caret or the focus leaves the URL with no blank or Enter typed after it: as plain
    /// text the file would hold it escaped (`https\://…`), and it would never become a pill.
    func completeTypedURL(at location: Int) {
        guard typedURLMayComplete else { return }
        typedURLMayComplete = false
        guard isEditable, !hasMarkedText(), let (index, para) = paragraph(at: location), para.length > 0, let m = model(of: para),
              let c = TypedMarkdown.convert(kind: m.kind, runs: m.runs, caret: runOffset(of: location, in: para), typed: "\n") else { return }
        let sel = selectedRange()
        let oldLength = (string as NSString).length, oldEnd = NSMaxRange(para)
        // A selection end in the paragraph is kept as an offset in its visible text; one behind it moves with the length.
        let ends = [sel.location, NSMaxRange(sel)].map { p in (p, p >= para.location && p <= oldEnd ? runOffset(of: p, in: para) : nil) }
        apply(c, to: para, index: index, typedAttributes: typingAttributes)
        let delta = (string as NSString).length - oldLength
        let mapped = ends.map { p, offset in offset.map { para.location + bufferLength(of: $0, in: c.runs) } ?? (p > oldEnd ? p + delta : p) }
        setSelectedRange(NSRange(location: mapped[0], length: mapped[1] - mapped[0]))
        typedURLMayComplete = false
    }

    func completeTypedURLAtCaret() {
        let sel = selectedRange()
        if sel.length == 0 { completeTypedURL(at: sel.location) }
    }

    /// The keys that move the caret come through here.
    override func doCommand(by selector: Selector) {
        let name = NSStringFromSelector(selector)
        if name.hasPrefix("move") || name.hasPrefix("page") { completeTypedURLAtCaret() }
        super.doCommand(by: selector)
    }

    override func resignFirstResponder() -> Bool {
        completeTypedURLAtCaret()
        return super.resignFirstResponder()
    }

    /// Cmd+Z of a conversion puts the caret after the characters as typed. AppKit would select them (typing would then replace
    /// them), so the caret goes back through an undo action registered BEFORE the edit, which therefore runs after it.
    func registerCaretForUndo(at location: Int) {
        undoManager?.registerUndo(withTarget: self) { tv in
            let length = (tv.string as NSString).length
            tv.setSelectedRange(NSRange(location: min(location, length), length: 0))
        }
    }

    private func apply(_ c: TypedConversion, to para: NSRange, index: Int, typedAttributes: [NSAttributedString.Key: Any]) {
        splitUndoGroup()
        registerCaretForUndo(at: selectedRange().location)
        let terminated = hasTerminator(para)
        let whole = NSRange(location: para.location, length: para.length + (terminated ? 1 : 0))
        switch c.kind {
        case .divider:
            makeDivider(of: para)
            return
        case .fence:
            // The code block is one empty line; a plain line stays below it (the end of a note has one to leave by).
            replace(whole, with: lineBreak(.fence), caret: para.location)
            return
        default: break
        }
        var pillID = 1
        let out = NoteBuffer.attributedRuns(c.runs, kind: c.kind, pillID: &pillID)
        if terminated { out.append(lineBreak(c.kind)) } else if out.length == 0 { tailKind = c.kind }
        replace(whole, with: out, caret: para.location + bufferLength(of: c.caret, in: c.runs))
        if let n = c.number {
            content.setNumber(n, ofBlock: index)
            refreshNumberGutters(in: nil)
            needsDisplay = true
            onMarkdownChange?(content.markdown)
        }
        // What was armed for the typed text (09) stays armed for the next one.
        var attrs = typingAttributes
        for key in [NSAttributedString.Key.noteBold, .noteStyle] {
            if let v = typedAttributes[key] { attrs[key] = v } else { attrs.removeValue(forKey: key) }
        }
        attrs.removeValue(forKey: .attachment)
        typingAttributes = attrs
        armedTyping = (selectedRange().location, attrs)
        publishFormatState()
    }
}
