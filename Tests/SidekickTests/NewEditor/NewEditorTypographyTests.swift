import AppKit
import XCTest
@testable import Sidekick

@MainActor
final class NewEditorTypographyTests: XCTestCase {
    func testCompactEditorKeepsBodySizeAndHeadingHierarchy() throws {
        let h = NewEditorHost(markdown: "# Title\n## Section\n### Detail\nBody\n", size: CGSize(width: 320, height: 500))
        let storage = try XCTUnwrap(h.textView.textStorage)
        for (word, size) in [("Title", 22), ("Section", 18), ("Detail", 16), ("Body", 15)] {
            let start = (h.string as NSString).range(of: word).location
            let font = try XCTUnwrap(storage.attribute(.font, at: start, effectiveRange: nil) as? NSFont)
            XCTAssertEqual(font.pointSize, CGFloat(size))
            XCTAssertEqual(NoteTextEngine.caretRect(in: h.textView, at: start).minX, 20, accuracy: 0.5)
        }
    }

    func testOpenNoteFollowsAppearanceChanges() throws {
        let h = NewEditorHost(markdown: "text\n> quote\n")
        let storage = try XCTUnwrap(h.textView.textStorage)
        for start in [0, 5] {
            let ink = try XCTUnwrap(storage.attribute(.foregroundColor, at: start, effectiveRange: nil) as? NSColor)
            for name in [NSAppearance.Name.aqua, .darkAqua] {
                let appearance = try XCTUnwrap(NSAppearance(named: name))
                appearance.performAsCurrentDrawingAppearance {
                    let white = ink.usingColorSpace(.genericGray)?.whiteComponent ?? 0.5
                    if name == .aqua { XCTAssertLessThan(white, 0.48) }
                    else { XCTAssertGreaterThan(white, 0.6) }
                }
            }
        }
    }

    func testSpaceBeforeListOnlyAfterTextOrQuote() throws {
        let h = NewEditorHost(markdown: "text\n- first\n- second\n\n- [ ] task\n> quote\n1. order\n")
        let storage = try XCTUnwrap(h.textView.textStorage)
        for (word, gap) in [("first", 10), ("second", 0), ("task", 0), ("order", 10)] {
            let start = (h.string as NSString).range(of: word).location
            let style = try XCTUnwrap(storage.attribute(.paragraphStyle, at: start, effectiveRange: nil) as? NSParagraphStyle)
            XCTAssertEqual(style.paragraphSpacingBefore, CGFloat(gap), word)
        }
    }

    func testOneOpeningMarkPerRunWithoutChangingText() {
        let source = "text\n> one\n> two\nmore\n> three\n"
        let h = NewEditorHost(markdown: source)
        let marks = NoteTextEngine.markers(in: h.textView).filter { $0.shape == .quote }
        let text = h.string as NSString
        XCTAssertEqual(marks.map(\.start), ["one", "three"].map { text.range(of: $0).location })
        XCTAssertEqual(h.string, "text\none\ntwo\nmore\nthree\n")
        XCTAssertEqual(h.markdown, source)
        XCTAssertFalse(NoteTextEngine.markers(in: NewEditorHost(markdown: "text\n- item\n").textView).contains { $0.shape == .quote })
    }

    func testWrappedQuoteKeepsMarkBesideFirstLine() throws {
        let words = String(repeating: "a quote long enough to wrap ", count: 8)
        let h = NewEditorHost(markdown: "text\n> \(words)\nmore\n", size: CGSize(width: 320, height: 600))
        let marks = NoteTextEngine.markers(in: h.textView).filter { $0.shape == .quote }
        XCTAssertEqual(marks.count, 1)
        let mark = try XCTUnwrap(marks.first)
        let first = NoteTextEngine.caretRect(in: h.textView, at: mark.start)
        let last = NoteTextEngine.caretRect(in: h.textView, at: mark.start + words.utf16.count - 1)
        XCTAssertGreaterThan(last.minY, first.maxY)
        XCTAssertLessThan(mark.rect.maxX, first.minX)
        XCTAssertEqual(mark.rect.minX, 20, accuracy: 0.5)
        XCTAssertTrue((first.minY...first.maxY).contains(mark.rect.midY))
    }
}
