/// @MainActor orchestrator for the notes folder. Files are the only truth: a note is a `.md` file,
/// its identity is its path in the notes folder and its title is the file's name without ".md". A folder of notes is a
/// real folder, one level deep (`folders`). Pins and manual order
/// live in the order file (`OrderFile`), which nothing else depends on. Exposes observable `notes`
/// + `externalChanges`. All disk I/O delegated to `IOActor`.
import Foundation
import Combine

@MainActor
final class NoteStore: ObservableObject {

    // MARK: - Public API

    @Published private(set) var notes: [Note] = []
    /// The folders in the notes folder, in display order. `notes` lists pinned notes, then each folder's, then the rest.
    @Published private(set) var folders: [String] = []
    @Published private(set) var folderMissing: Bool = false
    @Published private(set) var externallyChangedIDs: Set<UUID> = []
    let externalChanges: AsyncStream<ChangeEvent>

    /// Open notes of this session, by note id. A note's undo history lives as long as its entry.
    private var openNotes: [UUID: OpenNote] = [:]

    /// Notes whose last save failed for a reason other than a conflict (disk error, note unknown to the
    /// store), until a save of that note succeeds. The pane shows the retry message while this is not
    /// empty, so a failure of a note that is no longer shown is still reported.
    @Published private(set) var failedSaveIDs: Set<UUID> = []
    /// The note deleted last, until it is brought back or another delete takes its place (see `undoDelete()`).
    @Published private(set) var lastDeleted: DeletedNote?

    @Published private(set) var changingFolder = false
    private var folder: URL
    /// The folder the store is bound to.
    var notesFolderURL: URL { folder }
    private let persistFolder: (URL) -> Void
    private let trash: (@Sendable (URL) throws -> URL?)?
    private var io: IOActor
    /// Session ids by filename. Nothing on disk holds an id: a file the store has not seen gets a new
    /// one, and a rename made by the store carries the id over.
    private var idsByName: [String: UUID] = [:]
    /// The folder whose one-time migration has been looked at (or attempted) in this session.
    private var migratedFolder: URL?
    /// Set when the one-time migration failed; the folder is then used as it is and tried again next launch.
    @Published private(set) var migrationError: String?
    @Published private(set) var migrationFailure: MigrationFailure?
    /// One line for the editor pane while the last migration attempt failed; nil otherwise.
    var migrationNotice: String? { migrationFailure?.noticeText }
    private var watcher: FolderWatcher
    private var watcherTask: Task<Void, Never>?
    private var changesContinuation: AsyncStream<ChangeEvent>.Continuation!

    /// Echo-suppression baseline: the body the app itself last authored to disk
    /// per note id. `handleExternalChange` flags a note as externally changed
    /// only when its on-disk body diverges from this value — so the app's own
    /// writes (and the watcher events they fire ~150ms later) never raise a
    /// false "File changed on disk" banner. Comparing against the live in-memory
    /// `notes[i].body` instead raced with in-flight self-writes, which is what
    /// produced the spurious banner. Seeded from disk on first load, updated on
    /// every app write (create/update/reloadNote), pruned on delete.
    private var lastAuthoredBodyByID: [UUID: String] = [:]

    /// Designated initializer.
    /// - Parameters:
    ///   - folder: URL of the notes directory (created if absent).
    ///   - startWatcherImmediately: Pass `false` to skip FSEvent watcher
    ///     spin-up. Production callers always use the default `true`.
    ///     DEBUG preview fixtures pass `false`.
    init(folder: URL, startWatcherImmediately: Bool = true,
         trash: (@Sendable (URL) throws -> URL?)? = nil,
         persistFolder: ((URL) -> Void)? = nil) throws {
        try FileManager.default.createDirectory(
            at: folder,
            withIntermediateDirectories: true,
            attributes: nil
        )
        self.folder = folder
        self.trash = trash
        self.persistFolder = persistFolder ?? { Defaults.store.set($0.path, forKey: Defaults.notesFolder) }
        self.io = IOActor(folder: folder, trash: trash)
        self.watcher = FolderWatcher(url: folder)

        var cont: AsyncStream<ChangeEvent>.Continuation!
        self.externalChanges = AsyncStream { cont = $0 }
        self.changesContinuation = cont

        // No background reload on init — callers drive reconciliation via
        // explicit `await store.reload()`. Fire-and-forget Task would race
        // with create/update calls in tests and production alike.
        if startWatcherImmediately {
            startWatcher()
        }
    }

