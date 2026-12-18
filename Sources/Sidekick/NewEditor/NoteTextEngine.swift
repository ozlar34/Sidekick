import AppKit
import NoteDocument

/// All layout-engine-specific code of the new editor lives here: the TextKit 1 stack and the
/// geometry queries (caret, line, glyph positions). Nothing else in the editor view module
/// touches `NSLayoutManager`; a second engine adapter would replace this file.
@MainActor
enum NoteTextEngine {
    static func shadeMatch(_ range: NSRange, in view: NSTextView, enabled: Bool) {
        if enabled {
            view.layoutManager?.addTemporaryAttribute(.backgroundColor, value: NSColor.systemYellow.withAlphaComponent(0.35), forCharacterRange: range)
        } else {
            view.layoutManager?.removeTemporaryAttribute(.backgroundColor, forCharacterRange: range)
        }
    }

    struct Stack {
        let storage: NSTextStorage
        let layoutManager: NoteLayoutManager
        let container: NSTextContainer
    }

    /// Storage, layout manager and container, assembled in the order TextKit 1 needs.
    static func makeStack() -> Stack {
        let storage = NSTextStorage()
        let layoutManager = NoteLayoutManager()
        let container = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        container.widthTracksTextView = true
        storage.addLayoutManager(layoutManager)
        layoutManager.addTextContainer(container)
        return Stack(storage: storage, layoutManager: layoutManager, container: container)
    }

    /// Makes `tv` lay out and draw `storage` (note switch). The layout manager keeps its container.
    static func show(_ storage: NSTextStorage, in tv: NSTextView) {
        tv.layoutManager?.replaceTextStorage(storage)
    }

    /// After switching from a short note the scroll view still has that note's
    /// height until the new storage has laid out the saved viewport.
    static func restoreScrollPosition(_ origin: NSPoint, in tv: NSTextView) {
        if let container = tv.textContainer {
            let viewport = NSRect(origin: origin, size: tv.visibleRect.size)
            tv.layoutManager?.ensureLayout(forBoundingRect: viewport, in: container)
        }
        tv.scroll(origin)
    }

    // MARK: Geometry (all rects in the text view's own coordinates)

