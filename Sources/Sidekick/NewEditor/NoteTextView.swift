import AppKit
import NoteDocument

/// The new editor's text view: a native rich-text `NSTextView` whose buffer holds only visible
/// characters. It owns the note document and keeps it in step with the buffer after every edit.
///
/// Key handling is native except the structural rules: Enter (continue or end a list, a heading or quote
/// ends in a paragraph), Backspace at the start of a marked block (clears the kind, then joins the line above),
/// and a click on a drawn checkbox. Arrow keys, selection, word and line jumps and other clicks are not overridden.
final class NoteTextView: NSTextView, NSTextStorageDelegate, NSViewToolTipOwner {
    /// The note shown now: its storage, undo history and document. `attach` switches it.
    private(set) var content = NoteContent()
    var tailKind: BlockKind {
        get { content.tailKind }
        set { content.tailKind = newValue; NoteTextEngine.setTailKind(newValue, in: self) }
    }

    /// Called with the document's markdown after every edit made through the view.
    var onMarkdownChange: ((String) -> Void)?
    /// Called with what the toolbar shows (active styles, block kind) whenever the caret, the selection or the text changes.
    var onFormatStateChange: ((NoteFormatState) -> Void)?
    /// True while `attach` switches notes: SwiftUI is updating then, so the state is published right after.
    var formatStateSuspended = false
    /// The style chosen for the next typed text (an armed Cmd+B/I/U/..., or the plain text right after a typed-markdown
    /// conversion). It wins over the style of the characters before the caret, and lasts while the caret stays at `location`
    /// (any other selection drops it) and until one character is typed.
    var armedTyping: (location: Int, attributes: [NSAttributedString.Key: Any])?
    /// Called on Shift-Tab at offset 0.
    var onShiftTabAtStart: (() -> Void)?
    weak var selectionBubble: SelectionBubbleState?
    /// Opens the address of a link or pill on Cmd+click. Tests replace it; the app hands it to the system
    /// (every scheme passes).
    var openURL: (URL) -> Void = { NSWorkspace.shared.open($0) }
    /// The pasteboard that copy, cut and paste use. Tests give the view a private one, never the general pasteboard.
    var clipboard: NSPasteboard = .general
    /// True once a drop inside this view did the whole move (see `performDragOperation`), so the end of that drag deletes nothing.
    var dragSourceHandled = false

    var markdown: String { content.markdown }
    var document: NoteDocument { content.document }

    /// A key panel can still be its own first responder. Leave any active field alone.
    func focusIfPanelOwnsFocus() {
        guard let window, window.isKeyWindow, window.firstResponder === window else { return }
        window.makeFirstResponder(self)
        scrollRangeToVisible(selectedRange())
    }

    private var highlightedMatch: NSRange?

    func clearSearchHighlight() {
        if let match = highlightedMatch, let storage = textStorage {
            let range = NSIntersectionRange(match, NSRange(location: 0, length: storage.length))
            if range.length > 0 { NoteTextEngine.shadeMatch(range, in: self, enabled: false) }
        }
        highlightedMatch = nil
    }

    /// Find without selecting the text. Typing in the note must never overwrite a match.
    func showLocalMatch(_ range: NSRange?) {
        clearSearchHighlight()
        guard let range, NSMaxRange(range) <= content.storage.length else { return }
        highlightedMatch = range
        NoteTextEngine.shadeMatch(range, in: self, enabled: true)
        scrollRangeToVisible(range)
    }

    /// The find indicator is transient and never makes the next keystroke replace the hit.
    func revealSearchResult(_ query: String) {
        clearSearchHighlight()
        guard let range = NoteSearch.editorRange(in: document, query: query),
              NSMaxRange(range) <= content.storage.length else {
            NoteTextEngine.restoreScrollPosition(content.savedScrollOrigin, in: self)
            return
        }
        // Keep typing local to the passage, even if an old selection was saved elsewhere.
        setSelectedRange(NSRange(location: NSMaxRange(range), length: 0))
        scrollRangeToVisible(range)
        highlightedMatch = range
        NoteTextEngine.shadeMatch(range, in: self, enabled: true)
        showFindIndicator(for: range)
    }

    /// The undo history belongs to the note shown, never to the window.
    override var undoManager: UndoManager? { content.undoManager }

    /// Block kinds in document order, e.g. ["h1", "p"].
    var blockKinds: [String] {
        document.blocks.map { b in
            switch b.kind {
            case .paragraph: return "p"
            case .heading(let level): return "h\(level)"
            case .bullet: return "bullet"
            case .numbered: return "numbered"
            case .checklist(let checked): return checked ? "checked" : "todo"
            case .quote: return "quote"
            case .divider: return "divider"
            case .fence: return "code"
            case .table: return "table"
            }
        }
    }

    /// The number of the numbered block at a document index as the file spells it (`7.`, `3)`), for drawing the marker.
    fileprivate func literalMarker(ofBlock index: Int) -> String? {
        let blocks = document.blocks
        guard blocks.indices.contains(index) else { return nil }
        let rest = blocks[index].prefix.drop(while: { $0 == " " || $0 == "\t" })
        let digits = rest.prefix(while: { $0.isASCII && $0.isNumber })
        guard !digits.isEmpty, let delimiter = rest.dropFirst(digits.count).first else { return nil }
        return String(digits) + String(delimiter)
    }

    /// Each pair of spaces or tab adds one gutter. Limit the visual inset in narrow panels.
    private func bulletOffset(at index: Int) -> CGFloat {
        guard document.blocks.indices.contains(index) else { return 0 }
        let prefix = document.blocks[index].prefix.prefix(while: { $0 == " " || $0 == "\t" })
        let columns = prefix.reduce(0) { $0 + ($1 == "\t" ? 2 : 1) }
        return CGFloat(min(8, columns)) * NoteBuffer.indent(for: .bullet) / 2
    }

