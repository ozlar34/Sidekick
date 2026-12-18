import AppKit
import NoteDocument

extension NSAttributedString.Key {
    /// Block kind of a paragraph, carried by every character of it (NSNumber: 0 paragraph, 1...6 heading level, 10 bullet, 11 numbered, 12/13 unchecked/checked item, 14 quote, 15 divider).
    static let noteBlockKind = NSAttributedString.Key("sidekick.noteBlockKind")
    /// Bold mark with the delimiter spelling the file used (NSString "**" or "__"). Absent = not bold.
    static let noteBold = NSAttributedString.Key("sidekick.noteBold")
    /// Right edge of each column, measured from the text margin.
    static let noteTableEdges = NSAttributedString.Key("sidekick.noteTableEdges")
    /// Every other mark of a run (`NoteRunStyle`): italic, underline, strikethrough, code, link, pill. Absent = none.
    static let noteStyle = NSAttributedString.Key("sidekick.noteStyle")
}

/// The marks of a run other than bold, as one attribute value, so that the buffer carries a note document
/// losslessly. A pill is one attachment character in the buffer; its address lives here (`pillText`), with a
/// number that makes it a separate object even next to another pill. Characters typed next to a pill never carry
/// the pill (`withoutPill`): the text is plain text again.
final class NoteRunStyle: NSObject {
    let italic: ItalicDelimiter?
    let underline: Bool
    let strikethrough: Bool
    let code: Bool
    let link: String?
    let pill: PillForm?
    let pillText: String?
    let pillID: Int

    init?(_ run: Run, pillID: Int) {
        guard run.italic != nil || run.underline || run.strikethrough || run.code || run.link != nil || run.pill != nil else { return nil }
        italic = run.italic; underline = run.underline; strikethrough = run.strikethrough
        code = run.code; link = run.link; pill = run.pill
        pillText = run.pill == nil ? nil : run.text
        self.pillID = run.pill == nil ? 0 : pillID
    }

    private init(copying o: NoteRunStyle, link: String?, dropPill: Bool) {
        italic = o.italic; underline = o.underline; strikethrough = o.strikethrough; code = o.code
        self.link = link
        pill = dropPill ? nil : o.pill
        pillText = dropPill ? nil : o.pillText
        pillID = dropPill ? 0 : o.pillID
    }

    override func isEqual(_ object: Any?) -> Bool {
        guard let o = object as? NoteRunStyle else { return false }
        return italic == o.italic && underline == o.underline && strikethrough == o.strikethrough && code == o.code
            && link == o.link && pill == o.pill && pillText == o.pillText && pillID == o.pillID
    }
    override var hash: Int { pillID &* 31 &+ (link?.hashValue ?? 0) }

    /// The same marks without the pill (and, if asked, without the link); nil when no mark is left.
    func removing(pill dropPill: Bool, link dropLink: Bool) -> NoteRunStyle? {
        let s = NoteRunStyle(copying: self, link: dropLink ? nil : link, dropPill: dropPill)
        return s.italic == nil && !s.underline && !s.strikethrough && !s.code && s.link == nil && s.pill == nil ? nil : s
    }

    /// The runs for `text` carrying these marks (bold is added by the caller). The pill character becomes the pill run
    /// with its address; any other character is plain text, whatever it inherited.
    func runs(_ text: String) -> [Run] {
        let base = Run(text, italic: italic, underline: underline, strikethrough: strikethrough, code: code, link: link)
        guard let form = pill, let address = pillText else { return [base] }
        var out: [Run] = []
        var plain = ""
        func flush() { if !plain.isEmpty { var r = base; r.text = plain; r.pill = nil; out.append(r); plain = "" } }
        for ch in text {
            if ch == NotePillAttachment.objectCharacter { flush(); var r = base; r.text = address; r.pill = form; out.append(r) }
            else { plain.append(ch) }
        }
        flush()
        return out
    }
}

/// The buffer form of a note document: visible characters only, one text paragraph per block,
/// paragraphs separated by "\n". Block kind and marks are attributes, never characters.
///
/// Text after the last "\n" is the tail paragraph. It has a block only when it has text, or when
/// its kind is not a plain paragraph (a final empty heading, which has no character to carry it).
enum NoteBuffer {
    struct Paragraph: Equatable {
        var kind: BlockKind
        var runs: [Run]
    }

