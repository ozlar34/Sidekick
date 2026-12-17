import AppKit
import SwiftUI

struct SidebarView: View {
    @ObservedObject var store: NoteStore
    @ObservedObject var panelState: PanelState
    @AppStorage(Defaults.lastSelectedNoteFilename) private var lastSelectedNoteFilename: String = ""
    @AppStorage(Defaults.sidebarWidth) private var sidebarWidth: Double = Double(PanelSizes.defaultSidebarWidth)
    @State private var showMissingFolderSheet = false
    @State private var createError: Bool = false
    /// The delete whose undo bar has had its time; the delete itself can still be undone with ⌘Z.
    @State private var undoBarTimedOut: UUID?
    @State private var undoHovered = false

    private var panelController: PanelController? {
        (NSApp.delegate as? AppDelegate)?.panelController
    }

    private var selectedNote: Note? {
        guard let id = panelState.selectedNoteID else { return nil }
        return store.notes.first(where: { $0.id == id })
    }

    private func sidebarDividerHandle(panelWidth: CGFloat) -> some View {
        let handle = ResizeHandleView(
            onDrag: { (newWidth: CGFloat) in
                sidebarWidth = min(panelWidth - 300, PanelSizes.sidebarWidth(wanted: newWidth, panelWidth: panelWidth))
            },
            onDragEnd: {},
            // The drag starts from the width that is shown, which a narrow panel can make smaller than the saved one.
            startWidthProvider: { min(panelWidth - 300, PanelSizes.sidebarWidth(wanted: sidebarWidth, panelWidth: panelWidth)) },
            growsRight: true
        )
        return handle.frame(width: 6)
    }

    var body: some View {
        // The sidebar's width depends on the panel's width: a narrow panel takes room from the sidebar, not the editor.
        GeometryReader { geometry in
            content(panelWidth: geometry.size.width)
        }
    }

    // The three buttons are grey, so the "Notes" label is the one thing that stands out here.
    private func header(compact: Bool, overlay: Bool) -> some View {
        HStack(spacing: 0) {
            if overlay {
                Button { panelState.showingLibrary = false; panelController?.focusEditor() } label: {
                    Image(systemName: "chevron.left").frame(width: 26, height: 26)
                }.buttonStyle(.plain).help("Back to note").accessibilityLabel("Back to note")
            }
            if !compact {
                Text("Notes")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.primary)
            }
            Spacer(minLength: 0)
            if overlay && !panelState.searchVisible {
                Button { panelController?.beginSearch() } label: {
                    Image(systemName: "magnifyingglass").frame(width: 26, height: 26)
                }.buttonStyle(.borderless).help("Find (⌘F)").accessibilityLabel("Find")
            }
            SettingsButton()
                .foregroundStyle(.secondary)
            if compact { Spacer(minLength: 0) }
            Button { panelState.newFolderRequest += 1 } label: {
                Image(systemName: "folder.badge.plus")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("New Folder (⇧⌘N)")
            .accessibilityLabel("New Folder")
            if compact { Spacer(minLength: 0) }
            Button(action: createNote) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .semibold))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(Color.accentColor)
            .help("New Note (⌘N)")
            .accessibilityLabel("New Note")
            if compact { Spacer(minLength: 0) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
    }