    /// Keep the hanging indent in sync with literal list prefixes without changing the note or undo history.
    func refreshListGutters(in range: NSRange?) {
        guard let storage = textStorage, storage.length > 0 else { return }
        let ns = storage.string as NSString
        var changes: [(NSRange, NSParagraphStyle)] = []
        let paragraphs = NoteBuffer.paragraphRanges(in: ns)
        for (i, para) in paragraphs.enumerated() where para.location < ns.length {
            if let r = range, NSMaxRange(para) + 1 < r.location - 1 || para.location > NSMaxRange(r) + 1 { continue }
            let kind = NoteBuffer.kind(fromAttribute: storage.attribute(.noteBlockKind, at: para.location, effectiveRange: nil))
            var wanted: NSParagraphStyle
            switch kind {
            case .numbered: wanted = NoteBuffer.paragraphStyle(for: kind, numberText: literalMarker(ofBlock: i))
            case .bullet: wanted = NoteBuffer.paragraphStyle(for: kind, bulletOffset: bulletOffset(at: i))
            case .checklist: wanted = NoteBuffer.paragraphStyle(for: kind)
            default: continue
            }
            // Separate a list from its introduction without adding space between items or after a blank line.
            if i > 0, paragraphs[i - 1].length > 0 {
                let previous = self.kind(of: paragraphs[i - 1])
                if previous == .paragraph || previous == .quote, let first = wanted.mutableCopy() as? NSMutableParagraphStyle {
                    first.paragraphSpacingBefore = 10
                    wanted = first
                }
            }
            let current = storage.attribute(.paragraphStyle, at: para.location, effectiveRange: nil) as? NSParagraphStyle
            if current?.firstLineHeadIndent != wanted.firstLineHeadIndent || current?.paragraphSpacingBefore != wanted.paragraphSpacingBefore {
                changes.append((NSRange(location: para.location, length: min(para.length + 1, ns.length - para.location)), wanted))
            }
        }
        guard !changes.isEmpty else { return }
        storage.beginEditing()
        for (r, style) in changes { storage.addAttribute(.paragraphStyle, value: style, range: r) }
        storage.endEditing()
    }

    private(set) var isSearchPreview = false
    var isCovered = false
    override var canBecomeKeyView: Bool { !isCovered && !isSearchPreview && super.canBecomeKeyView }

    static func makeSearchPreview() -> NoteTextView {
        let tv = make()
        tv.isSearchPreview = true
        tv.isEditable = false
        tv.isSelectable = false
        tv.allowsUndo = false
        return tv
    }

    static func make() -> NoteTextView {
        let stack = NoteTextEngine.makeStack()
        let tv = NoteTextView(frame: NSRect(x: 0, y: 0, width: 100, height: 0), textContainer: stack.container)
        tv.configure()
        NoteTextEngine.configure(tv, tailKind: .paragraph, bulletOffset: { [weak tv] i in tv?.bulletOffset(at: i) ?? 0 }) { [weak tv] index in tv?.literalMarker(ofBlock: index) }
        tv.attach(NoteContent())
        return tv
    }

    private func configure() {
        minSize = NSSize(width: 0, height: 0)
        maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        isVerticallyResizable = true
        isHorizontallyResizable = false
        autoresizingMask = .width
        isRichText = true
        importsGraphics = false
        allowsUndo = true
        isEditable = true
        isSelectable = true
        // No automatic text mutation.
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isAutomaticDataDetectionEnabled = false
        isAutomaticTextCompletionEnabled = false
        isAutomaticLinkDetectionEnabled = false
        // TextKit adds the fragment padding on both edges of the text container.
        textContainerInset = NSSize(width: NoteBuffer.editorMargin - (textContainer?.lineFragmentPadding ?? 0), height: 16)
        insertionPointColor = NSColor.textColor
        backgroundColor = NSColor.textBackgroundColor
        drawsBackground = true
        typingAttributes = NoteBuffer.typingAttributes(for: .paragraph)
    }

    // MARK: Loading

    /// Shows another open note's content in this view: its storage, undo history and selection.
    func attach(_ new: NoteContent) {
        guard new !== content || textStorage !== new.storage else { return }
        clearSearchHighlight()
        formatStateSuspended = true
        defer {
            formatStateSuspended = false
            DispatchQueue.main.async { [weak self] in self?.publishFormatState() }
        }
        completeTypedURLAtCaret()
        linkField?.dismiss()
        stopTaskAnimation()
        content.savedSelection = selectedRange()
        content.savedScrollOrigin = visibleRect.origin
        armedTyping = nil
        content.onReload = nil
        content.storage.delegate = nil
        updateCopyButtons([])
        content = new
        pendingStyleRange = nil
        NoteTextEngine.show(new.storage, in: self)
        new.storage.delegate = self
        new.onReload = { [weak self] in self?.refreshAfterReload() }
        isEditable = new.isEditable
        refreshTableFit()
        NoteTextEngine.setTailKind(new.tailKind, in: self)
        refreshListGutters(in: nil)
        let length = new.storage.length
        let sel = new.savedSelection
        setSelectedRange(NSRange(location: min(sel.location, length), length: min(sel.length, max(0, length - sel.location))))
        refreshTailTypingAttributes()
        refreshFoundLinks()
        refreshHover()
    }

    /// Replaces the whole note from markdown (reload). Not an undo step: history is cleared.
    func load(markdown: String) {
        content.reload(markdown: markdown)
    }