    /// Rect of the insertion point for a caret at UTF-16 offset `location`.
    static func caretRect(in tv: NSTextView, at location: Int) -> NSRect {
        guard let lm = tv.layoutManager, let tc = tv.textContainer else { return .zero }
        lm.ensureLayout(for: tc)
        let origin = tv.textContainerOrigin
        let length = (tv.string as NSString).length
        var rect: NSRect
        if location >= length {
            let extra = lm.extraLineFragmentRect
            if length == 0 || extra.height > 0 {
                let indent = (lm as? NoteLayoutManager).map { $0.tailIndent(blockIndex: (tv.string as NSString).components(separatedBy: "\n").count - 1) } ?? 0
                rect = NSRect(x: extra.minX + tc.lineFragmentPadding + indent, y: extra.minY, width: 1, height: extra.height)
            } else {
                let g = lm.numberOfGlyphs - 1
                // The end of the text on its line (the used rect ends one padding past it). (The last glyph's bounding box is not it: for a heading it
                // reaches past the text by a constant, and on a line that holds an attachment, a pill, it comes back as the box of the whole run.)
                let used = lm.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: nil)
                rect = NSRect(x: used.maxX - tc.lineFragmentPadding, y: used.minY, width: 1, height: used.height)
            }
        } else {
            let g = lm.glyphIndexForCharacter(at: location)
            let frag = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
            let used = lm.lineFragmentUsedRect(forGlyphAt: g, effectiveRange: nil)
            let loc = lm.location(forGlyphAt: g)
            // An empty line has no used width; its caret sits at the padded left edge plus the paragraph's indent.
            // (The glyph location is measured from the fragment edge and already holds padding and indent.)
            let indent = (tv.textStorage?.attribute(.paragraphStyle, at: location, effectiveRange: nil) as? NSParagraphStyle)?.firstLineHeadIndent ?? 0
            let x = used.width == 0 ? frag.minX + tc.lineFragmentPadding + indent : frag.minX + loc.x
            // The used rect, not the fragment: the fragment also holds the space before a table or code block.
            rect = NSRect(x: x, y: used.minY, width: 1, height: used.height)
        }
        return rect.offsetBy(dx: origin.x, dy: origin.y)
    }

    /// Number of visual lines, counting the empty line after a final line break.
    static func lineCount(in tv: NSTextView) -> Int {
        guard let lm = tv.layoutManager, let tc = tv.textContainer else { return 0 }
        lm.ensureLayout(for: tc)
        var n = 0
        lm.enumerateLineFragments(forGlyphRange: NSRange(location: 0, length: lm.numberOfGlyphs)) { _, _, _, _, _ in n += 1 }
        if lm.extraLineFragmentRect.height > 0 { n += 1 }
        return n
    }

    // MARK: Links and pills

    /// A link or a pill that answers to Cmd+click and hover: where it is drawn (one rect per line it spans)
    /// and the address it opens.
    struct HoverTarget: Equatable {
        var range: NSRange
        var address: String
        var rects: [NSRect]
    }

    /// Address of the link or pill character `index` stands for, if it is one.
    static func address(ofCharacterAt index: Int, in storage: NSTextStorage) -> String? {
        guard index >= 0, index < storage.length, let style = storage.attribute(.noteStyle, at: index, effectiveRange: nil) as? NoteRunStyle else { return nil }
        if style.pill != nil, (storage.string as NSString).character(at: index) == 0xFFFC { return style.pillText }
        return style.link
    }

    /// The link or pill drawn at `point` (view coordinates): its address. Nil for anything else, also for the empty
    /// space after a line.
    static func address(in tv: NSTextView, at point: NSPoint) -> String? {
        guard let index = characterIndex(in: tv, at: point), let storage = tv.textStorage else { return nil }
        return address(ofCharacterAt: index, in: storage)
    }

    /// The character drawn at `point` (view coordinates). Nil for the empty space after a line.
    static func characterIndex(in tv: NSTextView, at point: NSPoint) -> Int? {
        guard let lm = tv.layoutManager, let tc = tv.textContainer, let storage = tv.textStorage, storage.length > 0 else { return nil }
        let origin = tv.textContainerOrigin
        let p = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        var fraction: CGFloat = 0
        let glyph = lm.glyphIndex(for: p, in: tc, fractionOfDistanceThroughGlyph: &fraction)
        guard glyph < lm.numberOfGlyphs, lm.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: tc).contains(p) else { return nil }
        return lm.characterIndexForGlyph(at: glyph)
    }

    /// The rects (view coordinates) the characters in `range` are drawn in, one per line they cover.
    static func rects(of range: NSRange, in tv: NSTextView) -> [NSRect] {
        guard let lm = tv.layoutManager, let tc = tv.textContainer else { return [] }
        let origin = tv.textContainerOrigin
        var rects: [NSRect] = []
        let glyphs = lm.glyphRange(forCharacterRange: range, actualCharacterRange: nil)
        lm.enumerateLineFragments(forGlyphRange: glyphs) { _, _, _, lineGlyphs, _ in
            let part = NSIntersectionRange(lineGlyphs, glyphs)
            guard part.length > 0 else { return }
            rects.append(lm.boundingRect(forGlyphRange: part, in: tc).offsetBy(dx: origin.x, dy: origin.y))
        }
        return rects
    }

    /// Draws `ranges` like links (link colour) and nothing else, as a temporary attribute: drawing only, never
    /// part of the buffer, the undo history or the file.
    static func drawAsLinks(_ ranges: [NSRange], in tv: NSTextView) {
        guard let lm = tv.layoutManager, let storage = tv.textStorage else { return }
        lm.removeTemporaryAttribute(.foregroundColor, forCharacterRange: NSRange(location: 0, length: storage.length))
        for r in ranges { lm.addTemporaryAttributes([.foregroundColor: NoteBuffer.linkInk], forCharacterRange: r) }
    }

    /// Every link and pill (`visible` limits them to what is on screen), in document order.
    static func hoverTargets(in tv: NSTextView, visibleOnly visible: Bool = false) -> [HoverTarget] {
        guard let lm = tv.layoutManager, let tc = tv.textContainer, let storage = tv.textStorage, storage.length > 0 else { return [] }
        let origin = tv.textContainerOrigin
        var chars = NSRange(location: 0, length: storage.length)
        if visible {
            let area = tv.visibleRect.offsetBy(dx: -origin.x, dy: -origin.y)
            chars = lm.characterRange(forGlyphRange: lm.glyphRange(forBoundingRect: area, in: tc), actualGlyphRange: nil)
        } else {
            lm.ensureLayout(for: tc)
        }
        var out: [HoverTarget] = []
        storage.enumerateAttribute(.noteStyle, in: chars, options: []) { value, range, _ in
            guard let style = value as? NoteRunStyle, style.link != nil || style.pill != nil else { return }
            var pieces = [range]
            if style.pill != nil { pieces = (range.location..<NSMaxRange(range)).filter { address(ofCharacterAt: $0, in: storage) != nil }.map { NSRange(location: $0, length: 1) } }
            for piece in pieces {
                guard let address = address(ofCharacterAt: piece.location, in: storage) else { continue }
                let rects = self.rects(of: piece, in: tv)
                if !rects.isEmpty { out.append(HoverTarget(range: piece, address: address, rects: rects)) }
            }
        }
        return out
    }

    /// Lays out again the pills that `matches` picks (their cell size may have changed), and draws them again.
    static func relayoutPills(in tv: NSTextView, where matches: (NotePillAttachment) -> Bool) {
        guard let storage = tv.textStorage, let lm = tv.layoutManager, storage.length > 0 else { return }
        storage.enumerateAttribute(.attachment, in: NSRange(location: 0, length: storage.length), options: []) { value, range, _ in
            guard let pill = value as? NotePillAttachment, matches(pill) else { return }
            lm.invalidateLayout(forCharacterRange: range, actualCharacterRange: nil)
            lm.invalidateDisplay(forCharacterRange: range)
        }
        tv.needsDisplay = true
    }

    // MARK: Block markers

    /// One drawn block marker: bullet, number, quote, divider or checkbox of the paragraph that starts at `start`
    /// (`start == string length` for the empty last paragraph). `rect` is the marker's frame in view coordinates;
    /// for a checkbox it is also the click target.
    struct Marker: Equatable {
        enum Shape: Equatable { case bullet, nestedBullet, number(String), checkbox(checked: Bool), progress(TaskCount), quote, divider }
        var start: Int
        var shape: Shape
        var rect: NSRect
    }

    /// Kind of the empty last paragraph (it has no character to carry one) and the literal number of the
    /// document block at an index, with its delimiter (`7.`, `3)`), exactly as the file spells it.
    static func configure(_ tv: NSTextView, tailKind: BlockKind, bulletOffset: @escaping (Int) -> CGFloat, markerText: @escaping (Int) -> String?) {
        guard let lm = tv.layoutManager as? NoteLayoutManager else { return }
        lm.markerText = markerText
        lm.bulletOffset = bulletOffset
        setTailKind(tailKind, in: tv)
    }

    static func setTailKind(_ kind: BlockKind, in tv: NSTextView) {
        guard let lm = tv.layoutManager as? NoteLayoutManager, lm.tailKind != kind else { return }
        lm.tailKind = kind
        tv.needsDisplay = true
    }

    /// Every drawn marker, in document order.
    static func markers(in tv: NSTextView) -> [Marker] {
        guard let lm = tv.layoutManager as? NoteLayoutManager, let tc = tv.textContainer else { return [] }
        lm.ensureLayout(for: tc)
        let origin = tv.textContainerOrigin
        return lm.markers(in: NSRange(location: 0, length: lm.numberOfGlyphs)).map { m in
            var m = m; m.rect = m.rect.offsetBy(dx: origin.x, dy: origin.y); return m
        }
    }

    /// Draws the marker of the empty last paragraph. The text view calls it on every redraw (see
    /// `NoteTextView.draw(_:)`).
    static func drawTailMarker(in tv: NSTextView) {
        guard let lm = tv.layoutManager as? NoteLayoutManager, let m = lm.markers(in: NSRange(location: 0, length: 0)).last,
              m.start == tv.textStorage?.length else { return }
        lm.draw(m, at: tv.textContainerOrigin)
    }

    /// Start of the paragraph whose drawn checkbox contains `point` (view coordinates), if any.
    static func checkbox(in tv: NSTextView, at point: NSPoint) -> (start: Int, checked: Bool)? {
        guard let lm = tv.layoutManager as? NoteLayoutManager, let tc = tv.textContainer else { return nil }
        let origin = tv.textContainerOrigin
        let local = NSPoint(x: point.x - origin.x, y: point.y - origin.y)
        guard local.x >= tc.lineFragmentPadding - 5, local.x < tc.lineFragmentPadding + NoteLayoutManager.taskDiameter + 3 else { return nil }
        // Only the lines under the pointer can be hit. Keep mouse movement independent of the note's length.
        let band = NSRect(x: 0, y: local.y - 5, width: tc.size.width, height: 10)
        for m in lm.markers(in: lm.glyphRange(forBoundingRect: band, in: tc)) {
            if case .checkbox(let checked) = m.shape,
               m.rect.insetBy(dx: -4, dy: -5).offsetBy(dx: -1, dy: 0).contains(local) { return (m.start, checked) }
        }
        return nil
    }
}

