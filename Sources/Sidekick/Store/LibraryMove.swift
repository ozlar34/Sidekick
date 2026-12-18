import Foundation

enum LibraryChangeError: LocalizedError {
    case overlap, occupied, changed, busy, unsaved, migration, partialCleanup

    var errorDescription: String? {
        switch self {
        case .overlap: return "Choose a separate folder outside the current notes folder."
        case .occupied: return "Choose an empty folder. To use an existing library, select Open another folder."
        case .changed: return "The files changed during the move. Check both folders before trying again."
        case .busy: return "A folder change is already in progress."
        case .unsaved: return "Resolve unsaved changes before switching folders."
        case .migration: return "Finish converting the old library before moving notes."
        case .partialCleanup: return "The new folder is open. Some originals remain in the previous folder. Review them in Finder."
        }
    }
}

extension IOActor {
    struct Transfer {
        let destination: URL
        let directories: [String]
        let files: [String]
    }

    /// Build and verify a private copy before publishing anything. Promotion stays
    /// on the destination volume, so it can use exclusive renames even across disks.
    func copyLibrary(to destination: URL, expected: Set<String>) throws -> Transfer {
        let fm = FileManager.default
        let source = folder.resolvingSymlinksInPath()
        let target = destination.resolvingSymlinksInPath()
        func contains(_ parent: URL, _ child: URL) -> Bool {
            // Match by directory identity even on case-insensitive volumes.
            var url = child
            for _ in child.pathComponents {
                if FileOps.isSameDirectory(parent, url) { return true }
                url = url.deletingLastPathComponent()
            }
            return false
        }
        guard !contains(source, target), !contains(target, source) else { throw LibraryChangeError.overlap }
        guard try fm.contentsOfDirectory(atPath: target.path).allSatisfy({ $0 == ".DS_Store" }) else {
            throw LibraryChangeError.occupied
        }
        let listing = try scan()
        var files = listing.entries.map(\.filename)
        guard Set(files) == expected else { throw LibraryChangeError.changed }
        if FileOps.exists(source.appendingPathComponent(OrderFile.filename)) { files.append(OrderFile.filename) }
        let stage = target.appendingPathComponent(".sidekick-transfer-\(UUID().uuidString)")
        try FileOps.createFolderExclusive(stage)
        defer { try? fm.removeItem(at: stage) }
        for name in listing.folders {
            _ = try fm.contentsOfDirectory(atPath: source.appendingPathComponent(name).path)
            try FileOps.createFolderExclusive(stage.appendingPathComponent(name))
        }
        for name in files {
            let from = source.appendingPathComponent(name)
            let to = stage.appendingPathComponent(name)
            let values = try from.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
            guard values.isRegularFile == true, values.isSymbolicLink != true
            else { throw LibraryChangeError.changed }
            try fm.copyItem(at: from, to: to)
            guard fm.contentsEqual(atPath: from.path, andPath: to.path) else { throw LibraryChangeError.changed }
        }
        let roots = try fm.contentsOfDirectory(atPath: stage.path)
        for name in roots {
            try FileOps.moveNoClobber(stage.appendingPathComponent(name), to: target.appendingPathComponent(name))
        }
        guard try Set(fm.contentsOfDirectory(atPath: target.path)).subtracting([".DS_Store", stage.lastPathComponent]) == Set(roots)
        else { throw LibraryChangeError.changed }
        return Transfer(destination: target, directories: listing.folders, files: files)
    }

    /// Only after the new library is active. A changed file stays in place. Never trash
    /// a directory, since it might contain an attachment, a nested folder or a new file.
    func retireOriginals(_ transfer: Transfer) throws {
        let fm = FileManager.default
        var incomplete = false
        for name in transfer.files {
            let from = folder.appendingPathComponent(name)
            let to = transfer.destination.appendingPathComponent(name)
            guard from.resolvingSymlinksInPath().path == folder.resolvingSymlinksInPath().appendingPathComponent(name).path,
                  fm.contentsEqual(atPath: from.path, andPath: to.path) else {
                incomplete = true
                continue
            }
            do { _ = try trashNote(filename: name) } catch { incomplete = true }
        }
        for name in transfer.directories { _ = rmdir(folder.appendingPathComponent(name).path) }
        if incomplete { throw LibraryChangeError.partialCleanup }
    }
}