    /// DEBUG-only convenience initializer for preview fixtures.
    /// Accepts pre-seeded notes and bypasses `startWatcher()` to avoid
    /// disk I/O during Canvas preview rendering.
    /// Production code continues to use `init(folder:)` exclusively.
    #if DEBUG
    internal convenience init(folder: URL, seededNotes: [Note]) throws {
        // Pass startWatcherImmediately: false so no FSEvent watcher is
        // created — previews do not need to observe disk changes, and
        // watcher spin-up causes spurious FSEvent activity in Xcode Canvas.
        try self.init(folder: folder, startWatcherImmediately: false)
        self.notes = seededNotes
    }
    #endif

    deinit {
        watcherTask?.cancel()
        watcher.stop()
        changesContinuation?.finish()
    }

    // A blank library can accept typing immediately. The first conditional save
    // claims a unique file, keeping this buffer, its selection and its undo stack.
    private(set) var draft = Note(id: UUID(), filename: "Untitled.md", title: "Untitled", body: "", pinned: false, order: 0)

    private func materializeDraft(_ id: UUID, title: String, body: String) async throws -> String {
        try await serialized {
            guard self.draft.id == id else { throw NoteStoreError.unknownNote }
            let name = try await self.io.createNote(base: title)
            self.idsByName[name] = id
            self.openNotes[id]?.fileURL = self.folder.appendingPathComponent(name)
            self.draft = Note(id: UUID(), filename: "Untitled.md", title: "Untitled", body: "", pinned: false, order: 0)
            self.notes.append(Note(id: id, filename: name, title: Self.title(of: name), body: "", pinned: false,
                                   order: self.notes.count, modified: Date()))
            return try await self.updateImpl(id, title: nil, body: body, baseline: Data())
        }
    }

    // MARK: - Open notes (new editor)

    /// The open note for `id`, created on first use from the file on disk. Saves go through `update`.
    func openNote(_ id: UUID, scheduler: SaveScheduling? = nil) -> OpenNote? {
        if let existing = openNotes[id] { return existing }
        guard let note = notes.first(where: { $0.id == id }) ?? (draft.id == id ? draft : nil) else { return nil }
        let open = OpenNote(id: id, title: note.title, fileURL: folder.appendingPathComponent(note.filename),
                            scheduler: scheduler, draft: id == draft.id) { [weak self] title, body, baseline in
            guard let self else { throw NoteStoreError.unknownNote }
            do {
                let resolved: String
                if id == self.draft.id {
                    resolved = try await self.materializeDraft(id, title: title, body: body)
                } else {
                    resolved = try await self.save(id, title: title, body: body, baseline: baseline)
                }
                self.failedSaveIDs.remove(id)
                return resolved
            } catch NoteStoreError.conflict {
                throw NoteStoreError.conflict          // the conflict banner reports it, not the retry message
            } catch {
                self.failedSaveIDs.insert(id)
                throw error
            }
        }
        openNotes[id] = open
        return open
    }

    /// Include pending edits without opening files or forcing a save just to preview a result.
    var searchableNotes: [Note] {
        var snapshot = notes
        for open in openNotes.values where open.isDirty {
            guard let index = snapshot.firstIndex(where: { $0.id == open.id }) else { continue }
            snapshot[index].body = open.markdown
            snapshot[index].title = open.title
        }
        return snapshot
    }

    /// Writes every pending save now: note switch, panel dismiss, quit.
    func flushOpenNotes() async {
        for open in Array(openNotes.values) { await open.flush() }
    }

    /// A flush can leave edits in memory after a conflict or a failed write.
    /// Include background notes and drafts, even if they have no row on disk.
    func prepareToQuit() async -> [OpenNote] {
        await flushOpenNotes()
        await finishPendingOperations()
        return openNotes.values.filter(\.isDirty).sorted { $0.title < $1.title }
    }

    /// Retries every note whose last save failed.
    func retryFailedSaves() async {
        for id in failedSaveIDs {
            if let open = openNotes[id] { await open.retrySave() } else { failedSaveIDs.remove(id) }
        }
    }

    // MARK: - Serial queue

    /// Tail of the queue of folder operations. Each operation waits for the one before it, so list,
    /// create, rename, delete, pin, reorder, save and reconcile never interleave at their `await`s.
    /// An operation must not call another gated operation (it would wait for itself): gated methods
    /// are thin wrappers around `...Impl` bodies that only call `Impl` bodies.
    private var queueTail: Task<Void, Never>?

    private func serialized<T>(_ operation: @escaping @MainActor () async throws -> T) async throws -> T {
        let previous = queueTail
        let run = Task { @MainActor () async -> Result<T, Error> in
            await previous?.value
            await self.ensureMigrated()
            do { return .success(try await operation()) } catch { return .failure(error) }
        }
        queueTail = Task { _ = await run.value }
        return try await run.value.get()
    }