    /// The file watcher can reload the same content without switching the editor to a new note.
    private func refreshAfterReload() {
        updateCopyButtons([])
        typedURLCaret = nil
        linkField?.dismiss()
        stopTaskAnimation()
        NoteTextEngine.setTailKind(content.tailKind, in: self)
        refreshListGutters(in: nil)
        refreshTableFit()
        pendingStyleRange = nil
        setSelectedRange(NSRange(location: 0, length: 0))
        refreshTailTypingAttributes()
        refreshFoundLinks()
        refreshHover()
    }

    /// Replaces the whole note from markdown through the user edit path (one undo step).
    func replaceAllWithMarkdown(_ markdown: String) {
        let (text, _) = NoteBuffer.attributed(for: NoteDocument(markdown: markdown))
        let full = NSRange(location: 0, length: (string as NSString).length)
        guard shouldChangeText(in: full, replacementString: text.string) else { return }
        textStorage?.replaceCharacters(in: full, with: text)
        didChangeText()
        setSelectedRange(NSRange(location: 0, length: 0))
    }

    // MARK: Styling (NSTextStorageDelegate)
    // Widening the edited range inside processEditing would move the caret to the end of the widened
    // range, so the delegate only records what changed. The paragraphs it touched are made uniform
    // right after the edit (`normalizeStyle`) as an attributes-only edit, which leaves the caret alone.

    private var pendingStyleRange: NSRange?

    func textStorage(_ textStorage: NSTextStorage, willProcessEditing editedMask: NSTextStorageEditActions,
                     range editedRange: NSRange, changeInLength delta: Int) {
        guard editedMask.contains(.editedCharacters) else { return }
        pendingStyleRange = pendingStyleRange.map { NSUnionRange($0, editedRange) } ?? editedRange
    }

    private func normalizeStyle() {
        guard let range = pendingStyleRange, let storage = textStorage else { return }
        pendingStyleRange = nil
        storage.beginEditing()
        NoteBuffer.restyle(storage, edited: range)
        storage.endEditing()
    }

    private var fittingTables = false
    private var copyButtons: [CodeCopyButton] = []

    override func layout() {
        super.layout()
        NoteTextEngine.positionCopyButtons(copyButtons, in: self)
    }

    private func updateCopyButtons(_ ranges: [NSRange]) {
        guard !isSearchPreview, !ranges.isEmpty || !copyButtons.isEmpty else { return }
        while copyButtons.count > ranges.count { copyButtons.removeLast().removeFromSuperview() }
        for (index, range) in ranges.enumerated() {
            if index == copyButtons.count {
                let button = CodeCopyButton()
                addSubview(button)
                copyButtons.append(button)
            }
            copyButtons[index].configure(for: range)
        }
        needsLayout = true
    }

    private func refreshTableFit() {
        guard !fittingTables, let storage = textStorage, let tc = textContainer else { return }
        let scroll = enclosingScrollView
        let viewport = scroll?.hasHorizontalScroller == true ? (scroll?.contentSize.width ?? frame.width) : frame.width
        let margin = 2 * (textContainerInset.width + tc.lineFragmentPadding)
        guard viewport > margin + 10, viewport < 100_000 else { return }
        fittingTables = true
        defer { fittingTables = false }
        storage.beginEditing()
        let (needed, fences) = NoteBuffer.fitTables(storage, available: viewport - margin, progress: content.progress)
        storage.endEditing()
        updateCopyButtons(fences)
        if scroll?.hasHorizontalScroller == true, abs(frame.width - (needed + margin)) > 0.1 {
            super.setFrameSize(NSSize(width: needed + margin, height: frame.height))
        }
    }

    /// Tab is the column separator of a table row, so it is not a character a cell can hold: it does nothing there.
    override func insertTab(_ sender: Any?) {
        if let (_, para) = paragraph(at: selectedRange().location), kind(of: para) == .table { return }
        super.insertTab(sender)
    }

    // MARK: Buffer -> document

    override func didChangeText() {
        clearSearchHighlight()
        super.didChangeText()
        stopTaskAnimation()
        let edited = pendingStyleRange
        dismissIdleLinkCard()
        // Only typing sets it again (after this call): undo, redo, a format command or a removed link never do.
        typedURLCaret = nil
        normalizeStyle()
        // Clearing the body should not leave an invisible heading for the next line.
        // An explicitly typed "# " conversion starts from a paragraph, so it still works.
        if string.isEmpty, case .heading = tailKind, case .heading = document.blocks.first?.kind,
           undoManager?.isUndoing != true, undoManager?.isRedoing != true {
            tailKind = .paragraph
        }
        let previous = content.progress
        content.storageDidChange()
        refreshListGutters(in: edited)
        refreshTableFit()
        if previous != content.progress { needsDisplay = true }
        NoteTextEngine.setTailKind(content.tailKind, in: self)
        refreshTailTypingAttributes()
        refreshFoundLinks()
        refreshHover()
        onMarkdownChange?(content.markdown)
        publishFormatState()
    }

    override func setFrameSize(_ newSize: NSSize) {
        let old = frame.width
        super.setFrameSize(newSize)
        if newSize.width != old {
            refreshTableFit()
            selectionBubble?.viewportChanged()
        }
        refreshHover()
    }


    // MARK: Tail paragraph

    /// An empty tail paragraph has no character, so AppKit would hand it the previous paragraph's
    /// attributes (a heading's). Typing attributes there come from `tailKind` instead.
    func refreshTailTypingAttributes() {
        let sel = selectedRange()
        let ns = string as NSString
        guard sel.length == 0, sel.location == ns.length, sel.location == 0 || ns.character(at: sel.location - 1) == 0x0A else { return }
        var attrs = NoteBuffer.typingAttributes(for: tailKind)
        if tailKind == .bullet {
            attrs[.paragraphStyle] = NoteBuffer.paragraphStyle(for: .bullet, bulletOffset: bulletOffset(at: NoteBuffer.paragraphRanges(in: ns).count - 1))
        } else if tailKind == .numbered {
            attrs[.paragraphStyle] = NoteBuffer.paragraphStyle(for: .numbered, numberText: literalMarker(ofBlock: NoteBuffer.paragraphRanges(in: ns).count - 1))
        }
        typingAttributes = attrs
    }