    // MARK: Kind <-> attribute

    static func attributeValue(_ kind: BlockKind) -> NSNumber {
        switch kind {
        case .paragraph: return 0
        case .heading(let level): return NSNumber(value: level)
        case .bullet: return 10
        case .numbered: return 11
        case .checklist(let checked): return checked ? 13 : 12
        case .quote: return 14
        case .divider: return 15
        case .fence: return 16
        case .table: return 17
        }
    }

    static func kind(fromAttribute value: Any?) -> BlockKind {
        guard let n = (value as? NSNumber)?.intValue, n >= 1 else { return .paragraph }
        switch n {
        case 10: return .bullet
        case 11: return .numbered
        case 12: return .checklist(checked: false)
        case 13: return .checklist(checked: true)
        case 14: return .quote
        case 15: return .divider
        case 16: return .fence
        case 17: return .table
        default: return .heading(level: min(6, n))
        }
    }

    /// A code block is one paragraph: its lines are separated by U+2028 (a line break inside a paragraph), so that
    /// "\n" stays the paragraph separator. A table's text already uses U+2028 between rows. Styling as a code
    /// block or grid is ticket 12.
    private static let lineSeparator = "\u{2028}"

    // MARK: Document -> buffer

    /// Attributed text for a document (marks and kinds as attributes; fonts are added by `restyle`)
    /// and the kind of the empty tail paragraph.
    static func attributed(for document: NoteDocument) -> (text: NSAttributedString, tailKind: BlockKind) {
        let out = NSMutableAttributedString()
        var tailKind = BlockKind.paragraph
        var pillID = 1
        let blocks = document.blocks
        for (i, block) in blocks.enumerated() {
            let kindAttr = attributeValue(block.kind)
            out.append(attributedRuns(block.runs, kind: block.kind, pillID: &pillID))
            let isLast = i == blocks.count - 1
            // A divider at the end of a note always has a normal line below it, so the line below exists in the buffer
            // even when the file ends right after the rule (the document keeps its bytes until an edit).
            if !(isLast && block.terminator.isEmpty) || block.kind == .divider {
                out.append(NSAttributedString(string: "\n", attributes: [.noteBlockKind: kindAttr]))
            } else if block.runs.isEmpty {
                tailKind = block.kind
            }
        }
        return (out, tailKind)
    }

    /// The text of one block's runs with its kind and marks as attributes (no line break).
    static func attributedRuns(_ runs: [Run], kind: BlockKind, pillID: inout Int) -> NSMutableAttributedString {
        let out = NSMutableAttributedString()
        let kindAttr = attributeValue(kind)
        for run in runs {
            var attrs: [NSAttributedString.Key: Any] = [.noteBlockKind: kindAttr]
            if let d = run.bold { attrs[.noteBold] = d.rawValue }
            if let style = NoteRunStyle(run, pillID: pillID) { attrs[.noteStyle] = style; pillID += 1 }
            var text = kind == .fence ? run.text.replacingOccurrences(of: "\n", with: lineSeparator, options: .literal) : run.text
            if run.pill != nil {   // one object: the character stands for the whole address
                text = String(NotePillAttachment.objectCharacter)
                attrs[.attachment] = NotePillAttachment(address: run.text)
            }
            out.append(NSAttributedString(string: text, attributes: attrs))
        }
        return out
    }

    static func paragraphs(of document: NoteDocument) -> [Paragraph] {
        document.blocks.map { Paragraph(kind: $0.kind, runs: $0.runs) }
    }

    // MARK: Buffer -> paragraphs

    /// UTF-16 ranges of the paragraphs of `string`, each excluding its "\n". The last one is the tail.
    static func paragraphRanges(in string: NSString) -> [NSRange] {
        var ranges: [NSRange] = []
        var start = 0
        for i in 0..<string.length where string.character(at: i) == 0x0A {
            ranges.append(NSRange(location: start, length: i - start))
            start = i + 1
        }
        ranges.append(NSRange(location: start, length: string.length - start))
        return ranges
    }

