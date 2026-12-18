import AppKit
import XCTest
@testable import Sidekick

@MainActor
final class ChecklistProgressTests: XCTestCase {
    private func badges(_ h: NewEditorHost) -> [NoteTextEngine.Marker] {
        NoteTextEngine.markers(in: h.textView).filter { if case .progress = $0.shape { return true }; return false }
    }

    func testCompletionAffectsOnlyTheToggledSection() {
        let h = NewEditorHost(markdown: "## Today\n- [x] Coffee\n## Trip\n- [ ] Camera\n")
        let previous = h.textView.content.progress
        XCTAssertFalse(previous.header.complete)
        XCTAssertEqual(previous.sections[2]?.complete, false)
        h.select((h.string as NSString).range(of: "Camera").location)
        h.textView.toggleCurrentTask(nil)
        let current = h.textView.content.progress
        XCTAssertEqual(current.changedSection(since: previous), 2)
        XCTAssertNil(current.changedSection(since: current))
        XCTAssertEqual(current.sections[2]?.complete, true)
        XCTAssertEqual(current.sections[0], previous.sections[0])
    }

    func testCountsFollowHeadingsAndIgnoreEmptyRowsAndCode() {
        let source = "- [X] inbox\n- [ ]  \n## Today\n- [ ] open\nText\n- [x] **done**\n### Next\n- [x] done\n- [ ] \n## Later\n```\n- [x] code\n```\n"
        let h = NewEditorHost(markdown: source)
        let progress = h.textView.content.progress
        XCTAssertEqual(progress.header.label, "1 of 1")
        XCTAssertEqual(progress.sections.mapValues(\.label), [2: "1 of 2", 6: "1 of 1"])
        XCTAssertEqual(badges(h).count, 2)
        XCTAssertEqual(h.markdown, source)
        XCTAssertFalse(h.string.contains("1 of"))
    }

    func testTaskCircleAndContinuationAlignAtCompactWidth() throws {
        let item = String(repeating: "Confirm the address ", count: 4)
        let h = NewEditorHost(markdown: "- [ ] \(item)\n", size: CGSize(width: 320, height: 500))
        let circle = try XCTUnwrap(NoteTextEngine.markers(in: h.textView).first)
        XCTAssertEqual(circle.rect.size, CGSize(width: 17, height: 17))
        let point = NSPoint(x: circle.rect.midX, y: circle.rect.midY)
        XCTAssertEqual(h.textView.cursor(at: point, modifiers: []), .pointingHand)
        h.textView.isEditable = false
        XCTAssertNil(h.textView.cursor(at: point, modifiers: []))
        let first = NoteTextEngine.caretRect(in: h.textView, at: 0)
        XCTAssertEqual(first.minX, circle.rect.maxX + 9, accuracy: 0.5)
        let storage = try XCTUnwrap(h.textView.textStorage)
        let style = try XCTUnwrap(storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
        XCTAssertEqual(style.headIndent, 26)
        XCTAssertEqual(style.headIndent, style.firstLineHeadIndent)
        XCTAssertEqual(style.paragraphSpacing, 8)
    }

    func testLongHeadingLeavesSpaceAndKeepsPositionWhenProgressChanges() throws {
        let source = "## Choose the destination for our next holiday\n- [ ] train\n- [x] room\n"
        let h = NewEditorHost(markdown: source, size: CGSize(width: 320, height: 500))
        let badge = try XCTUnwrap(badges(h).first)
        XCTAssertEqual(badge.rect.maxX, 300, accuracy: 0.5)
        let heading = (h.string as NSString).paragraphRange(for: NSRange(location: 0, length: 0))
        for rect in NoteTextEngine.rects(of: heading, in: h.textView) where rect.intersects(badge.rect) {
            XCTFail("Heading overlaps its count")
        }
        let start = (h.string as NSString).range(of: "train").location
        h.select(start)
        h.endUndoGroup()
        h.textView.toggleCurrentTask(nil)
        XCTAssertEqual(h.textView.content.progress.sections[0]?.label, "2 of 2")
        XCTAssertEqual(h.location, start)
        XCTAssertEqual(badges(h).first?.rect, badge.rect)
        h.undo()
        XCTAssertEqual(h.markdown, source)
        XCTAssertEqual(h.textView.content.progress.sections[0]?.label, "1 of 2")
    }

    func testEmptyContinuationCountsOnlyOnceItContainsText() {
        let h = NewEditorHost(markdown: "## Plan\n- [x] done")
        h.select(h.length)
        h.press(.enter)
        XCTAssertEqual(h.textView.content.progress.sections[0]?.label, "1 of 1")
        h.type("a")
        XCTAssertEqual(h.textView.content.progress.sections[0]?.label, "1 of 2")
        h.press(.backspace)
        XCTAssertEqual(h.textView.content.progress.sections[0]?.label, "1 of 1")
    }

    func testUndoDoesNotCoverTheNextTaskWithTheFormattingToolbar() throws {
        let h = NewEditorHost(markdown: "- [ ] One\n- [ ] Two\n")
        let bubble = SelectionBubbleState()
        bubble.bind(to: h.textView, clip: try XCTUnwrap(h.textView.enclosingScrollView?.contentView))
        h.select(0)
        h.textView.toggleCurrentTask(nil)
        h.undo()
        XCTAssertEqual(h.textView.content.progress.header.label, "0 of 2")
        XCTAssertNil(bubble.placement)
        h.textView.setSelectedRange(NSRange(location: 4, length: 3))
        h.endUndoGroup()
        XCTAssertNotNil(bubble.placement)
    }

    func testSwitchingNotesAndReloadClearCounts() {
        let h = NewEditorHost(markdown: "# Plan\n- [ ] post\n")
        XCTAssertEqual(badges(h).count, 1)
        let next = NoteContent(markdown: "- [x] send")
        h.textView.attach(next)
        XCTAssertTrue(badges(h).isEmpty)
        XCTAssertEqual(next.progress.header.label, "1 of 1")
        next.reload(markdown: "## Plan\n- [ ] ticket")
        XCTAssertEqual(badges(h).count, 1)
        let style = next.storage.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle
        XCTAssertLessThan(style?.tailIndent ?? 0, 0)
        next.reload(markdown: "No tasks")
        XCTAssertEqual(next.progress, ChecklistProgress())
        XCTAssertTrue(badges(h).isEmpty)
    }
}
