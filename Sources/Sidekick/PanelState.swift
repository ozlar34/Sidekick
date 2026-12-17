import Foundation
import Combine

/// Shared panel-scoped state. Held by `PanelController` and injected into
/// `SidebarView` / `EditorPaneView` via `@ObservedObject`. AppDelegate menu
/// actions (Plan 04) read and mutate these properties directly; SwiftUI
/// views observe through `@Published`.
///
/// Pattern: matches `NoteStore` shape (`@MainActor final class`, `@Published`
/// var; see Sources/Sidekick/Store/NoteStore.swift:13-20). Unlike NoteStore
/// which gates writes through methods (`create`, `update`, etc.) and keeps
/// `@Published private(set)`, PanelState exposes writable `@Published var`
/// because AppDelegate must mutate these properties from `@objc` handlers.
///
/// Single source of truth replaces two prior local `@State` properties:
///   - `SidebarView.@State selectedID`   → `panelState.selectedNoteID`
@MainActor
final class PanelState: ObservableObject {
    enum SearchScope { case note, all }
    @Published var searchVisible = false
    @Published var searchScope: SearchScope = .note
    @Published var searchFocused = false
    @Published var localMatches: [NSRange] = []
    @Published var localIndex = 0

    var libraryQuery: String { searchVisible && searchScope == .all ? searchQuery : "" }

    func endSearch() {
        searchVisible = false
        searchFocused = false
        searchQuery = ""
        localMatches = []
        localIndex = 0
        highlightedResult = nil
        searchScope = .note
        showingLibrary = false
    }

    @Published var focusMode = false
    @Published var showingLibrary = false
    @Published var highlightedResult: UUID?
    @Published var namingNewNote: UUID?
    @Published var problem: String?

    /// Compact navigation replaces the editor with the library. Focus mode hides a sidebar that can fit.
    enum Layout {
        case compact, split, focused

        var sidebarAction: String? {
            switch self {
            case .compact: return nil
            case .split: return "Hide sidebar"
            case .focused: return "Show sidebar"
            }
        }
    }

    func layout(at width: CGFloat) -> Layout {
        if width < 420 { return .compact }
        return focusMode ? .focused : .split
    }

    func selectNew(_ id: UUID) {
        namingNewNote = id
        endSearch()
        selectedNoteID = id
    }

    @Published var selectedNoteID: UUID? = nil
    /// The same query survives switching between the two search scopes.
    @Published var searchQuery: String = ""
    /// Requests keyboard focus in the shared search field.
    @Published var searchFocusRequest: Int = 0
    /// Goes up by one each time New Folder (⇧⌘N, or the sidebar's folder button) asks the list to make a folder.
    @Published var newFolderRequest: Int = 0
    /// The folder whose name is a text field in the sidebar.
    @Published var renamingFolder: String? = nil
}