/// Draws the markers that are not characters: bullet, number, checkbox. They come from each paragraph's block kind
/// and leave no trace in the text, the caret positions or the file.
@MainActor
final class NoteLayoutManager: NSLayoutManager {
    var tailKind: BlockKind = .paragraph
    var markerText: (Int) -> String? = { _ in nil }
    var bulletOffset: (Int) -> CGFloat = { _ in 0 }

    private static let markerFont = NSFont.systemFont(ofSize: 15, weight: .semibold)
    fileprivate static let taskDiameter: CGFloat = 17

    private static let quoteSymbol = NSImage(systemSymbolName: "quote.opening", accessibilityDescription: nil)?
        .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 18, weight: .bold)
            .applying(.init(paletteColors: [.labelColor])))

    /// Baseline of the marker's first line.
    private func baseline(ofLineAt frag: NSRect, glyph: Int?) -> CGFloat {
        // A line with text: where AppKit put its first glyph.
        if let g = glyph, g < numberOfGlyphs, let ns = textStorage?.string as NSString?,
           ns.character(at: characterIndexForGlyph(at: g)) != 0x0A { return frag.minY + location(forGlyphAt: g).y }
        // An empty line (only its line break, or no glyph at all in the last paragraph): AppKit gives no usable
        // glyph position, so this is where the baseline of text in the list line box would be.
        let f = NoteBuffer.numberFont
        return frag.minY + NoteBuffer.listLineHeight - (defaultLineHeight(for: f) - defaultBaselineOffset(for: f))
    }

    /// Text indent of the empty last paragraph.
    func tailIndent(blockIndex: Int) -> CGFloat {
        if tailKind == .bullet { return NoteBuffer.indent(for: .bullet) + bulletOffset(blockIndex) }
        return tailKind == .numbered ? NoteBuffer.numberIndent(for: markerText(blockIndex) ?? "1.") : NoteBuffer.indent(for: tailKind)
    }

    func markers(in glyphRange: NSRange) -> [NoteTextEngine.Marker] {
        guard let storage = textStorage, let tc = textContainers.first else { return [] }
        var out: [NoteTextEngine.Marker] = []
        let ns = storage.string as NSString
        func marker(kind: BlockKind, start: Int, frag: NSRect, glyph: Int?, paragraphIndex: () -> Int) {
            let padding = tc.lineFragmentPadding
            let x = frag.minX + padding
            let base = baseline(ofLineAt: frag, glyph: glyph)
            switch kind {
            case .bullet:
                let offset = bulletOffset(paragraphIndex())
                let center = NSPoint(x: x + offset + 5.5, y: base - Self.markerFont.capHeight / 2)
                out.append(.init(start: start, shape: offset > 0 ? .nestedBullet : .bullet,
                                 rect: NSRect(x: center.x - 2.5, y: center.y - 2.5, width: 5, height: 5)))
            case .numbered:
                let f = NoteBuffer.numberFont
                let text = markerText(paragraphIndex()) ?? "1."
                out.append(.init(start: start, shape: .number(text),
                                 rect: NSRect(x: x, y: base - f.ascender, width: NoteBuffer.numberWidth(text), height: f.ascender - f.descender)))
            case .checklist(let checked):
                let side = Self.taskDiameter
                out.append(.init(start: start, shape: .checkbox(checked: checked),
                                 rect: NSRect(x: x, y: base - Self.markerFont.capHeight / 2 - side / 2, width: side, height: side)))
            case .heading:
                guard let tv = tc.textView as? NoteTextView, !tv.content.progress.sections.isEmpty,
                      let count = tv.content.progress.sections[paragraphIndex()], let glyph else { return }
                let line = lineFragmentUsedRect(forGlyphAt: glyph, effectiveRange: nil)
                let viewport = tv.enclosingScrollView?.contentSize.width ?? tv.frame.width
                let right = min(tc.size.width, viewport - 2 * tv.textContainerInset.width) - padding
                guard line.maxX + 4 < right - count.width else { return }
                out.append(.init(start: start, shape: .progress(count),
                                 rect: NSRect(x: right - count.width, y: line.midY - 8, width: count.width, height: 16)))
            case .quote:
                // The preceding newline carries its paragraph's kind, even when it is offscreen.
                if start > 0, NoteBuffer.kind(fromAttribute: storage.attribute(.noteBlockKind, at: start - 1, effectiveRange: nil)) == .quote { return }
                guard let size = Self.quoteSymbol?.size else { return }
                let y = base - Self.markerFont.capHeight / 2 - size.height / 2
                out.append(.init(start: start, shape: .quote, rect: NSRect(origin: NSPoint(x: x, y: y), size: size)))
            case .divider:
                // Match the caret's line box. The full fragment also includes paragraph spacing.
                let line = glyph.map { lineFragmentUsedRect(forGlyphAt: $0, effectiveRange: nil) } ?? frag
                out.append(.init(start: start, shape: .divider,
                                 rect: NSRect(x: x, y: (line.midY - 0.5).rounded(), width: self.columnWidth(in: tc), height: 1)))
            default: break
            }
        }
        if ns.length > 0 {
            let chars = characterRange(forGlyphRange: glyphRange, actualGlyphRange: nil)
            var loc = chars.location
            var newlines: Int?   // paragraph index of `loc`, counted lazily
            var counted = 0
            while loc < min(ns.length, NSMaxRange(chars)) {
                let para = ns.paragraphRange(for: NSRange(location: loc, length: 0))
                let kind = NoteBuffer.kind(fromAttribute: storage.attribute(.noteBlockKind, at: para.location, effectiveRange: nil))
                if para.location >= chars.location {
                    let g = glyphIndexForCharacter(at: para.location)
                    let frag = lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
                    marker(kind: kind, start: para.location, frag: frag, glyph: g) {
                        if newlines == nil { newlines = 0; counted = 0 }
                        for i in counted..<para.location where ns.character(at: i) == 0x0A { newlines! += 1 }
                        counted = para.location
                        return newlines!
                    }
                }
                loc = NSMaxRange(para)
            }
        }
        // The empty last paragraph has no glyph; its line is the extra line fragment.
        if ns.length == 0 || ns.character(at: ns.length - 1) == 0x0A, tailKind != .paragraph {
            let extra = extraLineFragmentRect
            if extra.height > 0 {
                marker(kind: tailKind, start: ns.length, frag: extra, glyph: nil) { ns.components(separatedBy: "\n").count - 1 }
            }
        }
        return out
    }

    override func drawBackground(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        // Selection and search highlights must remain above the decorative fills.
        drawCodeAndTables(forGlyphRange: glyphsToShow, at: origin)
        super.drawBackground(forGlyphRange: glyphsToShow, at: origin)
        // Not the marker of the empty last paragraph: that line has no glyph, so a redraw of it alone never comes
        // here (the box would go away). The text view draws that one.
        for m in markers(in: glyphsToShow) where m.start < (textStorage?.length ?? 0) { draw(m, at: origin) }
    }

    func draw(_ m: NoteTextEngine.Marker, at origin: NSPoint) {
        let rect = m.rect.offsetBy(dx: origin.x, dy: origin.y)
        switch m.shape {
        case .bullet, .nestedBullet:
            NSGraphicsContext.saveGraphicsState()
            let ink = NSColor.labelColor.withAlphaComponent(0.73)
            if m.shape == .bullet {
                ink.setFill()
                NSBezierPath(ovalIn: rect).fill()
            } else {
                ink.setStroke()
                let ring = NSBezierPath(ovalIn: rect.insetBy(dx: 0.6, dy: 0.6))
                ring.lineWidth = 1.2
                ring.stroke()
            }
            NSGraphicsContext.restoreGraphicsState()
        case .number(let text):
            (text as NSString).draw(at: rect.origin, withAttributes: [.font: NoteBuffer.numberFont, .foregroundColor: NSColor.secondaryLabelColor])
        case .quote:
            Self.quoteSymbol?.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 0.42, respectFlipped: true, hints: nil)
        case .divider:
            Self.rule.setFill()
            rect.fill()
        case .progress(let count):
            let animation = (textContainers.first?.textView as? NoteTextView)?.animatedProgress
            let progress = animation.flatMap { $0.start == m.start ? $0 : nil }
            Self.drawProgress(count, in: rect, fraction: progress?.fraction ?? count.fraction, pulse: progress?.pulse ?? 0)
        case .checkbox(let checked):
            let animation = (textContainers.first?.textView as? NoteTextView)?.animatedTask
            let fill = animation.flatMap { $0.start == m.start ? $0.fill : nil }
            Self.drawTask(in: rect, fill: fill ?? (checked ? 1 : 0))
        }
    }
}

