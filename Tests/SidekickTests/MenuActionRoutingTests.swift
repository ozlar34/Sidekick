import XCTest
@testable import Sidekick

/// Covers MENU-01..04 + KBD-02 — each `@objc` action method on AppDelegate
/// routes to the correct store / PanelState mutation with the correct args.
///
/// Pattern: NoteStoreIntegrationTests (@MainActor + TempFolder + real
/// NoteStore + `Task.sleep` to let the action's internal `Task { @MainActor
/// in ... await ... }` complete before asserting).
@MainActor
final class MenuActionRoutingTests: XCTestCase {

    /// Small async wait — the @objc handlers spawn `Task { @MainActor in ... }`
    /// blocks, so assertions must wait for the async mutation to land.
    private func waitForAsync() async {
        try? await Task.sleep(nanoseconds: 200_000_000)   // 200ms — generous to avoid flakes
    }

    // MARK: - MENU-01 + KBD-02: newNote + reloadNotes

    func test_newNote_menuAction_callsStoreCreate() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let delegate = AppDelegate(store: store)
        let before = store.notes.count
        let state = delegate.panelController.panelState
        state.searchVisible = true
        state.searchScope = .all
        state.searchFocused = true
        state.searchQuery = "old note"
        state.showingLibrary = true

        delegate.newNote(nil)
        await waitForAsync()

        XCTAssertEqual(store.notes.count, before + 1,
                       "MENU-01: newNote must call store.create()")
        XCTAssertNotNil(delegate.panelController.panelState.selectedNoteID,
                        "MENU-01: newNote must set panelState.selectedNoteID to the new note")
        XCTAssertEqual(delegate.panelController.panelState.selectedNoteID,
                       store.notes.last?.id,
                       "Newly-created note is the latest entry in store.notes; selection points to it")
        XCTAssertFalse(state.showingLibrary)
        XCTAssertFalse(state.searchVisible)
        XCTAssertFalse(state.searchFocused)
        XCTAssertTrue(state.searchQuery.isEmpty)
        _ = tmp  // retain TempFolder
    }

    func test_reloadNotes_callsStoreReload() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)

        // Drop a .md file on disk BEFORE store sees it.
        let manualNoteURL = tmp.url.appendingPathComponent("manual.md")
        try "# manual\n\nbody".write(to: manualNoteURL, atomically: true, encoding: .utf8)
        XCTAssertEqual(store.notes.count, 0, "Precondition: store hasn't reloaded yet")

        let delegate = AppDelegate(store: store)
        delegate.reloadNotes(nil)
        await waitForAsync()

        XCTAssertGreaterThan(store.notes.count, 0,
                             "KBD-02: reloadNotes must call store.reload() which picks up the manual .md file")
        _ = tmp  // retain TempFolder
    }

    // MARK: - MENU-04: pinToggle

    func test_pinToggle_inverts() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let note = try await store.create()
        let delegate = AppDelegate(store: store)
        delegate.panelController.panelState.selectedNoteID = note.id
        XCTAssertFalse(store.notes.first(where: { $0.id == note.id })?.pinned ?? true,
                       "Precondition: newly created note is unpinned")

        delegate.pinToggle(nil)
        await waitForAsync()
        XCTAssertTrue(store.notes.first(where: { $0.id == note.id })?.pinned ?? false,
                      "MENU-04: pinToggle pins an unpinned note")

        delegate.pinToggle(nil)
        await waitForAsync()
        XCTAssertFalse(store.notes.first(where: { $0.id == note.id })?.pinned ?? true,
                       "MENU-04: pinToggle unpins a pinned note (inverts)")
        _ = tmp  // retain TempFolder
    }

    // MARK: - MENU-04: deleteNote

    func test_deleteNote_requiresConfirmationAndReassignsSelection() async throws {
        let tmp = TempFolder()
        let trash = TempFolder()
        let store = try NoteStore(folder: tmp.url, startWatcherImmediately: false, trash: { url in
            let destination = trash.url.appendingPathComponent(url.lastPathComponent)
            try FileManager.default.moveItem(at: url, to: destination)
            return destination
        }, persistFolder: { _ in })
        let n1 = try await store.create()
        let n2 = try await store.create()
        let delegate = AppDelegate(store: store)
        delegate.panelController.panelState.selectedNoteID = n1.id
        let countBefore = store.notes.count
        XCTAssertEqual(countBefore, 2, "Precondition: 2 notes created")

        delegate.deleteNote(nil)
        let state = delegate.panelController.panelState
        XCTAssertEqual(state.pendingDeleteID, n1.id)
        XCTAssertEqual(store.notes.count, countBefore)
        state.pendingDeleteID = nil
        await state.confirmDelete(n1.id, store: store)
        XCTAssertEqual(store.notes.count, countBefore, "A cancelled request cannot be confirmed later")

        delegate.deleteNote(nil)
        await state.confirmDelete(n2.id, store: store)
        XCTAssertEqual(store.notes.count, countBefore, "Only the displayed note may be deleted")
        await state.confirmDelete(n1.id, store: store)
        XCTAssertNil(state.pendingDeleteID)

        XCTAssertEqual(store.notes.count, countBefore - 1,
                       "MENU-04: deleteNote calls store.delete(id:) — count drops by 1")
        XCTAssertFalse(store.notes.contains(where: { $0.id == n1.id }),
                       "MENU-04: deleted note is gone from store.notes")
        XCTAssertEqual(delegate.panelController.panelState.selectedNoteID, n2.id,
                       "MENU-04: deleteNote reassigns panelState.selectedNoteID to the successor (NoteRowFormatting.successorID)")
        _ = tmp  // retain TempFolder
    }
}
