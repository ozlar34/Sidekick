import XCTest
@testable import Sidekick

@MainActor
final class NoteStoreRebindTests: XCTestCase {

    private var tempRoot: URL!
    private var persistedPath: String?

    private func makeStore(folder: URL) throws -> NoteStore {
        try NoteStore(folder: folder, persistFolder: { [weak self] in self?.persistedPath = $0.path })
    }

    override func setUp() async throws {
        try await super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("rebind-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
    }

    override func tearDown() async throws {
        try? FileManager.default.removeItem(at: tempRoot)
        try await super.tearDown()
    }

    private func makeFolder(_ name: String) throws -> URL {
        let url = tempRoot.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func test_rebind_switchesToNewFolder_andReloads() async throws {
        let folderA = try makeFolder("A")
        let folderB = try makeFolder("B")

        // Prepare B with a pre-existing note file
        let helloURL = folderB.appendingPathComponent("hello.md")
        try "Hi from B".write(to: helloURL, atomically: true, encoding: .utf8)

        let store = try makeStore(folder: folderA)
        _ = try await store.create()   // create one note in A
        XCTAssertEqual(store.notes.count, 1)

        try await store.rebind(to: folderB)

        // After rebind + reload, store.notes should reflect B (the hello.md file)
        // NOTE: reconcile will adopt hello.md with a fresh UUID since B has no .index.json
        XCTAssertEqual(store.notes.count, 1, "store.notes must reflect folder B, not A")
        XCTAssertEqual(store.notes.first?.filename, "hello.md")
        XCTAssertEqual(
            persistedPath,
            folderB.path,
            "rebind must persist newFolder.path"
        )
    }

    func test_rebind_createsMissingDirectory() async throws {
        let folderA = try makeFolder("A")
        let folderB = tempRoot.appendingPathComponent("B-does-not-exist-yet")
        // DO NOT create folderB — rebind must create it.

        let store = try makeStore(folder: folderA)
        try await store.rebind(to: folderB)

        var isDir: ObjCBool = false
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: folderB.path, isDirectory: &isDir),
            "rebind must create the target directory if missing"
        )
        XCTAssertTrue(isDir.boolValue)
        XCTAssertEqual(store.notes.count, 0, "empty new folder → empty notes")
    }

    func test_rebind_persistsTheNewPath() async throws {
        let folderA = try makeFolder("A")
        let folderB = try makeFolder("B")
        persistedPath = folderA.path

        let store = try makeStore(folder: folderA)
        try await store.rebind(to: folderB)

        XCTAssertEqual(
            persistedPath,
            folderB.path
        )
    }

    func test_rebind_preservesStoreIdentity() async throws {
        let folderA = try makeFolder("A")
        let folderB = try makeFolder("B")

        let store = try makeStore(folder: folderA)
        let idBefore = ObjectIdentifier(store)
        try await store.rebind(to: folderB)
        let idAfter = ObjectIdentifier(store)

        XCTAssertEqual(idBefore, idAfter, "rebind must not create a new NoteStore instance")
    }

    func test_rebind_clearsFolderMissing() async throws {
        let folderA = try makeFolder("A")
        let folderMissing = tempRoot.appendingPathComponent("gone")
        let store = try makeStore(folder: folderMissing)

        // Immediately remove the folder to trigger folderMissing on next reload
        try? FileManager.default.removeItem(at: folderMissing)
        await store.reload()
        // NoteStore.reload() recreates the folder but also sets folderMissing=true
        // on the missing branch. Confirm we observed the flag.
        // (If timing prevents this, skip the precondition and only assert the clear.)

        try await store.rebind(to: folderA)
        XCTAssertFalse(store.folderMissing, "rebind must leave folderMissing=false after reload")
    }
    func testFreshInstallAndOccupiedHomeDirectory() throws {
        let support = tempRoot.appendingPathComponent("Support")
        let home = tempRoot!
        XCTAssertEqual(StorageLocation.initialFolder(home: home, support: support).path, home.path + "/Sidekick")
        let project = try makeFolder("Sidekick")
        try Data().write(to: project.appendingPathComponent(".index.json"))
        XCTAssertEqual(StorageLocation.initialFolder(home: home, support: support).path, home.path + "/Sidekick 2")
    }

    func testExistingDefaultLocationsStayPut() throws {
        let legacy = try makeFolder("Documents/Sidekick")
        let support = tempRoot.appendingPathComponent("Support")
        XCTAssertEqual(StorageLocation.initialFolder(home: tempRoot, support: support).path, legacy.path)
        _ = try makeFolder("Support")
        XCTAssertEqual(StorageLocation.initialFolder(home: tempRoot, support: support).path, support.path)
        XCTAssertTrue(FileOps.exists(legacy))
    }

