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
    @Published var showingSettings = false
    @Published var settingsFocus: SettingsItem?
    let settingsKeys = PassthroughSubject<ControlKey, Never>()
    @Published var formatting: FormattingMenuState?
    @Published var toolbarFocus: EditorTool?
    let toolbarKeys = PassthroughSubject<ControlKey, Never>()

    func dismissEditorControls() {
        if toolbarFocus != nil { toolbarFocus = nil }
        if formatting != nil { formatting = nil }
    }

    enum SearchScope { case note, all }
    @Published var searchVisible = false
    @Published var searchScope: SearchScope = .note
    @Published var searchFocused = false
    @Published var localMatches: [NSRange] = []
    @Published var localIndex = 0

    var libraryQuery: String { searchVisible && searchScope == .all ? searchQuery : "" }
    var searchingLibrary: Bool { !NoteSearch.terms(libraryQuery).isEmpty }

    /// Hover and arrow keys change the preview, never the open file. Share one Markdown
    /// search between the list, the counter and the preview until a note or query changes.
    private var cachedSearch: (query: String, notes: [Note], results: [Note])?
    func results(in store: NoteStore) -> [Note] {
        guard searchingLibrary else { return [] }
        let notes = store.searchableNotes
        if let cachedSearch, cachedSearch.query == libraryQuery, cachedSearch.notes == notes {
            return cachedSearch.results
        }
        let results = NoteSearch.results(notes, query: libraryQuery)
        cachedSearch = (libraryQuery, notes, results)
        return results
    }

    func resultIndex(in results: [Note]) -> Int {
        results.firstIndex { $0.id == highlightedResult } ?? 0
    }

    func preview(in store: NoteStore) -> Note? {
        let notes = results(in: store)
        return notes.isEmpty ? nil : notes[resultIndex(in: notes)]
    }

    func stepResult(_ step: Int, in store: NoteStore) {
        let notes = results(in: store)
        guard !notes.isEmpty else { return }
        showingResultList = false
        highlightedResult = notes[(resultIndex(in: notes) + step + notes.count) % notes.count].id
    }

    func endSearch() {
        libraryFocus = nil
        searchVisible = false
        searchFocused = false
        searchQuery = ""
        localMatches = []
        localIndex = 0
        highlightedResult = nil
        showingResultList = false
        cachedSearch = nil
        searchScope = .note
        showingLibrary = false
    }

    @Published var showingWelcome = false
    @Published var focusMode = false
    @Published var showingLibrary = false
    @Published var libraryFocus: LibraryRow.ID?
    let libraryCommands = PassthroughSubject<LibraryNavigation.Command, Never>()

    /// Menu actions must never modify the open file while a different row has focus.
    var canActOnOpenNote: Bool {
        guard let id = selectedNoteID, !searchingLibrary else { return false }
        return libraryFocus == nil || libraryFocus == .note(id)
    }

    @Published var highlightedResult: UUID?
    /// In a single pane, the results button expands the preview into the full list.
    @Published var showingResultList = false
    @Published var problem: String?
    /// The clicked row can be different from the open note.
    @Published var pendingDeleteID: UUID?

    /// Dismissing the toast leaves ⌘Z available until another edit takes precedence.
    private(set) var newestDeleteID: UUID?
    @Published private(set) var deleteToastID: UUID?

    func trackDelete(_ id: UUID?) {
        newestDeleteID = id
        if deleteToastID != id { deleteToastID = id }
    }

    func dismissDeleteToast(for id: UUID) {
        if deleteToastID == id { deleteToastID = nil }
    }

    func confirmDelete(_ id: UUID, store: NoteStore) async {
        guard pendingDeleteID == id else { return }
        pendingDeleteID = nil
        let successor = NoteRowFormatting.successorID(afterDeleting: id, in: store.notes)
        do {
            try await store.delete(id)
            if selectedNoteID == id { selectedNoteID = successor }
        } catch NoteStoreError.conflict {
            problem = "This note has unsaved changes. Save them before moving it to the Trash."
        } catch {
            problem = error.localizedDescription
        }
    }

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
        renamingFolder = nil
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
