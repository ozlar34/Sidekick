import AppKit
import NoteDocument

/// The link card of Cmd+K and of a click on a pill: a rounded box in the text view under the selection (or under the
/// link, pill or address it is for). It holds a Text field (not for a new link: its text is the selection), an Address
/// field and, for a link that exists, the buttons Open, Copy and Remove. Return commits, Escape cancels, losing the
/// focus (a click elsewhere) cancels without taking the focus back.
final class NoteLinkFieldView: NSView, NSTextFieldDelegate {
    enum Action: String { case open = "Open", copy = "Copy", remove = "Remove" }
    enum Result { case commit(address: String, text: String?), cancel(restoreFocus: Bool), action(Action) }

    static let maxWidth: CGFloat = 300
    private static let rowHeight: CGFloat = 22, pad: CGFloat = 8, gap: CGFloat = 6, captionWidth: CGFloat = 52

    /// The Address field.
    let textField = NSTextField()
    /// The Text field; nil for a new link.
    let labelField: NSTextField?
    private(set) var buttons: [NSButton] = []
    /// What a field shows now (while it is being edited, the field editor holds the text).
    var stringValue: String { value(of: textField) }
    var labelValue: String? { labelField.map(value(of:)) }
    var onFinish: ((Result) -> Void)?
    private var finished = false

