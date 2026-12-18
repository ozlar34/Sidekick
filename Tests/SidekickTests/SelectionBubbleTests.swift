import AppKit
import XCTest
@testable import Sidekick

final class SelectionBubbleTests: XCTestCase {
    private let viewport = CGSize(width: 300, height: 480)

    func testOpeningMoreKeepsButtonsBesideTheSameLine() throws {
        for y in [12, 72, 200, 455] {
            let line = CGRect(x: 70, y: y, width: 110, height: 18)
            let small = try XCTUnwrap(SelectionBubblePlacement.place(lines: [line], viewport: viewport, expanded: false))
            let large = try XCTUnwrap(SelectionBubblePlacement.place(lines: [line], viewport: viewport, expanded: true))
            XCTAssertEqual(small.below, large.below)
            XCTAssertEqual(small.frame.midX, large.frame.midX)
            XCTAssertTrue(CGRect(origin: .zero, size: viewport).contains(large.frame))
            if small.below {
                XCTAssertGreaterThan(small.frame.minY, line.maxY)
                XCTAssertEqual(small.frame.minY, large.frame.minY)
            } else {
                XCTAssertLessThan(small.frame.maxY, line.minY)
                XCTAssertEqual(small.frame.maxY, large.frame.maxY)
            }
        }
    }

    func testWrappedSelectionPointsToNearestLineAndStaysInsideNarrowEditor() throws {
        let first = CGRect(x: 241, y: 17, width: 50, height: 20)
        let last = CGRect(x: 8, y: 37, width: 30, height: 20)
        let below = try XCTUnwrap(SelectionBubblePlacement.place(lines: [first, last], viewport: viewport, expanded: false))
        XCTAssertTrue(below.below)
        XCTAssertGreaterThan(below.frame.minY, last.maxY)
        XCTAssertGreaterThanOrEqual(below.frame.minX, 8)
        XCTAssertEqual(below.frame.minX + below.tipX, last.midX, accuracy: 1)
        let above = try XCTUnwrap(SelectionBubblePlacement.place(lines: [first, last].map { $0.offsetBy(dx: 0, dy: 260) },
                                                                viewport: viewport, expanded: false))
        XCTAssertFalse(above.below)
        XCTAssertLessThanOrEqual(above.frame.maxX, viewport.width - 8)
        XCTAssertEqual(above.frame.minX + above.tipX, first.midX, accuracy: 1)
        XCTAssertNil(SelectionBubblePlacement.place(lines: [first.offsetBy(dx: 0, dy: -100)], viewport: viewport, expanded: false))
        XCTAssertNil(SelectionBubblePlacement.place(lines: [], viewport: viewport, expanded: false))
    }

    @MainActor
    func testOnlyEditableTextOffersFormatting() {
        let view = NoteTextView.make()
        func selectAll(_ markdown: String) {
            view.load(markdown: markdown)
            view.setSelectedRange(NSRange(location: 0, length: view.string.utf16.count))
        }
        for text in ["", "  \n", "---\n", "~~~\ncode\n~~~\n", "https://example.com/a\n",
                     "| A | B |\n|---|---|\n| 1 | 2 |\n"] {
            selectAll(text)
            XCTAssertFalse(view.canShowSelectionBubble, text)
        }
        selectAll("🌿 Café\nA second line")
        XCTAssertTrue(view.canShowSelectionBubble)
        XCTAssertNil(view.linkTarget())
        view.isCovered = true
        XCTAssertFalse(view.canShowSelectionBubble)
        view.isCovered = false
        view.isEditable = false
        XCTAssertFalse(view.canShowSelectionBubble)
    }
}
