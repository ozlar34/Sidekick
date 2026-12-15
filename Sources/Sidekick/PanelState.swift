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
    @Published var selectedNoteID: UUID? = nil
    /// The sidebar's search text. Empty: the sidebar shows every note.
    @Published var searchQuery: String = ""
    /// Goes up by one each time Search All Notes (⇧⌘F) asks the sidebar to focus its search field.
    @Published var searchFocusRequest: Int = 0
    /// Goes up by one each time New Folder (⇧⌘N, or the sidebar's folder button) asks the list to make a folder.
    @Published var newFolderRequest: Int = 0
    /// The folder whose name is a text field in the sidebar.
    @Published var renamingFolder: String? = nil
}