    override func setSelectedRanges(_ ranges: [NSValue], affinity: NSSelectionAffinity, stillSelecting stillSelectingFlag: Bool) {
        let old = selectedRange()
        super.setSelectedRanges(ranges, affinity: affinity, stillSelecting: stillSelectingFlag)
        if !stillSelectingFlag && !formatStateSuspended { selectionBubble?.schedule() }
        if selectedRange() != old { dismissIdleLinkCard() }
        if let armed = armedTyping, selectedRange().length > 0 || selectedRange().location != armed.location { armedTyping = nil }
        refreshTailTypingAttributes()
        publishFormatState()
    }

    // MARK: Structural key rules

    func paragraph(at location: Int) -> (index: Int, range: NSRange)? {
        let ranges = NoteBuffer.paragraphRanges(in: string as NSString)
        guard let i = ranges.firstIndex(where: { $0.location <= location && location <= NSMaxRange($0) }) else { return nil }
        return (i, ranges[i])
    }

    /// Kind of a paragraph; the empty last one has no character to carry it.
    func kind(of para: NSRange) -> BlockKind {
        if para.length == 0 && para.location == (string as NSString).length { return tailKind }
        return NoteBuffer.kind(fromAttribute: textStorage?.attribute(.noteBlockKind, at: para.location, effectiveRange: nil))
    }

    func hasTerminator(_ para: NSRange) -> Bool { NSMaxRange(para) < (string as NSString).length }

    /// `range` of the buffer as text of block kind `kind` (marks stay; the line breaks carry the kind too).
    func slice(_ range: NSRange, as kind: BlockKind) -> NSMutableAttributedString {
        let out = NSMutableAttributedString(attributedString: textStorage?.attributedSubstring(from: range) ?? NSAttributedString())
        out.addAttribute(.noteBlockKind, value: NoteBuffer.attributeValue(kind), range: NSRange(location: 0, length: out.length))
        return out
    }

    func lineBreak(_ kind: BlockKind) -> NSAttributedString {
        NSAttributedString(string: "\n", attributes: [.noteBlockKind: NoteBuffer.attributeValue(kind)])
    }

    /// One user-style edit: replaces `range` with `text` (one undo step) and puts the caret at `caret`.
    func replace(_ range: NSRange, with text: NSAttributedString, caret: Int) {
        guard shouldChangeText(in: range, replacementString: text.string) else { return }
        textStorage?.replaceCharacters(in: range, with: text)
        didChangeText()
        setSelectedRange(NSRange(location: caret, length: 0))
    }

    /// Changes the kind of the empty last paragraph. It has no character, so its undo is registered by hand.
    func changeTailKind(_ new: BlockKind) {
        let old = tailKind
        guard old != new else { return }
        undoManager?.registerUndo(withTarget: self) { $0.changeTailKind(old) }
        tailKind = new
        content.storageDidChange()
        refreshTailTypingAttributes()
        onMarkdownChange?(content.markdown)
    }

    /// Kind of the item that follows an item of `kind` when Enter is pressed.
    private func continuation(of kind: BlockKind) -> BlockKind? {
        switch kind {
        case .bullet, .numbered: return kind
        case .checklist: return .checklist(checked: false)
        default: return nil
        }
    }

    /// Kinds whose Backspace-at-start rule is "clear the kind" (not paragraph, divider, code block or table).
    private func isMarked(_ kind: BlockKind) -> Bool {
        switch kind {
        case .heading, .bullet, .numbered, .checklist, .quote: return true
        default: return false
        }
    }

    private func isOneLineKind(_ kind: BlockKind) -> Bool { kind == .paragraph || isMarked(kind) }

