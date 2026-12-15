import XCTest
@testable import Sidekick

/// Folders in the sidebar are real folders in the notes folder, one level deep. Every test makes its own folder; the
/// "Trash" is a second scratch folder.
@MainActor
final class FoldersTests: XCTestCase {

    private let folder = TempFolder()
    private let bin = TempFolder()

    private func makeStore(watcher: Bool = false) throws -> NoteStore {
        let binURL = bin.url
        return try NoteStore(folder: folder.url, startWatcherImmediately: watcher, trash: { url in
            let to = binURL.appendingPathComponent("\(UUID().uuidString)-\(url.lastPathComponent)")
            try FileManager.default.moveItem(at: url, to: to)
            return to
        }, persistFolder: { _ in })
    }

    private func write(_ path: String, _ text: String = "x\n") throws {
        let url = folder.url.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url, options: .atomic)   // as most apps save; a directory source sees no write in place
    }

    private func text(_ path: String) -> String? {
        try? String(contentsOf: folder.url.appendingPathComponent(path), encoding: .utf8)
    }

    private func exists(_ path: String) -> Bool { FileManager.default.fileExists(atPath: folder.url.appendingPathComponent(path).path) }

    private func id(_ path: String, _ store: NoteStore) throws -> UUID {
        try XCTUnwrap(store.notes.first { $0.filename == path }, "no note \(path) in \(store.notes.map(\.filename))").id
    }

    private func names(_ store: NoteStore) -> [String] { store.notes.map(\.filename) }

    private func waitFor(_ what: String, _ condition: () -> Bool) async throws {
        let deadline = Date().addingTimeInterval(10)
        while !condition(), Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
        XCTAssertTrue(condition(), "timed out waiting for \(what)")
    }

    // MARK: Reading

    func testFoldersOnDiskShowOneLevelDeep() async throws {
        try write("Top.md"); try write("Work/Plan.md", "plan\n"); try write("Work/Deep/Hidden.md"); try write(".obsidian/x.md")
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("Empty"), withIntermediateDirectories: true)
        let store = try makeStore()
        await store.reload()
        XCTAssertEqual(store.folders, ["Empty", "Work"])
        XCTAssertEqual(names(store), ["Work/Plan.md", "Top.md"], "a folder's notes stand before the notes at the top level")
        let plan = try XCTUnwrap(store.notes.first)
        XCTAssertEqual([plan.title, plan.folder, plan.body], ["Plan", "Work", "plan\n"])
    }

    func testSameTitleInTwoFoldersIsTwoNotes() async throws {
        try write("Plan.md", "top\n"); try write("Work/Plan.md", "work\n")
        let store = try makeStore()
        await store.reload()
        try await store.update(try id("Work/Plan.md", store), body: "changed\n")
        XCTAssertEqual(text("Plan.md"), "top\n")
        XCTAssertEqual(text("Work/Plan.md"), "changed\n")
    }

    func testOrderFileOfAnOlderVersionStillReads() throws {
        let order = try XCTUnwrap(OrderFile.decode(Data(#"{"order":["A.md"],"pinned":["A.md"],"version":2}"#.utf8)))
        XCTAssertNil(order.folders)
        let encoded = String(decoding: try order.encoded(), as: UTF8.self)
        XCTAssertFalse(encoded.contains("folders"), "without folders the file is the one 1.6.0 writes")
    }

    // MARK: Moving notes

    func testPlaceMovesTheFileAndKeepsIdOrderAndOpenNote() async throws {
        for n in ["A", "B", "C"] { try write("Work/\(n).md") }
        try write("Top.md", "top\n")
        let store = try makeStore()
        await store.reload()
        try await store.reorder([id("Work/A.md", store), id("Work/B.md", store), id("Work/C.md", store)])
        let top = try id("Top.md", store)
        let open = try XCTUnwrap(store.openNote(top))

        try await store.place(top, in: "Work", pinned: false, before: id("Work/B.md", store))

        XCTAssertEqual(names(store), ["Work/A.md", "Work/Top.md", "Work/B.md", "Work/C.md"])
        XCTAssertEqual(try id("Work/Top.md", store), top)
        XCTAssertFalse(exists("Top.md"))
        XCTAssertEqual(open.fileURL.path, folder.url.appendingPathComponent("Work/Top.md").path)
        open.content.reload(markdown: "top\n")
        _ = try await store.save(top, title: "Renamed", body: "more\n", baseline: Data("top\n".utf8))
        XCTAssertEqual(text("Work/Renamed.md"), "more\n", "a rename stays in the folder")

        let again = try makeStore()
        await again.reload()
        XCTAssertEqual(names(again), ["Work/A.md", "Work/Renamed.md", "Work/B.md", "Work/C.md"], "the order survives a restart")
    }

    func testPlaceNeverReplacesANoteWithTheSameTitle() async throws {
        try write("Plan.md", "top\n"); try write("Work/Plan.md", "work\n")
        let store = try makeStore()
        await store.reload()
        let top = try id("Plan.md", store)
        let open = try XCTUnwrap(store.openNote(top))
        try await store.place(top, in: "Work", pinned: false, before: nil)
        XCTAssertEqual(text("Work/Plan.md"), "work\n")
        XCTAssertEqual(text("Work/Plan 2.md"), "top\n")
        XCTAssertEqual(open.title, "Plan 2")
        XCTAssertFalse(open.isDirty)
    }

    func testUnsavedTextFollowsTheMove() async throws {
        try write("Top.md", "top\n"); try write("Work/A.md")
        let store = try makeStore()
        await store.reload()
        let top = try id("Top.md", store)
        let open = try XCTUnwrap(store.openNote(top))
        open.setTitle("Draft")
        try await store.place(top, in: "Work", pinned: false, before: nil)
        XCTAssertEqual(open.title, "Draft", "the title being typed stays")
        await open.commitTitle()
        XCTAssertEqual(text("Work/Draft.md"), "top\n")
        XCTAssertFalse(open.hasConflict)
    }

    func testAPinnedNoteStaysInItsFolderAndUnpinsIntoIt() async throws {
        try write("Work/A.md"); try write("Work/B.md"); try write("Top.md")
        let store = try makeStore()
        await store.reload()
        let b = try id("Work/B.md", store)
        try await store.setPinned(b, true)
        XCTAssertEqual(names(store), ["Work/B.md", "Work/A.md", "Top.md"])
        try await store.setPinned(b, false)
        XCTAssertEqual(Set(names(store).prefix(2)), ["Work/A.md", "Work/B.md"])
    }

    func testNewNoteInAFolderIsLastThereAndUndoneDeleteReturnsToIt() async throws {
        try write("Work/A.md"); try write("Top.md")
        let store = try makeStore()
        await store.reload()
        let note = try await store.create(in: "Work")
        XCTAssertEqual(names(store), ["Work/A.md", "Work/Untitled.md", "Top.md"])
        XCTAssertEqual(store.notes.map(\.order), [0, 1, 2])
        try await store.delete(note.id)
        XCTAssertFalse(exists("Work/Untitled.md"))
        _ = try await store.undoDelete()
        XCTAssertEqual(names(store), ["Work/A.md", "Work/Untitled.md", "Top.md"])
    }

    // MARK: Folder operations

    func testCreateRenameAndReorderFolders() async throws {
        try write("Work/A.md", "a\n")
        let store = try makeStore()
        await store.reload()
        let a = try id("Work/A.md", store)
        let made = try await store.createFolder()
        XCTAssertEqual(made, "New Folder")
        let second = try await store.createFolder()
        XCTAssertEqual(second, "New Folder 2")
        try await store.moveFolder(second, before: "Work")
        let renamed = try await store.renameFolder("Work", to: "Jobs/2026")
        XCTAssertEqual(renamed, "Jobs-2026")
        XCTAssertEqual(store.folders, ["New Folder 2", "Jobs-2026", "New Folder"])
        XCTAssertEqual(try id("Jobs-2026/A.md", store), a)
        XCTAssertEqual(text("Jobs-2026/A.md"), "a\n")
        let taken = try await store.renameFolder("New Folder", to: "Jobs-2026")
        XCTAssertEqual(taken, "Jobs-2026 2", "a rename never merges two folders")

        let again = try makeStore()
        await again.reload()
        XCTAssertEqual(again.folders, ["New Folder 2", "Jobs-2026", "Jobs-2026 2"])
    }

    func testRenameThatOnlyChangesLetterCase() async throws {
        try write("work/A.md")
        let store = try makeStore()
        await store.reload()
        let name = try await store.renameFolder("work", to: "Work")
        XCTAssertEqual(name, "Work")
        XCTAssertEqual(store.folders, ["Work"])
        XCTAssertEqual(names(store), ["Work/A.md"])
    }

    func testUndoDeleteAfterTheFolderWasRenamedOrDeleted() async throws {
        try write("Work/A.md", "a\n"); try write("Home/B.md", "b\n")
        let store = try makeStore()
        await store.reload()
        try await store.delete(id("Work/A.md", store))
        try await store.renameFolder("Work", to: "Jobs")
        _ = try await store.undoDelete()
        XCTAssertEqual(text("Jobs/A.md"), "a\n")
        try await store.delete(id("Home/B.md", store))
        try await store.deleteFolder("Home")
        _ = try await store.undoDelete()
        XCTAssertEqual(text("B.md"), "b\n", "its folder is gone, so it comes back at the top level")
    }

    func testDeleteFolderKeepsItsNotes() async throws {
        try write("Work/A.md", "a\n"); try write("Work/Plan.md", "work\n"); try write("Plan.md", "top\n")
        let store = try makeStore()
        await store.reload()
        let a = try id("Work/A.md", store)
        try await store.deleteFolder("Work")
        XCTAssertFalse(exists("Work"))
        XCTAssertEqual(store.folders, [])
        XCTAssertEqual(try id("A.md", store), a)
        XCTAssertEqual([text("A.md"), text("Plan.md"), text("Plan 2.md")], ["a\n", "top\n", "work\n"])
    }

    func testDeleteFolderWithOtherFilesChangesNothing() async throws {
        try write("Work/A.md"); try write("Work/photo.png"); try write("Home/Deep/B.md"); try write("Dots/C.md"); try write("Dots/.draft")
        let store = try makeStore()
        await store.reload()
        for name in ["Work", "Home", "Dots"] {
            do { try await store.deleteFolder(name); XCTFail("must not delete \(name)") } catch {
                XCTAssertEqual(error as? NoteStoreError, .folderHoldsOtherFiles)
            }
        }
        XCTAssertTrue(exists("Work/A.md") && exists("Work/photo.png") && exists("Home/Deep/B.md") && exists("Dots/C.md") && exists("Dots/.draft"))
        XCTAssertEqual(store.folders, ["Dots", "Home", "Work"])
    }

    func testDeleteFolderTakesOutANoteTheStoreHasNotSeenYet() async throws {
        try write("Work/A.md", "a\n"); try write("Work/.DS_Store")
        let store = try makeStore()
        await store.reload()
        try write("Work/Late.md", "late\n")
        try await store.deleteFolder("Work")
        XCTAssertEqual([text("A.md"), text("Late.md")], ["a\n", "late\n"])
        XCTAssertFalse(exists("Work"))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: bin.url.path), [], "nothing went to the Trash")
    }

    func testRemovingAFolderRefusesAFileWrittenAtTheLastMoment() async throws {
        try write("Work/Late.md", "late\n")
        let io = IOActor(folder: folder.url)
        do { try await io.removeEmptyFolder("Work"); XCTFail("must refuse") } catch {
            XCTAssertEqual(error as? NoteStoreError, .folderHoldsOtherFiles)
        }
        XCTAssertEqual(text("Work/Late.md"), "late\n")
    }

    func testUnsavedTextFollowsAFolderRenameAndDelete() async throws {
        try write("Work/A.md", "a\n")
        let store = try makeStore()
        await store.reload()
        let open = try XCTUnwrap(store.openNote(try id("Work/A.md", store), scheduler: ManualScheduler()))
        let host = NewEditorHost(note: open)
        host.type("one ")
        XCTAssertTrue(open.isDirty)
        try await store.renameFolder("Work", to: "Jobs")
        await open.flush()
        XCTAssertEqual(text("Jobs/A.md"), "one a\n")
        host.type("two ")
        XCTAssertTrue(open.isDirty)
        try await store.deleteFolder("Jobs")
        await open.flush()
        XCTAssertEqual(text("A.md"), "one two a\n")
        XCTAssertFalse(open.hasConflict)
        XCTAssertFalse(exists("Work") || exists("Jobs"))
    }

    // MARK: Other apps

    func testWatcherSeesChangesInsideFoldersAndNewFolders() async throws {
        try write("Work/A.md", "one\n")
        let store = try makeStore(watcher: true)
        await store.reload()
        try await Task.sleep(nanoseconds: 400_000_000)   // let the watcher open the folder
        try write("Work/A.md", "two\n")
        try await waitFor("an edit inside a folder") { store.notes.first?.body == "two\n" }
        try FileManager.default.createDirectory(at: folder.url.appendingPathComponent("Empty"), withIntermediateDirectories: false)
        try await waitFor("an empty new folder") { store.folders == ["Empty", "Work"] }
        try write("Empty/B.md", "b\n")
        try await waitFor("a note in the new folder") { names(store).contains("Empty/B.md") }
        try FileManager.default.moveItem(at: folder.url.appendingPathComponent("Work"), to: folder.url.appendingPathComponent("Jobs"))
        try await waitFor("a folder renamed in Finder") { names(store).contains("Jobs/A.md") && !store.folders.contains("Work") }
        try write("Jobs/A.md", "three\n")
        try await waitFor("an edit in the renamed folder") { store.notes.first { $0.filename == "Jobs/A.md" }?.body == "three\n" }
    }

    // MARK: Where a drop goes

    /// Dragging in the sidebar does nothing in an app bundle that does not declare the dragged type.
    func testBundleScriptsDeclareTheDragType() throws {
        let repo = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        for script in ["Scripts/make-app.sh", "Scripts/debug-harness/debug-launch.sh"] {
            let text = try String(contentsOf: repo.appendingPathComponent(script), encoding: .utf8)
            XCTAssertTrue(text.contains("UTExportedTypeDeclarations") && text.contains("<string>com.oguzoral.sidekick.sidebar-row</string>"), script)
        }
        XCTAssertEqual(SidebarItem.dragType.identifier, "com.oguzoral.sidekick.sidebar-row")
    }

    func testDropTargets() throws {
        func note(_ path: String, pinned: Bool = false) -> Note { Note(id: UUID(), filename: path, body: "", pinned: pinned, order: 0) }
        let p = note("Work/P.md", pinned: true), w1 = note("Work/1.md"), w2 = note("Work/2.md"), a = note("A.md"), b = note("B.md")
        let notes = [p, w1, w2, a, b], folders = ["Work", "Home"]
        func drop(_ item: SidebarItem, _ row: SidebarRow, lower: Bool = false) -> SidebarDrop? {
            SidebarDrop.resolve(item, on: row, lowerHalf: lower, notes: notes, folders: folders)?.drop
        }
        XCTAssertEqual(drop(.note(a.id), .note(w2.id)), .note(a.id, folder: "Work", pinned: false, before: w2.id))
        XCTAssertEqual(drop(.note(a.id), .note(w1.id), lower: true), .note(a.id, folder: "Work", pinned: false, before: w2.id))
        XCTAssertEqual(drop(.note(a.id), .note(w2.id), lower: true), .note(a.id, folder: "Work", pinned: false, before: nil))
        XCTAssertEqual(drop(.note(w2.id), .note(w1.id), lower: true), .note(w2.id, folder: "Work", pinned: false, before: nil),
                       "the note after the row is the dragged one itself")
        XCTAssertEqual(drop(.note(a.id), .folder("Home")), .note(a.id, folder: "Home", pinned: false, before: nil))
        XCTAssertEqual(drop(.note(w1.id), .notesHeading), .note(w1.id, folder: nil, pinned: false, before: a.id))
        XCTAssertEqual(drop(.note(a.id), .note(p.id)), .note(a.id, folder: nil, pinned: true, before: p.id), "pinned, not moved")
        XCTAssertEqual(drop(.note(w1.id), .pinnedHeading), .note(w1.id, folder: "Work", pinned: true, before: p.id))
        XCTAssertEqual(drop(.note(p.id), .note(b.id)), .note(p.id, folder: nil, pinned: false, before: b.id))
        XCTAssertEqual(drop(.folder("Home"), .folder("Work")), .folder("Home", before: "Work"))
        XCTAssertEqual(drop(.folder("Work"), .folder("Home"), lower: true), .folder("Work", before: nil))
        XCTAssertNil(drop(.folder("Work"), .note(a.id)))
        XCTAssertNil(drop(.note(a.id), .note(a.id)))
    }
}