    /// The blocks the buffer stands for. `tailKind` is the kind of the tail when it has no characters.
    static func paragraphs(in text: NSAttributedString, tailKind: BlockKind) -> [Paragraph] {
        let ns = text.string as NSString
        let ranges = paragraphRanges(in: ns)
        var out: [Paragraph] = []
        for (i, r) in ranges.enumerated() {
            let isTail = i == ranges.count - 1
            if isTail && r.length == 0 && tailKind == .paragraph { break }
            // The terminating "\n" carries the paragraph's kind; the tail has none, so its last character does.
            let kind: BlockKind
            if r.length == 0 && isTail { kind = tailKind }
            else { kind = Self.kind(fromAttribute: text.attribute(.noteBlockKind, at: isTail ? r.location + r.length - 1 : r.location + r.length, effectiveRange: nil)) }
            var runs: [Run] = []
            if r.length > 0 {
                text.enumerateAttribute(.noteBold, in: r, options: []) { value, boldRange, _ in
                    let delimiter = (value as? String).flatMap(BoldDelimiter.init(rawValue:))
                    text.enumerateAttribute(.noteStyle, in: boldRange, options: []) { style, range, _ in
                        let substring = ns.substring(with: range)
                        for var run in (style as? NoteRunStyle)?.runs(substring) ?? [Run(substring)] {
                        run.bold = delimiter
                        // Same marks as the run before (a pill never merges): attributes such as the font split ranges.
                        if var last = runs.last, last.pill == nil, run.pill == nil {
                            let (a, b) = (last.text, run.text)
                            last.text = ""; run.text = ""
                            if last == run { runs[runs.count - 1].text = a + b; continue }
                            run.text = b
                        }
                        runs.append(run)
                        }
                    }
                }
            }
            if kind == .fence {
                for k in runs.indices { runs[k].text = runs[k].text.replacingOccurrences(of: lineSeparator, with: "\n", options: .literal) }
            }
            out.append(Paragraph(kind: kind, runs: runs))
        }
        return out
    }

    // MARK: Styling

    static let editorMargin: CGFloat = 20
    static let listLineHeight: CGFloat = 21

    private static func font(for kind: BlockKind, bold: Bool) -> NSFont {
        switch kind {
        case .fence:   // as today: monospaced 14, and a code block holds no marks
            return NSFont.monospacedSystemFont(ofSize: 14, weight: .regular)
        case .table:
            return NSFont.systemFont(ofSize: 14, weight: bold ? .bold : .regular)
        case .paragraph, .bullet, .numbered, .checklist, .divider:
            return NSFont.systemFont(ofSize: 15, weight: bold ? .bold : .regular)
        case .quote:   // italic
            return NSFontManager.shared.convert(NSFont.systemFont(ofSize: 15, weight: bold ? .bold : .regular), toHaveTrait: .italicFontMask)
        case .heading(let level):
            let size: CGFloat = level == 1 ? 22 : level == 2 ? 18 : 16
            return NSFont.systemFont(ofSize: size, weight: bold ? .bold : .semibold)
        }
    }

    /// Space a table cell keeps between its text and the grid line, left and right.
    static let tableCellPadding: CGFloat = 11
    private static let tableMinimumColumn: CGFloat = 40
    /// Use tighter padding before resorting to horizontal scrolling.
    static let tableTightPadding: CGFloat = 4

    /// Text indent of a paragraph of `kind`: where its text starts (and wrapped lines hang) so that the drawn
    /// marker (bullet, number, checkbox) has room on the left. Quotes are indented as a block.
    static func indent(for kind: BlockKind) -> CGFloat {
        switch kind {
        case .bullet: return 18
        case .numbered: return 17   // one-digit number; `numberIndent` widens it for longer ones
        case .checklist: return 26   // 17 pt circle + 9 pt gap
        case .quote: return 36   // opening quotation mark and gap
        case .paragraph, .heading, .divider, .fence, .table: return 0
        }
    }

    /// Font of the drawn number of a numbered item.
    static let numberFont = NSFont.systemFont(ofSize: 15, weight: .regular)

