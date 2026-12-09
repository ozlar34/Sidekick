import AppKit

/// The URL pill as one inline object: a single attachment character (U+FFFC) in the buffer whose cell draws the chip.
/// The address is not in the text; it is read from the character's `NoteRunStyle` (`pillText`), so the caret steps over
/// the whole pill and Backspace or Delete removes it as one unit.
final class NotePillAttachment: NSTextAttachment {
    /// Character that stands for a pill in the buffer.
    static let objectCharacter: Character = "\u{FFFC}"

    let displayText: String

    init(address: String) {
        displayText = Self.displayText(forAddress: address)
        super.init(data: nil, ofType: nil)
        attachmentCell = NotePillCell(text: displayText)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    /// What the chip shows: the address without scheme, leading `www.` and trailing slashes. A long address also
    /// loses its query and fragment (the full address is in the tooltip and in the link card).
    static func displayText(forAddress address: String) -> String {
        var s = address
        if s.hasPrefix("https://") { s.removeFirst("https://".count) }
        else if s.hasPrefix("http://") { s.removeFirst("http://".count) }
        if s.hasPrefix("www.") { s.removeFirst("www.".count) }
        if s.count > longAddress, let cut = s.firstIndex(where: { $0 == "?" || $0 == "#" }), cut > s.startIndex { s = String(s[..<cut]) }
        while s.hasSuffix("/") { s.removeLast() }
        return s.isEmpty ? address : s
    }

    /// Longer than this, the query and the fragment are not shown.
    static let longAddress = 40
}

/// Draws a pill: a chip with a light tint of the link colour and the display text in the link colour, the same colour
/// as every other link. The chip is never wider than `maxWidth` or than its line (the engine file sets its frame): a
/// longer text is cut in the middle.
final class NotePillCell: NSTextAttachmentCell {
    private static let font = NSFont.systemFont(ofSize: 13, weight: .regular)
    private static let horizontalPadding: CGFloat = 6
    private static let corner: CGFloat = 5
    private static let height: CGFloat = 20
    /// The chip reaches 5.6 pt below the baseline and 14.4 pt above it.
    static let belowBaseline: CGFloat = 5.6
    static let maxWidth: CGFloat = 220
    static let minWidth: CGFloat = 44

    private let text: String

    init(text: String) {
        self.text = text
        super.init(textCell: "")
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    private var labelAttributes: [NSAttributedString.Key: Any] {
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingMiddle
        return [.font: Self.font, .foregroundColor: NSColor.linkColor, .paragraphStyle: style]
    }

    /// The width the whole text needs, up to `maxWidth`.
    override func cellSize() -> NSSize {
        let natural = ceil((text as NSString).size(withAttributes: [.font: Self.font]).width) + Self.horizontalPadding * 2
        return NSSize(width: min(natural, Self.maxWidth), height: Self.height)
    }

    override func cellBaselineOffset() -> NSPoint { NSPoint(x: 0, y: -Self.belowBaseline) }

    override func wantsToTrackMouse() -> Bool { false }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?) {
        let path = NSBezierPath(roundedRect: cellFrame, xRadius: Self.corner, yRadius: Self.corner)
        NSColor.linkColor.withAlphaComponent(0.12).setFill()
        path.fill()
        let height = (text as NSString).size(withAttributes: labelAttributes).height
        let box = NSRect(x: cellFrame.minX + Self.horizontalPadding, y: cellFrame.midY - height / 2,
                         width: cellFrame.width - Self.horizontalPadding * 2, height: height)
        (text as NSString).draw(with: box, options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: labelAttributes)
    }

    override func draw(withFrame cellFrame: NSRect, in controlView: NSView?, characterIndex charIndex: Int) {
        draw(withFrame: cellFrame, in: controlView)
    }
}