    /// `text` nil: no Text field. `width` is the room the text view has for the card.
    init(address: String, text: String?, actions: [Action], width: CGFloat) {
        labelField = text == nil ? nil : NSTextField()
        super.init(frame: .zero)
        wantsLayer = true
        setAccessibilityIdentifier("sidekick.linkAddressField")
        let width = min(Self.maxWidth, width)
        var y = Self.pad
        func row(_ caption: String, _ field: NSTextField, value: String, placeholder: String) {
            let label = NSTextField(labelWithString: caption)
            label.font = .systemFont(ofSize: 11.5)
            label.textColor = .secondaryLabelColor
            label.frame = NSRect(x: Self.pad + 2, y: y + 3, width: Self.captionWidth, height: 16)
            addSubview(label)
            field.frame = NSRect(x: Self.pad + Self.captionWidth, y: y, width: width - Self.pad * 2 - Self.captionWidth, height: Self.rowHeight)
            field.font = .systemFont(ofSize: 13)
            field.bezelStyle = .roundedBezel
            field.focusRingType = .none
            field.placeholderString = placeholder
            field.cell?.isScrollable = true
            field.cell?.usesSingleLineMode = true
            field.stringValue = value
            field.delegate = self
            field.setAccessibilityLabel(placeholder)
            addSubview(field)
            y += Self.rowHeight + Self.gap
        }
        if let labelField, let text { row("Text", labelField, value: text, placeholder: "Link text") }
        row("Address", textField, value: address, placeholder: "Link address")
        labelField?.nextKeyView = textField
        textField.nextKeyView = labelField ?? textField
        if !actions.isEmpty {
            var x = Self.pad
            for action in actions {
                let button = NSButton(title: action.rawValue, target: self, action: #selector(pressed(_:)))
                button.bezelStyle = .rounded
                button.controlSize = .small
                button.font = .systemFont(ofSize: 11.5)
                button.refusesFirstResponder = true     // a press does not take the focus from the field or the note
                button.identifier = NSUserInterfaceItemIdentifier(action.rawValue)
                button.setAccessibilityIdentifier("sidekick.link." + action.rawValue.lowercased())
                button.sizeToFit()
                if x + button.frame.width > width - Self.pad {
                    x = Self.pad
                    y += Self.rowHeight + Self.gap
                }
                button.frame.origin = NSPoint(x: x, y: y)
                addSubview(button)
                buttons.append(button)
                x = button.frame.maxX + 4
            }
            y += Self.rowHeight + Self.gap
        }
        let done = NSButton(title: "Done", target: self, action: #selector(saveLink))
        done.controlSize = .small
        done.refusesFirstResponder = true
        done.sizeToFit()
        let x = width - Self.pad - done.frame.width
        if let last = buttons.last, last.frame.maxX + 4 <= x {
            y -= Self.rowHeight + Self.gap
        }
        done.frame.origin = NSPoint(x: x, y: y)
        addSubview(done)
        frame.size = NSSize(width: width, height: y + Self.rowHeight + Self.pad)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    override var isFlipped: Bool { true }
    override var wantsUpdateLayer: Bool { true }

    override func updateLayer() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.cornerRadius = 8
            layer?.backgroundColor = NSColor.controlBackgroundColor.cgColor
            layer?.borderColor = NSColor.separatorColor.cgColor
            layer?.borderWidth = 0.5
        }
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.18
        layer?.shadowRadius = 6
        layer?.shadowOffset = CGSize(width: 0, height: -2)
    }

    private func value(of field: NSTextField) -> String { (field.currentEditor()?.string) ?? field.stringValue }

    /// True while one of the fields has the keyboard focus.
    var hasFocus: Bool { (window?.firstResponder as? NSView)?.isDescendant(of: self) ?? false }

    private func finish(_ result: Result) {
        guard !finished else { return }
        finished = true
        onFinish?(result)
    }

    /// Closes the card with no result (a card that was only shown, when the user goes on in the note).
    func dismiss() {
        finished = true
        removeFromSuperview()
    }

    @objc private func saveLink() { finish(.commit(address: stringValue, text: labelValue)) }

    @objc private func pressed(_ sender: NSButton) {
        if let action = Action(rawValue: sender.identifier?.rawValue ?? "") { finish(.action(action)) }
    }

    func control(_ control: NSControl, textView: NSTextView, doCommandBy commandSelector: Selector) -> Bool {
        switch commandSelector {
        case #selector(NSResponder.insertNewline(_:)): finish(.commit(address: stringValue, text: labelValue)); return true
        case #selector(NSResponder.cancelOperation(_:)): finish(.cancel(restoreFocus: true)); return true
        default: return false
        }
    }

    func controlTextDidEndEditing(_ obj: Notification) {
        // Tab, or a click in the card, moves between its fields: the card stays if the focus is still in it afterwards.
        let movement = obj.userInfo?["NSTextMovement"] as? Int
        let tabbed = movement == NSTextMovement.tab.rawValue || movement == NSTextMovement.backtab.rawValue
        var clickedInside = false
        if let e = NSApp.currentEvent, e.type == .leftMouseDown, e.window === window { clickedInside = bounds.contains(convert(e.locationInWindow, from: nil)) }
        guard tabbed || clickedInside else { return finish(.cancel(restoreFocus: false)) }
        DispatchQueue.main.async { [weak self] in
            guard let self, !self.hasFocus else { return }
            self.finish(.cancel(restoreFocus: false))
        }
    }
}

/// Cmd+K in the new editor. The link is a mark on the buffer's characters (a pill is one object character whose address is
/// in its style), changed with one replace through the view's change notifications: one undo step, and the note document
/// follows from the buffer as for any other edit (an unedited link keeps its bytes).
extension NoteTextView {
    /// What the link card acts on.
    struct LinkTarget {
        /// `found`: an address written as plain text (`NoteFoundLinks`), which is not a link in the file yet.
        enum Kind: Equatable { case create, link, pill(PillForm), found }
        let kind: Kind
        /// The text the link is made on, or the whole link, pill or found address.
        let range: NSRange
        /// The current address; empty for a new link.
        let address: String
    }

    private static var pillCounter = 1 << 20

    /// The open link card, if any.
    var linkField: NoteLinkFieldView? { subviews.lazy.compactMap { $0 as? NoteLinkFieldView }.first }

    // MARK: Finding the target