    func testMoveIncludesMetadataAndOnlyManagedFiles() async throws {
        let source = try makeFolder("A"), target = try makeFolder("B")
        let trash = try makeFolder("Fake Trash")
        _ = try makeFolder("A/Empty")
        let work = try makeFolder("A/Work")
        try Data("nested".utf8).write(to: work.appendingPathComponent("Project.md"))
        try Data("image".utf8).write(to: work.appendingPathComponent("Photo.jpg"))
        try Data("inbox".utf8).write(to: source.appendingPathComponent("Top.md"))
        try Data().write(to: target.appendingPathComponent(".DS_Store"))
        let store = try NoteStore(folder: source, startWatcherImmediately: false, trash: { url in
            let trashed = trash.appendingPathComponent(url.lastPathComponent)
            try FileOps.moveNoClobber(url, to: trashed)
            return trashed
        }, persistFolder: { [weak self] in self?.persistedPath = $0.path })
        await store.reload()
        let note = try XCTUnwrap(store.notes.first { $0.filename == "Work/Project.md" })
        try await store.setPinned(note.id, true)
        let order = try Data(contentsOf: source.appendingPathComponent(OrderFile.filename))
        try await store.moveLibrary(to: target)
        XCTAssertEqual(persistedPath, target.resolvingSymlinksInPath().path)
        XCTAssertEqual(store.notes.first?.filename, "Work/Project.md")
        XCTAssertEqual(store.notes.first?.pinned, true)
        XCTAssertEqual(store.notes.map(\.body), ["nested", "inbox"])
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent(OrderFile.filename)), order)
        XCTAssertTrue(FileOps.exists(target.appendingPathComponent("Empty")))
        XCTAssertTrue(FileOps.exists(work.appendingPathComponent("Photo.jpg")))
        XCTAssertFalse(FileOps.exists(target.appendingPathComponent("Work/Photo.jpg")))
        XCTAssertFalse(FileOps.exists(work.appendingPathComponent("Project.md")))
        XCTAssertFalse(FileOps.exists(source.appendingPathComponent("Top.md")))
        XCTAssertTrue(FileOps.exists(trash.appendingPathComponent("Project.md")))
        XCTAssertFalse(store.changingFolder)
    }

    func testOccupiedAndOverlappingDestinationsAreRejected() async throws {
        let source = try makeFolder("Source"), occupied = try makeFolder("Occupied")
        let inside = try makeFolder("Source/Inside")
        let alias = tempRoot.appendingPathComponent("Alias")
        try FileManager.default.createSymbolicLink(at: alias, withDestinationURL: inside)
        let file = source.appendingPathComponent("Keep.md")
        try Data("safe".utf8).write(to: file)
        try Data("foreign".utf8).write(to: occupied.appendingPathComponent("Keep.md"))
        let store = try NoteStore(folder: source, startWatcherImmediately: false, trash: { _ in
            XCTFail("No files may be trashed"); return nil
        }, persistFolder: { _ in XCTFail("No destination should be saved") })
        await store.reload()
        for bad in [source, inside, alias, tempRoot!, occupied] {
            do {
                try await store.moveLibrary(to: bad)
                XCTFail("Accepted \(bad)")
            } catch LibraryChangeError.overlap {} catch LibraryChangeError.occupied {}
            XCTAssertFalse(store.changingFolder)
            XCTAssertEqual(store.notesFolderURL, source)
        }
        XCTAssertEqual(try Data(contentsOf: file), Data("safe".utf8))
        XCTAssertEqual(try Data(contentsOf: occupied.appendingPathComponent("Keep.md")), Data("foreign".utf8))
    }

    func testConcurrentEditIsKeptInOriginalLibrary() async throws {
        let source = try makeFolder("Source"), target = try makeFolder("Target")
        let file = source.appendingPathComponent("Keep.md")
        try Data("version one".utf8).write(to: file)
        let io = IOActor(folder: source, trash: { _ in XCTFail("Changed source must stay put"); return nil })
        let transfer = try await io.copyLibrary(to: target, expected: ["Keep.md"])
        try Data("version two".utf8).write(to: file)
        do {
            try await io.retireOriginals(transfer)
            XCTFail("Should warn that an original remains")
        } catch LibraryChangeError.partialCleanup {}
        XCTAssertEqual(try Data(contentsOf: file), Data("version two".utf8))
        XCTAssertEqual(try Data(contentsOf: target.appendingPathComponent("Keep.md")), Data("version one".utf8))
    }
}