    private func content(panelWidth: CGFloat) -> some View {
        let layout = panelState.layout(at: panelWidth)
        let split = layout == .split
        let overlay = !split && panelState.showingLibrary
        let width = split ? min(panelWidth - 300, PanelSizes.sidebarWidth(wanted: sidebarWidth, panelWidth: panelWidth)) : panelWidth
        let compact = width < 150
        return VStack(spacing: 0) {
            if panelState.searchVisible {
                NoteSearchBar(state: panelState, store: store)
                    .overlay(alignment: .bottom) {
                        Rectangle().fill(Color.primary.opacity(0.13)).frame(height: 1)
                    }
            }
            ZStack(alignment: .leading) {
                Group {
                    if let note = selectedNote ?? (store.notes.isEmpty ? store.draft : nil) {
                        EditorPaneView(store: store, panelState: panelState, note: note, selectedID: $panelState.selectedNoteID,
                                       layout: layout, toggleSidebar: { toggleSidebar(in: layout) })
                    } else {
                        EmptyStateView(symbol: "sidebar.left", title: "No Note Selected",
                                       message: "Choose an existing note or start a new one.",
                                       action: (label: split ? "New Note (⌘N)" : "Show Notes", perform: {
                                           if split { createNote() } else { panelState.showingLibrary = true }
                                       }))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.textBackgroundColor))
                .opacity(overlay ? 0 : 1)
                .allowsHitTesting(!overlay)
                .accessibilityHidden(overlay)
                .padding(.leading, split ? width : 0)

                ZStack {
                    SidebarSurface()
                    VStack(spacing: 0) {
                        header(compact: compact, overlay: overlay)
                        NoteListView(store: store, selectedID: $panelState.selectedNoteID, query: Binding(get: { panelState.libraryQuery }, set: { panelState.searchQuery = $0 }),
                                     newFolderRequest: panelState.newFolderRequest, renamingFolder: $panelState.renamingFolder,
                                     openResult: { panelController?.openSearchResult($0) },
                                     panelState: panelState)
                    }
                }
                .frame(width: width)
                .overlay(alignment: .trailing) {
                    if split { sidebarDividerHandle(panelWidth: panelWidth) }
                }
                .opacity(split || overlay ? 1 : 0)
                .accessibilityHidden(!split && !overlay)
                .allowsHitTesting(split || overlay)
            }
            if let deleted = store.lastDeleted, deleted.id != undoBarTimedOut {
                UndoDeleteBar(deleted: deleted) { undoLastDelete(store: store, panelState: panelState) }
                    .onHover { undoHovered = $0 }
                    .task(id: undoHovered ? nil : deleted.id) {
                        guard !undoHovered else { return }
                        try? await Task.sleep(for: UndoDeleteBar.shownFor)
                        if !Task.isCancelled { undoBarTimedOut = deleted.id }
                    }
            }
        }
        .onChange(of: store.lastDeleted?.id) { _, id in
            if id == nil { undoBarTimedOut = nil; undoHovered = false }
        }
        .onChange(of: split) { _, isSplit in
            panelState.showingLibrary = !isSplit && ((panelState.searchFocused && panelState.searchScope == .all) || panelState.renamingFolder != nil)
        }
        .alert("Sidekick couldn’t complete the action", isPresented: Binding(
            get: { panelState.problem != nil }, set: { if !$0 { panelState.problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(panelState.problem ?? "") }
        .overlay(alignment: .leading) {
            ResizeHandleView(
                onDrag: { newWidth in panelController?.resizePanel(to: newWidth) },
                onDragEnd: { panelController?.saveWidth() }
            )
            .frame(width: 6)
        }
        .onAppear {
            if let restored = SelectionMemory.restored(lastFilename: lastSelectedNoteFilename, in: store.notes) {
                panelState.selectedNoteID = restored
            } else if panelState.selectedNoteID == nil {
                panelState.selectedNoteID = store.notes.first?.id
            }
            // Check whether the configured notes folder exists
            let folder = store.notesFolderURL
            var isDir: ObjCBool = false
            let exists = FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir)
            if !exists || !isDir.boolValue {
                showMissingFolderSheet = true
            }
        }
        // Remembered by filename, so a rename of the selected note updates it too.
        .onChange(of: selectedNote?.filename) { _, new in
            if let new { lastSelectedNoteFilename = new }   // a momentarily empty list must not forget it
        }
        // A note selected outside the search results (a new note, a delete's successor) must show in the sidebar.
        .onChange(of: panelState.selectedNoteID) { _, id in
            guard let id, !NoteSearch.terms(panelState.libraryQuery).isEmpty,
                  !NoteSearch.results(store.notes, query: panelState.searchQuery).contains(where: { $0.id == id })
            else { return }
            panelState.searchQuery = ""
        }
        .onChange(of: store.folderMissing) { _, missing in
            if missing { showMissingFolderSheet = true }
        }
        // store.notes is empty on first appearance because
        // applicationDidFinishLaunching kicks off reload() in a detached
        // Task. Without this, the last selected note can never be restored —
        // the onAppear contains(where:) check already failed against an
        // empty array. Restore on the first non-empty publish.
        // Guard relaxed to also reassign when selectedID references a
        // UUID no longer in newNotes (post-delete or post-external-deletion
        // reconcile). Belt-and-suspenders on top of the NoteRowView delete
        // action's successor write — covers external deletions via watcher.
        .onChange(of: store.notes) { _, newNotes in
            let isStale = panelState.selectedNoteID != nil && !newNotes.contains(where: { $0.id == panelState.selectedNoteID })
            guard panelState.selectedNoteID == nil || isStale else { return }
            if !newNotes.isEmpty {
                if let restored = SelectionMemory.restored(lastFilename: lastSelectedNoteFilename, in: newNotes) {
                    panelState.selectedNoteID = restored
                } else {
                    panelState.selectedNoteID = newNotes.first?.id
                }
            } else {
                panelState.selectedNoteID = nil
            }
        }
        .alert("Could not create note", isPresented: $createError) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("Check disk permissions and that the notes folder is writable.")
        }
        .sheet(isPresented: $showMissingFolderSheet) {
            VStack(spacing: 16) {
                Text("Notes Folder Not Found").font(.system(size: 13, weight: .semibold))
                Text("The notes folder could not be found. Create it now or choose a different location.")
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("Choose Folder...") { chooseFolder() }
                        .buttonStyle(.bordered)
                    Button("Create Folder") { createFolder() }
                        .buttonStyle(.borderedProminent)
                }
            }
            .padding(24)
            .frame(width: 360)
        }
    }

