/// Off-main file I/O actor. Owns the notes folder URL; every read, write, scan and rename of the
/// folder goes through it.
///
/// Files are the only truth: a note is a `.md` file, its title is the filename. No operation here
/// replaces a file it did not write: creates are exclusive, renames never take a taken name, and a
/// conditional write checks the file's current bytes against the caller's baseline first.
import Foundation

actor IOActor {

    let folder: URL
    /// Moves a file to the Trash and returns where it went (nil: the file is gone for good, so a delete cannot be
    /// undone). Tests inject a plain removal or a move to a scratch folder so they never touch the real Trash.
    private let trash: @Sendable (URL) throws -> URL?

    init(folder: URL, trash: (@Sendable (URL) throws -> URL?)? = nil) {
        self.folder = folder
        self.trash = trash ?? { url in
            var resultURL: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &resultURL)
            NSLog("[Sidekick] trashed \(url.lastPathComponent) → \(resultURL?.path ?? "?")")
            return resultURL as URL?
        }
    }

    // MARK: - Notes

    /// Creates an empty `<base>.md`, or `<base> 2.md`, ... in `subfolder` (nil: the top level) and returns its filename. The check and the
    /// create are one kernel call, so a file made by another tool a moment earlier is never replaced.
    func createNote(base: String, in subfolder: String? = nil) throws -> String {
        let safeBase = TitleRules.fileBase(forTitle: base)
        var n = 1
        while true {
            let name = NotePath.join(subfolder, TitleRules.candidate(base: safeBase, number: n) + ".md")
            do {
                try FileOps.createExclusive(folder.appendingPathComponent(name))
                return name
            } catch FileOpsError.exists {
                n += 1
            }
        }
    }

    /// Writes `data` to the note's file and, when `wantedBase` is given, renames the file to that title
    /// (or to the first free "<title> 2", ...). Returns the filename the note has afterwards.
    ///
    /// With a `baseline` the write happens only when the file's current bytes equal it: otherwise
    /// `NoteStoreError.conflict` is thrown and nothing changes, not even a rename. Without one
    /// the write is unconditional and recreates a file that is gone.
    func save(_ data: Data, filename: String, wantedBase: String?, baseline: Data?) throws -> String {
        let url = folder.appendingPathComponent(filename)
        let present = FileOps.exists(url)
        if let baseline {
            guard present, let current = try? Data(contentsOf: url), current == baseline else { throw NoteStoreError.conflict }
        }
        let created = present ? FileOps.creationDate(url) : nil
        var finalName = filename
        if present, let wantedBase { finalName = try move(filename, toTitle: wantedBase, in: NotePath.folder(of: filename)) }
        let target = folder.appendingPathComponent(finalName)
        do {
            try data.write(to: target, options: [.atomic])
        } catch {
            if finalName != filename { try? FileOps.moveNoClobber(target, to: url) }   // undo the rename: nothing half done
            throw error
        }
        FileOps.setCreationDate(created, of: target)
        return finalName
    }

    /// Moves the note's file into `subfolder` (nil: the top level). It keeps its title, or gets "<title> 2", ... when
    /// that folder has a note with it. Returns the filename it has now.
    func moveNote(filename: String, to subfolder: String?) throws -> String {
        try move(filename, toTitle: String(NotePath.leaf(of: filename).dropLast(3)), in: subfolder)
    }

    /// Moves the file to the first free name for `base` in `subfolder` (or keeps its name when that is the first free one).
    private func move(_ filename: String, toTitle base: String, in subfolder: String?) throws -> String {
        let url = folder.appendingPathComponent(filename)
        var n = 1
        while true {
            let name = NotePath.join(subfolder, TitleRules.candidate(base: base, number: n) + ".md")
            if name.precomposedStringWithCanonicalMapping == filename.precomposedStringWithCanonicalMapping { return filename }
            do {
                try FileOps.moveNoClobber(url, to: folder.appendingPathComponent(name))
                return name
            } catch FileOpsError.exists {
                n += 1
            }
        }
    }

    func readNote(filename: String) throws -> String {
        let url = folder.appendingPathComponent(filename)
        return try String(contentsOf: url, encoding: .utf8)
    }

    func mtime(filename: String) -> Date? {
        let url = folder.appendingPathComponent(filename)
        let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey])
        return vals?.contentModificationDate
    }

    /// Moves the note's file to the Trash; returns where it went (nil when it cannot be brought back).
    func trashNote(filename: String) throws -> URL? {
        try trash(folder.appendingPathComponent(filename))
    }

    /// Moves a trashed note back into the folder as `filename`, or as "<title> 2.md", ... when another file has
    /// taken that name since. A note whose folder is gone comes back at the top level. Returns the filename it has
    /// now. A move never replaces a file.
    func restoreNote(from trashed: URL, filename: String) throws -> String {
        let base = String(NotePath.leaf(of: filename).dropLast(3))
        let subfolder = NotePath.folder(of: filename).flatMap { FileOps.exists(folder.appendingPathComponent($0)) ? $0 : nil }
        var n = 1
        while true {
            let name = NotePath.join(subfolder, TitleRules.candidate(base: base, number: n) + ".md")
            do {
                try FileManager.default.moveItem(at: trashed, to: folder.appendingPathComponent(name))
                return name
            } catch CocoaError.fileWriteFileExists {
                n += 1
            }
        }
    }

    // MARK: - Folders

    /// Makes an empty folder `<base>`, or `<base> 2`, ... and returns its name.
    func createFolder(base: String) throws -> String {
        let safeBase = TitleRules.fileBase(forTitle: base)
        var n = 1
        while true {
            let name = TitleRules.candidate(base: safeBase, number: n)
            do {
                try FileOps.createFolderExclusive(folder.appendingPathComponent(name))
                return name
            } catch FileOpsError.exists {
                n += 1
            }
        }
    }

    /// Renames a folder to the first free name for `base`; returns the name it has now.
    func renameFolder(_ old: String, toBase base: String) throws -> String {
        let safeBase = TitleRules.fileBase(forTitle: base)
        var n = 1
        while true {
            let name = TitleRules.candidate(base: safeBase, number: n)
            if name.precomposedStringWithCanonicalMapping == old.precomposedStringWithCanonicalMapping { return old }
            do {
                try FileOps.moveNoClobber(folder.appendingPathComponent(old), to: folder.appendingPathComponent(name))
                return name
            } catch FileOpsError.exists {
                n += 1
            }
        }
    }

    /// Files macOS makes by itself and makes again when they are gone.
    private static let systemFiles: Set<String> = [".DS_Store", ".localized"]

    /// True when the folder holds anything, also hidden, that is not one of its notes: an image, a deeper folder, a dotfile.
    func holdsOtherFiles(_ name: String) throws -> Bool {
        let items = Set(try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(name).path))
        let noteFiles = Set(try notes(in: name).map { NotePath.leaf(of: $0.filename) })
        return !items.subtracting(noteFiles).subtracting(Self.systemFiles).isEmpty
    }

    /// Removes a folder that holds nothing. `rmdir` refuses a folder with anything in it, so a file another app writes
    /// at the last moment is never removed with it.
    func removeEmptyFolder(_ name: String) throws {
        let url = folder.appendingPathComponent(name)
        for file in Self.systemFiles { unlink(url.appendingPathComponent(file).path) }
        if rmdir(url.path) != 0 {
            let code = errno
            if code == ENOTEMPTY || code == EEXIST { throw NoteStoreError.folderHoldsOtherFiles }
            throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)
        }
    }

    // MARK: - Order file

    enum OrderLoad {
        case missing
        case loaded(OrderFile)
        /// The file was not a valid order file; it was moved aside to the first free `.sidekick-order.json.damaged`, `... 2`, ....
        case damaged
    }

    func loadOrder() -> OrderLoad {
        let url = folder.appendingPathComponent(OrderFile.filename)
        guard FileOps.exists(url) else { return .missing }
        if let data = try? Data(contentsOf: url), let order = OrderFile.decode(data) { return .loaded(order) }
        NSLog("[Sidekick] IOActor: damaged \(OrderFile.filename), moving it aside — order and pins reset")
        // Never delete or replace a file this run did not create: take the first free ".damaged", ".damaged 2", ...
        var n = 1
        while n < 1000 {
            let aside = folder.appendingPathComponent(OrderFile.filename + ".damaged" + (n == 1 ? "" : " \(n)"))
            if !FileOps.exists(aside), (try? FileOps.moveNoClobber(url, to: aside)) != nil { break }
            n += 1
        }
        return .damaged
    }

    func saveOrder(_ order: OrderFile) throws {
        try order.encoded().write(to: folder.appendingPathComponent(OrderFile.filename), options: [.atomic])
    }

    // MARK: - Migration

    func migrate(now: Date = Date()) throws -> Migration.Outcome {
        try Migration.run(folder: folder, now: now)
    }

    // MARK: - Scan

    /// The notes at the top level and in the folders directly in it. A deeper folder is not read.
    func scan() throws -> DiskListing {
        var listing = DiskListing(entries: try notes(in: nil), folders: try FileOps.subfolders(of: folder))
        for name in listing.folders {
            let path = folder.appendingPathComponent(name).path
            do {
                listing.entries += try notes(in: name)
            } catch where !FileManager.default.isReadableFile(atPath: path) {
                // Gone since the listing, or not ours to read: its notes are not shown. Any other failure fails the
                // whole scan, so a blip is never read as "every note in this folder was deleted".
                NSLog("[Sidekick] folder \(name) cannot be read: \(error.localizedDescription)")
            }
        }
        return listing
    }

    private func notes(in subfolder: String?) throws -> [DiskEntry] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .creationDateKey, .isRegularFileKey]
        let contents = try FileManager.default.contentsOfDirectory(
            at: subfolder.map { folder.appendingPathComponent($0) } ?? folder,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        )
        return contents.compactMap { url in
            guard url.pathExtension == "md" else { return nil }
            let vals = try? url.resourceValues(forKeys: Set(keys))
            guard vals?.isRegularFile == true else { return nil }
            return DiskEntry(
                filename: NotePath.join(subfolder, url.lastPathComponent),
                mtime: vals?.contentModificationDate ?? .distantPast,
                created: vals?.creationDate
            )
        }
    }
}