    /// The link or pill character `index` belongs to, with the whole extent of the link.
    private func linkObject(at index: Int, in para: NSRange) -> LinkTarget? {
        guard let storage = textStorage, index >= para.location, index < NSMaxRange(para),
              let style = storage.attribute(.noteStyle, at: index, effectiveRange: nil) as? NoteRunStyle else { return nil }
        if let form = style.pill, (string as NSString).character(at: index) == 0xFFFC, let address = style.pillText {
            return LinkTarget(kind: .pill(form), range: NSRange(location: index, length: 1), address: address)
        }
        guard let address = style.link else { return nil }
        func linked(_ i: Int) -> Bool { (storage.attribute(.noteStyle, at: i, effectiveRange: nil) as? NoteRunStyle)?.link == address }
        var lo = index, hi = index + 1
        while lo > para.location, linked(lo - 1) { lo -= 1 }
        while hi < NSMaxRange(para), linked(hi) { hi += 1 }
        return LinkTarget(kind: .link, range: NSRange(location: lo, length: hi - lo), address: address)
    }

    /// The found address that holds `index`, or that ends at it with `orEndsAt`.
    private func foundTarget(at index: Int, orEndsAt: Bool = false) -> LinkTarget? {
        guard let f = foundLinks.first(where: { NSLocationInRange(index, $0.range) || (orEndsAt && NSMaxRange($0.range) == index) }) else { return nil }
        return LinkTarget(kind: .found, range: f.range, address: f.address)
    }

    /// The link, pill or found address that character `index` is part of (what a click or a right-click is on).
    func linkTarget(atCharacter index: Int) -> LinkTarget? {
        guard isEditable, let (_, para) = paragraph(at: index), holdsMarks(kind(of: para)) else { return nil }
        return linkObject(at: index, in: para) ?? foundTarget(at: index)
    }

    /// A link or pill at the caret (the character before it first, then the one after), else a found address there; the
    /// link or pill a selection lies in, else the selected text. Nothing in a code block, a table or a divider, on an
    /// empty selection away from any address, or across lines.
    func linkTarget() -> LinkTarget? {
        guard isEditable, let storage = textStorage else { return nil }
        let sel = selectedRange()
        guard let (_, para) = paragraph(at: sel.location), holdsMarks(kind(of: para)), NSMaxRange(sel) <= NSMaxRange(para) else { return nil }
        if sel.length == 0 {
            return linkObject(at: sel.location - 1, in: para) ?? linkObject(at: sel.location, in: para) ?? foundTarget(at: sel.location, orEndsAt: true)
        }
        if let first = linkObject(at: sel.location, in: para), NSMaxRange(sel) <= NSMaxRange(first.range) { return first }
        // Text that can take a link: not a pill, not code.
        var linkable = false
        storage.enumerateAttributes(in: sel, options: []) { attrs, _, stop in
            if attrs[.attachment] == nil, !run(attrs).code { linkable = true; stop.pointee = true }
        }
        return linkable ? LinkTarget(kind: .create, range: sel, address: "") : nil
    }

    // MARK: The card

    /// Opens the link card with the focus in its Address field (Cmd+K, Format > Link, the toolbar and popover Link
    /// button, Edit Link in the context menu).
    func beginLinkEdit() {
        if let open = linkField {
            // Already open: bring the focus to it (asking again would end its editing).
            if !open.hasFocus { window?.makeFirstResponder(open.textField); open.textField.currentEditor()?.selectAll(nil) }
            return
        }
        // A URL that is being typed becomes its pill first (the focus leaves the note), so the card is for the pill.
        completeTypedURLAtCaret()
        if let target = linkTarget() { showLinkCard(for: target, focus: true) }
    }