    /// A note removed by another app no longer has a row to reopen for review.
    func needsRecoveryCopy(_ open: OpenNote) -> Bool {
        openNotes[open.id] === open && open.isDirty && open.id != draft.id && !notes.contains { $0.id == open.id }
    }

    /// Keep a separate copy of the exact local draft. Leave the conflicting
    /// disk version alone. If typing continues during the save, keep the banner.
    func saveConflictCopy(_ open: OpenNote) async throws -> UUID? {
        try await serialized {
            let missing = self.needsRecoveryCopy(open)
            let original = self.notes.first(where: { $0.id == open.id })
            guard self.openNotes[open.id] === open, missing || (open.hasConflict && original != nil) else { return nil }
            let text = open.markdown, title = open.title
            let name = try await self.io.createNote(base: title + " copy", in: original?.folder)
            _ = try await self.io.save(Data(text.utf8), filename: name, wantedBase: nil, baseline: Data())
            await self.applyDisk()
            guard let copy = self.notes.first(where: { $0.filename == name }),
                  open.markdown == text, open.title == title else { return nil }
            if missing {
                self.openNotes[open.id] = nil
                self.failedSaveIDs.remove(open.id)
            } else {
                guard open.hasConflict else { return nil }
                open.reload()
            }
            return copy.id
        }
    }

    /// Makes an empty note, last in `subfolder` (nil: last at the top level).
    func create(in subfolder: String? = nil, title: String = TitleRules.untitled) async throws -> Note {
        try await serialized { try await self.createImpl(in: subfolder, title: title) }
    }

    private func createImpl(in subfolder: String?, title: String) async throws -> Note {
        // The name is claimed on disk (exclusive create), so no file made by another tool is replaced.
        let filename = try await io.createNote(base: title, in: subfolder)
        let id = UUID()
        idsByName[filename] = id
        let stamp = await io.mtime(filename: filename)
        let note = Note(id: id, filename: filename, title: Self.title(of: filename), body: "", pinned: false,
                        order: notes.count, modified: stamp ?? Date(), createdAt: FileOps.creationDate(folder.appendingPathComponent(filename)) ?? Date())
        notes = OrderFile.grouped(notes + [note], folders: folders, filename: \.filename, pinned: \.pinned)
        for i in notes.indices { notes[i].order = i }
        lastAuthoredBodyByID[id] = ""
        // The new note goes last. The order file only records order; losing this write loses nothing else.
        if var arranged = await arrangement() {
            arranged.removeAll { $0.filename == filename }
            arranged.append(.init(filename: filename, pinned: false))
            await saveOrderBestEffort(arranged)
        }
        return note
    }

    /// Unconditional save of title and body: no disk baseline is checked, a note whose file is gone is written
    /// again. The app saves through `save(_:title:body:baseline:)`; this one serves tests and tools.
    func update(_ id: UUID, title: String, body: String) async throws {
        try await serialized { _ = try await self.updateImpl(id, title: title, body: body, baseline: nil) }
    }

    /// Unconditional body save that keeps the note's name.
    func update(_ id: UUID, body: String) async throws {
        try await serialized { _ = try await self.updateImpl(id, title: nil, body: body, baseline: nil) }
    }

    /// Conditional save: `baseline` is the exact bytes the caller last read from or wrote to the file.
    /// When the file's bytes differ (or the file is gone) nothing is written, nothing is renamed and
    /// `.conflict` is thrown. A note the store does not know throws `.unknownNote`.
    /// Returns the note's title afterwards: the requested one, or with a number suffix when that name was taken.
    @discardableResult
    func save(_ id: UUID, title: String, body: String, baseline: Data) async throws -> String {
        try await serialized { try await self.updateImpl(id, title: title, body: body, baseline: baseline) }
    }