extension NoteTextView {
    /// Keep the prompt out of the text storage, selection, undo stack and saved Markdown.
    var showsWritingPrompt: Bool {
        isEditable && content.storage.length == 0 && tailKind == .paragraph && !hasMarkedText()
    }

    /// The marker of the empty last paragraph (bullet, number, checkbox) is drawn here: its line has no glyph, and
    /// AppKit asks the layout manager to draw only where glyphs are. After `super`, because the layout is current then.
    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)
        NoteTextEngine.drawTailMarker(in: self)
        guard showsWritingPrompt, let textContainer else { return }
        var point = textContainerOrigin
        point.x += textContainer.lineFragmentPadding
        var attributes = NoteBuffer.typingAttributes(for: .paragraph)
        attributes[.foregroundColor] = NSColor.secondaryLabelColor
        ("Start writing…" as NSString).draw(at: point, withAttributes: attributes)
    }
}

// MARK: Code block and table drawing

extension NoteTextEngine {
    /// A table drawn as a grid: one rect per row (header first) and the x of every column edge, left to right.
    struct TableGrid { var rows: [NSRect]; var columnEdges: [CGFloat] }

    static func positionCopyButtons(_ copyButtons: [CodeCopyButton], in tv: NoteTextView) {
        guard let lm = tv.layoutManager as? NoteLayoutManager else { return }
        for button in copyButtons {
            guard NSMaxRange(button.paragraph) <= (tv.textStorage?.length ?? 0),
                  let box = lm.codeRect(for: button.paragraph) else { button.isHidden = true; continue }
            button.isHidden = false
            button.frame = NSRect(x: tv.textContainerOrigin.x + box.maxX - 30, y: tv.textContainerOrigin.y + box.minY + 4,
                                  width: 26, height: 26)
        }
    }