    /// Shows the card for `target`. Without `focus` the caret stays in the note and the card goes away as soon as the
    /// user goes on there (a click on a pill: the buttons are what it is for, and typing must not reach the address).
    func showLinkCard(for target: LinkTarget, focus: Bool) {
        selectionBubble?.dismiss()
        if let open = linkField { open.dismiss() }
        guard let window else { return }
        let saved = selectedRange()
        let opened = (content: content, text: string)
        let text: String?
        var address = target.address
        var actions: [NoteLinkFieldView.Action] = [.open, .copy, .remove]
        switch target.kind {
        case .create: text = nil; actions = []; address = clipboardAddress ?? ""
        case .pill: text = ""
        case .link: text = (string as NSString).substring(with: target.range)
        case .found: text = (string as NSString).substring(with: target.range); actions = [.open, .copy]
        }
        let field = NoteLinkFieldView(address: address, text: text, actions: actions, width: max(180, bounds.width - 16))
        field.frame.origin = linkFieldOrigin(for: target.range, size: field.frame.size)
        addSubview(field)
        scrollToVisible(field.frame)
        field.onFinish = { [weak self, weak field] result in
            let hadFocus = field?.hasFocus ?? false
            field?.removeFromSuperview()
            guard let self else { return }
            // The note must still be what the card was opened on.
            let current = self.content === opened.content && self.string == opened.text
            var selection = hadFocus ? saved : self.selectedRange()
            switch result {
            case .commit(let raw, let text):
                if current, let mapped = self.applyLink(raw, text: text, to: target, selection: selection) { selection = mapped }
                window.makeFirstResponder(self)
            case .action(let action):
                switch action {
                case .open: self.open(address: target.address)
                case .copy:
                    self.clipboard.clearContents()
                    self.clipboard.setString(target.address, forType: .string)
                case .remove:
                    if current, let mapped = self.applyLink("", text: nil, to: target, selection: selection) { selection = mapped }
                }
                window.makeFirstResponder(self)
            case .cancel(let restoreFocus):
                if restoreFocus { window.makeFirstResponder(self) }
            }
            self.setSelectedRange(selection)
        }
        guard focus else { return }
        window.makeFirstResponder(field.textField)
        field.textField.currentEditor()?.selectAll(nil)   // typing replaces the address shown
    }

    /// A card that was only shown (the focus never went into it) closes when the user goes on in the note.
    func dismissIdleLinkCard() {
        if let open = linkField, !open.hasFocus { open.dismiss() }
    }

    func open(address: String) {
        if let url = URL(string: address) { openURL(url) }
    }

    /// Under the start of `range`, or above it when there is no room below.
    private func linkFieldOrigin(for range: NSRange, size: NSSize) -> NSPoint {
        let anchor = NoteTextEngine.caretRect(in: self, at: range.location)
        var y = anchor.maxY + 4
        if y + size.height > bounds.height, anchor.minY - 4 - size.height >= 0 { y = anchor.minY - 4 - size.height }
        let x = min(max(anchor.minX, 8), max(8, bounds.width - size.width - 8))
        return NSPoint(x: x, y: y)
    }

    // MARK: Under the pointer

    /// The address of the link, pill or found address at `point` (view coordinates).
    func address(at point: NSPoint) -> String? {
        if let a = NoteTextEngine.address(in: self, at: point) { return a }
        guard let i = NoteTextEngine.characterIndex(in: self, at: point) else { return nil }
        return foundLinks.first { NSLocationInRange(i, $0.range) }?.address
    }

    /// The full address shown when the pointer rests on a link, pill or found address at `point` (view coordinates).
    func toolTip(at point: NSPoint) -> String? { address(at: point).map { $0 + Self.openHint } }

    /// Second line of the tooltip: how the address is opened.
    static let openHint = "\n⌘-click to open"

    /// Use the hand for editable task circles and Command-clickable links.
    func cursor(at point: NSPoint, modifiers: NSEvent.ModifierFlags) -> NSCursor? {
        if isEditable, NoteTextEngine.checkbox(in: self, at: point) != nil { return .pointingHand }
        return modifiers.contains(.command) && address(at: point) != nil ? .pointingHand : nil
    }

    // MARK: Context menu

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = super.menu(for: event)
        if let menu { addLinkItems(to: menu, at: convert(event.locationInWindow, from: nil)) }
        return menu
    }