    private func updateImpl(_ id: UUID, title: String?, body: String, baseline: Data?) async throws -> String {
        guard let noteIdx = notes.firstIndex(where: { $0.id == id }) else { throw NoteStoreError.unknownNote }
        let oldName = notes[noteIdx].filename

        // A title that is already the note's name renames nothing; any other title renames the file once,
        // here, with the collision check made against the disk.
        let wantedBase = title.map { TitleRules.fileBase(forTitle: $0) }
        let rename = title != nil && title != notes[noteIdx].title && wantedBase != notes[noteIdx].title
        let newName = try await io.save(Data(body.utf8), filename: oldName, wantedBase: rename ? wantedBase : nil, baseline: baseline)

        // Every operation is serial, so the watcher event this write triggers is handled after this
        // point and sees the authored baseline.
        lastAuthoredBodyByID[id] = body
        if newName != oldName {
            idsByName[oldName] = nil
            idsByName[newName] = id
            await renameInOrderFile { $0 == oldName ? newName : $0 }
        }
        let resolved = Self.title(of: newName)
        openNotes[id]?.fileURL = folder.appendingPathComponent(newName)
        if let i = notes.firstIndex(where: { $0.id == id }) {
            notes[i].title = resolved
            notes[i].body = body
            notes[i].filename = newName
            notes[i].modified = Date()
        }
        return resolved
    }

    func delete(_ id: UUID) async throws {
        // Undo restores the file from the Trash, so include even the last debounced edit.
        if let open = openNotes[id], open.isDirty {
            await open.flush()
            guard !open.isDirty else { throw NoteStoreError.conflict }
        }
        try await serialized { try await self.deleteImpl(id) }
    }

    private func deleteImpl(_ id: UUID) async throws {
        guard let position = notes.firstIndex(where: { $0.id == id }) else { return }
        let note = notes[position]
        let trashed = try await io.trashNote(filename: note.filename)
        lastDeleted = trashed.map {
            DeletedNote(id: id, title: note.title, filename: note.filename, trashedURL: $0, pinned: note.pinned, position: position)
        }
        if var arranged = await arrangement() {
            arranged.removeAll { $0.filename == note.filename }
            await saveOrderBestEffort(arranged)
        }
        idsByName[note.filename] = nil
        notes.removeAll { $0.id == id }
        openNotes[id] = nil
        failedSaveIDs.remove(id)
        lastAuthoredBodyByID[id] = nil
        for i in notes.indices { notes[i].order = i }
    }

    /// Brings the last deleted note back from the Trash, with its id, its pin and its place in the list, and
    /// returns its id. Nil when there is nothing to undo. Throws when the file is no longer in the Trash; the
    /// delete then cannot be undone any more.
    func undoDelete() async throws -> UUID? {
        try await serialized { try await self.undoDeleteImpl() }
    }

    private func undoDeleteImpl() async throws -> UUID? {
        guard let deleted = lastDeleted else { return nil }
        let name = try await io.restoreNote(from: deleted.trashedURL, filename: deleted.filename)
        lastDeleted = nil
        idsByName[name] = deleted.id
        if var arranged = await arrangement() {
            arranged.removeAll { $0.filename == name }
            arranged.insert(.init(filename: name, pinned: deleted.pinned), at: min(deleted.position, arranged.count))
            await saveOrderBestEffort(arranged)
        }
        await applyDisk()
        return deleted.id
    }

    func reloadNote(id: UUID) async {
        _ = try? await serialized { await self.reloadNoteImpl(id: id) }
    }

    private func reloadNoteImpl(id: UUID) async {
        guard let note = notes.first(where: { $0.id == id }) else { return }
        do {
            let body = try await io.readNote(filename: note.filename)
            let modified = await io.mtime(filename: note.filename)
            if let idx = notes.firstIndex(where: { $0.id == id }) {
                notes[idx].body = body
                notes[idx].modified = modified
            }
            // Adopting on-disk content as the new authored baseline: after an
            // explicit reload the app "owns" this body, so it must not re-flag.
            lastAuthoredBodyByID[id] = body
        } catch {
            // Preserve in-memory body on read failure so the next auto-save
            // does not overwrite on-disk content with an empty string.
            NSLog("[Sidekick] reloadNote failed for \(note.filename): \(error.localizedDescription)")
        }
    }

    func setPinned(_ id: UUID, _ pinned: Bool) async throws {
        try await serialized { try await self.setPinnedImpl(id, pinned) }
    }

    private func setPinnedImpl(_ id: UUID, _ pinned: Bool) async throws {
        guard let note = notes.first(where: { $0.id == id }), var arranged = await arrangement() else { return }
        guard let i = arranged.firstIndex(where: { $0.filename == note.filename }) else { return }
        arranged[i] = .init(filename: note.filename, pinned: pinned)
        try await saveOrder(arranged.filter(\.pinned) + arranged.filter { !$0.pinned })
        await applyDisk()
    }

    func reorder(_ ids: [UUID]) async throws {
        try await serialized { try await self.reorderImpl(ids) }
    }