    /// Background rect of every code block, in view coordinates.
    static func codeBackgrounds(in tv: NSTextView) -> [NSRect] {
        guard let lm = tv.layoutManager as? NoteLayoutManager, let tc = tv.textContainer else { return [] }
        lm.ensureLayout(for: tc)
        let origin = tv.textContainerOrigin
        return lm.blocks(of: .fence, in: NSRange(location: 0, length: lm.textStorage?.length ?? 0)).compactMap { lm.codeRect(for: $0) }
            .map { $0.offsetBy(dx: origin.x, dy: origin.y) }
    }

    /// Grid of every table, in view coordinates.
    static func tableGrids(in tv: NSTextView) -> [TableGrid] {
        guard let lm = tv.layoutManager as? NoteLayoutManager, let tc = tv.textContainer else { return [] }
        lm.ensureLayout(for: tc)
        let origin = tv.textContainerOrigin
        return lm.blocks(of: .table, in: NSRange(location: 0, length: lm.textStorage?.length ?? 0)).compactMap { lm.grid(for: $0) }
            .map { g in TableGrid(rows: g.rows.map { $0.offsetBy(dx: origin.x, dy: origin.y) }, columnEdges: g.columnEdges.map { $0 + origin.x }) }
    }
}

/// Draws what is not text: the background of code blocks and the grid of tables. Both come from the paragraph's
/// block kind (and, for a table, its column edges) and leave no trace in the text, the caret positions or the file.
extension NoteLayoutManager {
    private static let surface = NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
            ? NSColor(srgbRed: 0.19, green: 0.195, blue: 0.205, alpha: 1)
            : NSColor(srgbRed: 0.953, green: 0.961, blue: 0.973, alpha: 1)
    }
    private static var rule: NSColor { NSColor.labelColor.withAlphaComponent(0.11) }

    private func columnWidth(in tc: NSTextContainer) -> CGFloat {
        var width = tc.size.width
        if let tv = tc.textView, let scroll = tv.enclosingScrollView, scroll.hasHorizontalScroller {
            width = min(width, scroll.contentSize.width - 2 * tv.textContainerInset.width)
        }
        return max(0, width - tc.lineFragmentPadding * 2)
    }

    private func drawCodeAndTables(forGlyphRange glyphsToShow: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, storage.length > 0 else { return }
        let chars = characterRange(forGlyphRange: glyphsToShow, actualGlyphRange: nil)
        for para in blocks(of: .fence, in: chars) {
            guard let box = codeRect(for: para) else { continue }
            let rect = box.offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            Self.surface.setFill()
            path.fill()
            Self.rule.setStroke()
            path.stroke()
        }
        for para in blocks(of: .table, in: chars) {
            guard let grid = grid(for: para), let header = grid.rows.first, let last = grid.rows.last else { continue }
            let rect = header.union(last).offsetBy(dx: origin.x, dy: origin.y).insetBy(dx: 0.5, dy: 0.5)
            let path = NSBezierPath(roundedRect: rect, xRadius: 10, yRadius: 10)
            NSGraphicsContext.saveGraphicsState()
            path.addClip()
            Self.surface.setFill()
            header.offsetBy(dx: origin.x, dy: origin.y).fill()
            Self.rule.setFill()
            for row in grid.rows.dropLast() {
                NSRect(x: rect.minX, y: (row.maxY + origin.y).rounded(), width: rect.width, height: 1).fill()
            }
            NSGraphicsContext.restoreGraphicsState()
            Self.rule.setStroke()
            path.stroke()
        }
        drawInlineBackgrounds(in: chars, at: origin)
    }

    /// Keep the native glyph advances and wrap a separate tint around each visible line.
    private func drawInlineBackgrounds(in chars: NSRange, at origin: NSPoint) {
        guard let storage = textStorage, let tc = textContainers.first else { return }
        func paint(_ range: NSRange, link: Bool) {
            let glyphs = glyphRange(forCharacterRange: range, actualCharacterRange: nil)
            enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, line, _ in
                let part = NSIntersectionRange(line, glyphs)
                guard part.length > 0 else { return }
                let bounds = self.boundingRect(forGlyphRange: part, in: tc)
                let height = min(used.height - 2, 20)
                let box = NSRect(x: origin.x + bounds.minX - 2, y: origin.y + used.midY - height / 2 + 2,
                                 width: bounds.width + 4, height: height)
                let path = NSBezierPath(roundedRect: box, xRadius: 4, yRadius: 4)
                (link ? NSColor.systemBlue.withAlphaComponent(0.11) : Self.surface).setFill()
                path.fill()
                if !link {
                    Self.rule.setStroke()
                    path.lineWidth = 0.6
                    path.stroke()
                }
            }
        }
        storage.enumerateAttribute(.noteStyle, in: chars) { value, range, _ in
            guard let style = value as? NoteRunStyle, style.pill == nil, style.code || style.link != nil else { return }
            paint(range, link: style.link != nil)
        }
        for found in (tc.textView as? NoteTextView)?.foundLinks ?? [] {
            let part = NSIntersectionRange(found.range, chars)
            if part.length > 0 { paint(part, link: true) }
        }
    }

    /// Ranges (each with its "\n") of the paragraphs of `kind` that meet `chars`.
    func blocks(of kind: BlockKind, in chars: NSRange) -> [NSRange] {
        guard let storage = textStorage else { return [] }
        let ns = storage.string as NSString
        guard ns.length > 0 else { return [] }
        var out: [NSRange] = []
        var loc = ns.paragraphRange(for: NSRange(location: min(chars.location, ns.length - 1), length: 0)).location
        while loc < ns.length, loc < max(NSMaxRange(chars), chars.location + 1) {
            let para = ns.paragraphRange(for: NSRange(location: loc, length: 0))
            if NoteBuffer.kind(fromAttribute: storage.attribute(.noteBlockKind, at: para.location, effectiveRange: nil)) == kind { out.append(para) }
            loc = NSMaxRange(para)
        }
        return out
    }

    /// Union of the used rects of the lines of `chars`, in container coordinates.
    private func usedRect(of chars: NSRange) -> NSRect? {
        let glyphs = glyphRange(forCharacterRange: chars, actualCharacterRange: nil)
        var union: NSRect?
        enumerateLineFragments(forGlyphRange: glyphs) { _, used, _, _, _ in union = union.map { $0.union(used) } ?? used }
        return union
    }

    /// Full-width background of a code block, in container coordinates.
    func codeRect(for para: NSRange) -> NSRect? {
        guard let tc = textContainers.first, let used = usedRect(of: para) else { return nil }
        return NSRect(x: tc.lineFragmentPadding, y: used.minY - 10, width: columnWidth(in: tc), height: used.height + 20)
    }

    /// Rows and column edges of a table, in container coordinates.
    func grid(for para: NSRange) -> NoteTextEngine.TableGrid? {
        guard let storage = textStorage, let tc = textContainers.first,
              let edges = storage.attribute(.noteTableEdges, at: para.location, effectiveRange: nil) as? [CGFloat] else { return nil }
        let ns = storage.string as NSString
        var rows: [NSRect] = []
        var start = para.location
        for i in para.location..<NSMaxRange(para) where ns.character(at: i) == 0x2028 || i == NSMaxRange(para) - 1 {
            guard let r = usedRect(of: NSRange(location: start, length: i + 1 - start)) else { return nil }
            rows.append(r); start = i + 1
        }
        let columnEdges = ([0] + edges).map { tc.lineFragmentPadding + $0 }
        let left = columnEdges[0], right = columnEdges[columnEdges.count - 1]
        // Every row spans the whole grid, so that its rect is the row of the grid and not the width of its text.
        return NoteTextEngine.TableGrid(rows: rows.map { NSRect(x: left, y: $0.minY, width: right - left, height: $0.height) },
                                        columnEdges: columnEdges)
    }
}

extension NotePillCell {
    /// The chip also fits the line it is on (the text width of its paragraph), so it never runs past the panel edge.
    override func cellFrame(for textContainer: NSTextContainer, proposedLineFragment lineFrag: NSRect, glyphPosition position: NSPoint,
                            characterIndex charIndex: Int) -> NSRect {
        var line = lineFrag.width - 2 * textContainer.lineFragmentPadding
        if let storage = textContainer.layoutManager?.textStorage, charIndex < storage.length,
           let ps = storage.attribute(.paragraphStyle, at: charIndex, effectiveRange: nil) as? NSParagraphStyle {
            line -= max(ps.headIndent, ps.firstLineHeadIndent)
            if ps.tailIndent < 0 { line += ps.tailIndent }
        }
        let size = cellSize()
        return NSRect(x: 0, y: -Self.belowBaseline, width: min(size.width, max(Self.minWidth, line)), height: size.height)
    }
}