    /// Gap between a drawn number and its text (what the one-digit gutter of `indent(for: .numbered)` leaves).
    private static let numberGap: CGFloat = indent(for: .numbered) - ("1." as NSString).size(withAttributes: [.font: numberFont]).width

    /// Width of a drawn number such as `10.` or `3)`.
    static func numberWidth(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: numberFont]).width }

    /// Where the text of a numbered item starts: the number and the same gap whatever the number of digits.
    static func numberIndent(for text: String) -> CGFloat { numberWidth(text) + numberGap }

    /// Paragraph style of `kind`; a numbered item takes the gutter its own number needs (`numberText`, e.g. `10.`).
    static func paragraphStyle(for kind: BlockKind, numberText: String? = nil, bulletOffset: CGFloat = 0) -> NSParagraphStyle {
        func style(_ line: CGFloat, _ spacing: CGFloat, indent: CGFloat = 0, before: CGFloat = 0) -> NSParagraphStyle {
            let s = NSMutableParagraphStyle()
            s.minimumLineHeight = line; s.maximumLineHeight = line; s.paragraphSpacing = spacing; s.paragraphSpacingBefore = before
            s.firstLineHeadIndent = indent; s.headIndent = indent
            return s
        }
        switch kind {
        case .paragraph: return style(22, 5)
        case .divider: return style(22, 0)   // Typing over a divider keeps the caret on the same line.
        case .fence: return style(21, 17, indent: 12, before: 17)
        case .table: return style(30, 8, before: 8)
        case .quote: return style(22, 3, indent: indent(for: kind))
        case .numbered: return style(listLineHeight, 6, indent: numberText.map(numberIndent(for:)) ?? indent(for: kind))
        case .bullet: return style(listLineHeight, 6, indent: indent(for: kind) + bulletOffset)
        case .checklist: return style(listLineHeight, 8, indent: indent(for: kind))
        case .heading(let level):
            let height: CGFloat = level == 1 ? 28 : level == 2 ? 24 : 22
            return style(height, 8, before: 12)
        }
    }

    // Resolve at draw time so an open note follows appearance changes without restyling its storage.
    private static func ink(light: CGFloat, dark: CGFloat) -> NSColor {
        NSColor(name: nil) { appearance in
            switch appearance.bestMatch(from: [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua]) {
            case .aqua: return NSColor(white: light, alpha: 1)
            case .darkAqua: return NSColor(white: dark, alpha: 1)
            default: return .textColor
            }
        }
    }

    static let linkInk = NSColor(name: nil) { appearance in
        switch appearance.bestMatch(from: [.accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua, .aqua, .darkAqua]) {
        case .aqua: return NSColor(srgbRed: 0.02, green: 0.35, blue: 0.78, alpha: 1)
        case .darkAqua: return NSColor(srgbRed: 0.45, green: 0.75, blue: 1, alpha: 1)
        default: return .linkColor
        }
    }

    private static let bodyInk = ink(light: 0.16, dark: 0.94)
    private static let quoteInk = ink(light: 0.34, dark: 0.76)

    /// Text colour of a paragraph: checked items are dimmed, quotes are secondary.
    static func color(for kind: BlockKind) -> NSColor {
        switch kind {
        case .checklist(checked: true): return .secondaryLabelColor
        case .quote: return quoteInk
        default: return bodyInk
        }
    }

    /// Typing attributes for new text in a paragraph of `kind`.
    static func typingAttributes(for kind: BlockKind) -> [NSAttributedString.Key: Any] {
        [.noteBlockKind: attributeValue(kind), .font: font(for: kind, bold: false),
         .paragraphStyle: paragraphStyle(for: kind), .foregroundColor: color(for: kind)]
    }

    /// Makes every paragraph touched by `edited` uniform: its kind is the kind of its terminating
    /// character, and font and paragraph style follow from kind and bold mark.
    static func restyle(_ storage: NSTextStorage, edited: NSRange) {
        let ns = storage.string as NSString
        guard ns.length > 0 else { return }
        let lo = max(0, edited.location - 1)
        let hi = min(ns.length, NSMaxRange(edited) + 1)
        for r in paragraphRanges(in: ns) {
            let end = min(ns.length, r.location + r.length + 1)   // include the "\n"
            if end < lo || r.location > hi { continue }
            let range = NSRange(location: r.location, length: end - r.location)
            guard range.length > 0 else { continue }
            let kind = Self.kind(fromAttribute: storage.attribute(.noteBlockKind, at: end - 1, effectiveRange: nil))
            storage.addAttributes([.noteBlockKind: attributeValue(kind), .paragraphStyle: paragraphStyle(for: kind),
                                   .foregroundColor: color(for: kind)], range: range)
            storage.removeAttribute(.baselineOffset, range: range)
            Self.stylePieces(of: storage, in: range, kind: kind)
            if kind == .table { styleTable(storage, range: range) }
        }
    }

    // MARK: Marks

    /// Font and decoration of every piece of `range` (a paragraph) from its marks: bold, italic, underline,
    /// strikethrough, inline code, link. Only explicit Markdown marks strike through text.
    private static func stylePieces(of storage: NSTextStorage, in range: NSRange, kind: BlockKind) {
        for key in [NSAttributedString.Key.underlineStyle, .strikethroughStyle, .backgroundColor] { storage.removeAttribute(key, range: range) }
        let single = NSUnderlineStyle.single.rawValue
        storage.enumerateAttribute(.noteBold, in: range, options: []) { bold, boldRange, _ in
            storage.enumerateAttribute(.noteStyle, in: boldRange, options: []) { value, piece, _ in
                let style = value as? NoteRunStyle
                var font = Self.font(for: kind, bold: bold != nil)
                if style?.italic != nil { font = NSFontManager.shared.convert(font, toHaveTrait: .italicFontMask) }
                if style?.code == true {
                    font = NSFont.monospacedSystemFont(ofSize: 15 * 0.9, weight: .regular)
                }
                storage.addAttribute(.font, value: font, range: piece)
                // A link is known by its colour (the same as a pill and a found address); the underline is the user's mark only.
                if style?.underline == true { storage.addAttribute(.underlineStyle, value: single, range: piece) }
                if style?.strikethrough == true { storage.addAttribute(.strikethroughStyle, value: single, range: piece) }
                if style?.link != nil { storage.addAttribute(.foregroundColor, value: linkInk, range: piece) }
            }
        }
    }

    // MARK: Table grid

    /// A table is one paragraph: cells of a row are separated by a tab, rows by U+2028. Its columns are tab stops
    /// that make the cells line up; the grid is drawn from the same widths (`NoteTextEngine`). The header row
    /// (the first line) is semibold, as today.
    /// Re-fits the tab stops of every table in `storage` to `available` points of text width (a panel narrower than a
    /// table). Attributes only: derived from the text, so it is not an undo step.
    static func fitTables(_ storage: NSTextStorage, available: CGFloat, progress: ChecklistProgress)
        -> (width: CGFloat, fences: [NSRange]) {
        var fences: [NSRange] = []
        let ns = storage.string as NSString
        let paragraphs = paragraphRanges(in: ns)
        var required = available
        var regular: [(NSRange, CGFloat)] = []
        for (index, para) in paragraphs.enumerated() where para.location < ns.length {
            let range = NSRange(location: para.location, length: min(para.length + 1, ns.length - para.location))
            let kind = kind(fromAttribute: storage.attribute(.noteBlockKind, at: para.location, effectiveRange: nil))
            if kind == .table {
                styleTable(storage, range: range, available: available)
                let edges = storage.attribute(.noteTableEdges, at: para.location, effectiveRange: nil) as? [CGFloat]
                required = max(required, edges?.last ?? 0)
            } else {
                if kind == .fence { fences.append(range) }
                let reserve: CGFloat = kind == .fence ? 34 : (progress.sections[index].map { $0.width + 12 } ?? 0)
                regular.append((range, reserve < available - 60 ? reserve : 0))
            }
        }
        // When the grid is wider than the viewport keep prose wrapped to the visible page.
        for (range, reserve) in regular {
            // Reserve the trailing edge for code copy buttons and checklist headings even when a wide table expands the view.
            let tail = required > available ? available - reserve : -reserve
            guard let style = storage.attribute(.paragraphStyle, at: range.location, effectiveRange: nil) as? NSParagraphStyle,
                  style.tailIndent != tail, let wrapped = style.mutableCopy() as? NSMutableParagraphStyle else { continue }
            wrapped.tailIndent = tail
            storage.addAttribute(.paragraphStyle, value: wrapped, range: range)
        }
        return (required, fences)
    }

    private static func styleTable(_ storage: NSTextStorage, range: NSRange, available: CGFloat = .greatestFiniteMagnitude) {
        let ns = storage.string as NSString
        var end = NSMaxRange(range)
        if end > range.location, ns.character(at: end - 1) == 0x0A { end -= 1 }   // the paragraph's own "\n"
        var rows: [NSRange] = []
        var start = range.location
        for i in range.location..<end where ns.character(at: i) == 0x2028 {
            rows.append(NSRange(location: start, length: i - start)); start = i + 1
        }
        rows.append(NSRange(location: start, length: end - start))
        if let header = rows.first, header.length > 0 {
            storage.enumerateAttribute(.noteBold, in: header, options: []) { value, sub, _ in
                if value == nil { storage.addAttribute(.font, value: NSFont.systemFont(ofSize: 13, weight: .semibold), range: sub) }
            }
        }
        var widths: [CGFloat] = []
        for row in rows {
            var cellStart = row.location
            var column = 0
            for i in row.location...NSMaxRange(row) where i == NSMaxRange(row) || ns.character(at: i) == 0x09 {
                let cell = NSRange(location: cellStart, length: i - cellStart)
                var w: CGFloat = 0
                if cell.length > 0 { w = ceil(storage.attributedSubstring(from: cell).size().width) }
                if column == widths.count { widths.append(w) } else { widths[column] = max(widths[column], w) }
                column += 1; cellStart = i + 1
            }
        }
        let style = NSMutableParagraphStyle()
        style.setParagraphStyle(paragraphStyle(for: .table))
        let fit = tableFit(columnWidths: widths, available: available)
        style.firstLineHeadIndent = fit.padding
        style.headIndent = fit.padding
        style.tabStops = fit.stops.indices.dropFirst().map { column in
            NSTextTab(textAlignment: .left, location: fit.stops[column - 1] + fit.padding)
        }
        storage.addAttribute(.noteTableEdges, value: fit.stops, range: range)
        style.defaultTabInterval = 40
        storage.addAttribute(.paragraphStyle, value: style, range: range)
        storage.addAttribute(.baselineOffset, value: 6, range: range)   // text sits in the middle of the taller row
    }

    /// Cumulative right edges at the table's natural width.
    static func tableStops(columnWidths: [CGFloat]) -> [CGFloat] { tableFit(columnWidths: columnWidths, available: .greatestFiniteMagnitude).stops }

    /// Never cap columns below their contents. An overflowing grid scrolls horizontally.
    static func tableFit(columnWidths: [CGFloat], available: CGFloat) -> (stops: [CGFloat], padding: CGFloat) {
        func widths(_ pad: CGFloat) -> [CGFloat] { columnWidths.map { max($0 + 2 * pad, tableMinimumColumn) } }
        var pad = tableCellPadding
        var cols = widths(pad)
        if cols.reduce(0, +) > available {
            pad = tableTightPadding
            cols = columnWidths.map { max($0 + 2 * pad, 2 * pad + 8) }
        }
        // Fill short tables with stable left-aligned text origins. Share the remaining
        // width among columns once the widest cells have claimed their minimums.
        if available < .greatestFiniteMagnitude, cols.reduce(0, +) < available {
            var remaining = available
            var free = cols.count
            if cols.count >= 3, let last = cols.last {
                let target = min(max(last, (available * 0.22).rounded()), available - cols.dropLast().reduce(0, +))
                cols[cols.count - 1] = target
                remaining -= target
                free -= 1
            }
            for i in cols.prefix(free).indices.sorted(by: { cols[$0] > cols[$1] }) {
                cols[i] = max(cols[i], floor(remaining / CGFloat(free)))
                remaining -= cols[i]
                free -= 1
            }
        }
        var stops: [CGFloat] = []
        var x: CGFloat = 0
        for w in cols { x += w; stops.append(x) }
        return (stops, pad)
    }
}
