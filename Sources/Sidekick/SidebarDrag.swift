import SwiftUI
import UniformTypeIdentifiers

/// What the user drags in the sidebar.
enum SidebarItem: Equatable {
    case note(UUID)
    case folder(String)

    /// A private type: the editor and other apps do not take a dragged row as text. The app's Info.plist must declare it
    /// (`Scripts/make-app.sh`, `Scripts/debug-harness/debug-launch.sh`): without that macOS starts the drag but no row
    /// ever gets the drop.
    static let dragType = UTType(exportedAs: "com.oguzoral.sidekick.sidebar-row")
}

/// A sidebar row that something can be dropped on.
enum SidebarRow: Equatable {
    case note(UUID)
    case folder(String)
    /// The "Pinned" and "Notes" headings.
    case pinnedHeading
    case notesHeading
}

/// Where a drop on a row puts the dragged item.
enum SidebarDrop: Equatable {
    /// Into `folder` (nil: the top level), before the note `before`, or last when that is nil.
    case note(UUID, folder: String?, pinned: Bool, before: UUID?)
    /// Before the folder `before`, or last.
    case folder(String, before: String?)

    /// The mark the row shows while the pointer is over it.
    enum Mark { case above, below, onto }

    /// What a drop of `item` on `row` does, and the mark that shows it. `lowerHalf`: the pointer is in the row's lower
    /// half. `notes` and `folders` are the store's, in display order. nil: the row does not take the item.
    static func resolve(_ item: SidebarItem, on row: SidebarRow, lowerHalf: Bool,
                        notes: [Note], folders: [String]) -> (drop: SidebarDrop, mark: Mark)? {
        switch (item, row) {
        case (.note(let id), .note(let target)):
            guard id != target, let dragged = notes.first(where: { $0.id == id }),
                  let over = notes.first(where: { $0.id == target }) else { return nil }
            // The notes the row stands among, without the dragged one, so "after this row" is the next that stays.
            let group = notes.filter { $0.id != id && $0.pinned == over.pinned && (over.pinned || $0.folder == over.folder) }
            guard let i = group.firstIndex(where: { $0.id == target }) else { return nil }
            let before = lowerHalf ? (i + 1 < group.count ? group[i + 1].id : nil) : target
            // Pinned notes of every folder stand together: a note dropped there is pinned and stays in its folder.
            return (.note(id, folder: over.pinned ? dragged.folder : over.folder, pinned: over.pinned, before: before),
                    lowerHalf ? .below : .above)
        case (.note(let id), .folder(let name)):
            return (.note(id, folder: name, pinned: false, before: nil), .onto)
        case (.note(let id), .pinnedHeading):
            guard let dragged = notes.first(where: { $0.id == id }) else { return nil }
            return (.note(id, folder: dragged.folder, pinned: true, before: notes.first { $0.pinned && $0.id != id }?.id), .onto)
        case (.note(let id), .notesHeading):
            return (.note(id, folder: nil, pinned: false,
                          before: notes.first { !$0.pinned && $0.folder == nil && $0.id != id }?.id), .onto)
        case (.folder(let name), .folder(let target)):
            let rest = folders.filter { $0 != name }
            guard name != target, let i = rest.firstIndex(of: target) else { return nil }
            return (.folder(name, before: lowerHalf ? (i + 1 < rest.count ? rest[i + 1] : nil) : target), lowerHalf ? .below : .above)
        case (.folder, _):
            return nil
        }
    }
}

/// Makes a row a drop target: it draws the mark and performs the drop.
struct SidebarDropTarget: ViewModifier {
    let row: SidebarRow
    @ObservedObject var store: NoteStore
    @Binding var dragged: SidebarItem?
    let perform: (SidebarDrop) -> Void

    @State private var height: CGFloat = 0
    @State private var mark: SidebarDrop.Mark?

    func body(content: Content) -> some View {
        content
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
            .overlay(alignment: mark == .below ? .bottom : .top) {
                if mark == .above || mark == .below {
                    Capsule().fill(Color.accentColor).frame(height: 2).allowsHitTesting(false)
                }
            }
            .overlay {
                if mark == .onto {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(Color.accentColor, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .onDrop(of: [SidebarItem.dragType], delegate: Delegate(target: self))
    }

    private func resolve(_ info: DropInfo) -> (drop: SidebarDrop, mark: SidebarDrop.Mark)? {
        dragged.flatMap {
            SidebarDrop.resolve($0, on: row, lowerHalf: info.location.y > height / 2, notes: store.notes, folders: store.folders)
        }
    }

    private struct Delegate: DropDelegate {
        let target: SidebarDropTarget

        func validateDrop(info: DropInfo) -> Bool { target.resolve(info) != nil }
        func dropEntered(info: DropInfo) { target.mark = target.resolve(info)?.mark }
        func dropExited(info: DropInfo) { target.mark = nil }

        func dropUpdated(info: DropInfo) -> DropProposal? {
            let mark = target.resolve(info)?.mark
            if target.mark != mark { target.mark = mark }
            return DropProposal(operation: mark == nil ? .forbidden : .move)
        }

        func performDrop(info: DropInfo) -> Bool {
            let resolved = target.resolve(info)
            target.mark = nil
            target.dragged = nil
            guard let resolved else { return false }
            target.perform(resolved.drop)
            return true
        }
    }
}