    private func reorderImpl(_ ids: [UUID]) async throws {
        guard let arranged = await arrangement() else { return }
        // Names in the order given; duplicates and unknown ids are dropped, the rest keep their place at the end.
        var seen: Set<String> = []
        var names: [String] = []
        for id in ids {
            if let name = notes.first(where: { $0.id == id })?.filename, seen.insert(name).inserted { names.append(name) }
        }
        let pinnedNames = Set(arranged.filter(\.pinned).map(\.filename))
        let known = Set(arranged.map(\.filename))
        let ordered = names.filter { known.contains($0) } + arranged.map(\.filename).filter { !seen.contains($0) }
        try await saveOrder(ordered.map { .init(filename: $0, pinned: pinnedNames.contains($0)) })
        await applyDisk()
    }

    // MARK: - Folders

    /// Puts a note where the user dropped it: into `subfolder` (nil: the top level), pinned or not, before the note
    /// `next`, or last in its group when `next` is nil. The file moves only when the folder changes.
    func place(_ id: UUID, in subfolder: String?, pinned: Bool, before next: UUID?) async throws {
        try await serialized { try await self.placeImpl(id, in: subfolder, pinned: pinned, before: next) }
    }

    private func placeImpl(_ id: UUID, in subfolder: String?, pinned: Bool, before next: UUID?) async throws {
        guard id != next, notes.contains(where: { $0.id == id }) else { return }
        let name = try await moveImpl(id, to: subfolder)
        guard var arranged = await arrangement() else { return }
        arranged.removeAll { $0.filename == name }
        let nextName = notes.first { $0.id == next }?.filename
        let position = arranged.firstIndex { $0.filename == nextName } ?? arranged.count
        arranged.insert(.init(filename: name, pinned: pinned), at: position)
        do { try await saveOrder(arranged) } catch {
            await applyDisk()   // the file may have moved: show it where it is
            throw error
        }
        await applyDisk()
    }

    /// Moves the note's file into `subfolder` and carries its id, open note and place in the order file over.
    /// Returns its filename.
    private func moveImpl(_ id: UUID, to subfolder: String?) async throws -> String {
        guard let i = notes.firstIndex(where: { $0.id == id }) else { throw NoteStoreError.unknownNote }
        let old = notes[i].filename
        guard NotePath.folder(of: old) != subfolder else { return old }
        let new = try await io.moveNote(filename: old, to: subfolder)
        adopt([(id, old, new)])
        await renameInOrderFile { $0 == old ? new : $0 }
        return new
    }

    /// Files that moved on disk keep their ids, and their open notes save to the new place.
    private func adopt(_ moves: [(id: UUID, old: String, new: String)]) {
        for move in moves { idsByName[move.old] = nil }
        for move in moves {
            idsByName[move.new] = move.id
            let title = Self.title(of: move.new)
            openNotes[move.id]?.fileMoved(to: folder.appendingPathComponent(move.new), title: title)
            if let i = notes.firstIndex(where: { $0.id == move.id }) {
                notes[i].filename = move.new
                notes[i].title = title
            }
        }
    }

    /// Makes an empty folder, last in the list, and returns its name.
    func createFolder() async throws -> String {
        try await serialized {
            let name = try await self.io.createFolder(base: "New Folder")
            try await self.saveFolderOrder(self.folders + [name])
            return name
        }
    }

    /// Renames a folder on disk; returns the name it has afterwards (with a number when that name was taken).
    @discardableResult
    func renameFolder(_ old: String, to wanted: String) async throws -> String {
        try await serialized {
            guard self.folders.contains(old) else { return old }
            let new = try await self.io.renameFolder(old, toBase: wanted)
            guard new != old else { return old }
            self.adopt(self.notes.filter { $0.folder == old }.map {
                ($0.id, $0.filename, NotePath.renaming(folder: old, to: new, in: $0.filename))
            })
            if let deleted = self.lastDeleted {   // an undo brings the note back into the renamed folder
                self.lastDeleted = DeletedNote(id: deleted.id, title: deleted.title,
                                               filename: NotePath.renaming(folder: old, to: new, in: deleted.filename),
                                               trashedURL: deleted.trashedURL, pinned: deleted.pinned, position: deleted.position)
            }
            await self.renameInOrderFile { NotePath.renaming(folder: old, to: new, in: $0) }
            try await self.saveFolderOrder(self.folders.map { $0 == old ? new : $0 })
            return new
        }
    }