    /// Enter in a list continues it (numbered: next number, checklist: unchecked) and on an empty item ends it.
    /// Enter at the end of a heading or quote starts a normal paragraph. Enter inside a code block adds a code line
    /// (a line break inside its paragraph, so it stays one block); inside a table it does nothing (rows are not
    /// edited here). Everywhere else Enter is native.
    override func insertNewline(_ sender: Any?) {
        completeURLBeforeEnter()
        let sel = selectedRange()
        if let (_, para) = paragraph(at: sel.location) {
            switch kind(of: para) {
            case .fence:
                insertAt(NSAttributedString(string: "\u{2028}", attributes: NoteBuffer.typingAttributes(for: .fence)), range: sel)
                return
            case .table:
                return
            default: break
            }
        }
        if sel.length == 0, let (_, para) = paragraph(at: sel.location) {
            let k = kind(of: para)
            if k == .divider, hasTerminator(para) {   // on the rule's own line: a new plain line above it
                replace(NSRange(location: para.location, length: 0), with: lineBreak(.paragraph), caret: para.location + 1)
                return
            }
            if let next = continuation(of: k) {
                if para.length == 0 {   // empty item: end the list
                    if hasTerminator(para) {
                        replace(NSRange(location: para.location, length: 1), with: lineBreak(.paragraph), caret: para.location)
                    } else {
                        changeTailKind(.paragraph)
                    }
                    return
                }
                let whole = NSRange(location: para.location, length: para.length + (hasTerminator(para) ? 1 : 0))
                let left = slice(NSRange(location: para.location, length: sel.location - para.location), as: k)
                let right = slice(NSRange(location: sel.location, length: NSMaxRange(para) - sel.location), as: next)
                let out = NSMutableAttributedString()
                out.append(left); out.append(lineBreak(k)); out.append(right)
                if hasTerminator(para) { out.append(lineBreak(next)) }
                else if right.length == 0 { tailKind = next }
                replace(whole, with: out, caret: sel.location + 1)
                return
            }
            if k == .quote, para.length > 0, sel.location == NSMaxRange(para) {
                let whole = NSRange(location: para.location, length: para.length + (hasTerminator(para) ? 1 : 0))
                let out = NSMutableAttributedString()
                out.append(slice(para, as: k)); out.append(lineBreak(k))
                if hasTerminator(para) { out.append(lineBreak(.paragraph)) } else { tailKind = .paragraph }
                replace(whole, with: out, caret: sel.location + 1)
                return
            }
        }
        let ns = string as NSString
        guard sel.length == 0, let storage = textStorage, ns.length > 0 else { return super.insertNewline(sender) }
        let ranges = NoteBuffer.paragraphRanges(in: ns)
        guard let para = ranges.first(where: { $0.location <= sel.location && sel.location <= NSMaxRange($0) }),
              sel.location == NSMaxRange(para), para.length > 0,
              case .heading = NoteBuffer.kind(fromAttribute: storage.attribute(.noteBlockKind, at: para.location, effectiveRange: nil))
        else { return super.insertNewline(sender) }
        if NSMaxRange(para) < ns.length {
            // Break after the heading's own "\n": the new empty paragraph gets its own plain "\n".
            let at = NSMaxRange(para) + 1
            insertAt(NSAttributedString(string: "\n", attributes: NoteBuffer.typingAttributes(for: .paragraph)),
                       range: NSRange(location: at, length: 0))
            setSelectedRange(NSRange(location: at, length: 0))
        } else {
            tailKind = .paragraph
            let kindAttrs = NoteBuffer.typingAttributes(for: NoteBuffer.kind(fromAttribute: storage.attribute(.noteBlockKind, at: para.location, effectiveRange: nil)))
            insertAt(NSAttributedString(string: "\n", attributes: kindAttrs), range: sel)
        }
        refreshTailTypingAttributes()
    }

    /// Backspace at the start of a marked block removes the kind and keeps the text; at the start of a
    /// plain line under a marked one it joins the line, which keeps the kind of the line above.
    override func deleteBackward(_ sender: Any?) {
        let sel = selectedRange()
        guard sel.length == 0, let (index, para) = paragraph(at: sel.location), sel.location == para.location else {
            super.deleteBackward(sender)
            if sel.length == 0, !hasMarkedText() { typedURLCaret = selectedRange().location }
            return
        }
        let k = kind(of: para)
        if k == .divider, hasTerminator(para) { return removeDivider(para, caret: para.location) }   // caret on the rule's line
        if isMarked(k) {
            if hasTerminator(para) {
                let whole = NSRange(location: para.location, length: para.length + 1)
                replace(whole, with: slice(whole, as: .paragraph), caret: sel.location)
            } else if para.length > 0 {
                replace(para, with: slice(para, as: .paragraph), caret: sel.location)
            } else {
                changeTailKind(.paragraph)
            }
            return
        }
        guard index > 0, join(paragraphsEndingAt: index - 1) else { return super.deleteBackward(sender) }
    }

    /// Delete at the end of a line joins the next one into it, keeping the kind of this line.
    override func deleteForward(_ sender: Any?) {
        let sel = selectedRange()
        if sel.length == 0, let (index, para) = paragraph(at: sel.location) {
            // Before a divider (end of the line above it, or on its own line) Delete removes the whole rule.
            if kind(of: para) == .divider, sel.location == para.location, hasTerminator(para) { return removeDivider(para, caret: para.location) }
            let ranges = NoteBuffer.paragraphRanges(in: string as NSString)
            if sel.location == NSMaxRange(para), hasTerminator(para), ranges.indices.contains(index + 1),
               kind(of: ranges[index + 1]) == .divider, hasTerminator(ranges[index + 1]) { return removeDivider(ranges[index + 1], caret: sel.location) }
        }
        guard sel.length == 0, let (index, para) = paragraph(at: sel.location), sel.location == NSMaxRange(para), hasTerminator(para),
              join(paragraphsEndingAt: index) else { return super.deleteForward(sender) }
    }

    /// A divider is one object: its line (an empty paragraph with its line break) goes as a unit, one undo step.
    private func removeDivider(_ para: NSRange, caret: Int) {
        replace(NSRange(location: para.location, length: 1), with: NSAttributedString(), caret: caret)
    }

    /// Joins paragraph `left` with the one below it; the result keeps the kind of `left` (as `NoteDocument` does).
    /// False when the native join already gives that (same kind) or a divider is involved.
    private func join(paragraphsEndingAt left: Int) -> Bool {
        let ranges = NoteBuffer.paragraphRanges(in: string as NSString)
        guard ranges.indices.contains(left + 1) else { return false }
        let a = ranges[left], b = ranges[left + 1]
        let ka = kind(of: a), kb = kind(of: b)
        guard ka != kb, isOneLineKind(ka), isOneLineKind(kb) else { return false }
        let end = NSMaxRange(b) + (hasTerminator(b) ? 1 : 0)
        let out = NSMutableAttributedString()
        out.append(slice(a, as: ka)); out.append(slice(b, as: ka))
        if hasTerminator(b) { out.append(lineBreak(ka)) } else { tailKind = ka }
        replace(NSRange(location: a.location, length: end - a.location), with: out, caret: NSMaxRange(a))
        return true
    }

    // MARK: Links and pills: hover

    typealias HoverTarget = NoteTextEngine.HoverTarget

    /// Every link, pill and found address with the rects it is drawn in. The cursor rects and tooltips come from this.
    var hoverTargets: [HoverTarget] {
        (NoteTextEngine.hoverTargets(in: self) + foundLinkTargets).sorted { $0.range.location < $1.range.location }
    }

