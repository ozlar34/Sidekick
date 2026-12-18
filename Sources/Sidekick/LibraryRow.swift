import Foundation

/// One sequence keeps the same SwiftUI identity as a note moves between groups.
enum LibraryRow: Identifiable {
    enum ID: Hashable {
        case pinned, folder(String), empty(String), unsorted, note(UUID)
    }
    case pinned, folder(String, count: Int), empty(String), unsorted
    case note(Note, compactTitle: NoteRowFormatting.CompactTitle?, first: Bool, last: Bool)

    var id: ID {
        switch self {
        case .pinned: .pinned
        case .folder(let name, _): .folder(name)
        case .empty(let name): .empty(name)
        case .unsorted: .unsorted
        case .note(let note, _, _, _): .note(note.id)
        }
    }

    static func visible(notes: [Note], folders: [String], collapsed: Set<String>, renaming: String?) -> [LibraryRow] {
        let pinned = notes.filter(\.pinned)
        let pinnedFolders = Set(pinned.compactMap(\.folder))
        let groups = Dictionary(grouping: notes.filter { !$0.pinned }, by: \.folder)
        var result: [LibraryRow] = []
        func appendNotes(_ group: [Note]) {
            let labels = NoteRowFormatting.compactTitles(in: group)
            for note in group {
                result.append(.note(note, compactTitle: labels[note.title],
                                    first: note.id == group.first?.id, last: note.id == group.last?.id))
            }
        }
        if !pinned.isEmpty {
            result.append(.pinned)
            appendNotes(pinned)
        }
        for name in folders {
            let children = groups[name] ?? []
            result.append(.folder(name, count: children.count))
            guard !collapsed.contains(name) else { continue }
            if children.isEmpty && name != renaming && !pinnedFolders.contains(name) {
                result.append(.empty(name))
            }
            appendNotes(children)
        }
        result.append(.unsorted)
        appendNotes(groups[nil] ?? [])
        return result
    }
}

/// Keyboard movement follows the same order as the visible list, skipping section headings.
/// The cursor can move without loading another note or disturbing the editor selection.
struct LibraryNavigation {
    typealias ID = LibraryRow.ID
    enum Command { case begin, up, down, left, right, activate }
    enum Action: Equatable {
        case focus(ID), open(UUID), expand(String, Bool), create(String)
    }

    private let rows: [ID]
    private let collapsed: Set<String>
    private var parents: [ID: String] = [:]

    init(entries: [LibraryRow], collapsed: Set<String>) {
        self.collapsed = collapsed
        rows = entries.compactMap { entry in
            switch entry {
            case .pinned, .unsorted: return nil
            default: return entry.id
            }
        }
        for entry in entries {
            if case .note(let note, _, _, _) = entry, !note.pinned {
                parents[entry.id] = note.folder
            } else if case .empty(let folder) = entry {
                parents[entry.id] = folder
            }
        }
    }

    func action(_ command: Command, focus: ID?, selected: Note?) -> Action? {
        guard let first = rows.first else { return nil }
        let initial: ID
        if let selected, rows.contains(.note(selected.id)) { initial = .note(selected.id) }
        else if let folder = selected?.folder, rows.contains(.folder(folder)) { initial = .folder(folder) }
        else { initial = first }
        let current = focus ?? initial
        // Never open a neighbour if the highlighted file disappeared between key presses.
        guard let index = rows.firstIndex(of: current) else { return .focus(initial) }
        switch command {
        case .begin: return .focus(initial)
        case .up, .down:
            let next = index + (command == .down ? 1 : -1)
            return .focus(rows.indices.contains(next) ? rows[next] : current)
        case .left:
            if case .folder(let name) = current { return .expand(name, false) }
            return parents[current].map { .focus(.folder($0)) }
        case .right:
            guard case .folder(let name) = current else { return nil }
            if collapsed.contains(name) { return .expand(name, true) }
            guard rows.indices.contains(index + 1), parents[rows[index + 1]] == name else { return nil }
            return .focus(rows[index + 1])
        case .activate:
            switch current {
            case .folder(let name): return .expand(name, collapsed.contains(name))
            case .note(let id): return .open(id)
            case .empty(let name): return .create(name)
            default: return nil
            }
        }
    }
}
