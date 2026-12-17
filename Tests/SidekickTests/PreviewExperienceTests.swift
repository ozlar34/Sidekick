import AppKit
import XCTest
@testable import Sidekick

@MainActor
final class PreviewExperienceTests: XCTestCase {
    func testSearchScopeKeepsQueryAndOnlyFiltersTheLibraryInAllNotes() {
        let state = PanelState()
        state.searchVisible = true
        state.searchQuery = "weekly"
        XCTAssertEqual(state.libraryQuery, "")
        state.searchScope = .all
        XCTAssertEqual(state.libraryQuery, "weekly")
        state.searchScope = .note
        XCTAssertEqual(state.searchQuery, "weekly")
        XCTAssertEqual(state.libraryQuery, "")
        state.endSearch()
        XCTAssertFalse(state.searchVisible)
        XCTAssertEqual(state.searchQuery, "")
    }

    func testLocalSearchMatchesPhrasesWithAccentsAndUTF16Offsets() {
        let body = "🌿 Café plan, CAFE PLAN. Plan for café."
        let hits = NoteSearch.ranges(in: body, query: "cafe plan")
        XCTAssertEqual(hits.map { (body as NSString).substring(with: $0) }, ["Café plan", "CAFE PLAN"])
        XCTAssertTrue(NoteSearch.ranges(in: body, query: "").isEmpty)
        XCTAssertEqual(NoteSearch.ranges(in: "aaaa", query: "aa").count, 2)
    }

    func testSidebarToggleIsAvailableInBothWideLayoutsOnly() {
        let state = PanelState()
        XCTAssertEqual(state.layout(at: 480).sidebarAction, "Hide sidebar")
        XCTAssertEqual(state.layout(at: 420), .split)
        XCTAssertNil(state.layout(at: 419).sidebarAction)
        state.focusMode = true
        XCTAssertEqual(state.layout(at: 480).sidebarAction, "Show sidebar")
        XCTAssertEqual(state.layout(at: 320), .compact)
        XCTAssertNil(state.layout(at: 320).sidebarAction)
        XCTAssertEqual(state.layout(at: 420), .focused)
    }

    func testPreviewsIdentifyContentAndURLHits() {
        var note = Note(id: UUID(), filename: "A.md", title: "A", body: "# A\n## Interview notes", pinned: false, order: 0)
        XCTAssertEqual(NoteRowFormatting.preview(for: note), "Interview notes")
        note.body = "- [x] Basil\n- [ ] Fennel\n- [ ] Pears"
        XCTAssertEqual(NoteRowFormatting.preview(for: note), "2 left · Fennel")
        note.body = "```sh\nswift test\n```"
        XCTAssertEqual(NoteRowFormatting.preview(for: note), "swift test")
        note.body = "| Place | Date |\n| --- | --- |\n| Berlin | Monday |"
        XCTAssertEqual(NoteRowFormatting.preview(for: note), "Place · Date")
        note.body = "[Conference schedule and speaker list](https://example.org/design-summit-2026)"
        XCTAssertTrue(String(NoteSearch.rowSnippet(for: note, query: "design-summit")!.prefix(21)).contains("design-summit"))
    }

    func testDraftOnlyMaterializesOnEdit() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try NoteStore(folder: folder, startWatcherImmediately: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let draft = try XCTUnwrap(store.openNote(store.draft.id))
        await draft.flush()
        XCTAssertTrue(store.notes.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: folder.appendingPathComponent("Untitled.md").path))
        let view = NoteTextView.make()
        view.attach(draft.content)
        view.replaceAllWithMarkdown("First thought")
        await store.flushOpenNotes()
        XCTAssertEqual(store.notes.first?.id, draft.id)
        XCTAssertTrue(store.openNote(draft.id) === draft)
        XCTAssertEqual(try String(contentsOf: draft.fileURL, encoding: .utf8), "First thought\n")
    }

    func testKeepBothVersions() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = try NoteStore(folder: folder, startWatcherImmediately: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let note = try await store.create()
        let open = try XCTUnwrap(store.openNote(note.id))
        let view = NoteTextView.make()
        view.attach(open.content)
        view.replaceAllWithMarkdown("My draft")
        try Data("Outside edit".utf8).write(to: open.fileURL)
        await open.externalChange()
        XCTAssertTrue(open.hasConflict)
        let copy = try await store.saveConflictCopy(open)
        XCTAssertNotNil(copy)
        XCTAssertEqual(store.notes.first(where: { $0.id == copy })?.body, "My draft\n")
        XCTAssertEqual(open.markdown, "Outside edit")
        XCTAssertFalse(open.hasConflict)
        XCTAssertEqual(try String(contentsOf: open.fileURL, encoding: .utf8), "Outside edit")
    }

    func testOverflowKeepsEachValueInItsOwnColumn() throws {
        let view = NoteTextView.make()
        let scroll = NoteEditorView.makeScrollView(for: view)
        scroll.setFrameSize(NSSize(width: 320, height: 640))
        scroll.layoutSubtreeIfNeeded()
        let source = "| Team | Owner | Deadline |\n|---|---|---|\n| A long marketing department | Matteo | Wednesday |\n"
        view.load(markdown: source)
        let grid = try XCTUnwrap(NoteTextEngine.tableGrids(in: view).first)
        XCTAssertGreaterThan(view.frame.width, scroll.contentSize.width)
        for (c, word) in ["A long marketing department", "Matteo", "Wednesday"].enumerated() {
            let location = (view.string as NSString).range(of: word).location
            let x = NoteTextEngine.caretRect(in: view, at: location).minX
            XCTAssertGreaterThanOrEqual(x, grid.columnEdges[c])
            XCTAssertLessThan(x, grid.columnEdges[c+1])
        }
        XCTAssertEqual(view.markdown, source)
        view.load(markdown: "Short")
        XCTAssertEqual(view.frame.width, scroll.contentSize.width, accuracy: 1)
    }
}
