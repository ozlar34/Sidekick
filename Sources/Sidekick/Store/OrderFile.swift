import Foundation

/// Pin state and manual order, by filename, and the order of the folders. Which folder a note is in is not stored here:
/// its path says it. It holds nothing else: no note text and no title depends
/// on it, so a missing or damaged file costs the order and the pins and nothing more.
///
///     {"order":["Meeting notes.md","Ideas.md","Todo.md"],"pinned":["Meeting notes.md"],"version":2}
struct OrderFile: Codable, Equatable {
    static let filename = ".sidekick-order.json"
    var version = 2
    var pinned: [String]
    var order: [String]
    /// The folders in display order. Absent while the notes folder has none, and in files of 1.6.0 and older.
    var folders: [String]? = nil

    struct Arranged: Equatable {
        let filename: String
        let pinned: Bool
    }

    /// The folders on disk in display order: the stored order, then the ones it does not know, by name.
    func arrangeFolders(_ onDisk: [String]) -> [String] {
        let present = Set(onDisk)
        var seen = Set<String>()
        let known = (folders ?? []).filter { present.contains($0) && seen.insert($0).inserted }
        return known + present.subtracting(seen).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    /// The order the sidebar shows: pinned notes (from any folder), then each folder's notes, then the notes at the top level.
    static func grouped<T>(_ items: [T], folders: [String], filename: (T) -> String, pinned: (T) -> Bool) -> [T] {
        var result = items.filter(pinned)
        let byFolder = Dictionary(grouping: items.filter { !pinned($0) }) { NotePath.folder(of: filename($0)) }
        for folder in folders { result += byFolder[folder] ?? [] }
        return result + (byFolder[nil] ?? [])
    }

    /// The notes in display order (see `grouped`), each group in the stored order. Names the folder does
    /// not hold are ignored; files the order file does not know are appended, newest first.
    func arrange(_ listing: DiskListing) -> [Arranged] {
        Self.grouped(arrange(listing.entries), folders: arrangeFolders(listing.folders), filename: \.filename, pinned: \.pinned)
    }

    /// The same without folders: pinned first, then the rest.
    func arrange(_ entries: [DiskEntry]) -> [Arranged] {
        let onDisk = Set(entries.map(\.filename))
        var seen = Set<String>()
        var names = order.filter { onDisk.contains($0) && seen.insert($0).inserted }
        let newcomers = entries.filter { !seen.contains($0.filename) }.sorted {
            if $0.mtime != $1.mtime { return $0.mtime > $1.mtime }
            return $0.filename < $1.filename
        }
        names += newcomers.map(\.filename)
        let pins = Set(pinned)
        let arranged = names.map { Arranged(filename: $0, pinned: pins.contains($0)) }
        return arranged.filter(\.pinned) + arranged.filter { !$0.pinned }
    }

    static func make(from arranged: [Arranged], folders: [String]?) -> OrderFile {
        OrderFile(pinned: arranged.filter(\.pinned).map(\.filename), order: arranged.map(\.filename),
                  folders: folders?.isEmpty == false ? folders : nil)
    }

    /// nil when the data is not a valid order file.
    static func decode(_ data: Data) -> OrderFile? {
        try? JSONDecoder().decode(OrderFile.self, from: data)
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }
}