    /// Deletes a folder but no file: its notes move to the top level first, then the empty folder is removed.
    /// A folder that also holds other files stays as it is and `.folderHoldsOtherFiles` is thrown.
    func deleteFolder(_ name: String) async throws {
        try await serialized {
            guard self.folders.contains(name) else { return }
            guard try await !self.io.holdsOtherFiles(name) else { throw NoteStoreError.folderHoldsOtherFiles }
            await self.applyDisk()   // a note another app wrote a moment ago moves out too
            do {
                for note in self.notes where note.folder == name { _ = try await self.moveImpl(note.id, to: nil) }
                try await self.io.removeEmptyFolder(name)
            } catch {
                await self.applyDisk()   // show what did move
                throw error
            }
            try await self.saveFolderOrder(self.folders.filter { $0 != name })
        }
    }

    /// Moves a folder before the folder `next`, or last when `next` is nil.
    func moveFolder(_ name: String, before next: String?) async throws {
        try await serialized {
            guard name != next, self.folders.contains(name) else { return }
            var order = self.folders.filter { $0 != name }
            order.insert(name, at: next.flatMap { order.firstIndex(of: $0) } ?? order.count)
            try await self.saveFolderOrder(order)
        }
    }

    /// Runs inside a queued operation.
    private func saveFolderOrder(_ names: [String]) async throws {
        if let arranged = await arrangement() { try await saveOrder(arranged, folders: names) }
        await applyDisk()
    }

    func reload() async {
        _ = try? await serialized { await self.reloadImpl(changedFiles: nil) }
        // Open notes follow the files too (Reload Notes after a change the watcher did not report). Outside the
        // queue, as in `handleExternalChange`; a note whose file still holds its baseline does nothing.
        for open in Array(openNotes.values) { await open.externalChange() }
    }

    /// `changedFiles` (from the watcher) limits which note files are read again; `nil` reads them all.
    private func reloadImpl(changedFiles: Set<String>?) async {
        // Folder-deletion recovery:
        // If the notes folder was deleted, publish folderMissing=true so the UI
        // can react, then recreate it and restart the watcher.
        var folderWasMissing = false
        if !FileManager.default.fileExists(atPath: folder.path) {
            folderWasMissing = true
            folderMissing = true
            try? FileManager.default.createDirectory(
                at: folder,
                withIntermediateDirectories: true,
                attributes: nil
            )
            restartWatcherAfterFolderRecreated()
        } else {
            folderMissing = false
        }
        await applyDisk(changedFiles: changedFiles, emptyIsReal: folderWasMissing)
    }

    // MARK: - One-time migration

    /// Runs the old-format migration once per bound folder, before anything reads or changes the files.
    /// A failure is recorded in `migrationError`; the folder is then used as it is and tried again next launch.
    private func ensureMigrated() async {
        guard migratedFolder != folder else { return }
        migratedFolder = folder
        do {
            if case .migrated(let renamed, let backup) = try await io.migrate() {
                NSLog("[Sidekick] migrated \(renamed) note files; backup: \(backup)")
            }
            migrationError = nil
            migrationFailure = nil
        } catch {
            NSLog("[Sidekick] migration failed, notes used as they are: \(error)")
            let failure = error as? MigrationFailure ?? MigrationFailure(reason: error.localizedDescription, backup: nil)
            migrationFailure = failure
            migrationError = failure.reason
        }
    }

    func finishPendingOperations() async { await queueTail?.value }

    func rebind(to newFolder: URL) async throws {
        try await changeFolder(to: newFolder, move: false)
    }

    func moveLibrary(to newFolder: URL) async throws {
        try await changeFolder(to: newFolder, move: true)
    }

    private func changeFolder(to newFolder: URL, move: Bool) async throws {
        guard !changingFolder else { throw LibraryChangeError.busy }
        changingFolder = true
        defer { changingFolder = false }
        await flushOpenNotes()
        try await serialized {
            try self.requireSavedNotes()
            let source = self.io
            var transfer: IOActor.Transfer?
            if move {
                guard self.migrationFailure == nil else { throw LibraryChangeError.migration }
                transfer = try await source.copyLibrary(to: newFolder, expected: Set(self.notes.map(\.filename)))
            } else {
                try FileManager.default.createDirectory(at: newFolder, withIntermediateDirectories: true)
            }
            // Preflight before dropping the old library or persisting a new location.
            let destination = transfer?.destination ?? newFolder
            let next = IOActor(folder: destination, trash: self.trash)
            let listing = try await next.scan()
            if transfer != nil, Set(listing.entries.map(\.filename)) != Set(self.notes.map(\.filename)) {
                throw LibraryChangeError.changed
            }
            try self.requireSavedNotes()
            await self.rebindImpl(to: destination, io: next)
            if let transfer { try await source.retireOriginals(transfer) }
        }
    }

