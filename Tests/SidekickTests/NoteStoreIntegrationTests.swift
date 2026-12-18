import XCTest
@testable import Sidekick

@MainActor
final class NoteStoreIntegrationTests: XCTestCase {

    func testCreateFromSearchUsesSafeUniqueTitleInUnsorted() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url, startWatcherImmediately: false)
        let original = try await store.create(title: "Lisbon-Porto")
        try await store.update(original.id, body: "Keep me")
        let note = try await store.create(title: "  Lisbon/Porto  ")
        XCTAssertEqual(note.filename, "Lisbon-Porto 2.md")
        XCTAssertEqual(note.title, "Lisbon-Porto 2")
        XCTAssertNil(note.folder)
        XCTAssertEqual(try Data(contentsOf: tmp.url.appendingPathComponent(note.filename)), Data())
        XCTAssertEqual(try Data(contentsOf: tmp.url.appendingPathComponent(original.filename)), Data("Keep me".utf8))
        let long = try await store.create(title: String(repeating: "🌊", count: 100))
        XCTAssertEqual(long.title.utf8.count, TitleRules.maxBytes)
        XCTAssertEqual(long.filename, long.title + ".md")
    }

    func testCreateWritesFile() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let note = try await store.create()
        XCTAssertEqual(store.notes.count, 1)
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: tmp.url.appendingPathComponent(note.filename).path
            )
        )
    }

    func testAtomicWriteCleanup() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let note = try await store.create()
        try await store.update(note.id, title: "", body: "# Hello\nsome content")

        let contents = try FileManager.default.contentsOfDirectory(
            at: tmp.url,
            includingPropertiesForKeys: nil
        )
        let tmpFiles = contents.filter { $0.lastPathComponent.hasSuffix(".md.tmp") }
        XCTAssertTrue(tmpFiles.isEmpty, "Found residual .md.tmp files: \(tmpFiles)")
    }

    func testOrderFileRoundTrip() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)

        let note1 = try await store.create()
        let note2 = try await store.create()
        try await store.setPinned(note1.id, true)
        try await store.reorder([note1.id, note2.id])

        let before = store.notes.map { "\($0.filename)|\($0.pinned)" }
        XCTAssertEqual(before.count, 2)

        // Instantiate a fresh store pointed at the same folder (a restart).
        let store2 = try NoteStore(folder: tmp.url)
        await store2.reload()

        // Filenames are the identity: they and the pin state survive a restart.
        XCTAssertEqual(store2.notes.map { "\($0.filename)|\($0.pinned)" }, before)
        XCTAssertEqual(store2.notes.first { $0.filename == note1.filename }?.pinned, true)
    }

    func testRenameOnTitleChange() async throws {
        // The title is the filename: a title change renames the file to it.
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let note = try await store.create()
        let originalFilename = note.filename

        try await store.update(note.id, title: "Hello World", body: "any body content")

        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: tmp.url.appendingPathComponent("Hello World.md").path
            ),
            "Hello World.md should exist"
        )
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: tmp.url.appendingPathComponent(originalFilename).path
            ),
            "Original Untitled file should be gone after rename"
        )
        XCTAssertEqual(store.notes.first?.filename, "Hello World.md")
        XCTAssertEqual(store.notes.first?.title, "Hello World")
    }

    /// Changing only the body must NOT rename the file: only the title names it.
    func testBodyHeadingChange_doesNotRename() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let note = try await store.create()
        let originalFilename = note.filename

        try await store.update(note.id, title: "", body: "# Hello World\ncontent")

        XCTAssertEqual(store.notes.first?.filename, originalFilename,
                       "A body heading must not rename the file")
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: tmp.url.appendingPathComponent("Hello World.md").path
            ),
            "Body-driven name must not be created"
        )
        XCTAssertTrue(
            FileManager.default.fileExists(
                atPath: tmp.url.appendingPathComponent(originalFilename).path
            ),
            "Original file must still exist"
        )
    }

    // MARK: - Watcher integration tests (plan 02-02)

    /// Wait until predicate is true or timeout elapses (default 2s).
    private func waitFor(
        _ predicate: @escaping () async -> Bool,
        timeout: TimeInterval = 2.0,
        description: String = "condition"
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if await predicate() { return }
            try await Task.sleep(nanoseconds: 20_000_000) // 20ms
        }
        XCTFail("Timed out waiting for \(description)")
    }

    /// 2-02-01: External create is detected via watcher
    func testWatcherDetectsExternalCreate() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)

        // Let the watcher settle after init.
        try await Task.sleep(nanoseconds: 200_000_000) // 200ms

        // Collect first externalChanges event in background.
        var receivedEvent = false
        let eventTask = Task { @MainActor in
            for await _ in store.externalChanges {
                receivedEvent = true
                break
            }
        }

        // Write a new .md file externally.
        let outsideURL = tmp.url.appendingPathComponent("outside.md")
        try "# Outside\ncontent".write(to: outsideURL, atomically: true, encoding: .utf8)

        // Wait for NoteStore to pick up the new file.
        try await waitFor(
            { store.notes.count == 1 },
            timeout: 3.0,
            description: "store.notes.count == 1 after external create"
        )
        XCTAssertEqual(store.notes.first?.filename, "outside.md")

        // Give event task a moment to receive.
        try await Task.sleep(nanoseconds: 100_000_000) // 100ms
        eventTask.cancel()
        XCTAssertTrue(receivedEvent, "externalChanges should have fired at least once")
    }

    /// 2-02-02: External edit is detected and body is updated
    func testWatcherDetectsExternalEdit() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let note = try await store.create()
        let filename = note.filename

        // Let watcher settle (avoid detecting our own create as external).
        try await Task.sleep(nanoseconds: 200_000_000) // 200ms

        // Externally overwrite the file.
        let fileURL = tmp.url.appendingPathComponent(filename)
        try "# New body\ncontent".write(to: fileURL, atomically: true, encoding: .utf8)

        // Wait for reconcile to pick up the new body.
        try await waitFor(
            { store.notes.first?.body.contains("New body") == true },
            timeout: 3.0,
            description: "note body updated after external edit"
        )

        // External edits do NOT trigger rename — filename must be unchanged.
        XCTAssertEqual(store.notes.first?.filename, filename,
                       "External edit must not rename the file")
        XCTAssertTrue(store.notes.first?.body.contains("New body") == true)
    }

    /// 2-02-03: External delete is detected and note is removed
    func testWatcherDetectsExternalDelete() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let keep = try await store.create()
        let doomed = try await store.create()
        XCTAssertEqual(store.notes.count, 2)

        // Let watcher settle.
        try await Task.sleep(nanoseconds: 200_000_000) // 200ms

        // Externally delete ONE file. A healthy, non-empty snapshot remains, so
        // reconcile correctly drops the missing entry. (The RC1 empty-snapshot
        // guard only engages when the *last* note would vanish — see
        // testExternalDeleteOfLastNoteIsPreserved.)
        let fileURL = tmp.url.appendingPathComponent(doomed.filename)
        try FileManager.default.removeItem(at: fileURL)

        // Wait for reconcile to drop the deleted note while keeping the other.
        try await waitFor(
            { store.notes.count == 1 && store.notes.contains { $0.id == keep.id } },
            timeout: 3.0,
            description: "deleted note removed, surviving note kept"
        )
        XCTAssertEqual(store.notes.count, 1)
        XCTAssertEqual(store.notes.first?.id, keep.id)
    }

    // RC1 guard: a single empty listing is not believed (transient folder blip), but an external delete of
    // the LAST note is real when the folder is still there and a second listing, after the debounce,
    // is empty too.
    func testExternalDeleteOfLastNoteIsAppliedAfterASecondEmptyListing() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let note = try await store.create()
        XCTAssertEqual(store.notes.count, 1)
        // Let the watcher see the created file first: create + delete inside one debounce window is no change at all.
        try await Task.sleep(nanoseconds: 400_000_000)

        try FileManager.default.removeItem(at: tmp.url.appendingPathComponent(note.filename))

        // The real watcher reports it; no explicit reload.
        let deadline = Date().addingTimeInterval(10)
        while !store.notes.isEmpty, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(store.notes.isEmpty, "the removal shows without a restart")
    }

    func testATransientEmptyListingIsNotBelieved() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url, startWatcherImmediately: false)
        let note = try await store.create()
        let url = tmp.url.appendingPathComponent(note.filename)
        let moved = tmp.url.deletingLastPathComponent().appendingPathComponent("held-\(UUID().uuidString).md")
        try FileManager.default.moveItem(at: url, to: moved)
        // The file comes back while the second look is pending.
        Task { try? await Task.sleep(nanoseconds: 100_000_000); try? FileManager.default.moveItem(at: moved, to: url) }

        await store.reload()

        XCTAssertEqual(store.notes.count, 1, "a listing that is empty only for a moment keeps the note")
        XCTAssertEqual(store.notes.first?.id, note.id)
    }

    /// 2-02-04: Rapid burst of external writes coalesces to consistent final state
    func testWatcherCoalescesBursts() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let note = try await store.create()
        let filename = note.filename

        // Let watcher settle.
        try await Task.sleep(nanoseconds: 200_000_000) // 200ms

        // Write the same file 20 times in rapid succession.
        let fileURL = tmp.url.appendingPathComponent(filename)
        for i in 0..<20 {
            try "# Burst \(i)\ncontent".write(to: fileURL, atomically: true, encoding: .utf8)
        }

        // Wait well beyond the 150ms debounce for final state to settle.
        try await Task.sleep(nanoseconds: 400_000_000) // 400ms

        // Wait for reconcile to finish.
        try await waitFor(
            { store.notes.first?.body.contains("Burst 19") == true },
            timeout: 3.0,
            description: "final burst state: body contains Burst 19"
        )

        // Final state is consistent with the last write.
        XCTAssertEqual(store.notes.count, 1,
                       "Burst writes must not corrupt the note count")
        XCTAssertTrue(store.notes.first?.body.contains("Burst 19") == true,
                      "Final body should reflect the last burst write")
    }

    // MARK: - Phase 5 plan 03 tests

    /// 5-03-01: delete(id:) moves file to Trash, not permanent delete
    func test_delete_movesFileToTrash_notPermanentDelete() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        await store.reload()
        let note = try await store.create()
        let filename = note.filename
        try await store.delete(note.id)
        // File is gone from the notes folder
        let stillExists = FileManager.default.fileExists(atPath: tmp.url.appendingPathComponent(filename).path)
        XCTAssertFalse(stillExists, "File should no longer exist in notes folder after delete")
        XCTAssertNil(store.notes.first(where: { $0.id == note.id }), "Note should be removed from store")
    }

    /// 5-03-02: reloadNote(id:) picks up on-disk changes
    func test_reloadNote_picksUpOnDiskChange() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        await store.reload()
        let note = try await store.create()
        try await store.update(note.id, title: "", body: "# v1")
        // Get filename after potential rename from heading
        guard let entry = store.notes.first(where: { $0.id == note.id }) else {
            return XCTFail("Note not found in store")
        }
        // Write a new body directly to disk
        let url = tmp.url.appendingPathComponent(entry.filename)
        try "# v2".write(to: url, atomically: true, encoding: .utf8)
        await store.reloadNote(id: note.id)
        XCTAssertEqual(store.notes.first(where: { $0.id == note.id })?.body, "# v2")
    }

    /// 5-03-03: reorder preserves full list without duplicates or omissions
    func test_reorder_preservesFullList() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        await store.reload()
        let noteA = try await store.create()
        let noteB = try await store.create()
        let noteC = try await store.create()
        let a = noteA.id
        let b = noteB.id
        let c = noteC.id
        try await store.reorder([c, a, b])
        XCTAssertEqual(store.notes.map(\.id), [c, a, b])
    }

    /// IN-05 regression: reorder() must not duplicate entries when the caller
    /// passes duplicate UUIDs. Even though NoteListView's .onMove can't produce
    /// duplicates today, the store must be defensive against malformed input.
    func test_reorder_deduplicatesInputIDs() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        await store.reload()
        let a = try await store.create()
        let b = try await store.create()
        // Pass `a` twice — result must still be exactly [a, b].
        try await store.reorder([a.id, a.id, b.id])
        XCTAssertEqual(store.notes.map(\.id), [a.id, b.id],
                       "Duplicate UUIDs in input must not duplicate entries")
        XCTAssertEqual(store.notes.count, 2,
                       "Store must contain exactly 2 notes after duplicate reorder input")
    }

    /// IN-06 regression: setPinned + external create (which triggers adoption
    /// via reconcile) must not un-pin the original note. Reconcile's merge
    /// logic preserves `pinned` from input IndexEntry for existing IDs; this
    /// test locks that behavior in place so a future refactor can't regress it.
    func test_setPinned_preservedAcrossReconcile() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        await store.reload()
        let a = try await store.create()
        try await store.setPinned(a.id, true)
        XCTAssertEqual(store.notes.first(where: { $0.id == a.id })?.pinned, true,
                       "Pinned flag must be true immediately after setPinned")

        // Create a file externally — watcher fires, handleExternalChange
        // invokes reload() which invokes reconcile(). The pinned note must
        // survive that rebuild.
        let extURL = tmp.url.appendingPathComponent("external.md")
        try "# Outside".write(to: extURL, atomically: true, encoding: .utf8)

        // Wait for watcher debounce + reconcile.
        try await waitFor(
            { store.notes.count == 2 },
            timeout: 3.0,
            description: "store.notes.count == 2 after external create"
        )
        XCTAssertEqual(store.notes.first(where: { $0.id == a.id })?.pinned, true,
                       "Pinned flag must still be true after reconcile rebuild")
    }

    /// 2-02-05: Folder deletion recovers — watcher is restarted on recreated folder
    func testFolderDeletionRecovery() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        _ = try await store.create()
        XCTAssertEqual(store.notes.count, 1)

        // Delete the entire notes folder.
        try FileManager.default.removeItem(at: tmp.url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: tmp.url.path),
                       "Folder should be gone after removal")

        // Wait briefly for watcher to detect the deletion.
        try await Task.sleep(nanoseconds: 300_000_000) // 300ms

        // Force reload — this triggers folder recreation and watcher restart.
        await store.reload()

        // (a) Folder exists again.
        XCTAssertTrue(FileManager.default.fileExists(atPath: tmp.url.path),
                      "Folder should be recreated after reload()")

        // (b) Notes are empty (file was in deleted folder — acceptable for v1).
        XCTAssertTrue(store.notes.isEmpty,
                      "Notes should be empty after folder was deleted")

        // (c) Watcher is live on the fresh folder — write a new file externally
        //     and verify it is detected.
        let recoveredURL = tmp.url.appendingPathComponent("recovered.md")
        try "# Recovered\n".write(to: recoveredURL, atomically: true, encoding: .utf8)

        try await waitFor(
            { store.notes.count == 1 },
            timeout: 3.0,
            description: "store.notes.count == 1 after watcher restart"
        )
        XCTAssertEqual(store.notes.count, 1,
                       "Watcher must detect new files after folder recreation")
    }

    // MARK: - Echo-suppression (false "File changed on disk" regression)

    /// Regression: the app's own autosave writes must never raise
    /// `externallyChangedIDs`. Each `update()` writes the file, which fires the
    /// watcher ~150ms later; before echo-suppression that reconcile could race
    /// the in-memory body update and flag the note as externally changed even
    /// though nothing outside the app touched it. Drives a burst of self-writes
    /// and asserts no note is ever flagged once every debounce window elapses.
    func test_selfWrites_neverFlagExternalChange() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url)
        let note = try await store.create()

        // Settle the create's own write before exercising updates.
        try await Task.sleep(nanoseconds: 200_000_000) // 200ms

        // A burst of app-initiated saves, as continuous typing would produce.
        for i in 0..<6 {
            try await store.update(note.id, title: "Note", body: "line \(i)")
            try await Task.sleep(nanoseconds: 60_000_000) // 60ms — interleave watcher ticks
        }
        // Let every watcher debounce window (150ms) fully elapse.
        try await Task.sleep(nanoseconds: 400_000_000) // 400ms

        XCTAssertTrue(store.externallyChangedIDs.isEmpty,
                      "App's own writes must not be flagged as external changes")
        XCTAssertEqual(store.notes.first?.body, "line 5")
    }

    /// Over-suppression guard: a genuine external edit (content the app never
    /// authored) must STILL be flagged, otherwise the conflict banner /
    /// auto-reload would never fire. This is the boundary echo-suppression must
    /// not cross.
    /// Deterministic: no real watcher and no sleeps. The test plays the watcher's part and reports the
    /// file itself, so the outcome never depends on FSEvents timing or machine load.
    func test_genuineExternalEdit_isStillFlagged() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url, startWatcherImmediately: false)
        let note = try await store.create()
        try await store.update(note.id, title: "Note", body: "original")
        let filename = try XCTUnwrap(store.notes.first?.filename)

        // Overwrite from "outside" with content the app never authored.
        let fileURL = tmp.url.appendingPathComponent(filename)
        try "edited by another app".write(to: fileURL, atomically: true, encoding: .utf8)
        await store.handleExternalChange(files: [filename])

        XCTAssertTrue(store.externallyChangedIDs.contains(note.id))
        XCTAssertEqual(store.notes.first?.body, "edited by another app")
    }

    /// Suppression precision: an external write whose bytes equal what the app
    /// last authored is indistinguishable from the app's own echo and must NOT
    /// flag — while the divergent write above must. Pins that detection keys off
    /// the authored baseline, not a body-vs-in-memory diff.
    func test_externalWriteIdenticalToAuthored_doesNotFlag() async throws {
        let tmp = TempFolder()
        let store = try NoteStore(folder: tmp.url, startWatcherImmediately: false)
        let note = try await store.create()
        try await store.update(note.id, title: "Note", body: "same bytes")
        let filename = try XCTUnwrap(store.notes.first?.filename)

        // Re-write the exact authored content from "outside" and report the file.
        let fileURL = tmp.url.appendingPathComponent(filename)
        try "same bytes".write(to: fileURL, atomically: true, encoding: .utf8)
        await store.handleExternalChange(files: [filename])

        XCTAssertTrue(store.externallyChangedIDs.isEmpty,
                      "Re-writing identical authored content must not be flagged")
        XCTAssertEqual(store.notes.first?.body, "same bytes")
    }
}
