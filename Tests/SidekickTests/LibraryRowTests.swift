import XCTest
@testable import Sidekick

final class LibraryRowTests: XCTestCase {
    private let trip = Note(id: UUID(), filename: "Travel/Porto.md", title: "Porto", body: "", pinned: false, order: 0)
    private let today = Note(id: UUID(), filename: "Today.md", title: "Today", body: "", pinned: false, order: 1)

    func testPinMovesExactlyOneExistingRowAndKeepsFolderHeader() {
        var pinned = trip
        pinned.pinned = true
        let before = LibraryRow.visible(notes: [trip, today], folders: ["Travel"], collapsed: [], renaming: nil)
        let after = LibraryRow.visible(notes: [pinned, today], folders: ["Travel"], collapsed: [], renaming: nil)
        XCTAssertEqual(before.map(\.id), [.folder("Travel"), .note(trip.id), .unsorted, .note(today.id)])
        XCTAssertEqual(after.map(\.id), [.pinned, .note(trip.id), .folder("Travel"), .unsorted, .note(today.id)])
        guard case .folder("Travel", 0) = after[2] else { return XCTFail("Pinned note counted twice") }
    }

    func testCollapseAndRenameKeepDropTargetsWithoutEmptyFolderHints() {
        let rows = LibraryRow.visible(notes: [trip], folders: ["Travel", "New", "Ideas"], collapsed: ["Travel"], renaming: "New")
        XCTAssertEqual(rows.map(\.id), [.folder("Travel"), .folder("New"), .folder("Ideas"), .empty("Ideas"), .unsorted])
    }

    func testReduceMotionDisablesGlide() {
        XCTAssertNil(Glide.animation(reduceMotion: true))
        XCTAssertNotNil(Glide.animation(reduceMotion: false))
    }
}

extension LibraryRowTests {
    private func navigation(_ notes: [Note], folders: [String] = ["Travel"], collapsed: Set<String> = []) -> LibraryNavigation {
        LibraryNavigation(entries: LibraryRow.visible(notes: notes, folders: folders, collapsed: collapsed, renaming: nil),
                          collapsed: collapsed)
    }

    func testRowsFollowDisplayOrderWithoutWrappingOrLandingOnHeadings() {
        var pinned = trip
        pinned.pinned = true
        let nav = navigation([today, pinned])
        XCTAssertEqual(nav.action(.begin, focus: nil, selected: today), .focus(.note(today.id)))
        XCTAssertEqual(nav.action(.up, focus: nil, selected: today), .focus(.folder("Travel")))
        XCTAssertEqual(nav.action(.up, focus: .folder("Travel"), selected: today), .focus(.note(trip.id)))
        XCTAssertEqual(nav.action(.up, focus: .note(trip.id), selected: today), .focus(.note(trip.id)))
        XCTAssertEqual(nav.action(.down, focus: .note(today.id), selected: today), .focus(.note(today.id)))
        XCTAssertNil(nav.action(.left, focus: .note(trip.id), selected: today))
        XCTAssertNil(nav.action(.right, focus: .folder("Travel"), selected: today))
        XCTAssertEqual(nav.action(.activate, focus: .note(trip.id), selected: today), .open(trip.id))
    }

    func testFolderArrowsAndReturnHandleHiddenChildren() {
        let open = navigation([trip, today])
        let closed = navigation([trip, today], collapsed: ["Travel"])
        let folder = LibraryRow.ID.folder("Travel")
        XCTAssertEqual(open.action(.left, focus: .note(trip.id), selected: today), .focus(folder))
        XCTAssertEqual(open.action(.right, focus: folder, selected: today), .focus(.note(trip.id)))
        XCTAssertEqual(open.action(.left, focus: folder, selected: today), .expand("Travel", false))
        XCTAssertEqual(open.action(.activate, focus: folder, selected: today), .expand("Travel", false))
        XCTAssertEqual(closed.action(.begin, focus: nil, selected: trip), .focus(folder))
        XCTAssertEqual(closed.action(.down, focus: folder, selected: trip), .focus(.note(today.id)))
        XCTAssertEqual(closed.action(.right, focus: folder, selected: trip), .expand("Travel", true))
        XCTAssertEqual(closed.action(.activate, focus: folder, selected: trip), .expand("Travel", true))
    }

    func testEmptyFoldersAndStaleFocusAreSafe() {
        let nav = navigation([today])
        XCTAssertEqual(nav.action(.right, focus: .folder("Travel"), selected: today), .focus(.empty("Travel")))
        XCTAssertEqual(nav.action(.activate, focus: .empty("Travel"), selected: today), .create("Travel"))
        XCTAssertEqual(nav.action(.activate, focus: .note(trip.id), selected: today), .focus(.note(today.id)))
        XCTAssertNil(navigation([], folders: []).action(.begin, focus: nil, selected: nil))
    }

    @MainActor
    func testBrowsingNeverRetargetsOpenFileActionsAndNewNoteClearsFocus() {
        let state = PanelState()
        state.selectedNoteID = trip.id
        state.libraryFocus = .note(today.id)
        XCTAssertFalse(state.canActOnOpenNote)
        XCTAssertEqual(state.selectedNoteID, trip.id)
        state.libraryFocus = .folder("Travel")
        XCTAssertFalse(state.canActOnOpenNote)
        state.selectNew(today.id)
        XCTAssertNil(state.libraryFocus)
        XCTAssertTrue(state.canActOnOpenNote)
    }
}