    /// Addresses written as plain text (see `NoteFoundLinks`). Kept current with the buffer.
    private(set) var foundLinks: [NoteFoundLinks.Found] = []

    private var foundLinkTargets: [HoverTarget] {
        foundLinks.compactMap { f in
            let rects = NoteTextEngine.rects(of: f.range, in: self)
            return rects.isEmpty ? nil : HoverTarget(range: f.range, address: f.address, rects: rects)
        }
    }

    /// Finds the plain-text addresses again and draws them like links. Temporary attributes are drawing only: the
    /// buffer, the undo history and the file never see them.
    private func refreshFoundLinks() {
        guard let storage = textStorage else { return }
        foundLinks = NoteFoundLinks.find(in: storage)
        NoteTextEngine.drawAsLinks(foundLinks.map(\.range), in: self)
    }

    /// The link that the context menu was opened on (its items act on it).
    var contextLinkTarget: LinkTarget?

    // NSTextView puts the I-beam back on every mouse move, so cursor rects never show the hand. The view sets the cursor
    // itself instead: on a mouse move, when Command goes down or up, and when the pointer enters.
    private var linkCursorArea: NSTrackingArea?

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let old = linkCursorArea { removeTrackingArea(old) }
        let area = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeAlways, .inVisibleRect], owner: self, userInfo: nil)
        addTrackingArea(area)
        linkCursorArea = area
    }

    override func mouseMoved(with event: NSEvent) {
        super.mouseMoved(with: event)
        updateLinkCursor(at: convert(event.locationInWindow, from: nil), modifiers: event.modifierFlags)
    }

    /// Command down or up. `flagsChanged` reaches only the first responder, and the note text is not always it (the
    /// title field, the sidebar), so a monitor sees every modifier change in the app instead.
    private var modifierMonitor: Any?
    private var resignKeyObserver: NSObjectProtocol?

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if let m = modifierMonitor { NSEvent.removeMonitor(m); modifierMonitor = nil }
        if let o = resignKeyObserver { NotificationCenter.default.removeObserver(o); resignKeyObserver = nil }
        NotificationCenter.default.removeObserver(self, name: SiteIcons.didChange, object: nil)
        guard let newWindow else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(siteIconsDidChange(_:)), name: SiteIcons.didChange, object: nil)
        // The panel hides without a change of first responder: the note is saved then, so the URL is completed first.
        resignKeyObserver = NotificationCenter.default.addObserver(forName: NSWindow.didResignKeyNotification, object: newWindow, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.completeTypedURLAtCaret() }
        }
        modifierMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            self?.modifiersChanged(event)
            return event
        }
    }

    func modifiersChanged(_ event: NSEvent) {
        guard let window, event.window == nil || event.window === window else { return }
        updateLinkCursor(at: convert(window.mouseLocationOutsideOfEventStream, from: nil), modifiers: event.modifierFlags)
    }

    override func cursorUpdate(with event: NSEvent) {
        if let c = cursor(at: convert(event.locationInWindow, from: nil), modifiers: NSEvent.modifierFlags) {
            c.set()
            showsLinkCursor = true
        } else {
            showsLinkCursor = false
            super.cursorUpdate(with: event)
        }
    }

    /// True while this view shows the hand. Kept here because `NSCursor.current` need not be the same object as
    /// `NSCursor.pointingHand`, so comparing them can miss the hand and leave it up after Command is released.
    private(set) var showsLinkCursor = false

    private func updateLinkCursor(at point: NSPoint, modifiers: NSEvent.ModifierFlags) {
        if visibleRect.contains(point), let c = cursor(at: point, modifiers: modifiers) {
            c.set()
            showsLinkCursor = true
        } else if showsLinkCursor {
            showsLinkCursor = false
            (visibleRect.contains(point) ? NSCursor.iBeam : NSCursor.arrow).set()
        }
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        removeAllToolTips()
        for target in NoteTextEngine.hoverTargets(in: self, visibleOnly: true) + foundLinkTargets {
            for rect in target.rects {
                addToolTip(rect, owner: self, userData: nil)
            }
        }
    }

    func view(_ view: NSView, stringForToolTip tag: NSView.ToolTipTag, point: NSPoint, userData data: UnsafeMutableRawPointer?) -> String {
        toolTip(at: point) ?? ""
    }

    private func refreshHover() { window?.invalidateCursorRects(for: self) }

    // MARK: Checkbox

    /// A click on a drawn checkbox toggles it (and does nothing else). Every other click is native.
    override func mouseDown(with event: NSEvent) {
        guard !isSearchPreview else { return }
        selectionBubble?.beginMouseSelection()
        defer { selectionBubble?.endMouseSelection() }
        // Cmd+click opens a link, a pill or a found address and leaves the caret alone; a plain click is native
        // (it places the caret).
        let point = convert(event.locationInWindow, from: nil)
        if event.modifierFlags.contains(.command), let address = address(at: point) {
            open(address: address)
            return
        }
        if isEditable, let hit = NoteTextEngine.checkbox(in: self, at: convert(event.locationInWindow, from: nil)) {
            toggleCheckbox(at: hit.start, checked: hit.checked)
            return
        }
        let before = selectedRange()
        let plainClick = event.clickCount == 1 && event.modifierFlags.intersection([.shift, .control, .option]).isEmpty
        let cardRange = linkField?.hasFocus == false ? shownCardRange : nil
        dismissIdleLinkCard()
        super.mouseDown(with: event)
        // After the click, so that the text under the pointer does not move while the click is read.
        if before.length == 0, selectedRange() != before { completeTypedURL(at: before.location) }
        // A click on a pill shows its card (a pill holds no caret position, so the click can mean nothing else). A second
        // click on the same pill only closes the card.
        if plainClick, selectedRange().length == 0, let index = NoteTextEngine.characterIndex(in: self, at: point),
           let target = linkTarget(atCharacter: index), case .pill = target.kind, target.range != cardRange {
            showLinkCard(for: target, focus: false)
            shownCardRange = target.range
        }
    }

    /// The pill whose card a click showed.
    private var shownCardRange: NSRange?

    // MARK: A typed URL that the user leaves

    /// Where the caret was left by the last typed or backspaced character, until any other change of the text. A bare
    /// URL that ends there is one the user is typing: it becomes a pill when the caret or the focus leaves it (a blank
    /// or Enter after it does the same at once). Cmd+Z, a format command or a removed link never set it, so an address
    /// that was made plain text on purpose stays plain text.
    var typedURLCaret: Int?

    @objc func toggleCurrentTask(_ sender: Any?) {
        guard isEditable, let (_, para) = paragraph(at: selectedRange().location),
              case .checklist(let checked) = kind(of: para) else { return }
        toggleCheckbox(at: para.location, checked: checked)
    }

    private func toggleCheckbox(at start: Int, checked: Bool) {
        let new = BlockKind.checklist(checked: !checked)
        guard let (_, para) = paragraph(at: start) else { return }
        if para.length == 0 && !hasTerminator(para) {
            stopTaskAnimation()
            changeTailKind(new)
            animateTask(at: start, completing: !checked)
            return
        }
        let sel = selectedRange()
        let whole = NSRange(location: para.location, length: para.length + (hasTerminator(para) ? 1 : 0))
        let previous = content.progress
        replace(whole, with: slice(whole, as: new), caret: sel.location)
        setSelectedRange(sel)
        if kind(of: para) == new {
            animateTask(at: start, completing: !checked, previous: previous)
        }
    }

    private var taskAnimation: Task<Void, Never>?
    private(set) var animatedTask: (start: Int, fill: CGFloat)?
    private(set) var animatedProgress: (start: Int, fraction: CGFloat, pulse: CGFloat)?

    private func stopTaskAnimation() {
        guard let taskAnimation else { return }
        taskAnimation.cancel()
        self.taskAnimation = nil
        animatedTask = nil
        animatedProgress = nil
        needsDisplay = true
    }

    private func animateTask(at start: Int, completing: Bool, previous: ChecklistProgress? = nil) {
        guard window != nil, !Glide.reduced(NSWorkspace.shared.accessibilityDisplayShouldReduceMotion) else { return }
        var progress: (start: Int, from: CGFloat, to: CGFloat, dirty: NSRect)?
        if let previous, let index = content.progress.changedSection(since: previous),
           let old = previous.sections[index], let current = content.progress.sections[index] {
            let paragraphs = NoteBuffer.paragraphRanges(in: string as NSString)
            if paragraphs.indices.contains(index) {
                let heading = paragraphs[index].location
                let line = NoteTextEngine.caretRect(in: self, at: heading)
                let rect = NSRect(x: 0, y: line.minY - 5, width: bounds.width, height: line.height + 10)
                progress = (heading, old.fraction, current.fraction, rect)
                animatedProgress = (heading, old.fraction, 0)
            }
        }
        let began = ProcessInfo.processInfo.systemUptime
        let line = NoteTextEngine.caretRect(in: self, at: start)
        let dirty = NSRect(x: 0, y: line.minY - 3, width: NoteBuffer.editorMargin + NoteBuffer.indent(for: .checklist(checked: false)), height: line.height + 6)
        animatedTask = (start, completing ? 0 : 1)
        taskAnimation = Task { @MainActor [weak self] in
            while !Task.isCancelled, let self {
                let t = min(1, (ProcessInfo.processInfo.systemUptime - began) / Glide.duration)
                let eased = 1 - pow(1 - t, 3)
                self.animatedTask = (start, completing ? eased : 1 - eased)
                self.setNeedsDisplay(dirty)
                if let progress {
                    let fraction = progress.from + (progress.to - progress.from) * eased
                    self.animatedProgress = (progress.start, fraction, progress.to == 1 ? sin(.pi * t) : 0)
                    self.setNeedsDisplay(progress.dirty)
                }
                if t >= 1 {
                    self.animatedProgress = nil
                    self.animatedTask = nil
                    self.taskAnimation = nil
                    break
                }
                try? await Task.sleep(for: .milliseconds(16))
            }
        }
    }

    override func insertBacktab(_ sender: Any?) {
        if selectedRange() == NSRange(location: 0, length: 0), let cb = onShiftTabAtStart { cb(); return }
        super.insertBacktab(sender)
    }

    // MARK: Typing next to objects, `/hr`

    /// Text typed on a divider's line replaces the rule: the line becomes a plain paragraph holding the text (undo brings the rule back).
    /// Text typed at the edge of a pill or a link is plain text: it never joins the address or the link.
    /// `/hr` or `/divider` alone on a plain line becomes a divider with a new line below.
    ///
    /// The emoji picker can hand over a replacement range captured before the selection moved (FB13789916); honoured, it would
    /// replace the emoji just inserted by the next typed character. Outside a composition, a range that is not the selection
    /// is taken as "the selection". The one exception is the press-and-hold accent popup, which replaces the character just
    /// before the caret: a non-empty range that ends exactly at an empty selection. The stale picker range seen so far is
    /// empty, so it never matches; a stale non-empty range ending exactly at the caret could not be told apart and is honoured.
    override func insertText(_ string: Any, replacementRange requested: NSRange) {
        var replacementRange = requested
        let selection = selectedRange()
        let replacesCharacterBeforeCaret = selection.length == 0 && requested.length > 0 && NSMaxRange(requested) == selection.location
        if !insertingAtGivenRange, !hasMarkedText(), requested.location != NSNotFound, !NSEqualRanges(requested, selection), !replacesCharacterBeforeCaret {
            replacementRange = NSRange(location: NSNotFound, length: 0)
        }
        // A table cell holds no tab and no row break: typed or pasted ones become blanks.
        let at = replacementRange.location == NSNotFound ? selectedRange().location : replacementRange.location
        if let (_, para) = paragraph(at: at), kind(of: para) == .table {
            func clean(_ s: String) -> String {
                String(s.unicodeScalars.map { $0 == "\t" || $0 == "\u{2028}" || $0 == "\n" || $0 == "\r" ? " " : Character($0) })
            }
            if let a = string as? NSAttributedString {
                let m = NSMutableAttributedString(attributedString: a)
                m.mutableString.setString(clean(a.string))
                return super.insertText(m, replacementRange: replacementRange)
            }
            if let t = string as? String { return super.insertText(clean(t), replacementRange: replacementRange) }
        }
        let typed = (string as? String) ?? (string as? NSAttributedString)?.string ?? ""
        let isPlainText = string is String
        let sel = replacementRange.location == NSNotFound ? selectedRange() : replacementRange
        if !typed.contains("\n"), sel.length == 0, let (_, para) = paragraph(at: sel.location), para.length == 0, kind(of: para) == .divider {
            replace(NSRange(location: para.location, length: 1), with: lineBreak(.paragraph), caret: para.location)
        }
        if isPlainText, sel.length == 0 {
            // An armed style (09, or the plain text right after a typed-markdown conversion) wins over what the characters
            // before the caret would give; pill and link still stay out of what is typed at their edge (08).
            if let armed = armedTyping, armed.location == sel.location { typingAttributes = typingAttributesAtEdge(of: sel.location, armed: armed.attributes) }
            else { typingAttributes = typingAttributesAtEdge(of: sel.location) }
        }
        if isPlainText, !hasMarkedText(), replacesHeadingBody(sel) {
            typingAttributes = NoteBuffer.typingAttributes(for: .paragraph)
        }
        armedTyping = nil
        let typedAttributes = typingAttributes
        super.insertText(string, replacementRange: replacementRange)
        guard !hasMarkedText() else { return }
        if isPlainText, sel.length == 0 { typedURLCaret = selectedRange().location }
        if convertSlashDividerIfTyped() { return }
        // One typed character can complete a typed-markdown trigger (`- `, `**x**`, a bare URL, ...).
        if isPlainText, sel.length == 0, typed.count == 1, let ch = typed.first { applyTypedMarkdown(typed: ch, typedAttributes: typedAttributes) }
    }

    /// Replacing the whole note with plain text starts a new body. Editing within a heading retains its style.
    func replacesHeadingBody(_ range: NSRange) -> Bool {
        guard range.location == 0, range.length > 0, range.length == textStorage?.length,
              case .heading = document.blocks.first?.kind else { return false }
        return true
    }

    private var insertingAtGivenRange = false

    /// The editor's own insert at a range that is not the selection (the range is meant, not stale).
    func insertAt(_ text: NSAttributedString, range: NSRange) {
        insertingAtGivenRange = true
        defer { insertingAtGivenRange = false }
        insertText(text, replacementRange: range)
    }

    /// The typing attributes at `location` without the pill or the link of the style they come from, unless the caret is
    /// inside that link (the characters on both sides carry it). They come from the characters before the caret, or from
    /// `armed` (the style chosen for the next text) when there is one.
    private func typingAttributesAtEdge(of location: Int, armed: [NSAttributedString.Key: Any]? = nil) -> [NSAttributedString.Key: Any] {
        var attrs = armed ?? typingAttributes
        guard location <= (string as NSString).length, let storage = textStorage else { return attrs }
        let before = location > 0 ? storage.attribute(.noteStyle, at: location - 1, effectiveRange: nil) as? NoteRunStyle : nil
        let after = location < storage.length ? storage.attribute(.noteStyle, at: location, effectiveRange: nil) as? NoteRunStyle : nil
        let source = armed == nil ? before : attrs[.noteStyle] as? NoteRunStyle
        guard let style = source else { return attrs }
        let insideLink = style.link != nil && before?.link == style.link && after?.link == style.link
        let rest = style.removing(pill: style.pill != nil, link: style.link != nil && !insideLink)
        if style.pill != nil { attrs.removeValue(forKey: .attachment) }
        if let rest { attrs[.noteStyle] = rest } else { attrs.removeValue(forKey: .noteStyle) }
        return attrs
    }

    /// The typed characters are their own undo step, so that Cmd+Z brings the literal text back.
    func splitUndoGroup() {
        if let um = undoManager, um.groupingLevel > 0 { um.endUndoGrouping(); um.beginUndoGrouping() }
    }

    /// True when it converted.
    private func convertSlashDividerIfTyped() -> Bool {
        let sel = selectedRange()
        guard sel.length == 0, let (_, para) = paragraph(at: sel.location), sel.location == NSMaxRange(para), para.length > 0, kind(of: para) == .paragraph
        else { return false }
        let text = (string as NSString).substring(with: para)
        guard text == "/hr" || text == "/divider" else { return false }
        splitUndoGroup()
        registerCaretForUndo(at: sel.location)
        makeDivider(of: para)
        return true
    }

    /// The line becomes a divider with an empty plain line below it, where the caret goes.
    func makeDivider(of para: NSRange) {
        let whole = NSRange(location: para.location, length: para.length + (hasTerminator(para) ? 1 : 0))
        let out = NSMutableAttributedString()
        out.append(lineBreak(.divider))
        if hasTerminator(para) { out.append(lineBreak(.paragraph)) }
        replace(whole, with: out, caret: para.location + 1)
    }
}