    /// Open, Copy, Edit and Remove for the link, pill or address under a right-click, above the text view's own items.
    func addLinkItems(to menu: NSMenu, at point: NSPoint) {
        guard let index = NoteTextEngine.characterIndex(in: self, at: point), let target = linkTarget(atCharacter: index) else { return }
        contextLinkTarget = target
        var items = [NSMenuItem(title: "Open Link", action: #selector(openContextLink(_:)), keyEquivalent: ""),
                     NSMenuItem(title: "Copy Link", action: #selector(copyContextLink(_:)), keyEquivalent: ""),
                     NSMenuItem(title: "Edit Link…", action: #selector(editContextLink(_:)), keyEquivalent: "")]
        if target.kind != .found { items.append(NSMenuItem(title: "Remove Link", action: #selector(removeContextLink(_:)), keyEquivalent: "")) }
        items.append(.separator())
        for (i, item) in items.enumerated() {
            item.target = self
            menu.insertItem(item, at: i)
        }
    }

    @objc func openContextLink(_ sender: Any?) { if let t = contextLinkTarget { open(address: t.address) } }

    @objc func copyContextLink(_ sender: Any?) {
        guard let t = contextLinkTarget else { return }
        clipboard.clearContents()
        clipboard.setString(t.address, forType: .string)
    }

    /// The link the menu was opened on, if the text still holds it there.
    private func currentContextLink() -> LinkTarget? {
        guard let t = contextLinkTarget, let now = linkTarget(atCharacter: t.range.location), now.range == t.range, now.address == t.address else { return nil }
        return now
    }

    @objc func editContextLink(_ sender: Any?) { if let t = currentContextLink() { showLinkCard(for: t, focus: true) } }

    @objc func removeContextLink(_ sender: Any?) {
        guard let t = currentContextLink(), let mapped = applyLink("", text: nil, to: t, selection: selectedRange()) else { return }
        setSelectedRange(mapped)
    }

    // MARK: Paste on a selection

    /// A web or mail address pasted on selected text makes that text a link (the text stays): the addresses
    /// `NoteFoundLinks` finds in a note, also without a scheme (`google.com`, `www.x.org/p`, `a@b.co`), which get one
    /// as a typed address does. A file name (`README.md`) or a word is not one. False when the paste is not that.
    func linkSelection(toPasted pasted: String) -> Bool {
        guard selectedRange().length > 0, let address = Self.singleAddress(pasted),
              let target = linkTarget(), target.kind == .create else { return false }
        // Selected text that is an address itself is replaced, as any other text is.
        let selected = (string as NSString).substring(with: target.range).trimmingCharacters(in: .whitespaces)
        guard Self.singleAddress(selected) == nil else { return false }
        guard let mapped = applyLink(address, text: nil, to: target, selection: selectedRange()) else { return false }
        setSelectedRange(NSRange(location: NSMaxRange(mapped), length: 0))
        return true
    }

    // MARK: A dropped browser link

    /// The web or mail link a browser drag carries with its page title (a tab, or a link on a page): its address as
    /// `public.url`, its title as `public.url-name`, else from the `WebURLsWithTitlesPboardType` list. Nil when the
    /// drag has no title, the title is the address, the address has another scheme, or its text is not that address.
    /// A link dragged from Safari and from Chrome (macOS 27.2) carries all three, and the address as plain text.
    static func droppedLink(from pboard: NSPasteboard) -> (address: String, title: String)? {
        let titled = pboard.propertyList(forType: NSPasteboard.PasteboardType("WebURLsWithTitlesPboardType")) as? [[String]]
        guard let url = pboard.string(forType: .URL) ?? titled?.first?.first,
              let address = NoteRichPaste.address(of: url.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
        // Text that is not the address (a dragged text selection) is pasted as text.
        if let text = pboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty,
           text != address, text + "/" != address { return nil }
        let raw = pboard.string(forType: NSPasteboard.PasteboardType("public.url-name"))
            ?? (titled?.count == 2 && titled?[0].count == 1 ? titled?[1].first : nil)
        // One line, no blanks around it, as a link text typed into the card.
        guard let title = raw?.components(separatedBy: .newlines).map({ $0.trimmingCharacters(in: .whitespaces) })
            .filter({ !$0.isEmpty }).joined(separator: " "), !title.isEmpty, title != address, title + "/" != address else { return nil }
        return (address, title)
    }

    /// Inserts `title` at `location` as text and makes it a link to `address`, as one undo step; the title is selected.
    /// False when the drop point cannot hold a link (a code block, a table, a divider): the caller pastes the address.
    func dropLink(_ address: String, title: String, at location: Int) -> Bool {
        guard isEditable, let (_, para) = paragraph(at: location), holdsMarks(kind(of: para)) else { return false }
        undoManager?.beginUndoGrouping()
        defer { undoManager?.endUndoGrouping() }
        // Written as the text of a paragraph, so that the title is read back as text, not as markdown.
        let text = NoteDocument.markdown(kind: .paragraph, runs: [Run(title)]).trimmingCharacters(in: .newlines)
        guard let placed = insertMarkdown(text, replacing: NSRange(location: location, length: 0)), placed.length > 0 else { return false }
        let target = LinkTarget(kind: .create, range: placed, address: "")
        let shown = applyLink(address, text: nil, to: target, selection: placed) ?? placed
        setSelectedRange(shown)
        return true
    }

    // MARK: The address

    /// The clipboard's text when it is one web or mail address and nothing else, trimmed: what the Address field of a
    /// new link starts with. The same addresses as `NoteFoundLinks` finds in a note.
    var clipboardAddress: String? { Self.singleAddress(clipboard.string(forType: .string) ?? "") }

    static func singleAddress(_ text: String) -> String? {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, t.rangeOfCharacter(from: .whitespacesAndNewlines) == nil else { return nil }
        let found = NoteFoundLinks.find(in: NSAttributedString(string: t))
        guard found.count == 1, found[0].range == NSRange(location: 0, length: (t as NSString).length) else { return nil }
        return t
    }

    /// The address a typed one stands for: trimmed and made safe for the file, and with `https://` (or `mailto:` for a
    /// mail address) when it names no scheme, so that it opens. Empty = no address.
    static func address(fromTyped raw: String) -> String {
        let a = Run.linkAddress(raw)
        guard let first = a.first, !"#/.?".contains(first) else { return a }
        if a.range(of: #"^[A-Za-z][A-Za-z0-9+.\-]*://"#, options: .regularExpression) != nil { return a }
        if a.range(of: #"^(mailto|tel|sms|facetime|x-[a-z.\-]+):"#, options: [.regularExpression, .caseInsensitive]) != nil { return a }
        if a.contains("@"), !a.contains("/"), !a.contains(":") { return "mailto:" + a }
        return "https://" + a
    }

    // MARK: Committing

    /// A pill character for `address`, with the marks of `style`.
    private func pillObject(_ address: String, style: NoteRunStyle, attrs: [NSAttributedString.Key: Any]) -> NSAttributedString {
        var run = style.runs(String(NotePillAttachment.objectCharacter)).first(where: { $0.pill != nil }) ?? Run(address, pill: .link)
        run.text = address
        Self.pillCounter += 1
        var attrs = attrs
        attrs[.noteStyle] = NoteRunStyle(run, pillID: Self.pillCounter)
        attrs[.attachment] = NotePillAttachment(address: address)
        return NSAttributedString(string: String(NotePillAttachment.objectCharacter), attributes: attrs)
    }

    /// Applies the typed address (and the typed text, for a card that has a Text field) to the target as one replace;
    /// returns the selection to show afterwards, nil when nothing changed.
    private func applyLink(_ raw: String, text: String?, to target: LinkTarget, selection saved: NSRange) -> NSRange? {
        guard let storage = textStorage, NSMaxRange(target.range) <= storage.length else { return nil }
        // An address that was left as it is keeps its bytes, also one that has no scheme.
        let typed = Run.linkAddress(raw)
        let address = typed == target.address ? typed : Self.address(fromTyped: raw)
        let original = storage.attributedSubstring(from: target.range)
        let shown: String?
        switch target.kind {
        case .create: shown = nil
        case .pill: shown = ""
        case .link, .found: shown = original.string
        }
        // The text as the user left it: one line, no blanks around it. Nil = the card had no Text field.
        let label = text.map { $0.components(separatedBy: .newlines).joined(separator: " ").trimmingCharacters(in: .whitespaces) }
        let textChanged = label != nil && label != shown
        guard address != target.address || textChanged else { return nil }
        let out: NSAttributedString
        switch target.kind {
        case .pill:
            var attrs = original.attributes(at: 0, effectiveRange: nil)
            guard let style = attrs[.noteStyle] as? NoteRunStyle else { return nil }
            if address.isEmpty {
                // No link: the address stays as plain text (the marks other than the pill are kept).
                attrs.removeValue(forKey: .attachment)
                if let rest = style.removing(pill: true, link: false) { attrs[.noteStyle] = rest } else { attrs.removeValue(forKey: .noteStyle) }
                out = NSAttributedString(string: target.address, attributes: attrs)
            } else if let label, !label.isEmpty, label != address {
                // A pill that gets a text of its own is a link with that text.
                attrs.removeValue(forKey: .attachment)
                if let rest = style.removing(pill: true, link: false) { attrs[.noteStyle] = rest } else { attrs.removeValue(forKey: .noteStyle) }
                write(run(attrs).applying(.link(address), setting: true, bold: .asterisks, italic: .asterisk), into: &attrs)
                out = NSAttributedString(string: label, attributes: attrs)
            } else {
                // The pill keeps its form: the run is copied from the previous style.
                out = pillObject(address, style: style, attrs: attrs)
            }
        case .create, .link, .found:
            if address.isEmpty && target.kind != .link { return nil }
            // A changed text replaces the old one and takes the marks of its first character.
            var labelled = original
            if textChanged, let label, !label.isEmpty { labelled = NSAttributedString(string: label, attributes: original.attributes(at: 0, effectiveRange: nil)) }
            let marked = NSMutableAttributedString(attributedString: labelled)
            var plainLabel = true
            marked.enumerateAttributes(in: NSRange(location: 0, length: marked.length), options: []) { attrs, range, _ in
                var attrs = attrs
                guard attrs[.attachment] == nil else { plainLabel = false; return }
                let r = run(attrs)
                if r.code { plainLabel = false; return }
                if r.bold != nil || r.italic != nil || r.underline || r.strikethrough { plainLabel = false }
                write(r.applying(.link(address), setting: !address.isEmpty, bold: .asterisks, italic: .asterisk), into: &attrs)
                marked.setAttributes(attrs, range: range)
            }
            if !address.isEmpty, plainLabel, marked.string == address || (textChanged && label?.isEmpty == true) {
                // A link whose text is its address, or that has no text, is a pill (its link form).
                var attrs = original.attributes(at: 0, effectiveRange: nil)
                attrs.removeValue(forKey: .noteStyle)
                out = pillObject(address, style: NoteRunStyle(Run(address, pill: .link), pillID: 0)!, attrs: attrs)
            } else {
                out = marked
            }
        }
        guard !out.isEqual(to: original) else { return nil }
        replace(target.range, with: out, caret: target.range.location)
        // The selection keeps its place; positions after the target move with its new length.
        let delta = out.length - target.range.length
        func map(_ location: Int) -> Int {
            if location >= NSMaxRange(target.range) { return location + delta }
            return min(location, target.range.location + out.length)
        }
        let start = map(saved.location), end = map(NSMaxRange(saved))
        return NSRange(location: start, length: end - start)
    }
}
