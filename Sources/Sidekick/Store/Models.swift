import Foundation

/// One `.md` file. `filename` is its identity: its path in the notes folder, "Ideas.md" or "Work/Plan.md" for a note
/// in the folder "Work" (one level, see `NotePath`). `title` is the file's own name without ".md". `id` only
/// lives for one session (nothing on disk stores it); a rename made by the store keeps it.
struct Note: Identifiable, Equatable {
    let id: UUID
    var filename: String
    var title: String = ""
    var body: String
    var pinned: Bool
    var order: Int
    var modified: Date? = nil
    var createdAt: Date? = nil

    /// The folder the note is in; nil at the top level.
    var folder: String? { NotePath.folder(of: filename) }
}

/// Reads and builds a note's path inside the notes folder. A name on disk never holds "/", so the split is exact.
enum NotePath {
    static func folder(of path: String) -> String? {
        path.firstIndex(of: "/").map { String(path[..<$0]) }
    }

    /// The file's own name: "Plan.md" for "Work/Plan.md".
    static func leaf(of path: String) -> String {
        path.firstIndex(of: "/").map { String(path[path.index(after: $0)...]) } ?? path
    }

    static func join(_ folder: String?, _ leaf: String) -> String { folder.map { "\($0)/\(leaf)" } ?? leaf }

    /// `path` after the folder `old` got the name `new`.
    static func renaming(folder old: String, to new: String, in path: String) -> String {
        folder(of: path) == old ? join(new, leaf(of: path)) : path
    }
}

/// One look at the notes folder: its notes, and its folders (also the empty ones).
struct DiskListing {
    var entries: [DiskEntry]
    var folders: [String]
}

struct DiskEntry: Equatable {
    let filename: String
    let mtime: Date
    var created: Date? = nil
}

enum ChangeEvent: Equatable {
    case externalModification(ids: Set<UUID>)
}

/// What the folder watcher reports: the `.md` files that were added, removed or changed.
enum FolderEvent { case filesChanged(Set<String>) }

enum NoteStoreError: Error, Equatable {
    /// The file on disk is not what the caller last read or wrote.
    case conflict
    /// The store has no note with this id.
    case unknownNote
    /// The folder still holds something that is not a note of the list (an image, a deeper folder, a hidden file).
    case folderHoldsOtherFiles
}