    private func requireSavedNotes() throws {
        if openNotes.values.contains(where: { $0.isDirty || $0.hasConflict }) { throw LibraryChangeError.unsaved }
    }

    private func rebindImpl(to newFolder: URL, io: IOActor) async {
        openNotes.removeAll()
        draft = Note(id: UUID(), filename: "Untitled.md", title: "Untitled", body: "", pinned: false, order: 0)
        idsByName = [:]
        failedSaveIDs = []
        externallyChangedIDs = []
        lastAuthoredBodyByID = [:]

        // 1. Stop the existing watcher and cancel its consumer task.
        watcherTask?.cancel()
        watcherTask = nil
        watcher.stop()

        // 3. Rebuild the downstream collaborators pointing at newFolder.
        //    IOActor.folder is `let`, so we reconstruct rather than mutate.
        self.folder = newFolder
        lastDeleted = nil  // its file would come back into the old folder
        self.io = io
        self.watcher = FolderWatcher(url: newFolder)

        // 4. Persist the new path — inside the rebind — so there is only one source of truth
        //    for "where notes live."
        persistFolder(newFolder)

        // 5. Restart watcher + reload notes from the new folder.
        startWatcher()
        await ensureMigrated()
        folderMissing = false
        notes = []
        folders = []
        await applyDisk(changedFiles: nil, emptyIsReal: true)
    }

    /// Settings changed the notes folder: bind the running store to it now. An empty path means the
    /// default location; the folder the store already uses changes nothing.
    func applyNotesFolderSetting(_ path: String) async throws {
        let target = path.isEmpty ? StorageLocation.defaultNotesFolder : URL(fileURLWithPath: path)
        guard target.resolvingSymlinksInPath().path != folder.resolvingSymlinksInPath().path else { return }
        try await rebind(to: target)
    }

    // MARK: - Reconciliation

    /// The watcher reported these files. Reconciles the folder, then tells each affected note: an open
    /// note reloads silently when it has no unsaved edits and raises its conflict banner otherwise;
    /// a note without an open note is flagged in `externallyChangedIDs`.
    func handleExternalChange(files: Set<String>) async {
        let changedIDs: Set<UUID> = (try? await serialized { await self.reconcileAfterExternalChange(files: files) }) ?? []
        // Outside the queue: an open note waits for its own running save, and that save is queued.
        var flagged: Set<UUID> = []
        for id in changedIDs {
            if let open = openNotes[id] { await open.externalChange() } else { flagged.insert(id) }
        }
        if !flagged.isEmpty {
            externallyChangedIDs.formUnion(flagged)
            changesContinuation?.yield(.externalModification(ids: flagged))
        }
    }

    private func reconcileAfterExternalChange(files: Set<String>) async -> Set<UUID> {
        let beforeIds = Set(self.notes.map(\.id))
        await self.reloadImpl(changedFiles: files)
        let afterIds = Set(self.notes.map(\.id))

        var changedIDs = beforeIds.symmetricDifference(afterIds)
        for note in self.notes where beforeIds.contains(note.id) && files.contains(note.filename) {
            // An open note compares the exact bytes with its own latest baseline.
            // An outside edit followed by a revert may match the store's older authored text.
            if openNotes[note.id] != nil || note.body != lastAuthoredBodyByID[note.id] {
                changedIDs.insert(note.id)
            }
        }
        return changedIDs
    }

    func acknowledgeExternalChange(id: UUID) {
        externallyChangedIDs.remove(id)
    }

    // MARK: - Watcher lifecycle

    private func startWatcher() {
        do {
            try self.watcher.start()
        } catch {
            NSLog("[Sidekick] NoteStore: watcher.start failed: \(error)")
            return
        }
        self.watcherTask?.cancel()
        let events = watcher.events
        self.watcherTask = Task { [weak self] in
            for await event in events {
                guard let self, !Task.isCancelled else { break }
                // The watcher names the files that changed; the store reconciles and tells those notes.
                guard case .filesChanged(let files) = event else { continue }
                await self.handleExternalChange(files: files)
            }
        }
    }

    private func restartWatcherAfterFolderRecreated() {
        self.watcher.stop()
        self.watcher = FolderWatcher(url: folder)
        startWatcher()
    }

    // MARK: - Internal helpers

    private static func title(of filename: String) -> String { String(NotePath.leaf(of: filename).dropLast(3)) }

    /// The folder's notes in display order, from a fresh scan and the order file. nil when the folder
    /// cannot be scanned (a blip must never be read as "every note was deleted").
    private func arrangement() async -> [OrderFile.Arranged]? {
        guard let listing = try? await io.scan() else { return nil }
        return await orderFile().arrange(listing)
    }