    private func toggleSidebar(in layout: PanelState.Layout) {
        if layout == .compact {
            panelState.showingLibrary.toggle()
            if panelState.showingLibrary { panelController?.panel?.makeFirstResponder(nil) }
        } else {
            panelState.showingLibrary = false
            panelState.focusMode.toggle()
            panelController?.focusEditor()
        }
    }

    private func createNote() {
        Task { @MainActor in
            do {
                let note = try await store.create()
                panelState.selectNew(note.id)
            } catch {
                NSLog("[Sidekick] create failed: \(error.localizedDescription)")
                createError = true
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            showMissingFolderSheet = false
            Task {
                do {
                    try await store.rebind(to: url)
                } catch {
                    NSLog("[Sidekick] chooseFolder rebind failed: \(error.localizedDescription)")
                }
            }
        }
    }

    private func createFolder() {
        let target = StorageLocation.defaultNotesFolder
        showMissingFolderSheet = false
        Task {
            do {
                try await store.rebind(to: target)
            } catch {
                NSLog("[Sidekick] createFolder rebind failed: \(error.localizedDescription)")
            }
        }
    }
}

/// The sidebar's background: the frosted sidebar material, which shows what is behind the panel blurred and tinted.
/// Behind-window blending works in a borderless panel because the panel is not opaque (`SidekickPanel`). The state is
/// forced to active: a non-activating panel would otherwise draw the flat gray inactive look.
struct SidebarSurface: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let v = NSVisualEffectView()
        v.material = .sidebar
        v.blendingMode = .behindWindow
        v.state = .active
        return v
    }
    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}

/// Opens the Settings window.
struct SettingsButton: View {
    var body: some View {
        Button {
            (NSApp.delegate as? AppDelegate)?.openSettings()
        } label: {
            Image(systemName: "gearshape")
                .font(.system(size: 13, weight: .medium))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("Settings (⌘,)")
        .accessibilityLabel("Settings")
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Empty") {
    let store = PreviewFixtures.makeStore()
    let panelState = PanelState()
    return SidebarView(store: store, panelState: panelState)
}

#Preview("Populated") {
    let store = PreviewFixtures.makeStore(notes: PreviewFixtures.sampleNotes())
    let panelState = PanelState()
    panelState.selectedNoteID = store.notes.first?.id
    return SidebarView(store: store, panelState: panelState)
}
#endif