    /// The order file as stored. A damaged file is moved aside and rebuilt empty: pins and order reset, nothing else.
    private func orderFile() async -> OrderFile {
        switch await io.loadOrder() {
        case .loaded(let order): return order
        case .missing: return OrderFile(pinned: [], order: [])
        case .damaged:
            let empty = OrderFile(pinned: [], order: [])
            try? await io.saveOrder(empty)
            return empty
        }
    }

    /// `folders` nil: the stored folder order stays.
    private func saveOrder(_ arranged: [OrderFile.Arranged], folders: [String]? = nil) async throws {
        var order = folders
        if order == nil { order = await orderFile().folders }
        try await io.saveOrder(OrderFile.make(from: arranged, folders: order))
    }

    /// For changes whose file work already succeeded: a lost order file write only changes the order.
    private func saveOrderBestEffort(_ arranged: [OrderFile.Arranged]) async {
        do { try await saveOrder(arranged) } catch { NSLog("[Sidekick] order file not saved: \(error.localizedDescription)") }
    }

    private func renameInOrderFile(_ renamed: (String) -> String) async {
        guard case .loaded(var order) = await io.loadOrder() else { return }
        order.order = order.order.map(renamed)
        order.pinned = order.pinned.map(renamed)
        do { try await io.saveOrder(order) } catch { NSLog("[Sidekick] order file not saved: \(error.localizedDescription)") }
    }

    /// Rebuilds `notes` from the folder. A file the watcher did not report keeps the body already in memory.
    /// `emptyIsReal`: the folder was just recreated, so an empty scan is the truth.
    private func applyDisk(changedFiles: Set<String>? = nil, emptyIsReal: Bool = false) async {
        // Scan failure = transient folder-access blip: keep the current notes.
        guard var listing = try? await io.scan() else {
            NSLog("[Sidekick] reload: io.scan() failed — preserving current notes")
            return
        }
        // RC1 guard: one empty listing against a populated list may be a transient folder-access blip,
        // not that the user deleted every note. Keep the list unless a second look agrees.
        // A second listing after the debounce that is also empty, with the folder still there, is the truth:
        // the user (or another tool) really removed the last note.
        if listing.entries.isEmpty, !notes.isEmpty, !emptyIsReal {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard FileManager.default.fileExists(atPath: folder.path), let again = try? await io.scan(), again.entries.isEmpty else { return }
            listing = again
        }
        let byName = Dictionary(listing.entries.map { ($0.filename, $0) }, uniquingKeysWith: { first, _ in first })
        let order = await orderFile()
        let arranged = order.arrange(listing)
        var materialized: [Note] = []
        for (position, item) in arranged.enumerated() {
            let name = item.filename
            let id = idsByName[name] ?? UUID()
            idsByName[name] = id
            let unchanged = changedFiles.map { !$0.contains(name) } ?? false
            let known = unchanged ? notes.first(where: { $0.id == id && $0.filename == name }) : nil
            let body: String
            if let kept = known?.body {
                body = kept
            } else if let read = try? await io.readNote(filename: name) {
                body = read
            } else {
                // A read error must not zero the model and then propagate "" to disk on the next save.
                body = lastAuthoredBodyByID[id] ?? notes.first(where: { $0.id == id })?.body ?? ""
            }
            // Seed the echo-suppression baseline for notes adopted for the first time. Already-tracked ids
            // keep theirs so a genuine external edit is still detected against what the app authored.
            if lastAuthoredBodyByID[id] == nil { lastAuthoredBodyByID[id] = body }
            materialized.append(Note(
                id: id, filename: name, title: Self.title(of: name), body: body,
                pinned: item.pinned, order: position,
                modified: byName[name]?.mtime, createdAt: byName[name]?.created
            ))
        }
        notes = materialized
        let shown = order.arrangeFolders(listing.folders)
        if folders != shown { folders = shown }
        // Ids and baselines track exactly the files that are there.
        let liveNames = Set(arranged.map(\.filename))
        idsByName = idsByName.filter { liveNames.contains($0.key) }
        let liveIDs = Set(materialized.map(\.id))
        lastAuthoredBodyByID = lastAuthoredBodyByID.filter { liveIDs.contains($0.key) }
    }
}

/// A note just moved to the Trash, kept so the delete can be undone: where its file went and where it stood.
struct DeletedNote: Equatable {
    let id: UUID
    let title: String
    let filename: String
    let trashedURL: URL
    let pinned: Bool
    /// Its index in the list (pinned notes first), where an undo puts it back.
    let position: Int
}
