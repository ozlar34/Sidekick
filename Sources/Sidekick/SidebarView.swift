import AppKit
import SwiftUI

struct SidebarView: View {
    @ObservedObject var store: NoteStore
    @ObservedObject var panelState: PanelState
    @AppStorage(Defaults.lastSelectedNoteFilename) private var lastSelectedNoteFilename: String = ""
    @AppStorage(Defaults.sidebarWidth) private var sidebarWidth: Double = Double(PanelSizes.defaultSidebarWidth)
    @State private var showMissingFolderSheet = false
    @State private var createError: Bool = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
                .opacity(panelState.showingSettings ? 0 : 1)
                .disabled(panelState.showingSettings || store.changingFolder)
                .allowsHitTesting(!panelState.showingSettings)
                // Scope visibility to this group so showing it does not also expose
                // the offscreen library or controls behind the formatting menu.
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Workspace")
                .accessibilityHidden(panelState.showingSettings)
                .overlay {
                    if panelState.showingSettings {
                        SettingsView(store: store, panelState: panelState, back: { panelController?.closeSettings() })
                            .transition(.opacity)
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: panelState.showingSettings)
        }
    }

    private func header(compact: Bool, overlay: Bool) -> some View {
        HStack(spacing: 0) {
            if overlay {
                Button { panelState.showingLibrary = false; panelController?.focusEditor() } label: {
                    Image(systemName: "chevron.left").frame(width: 26, height: 26)
                }.buttonStyle(.plain).help("Back to note").accessibilityLabel("Back to note")
            }
            if !compact {
                Text("Notes")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.primary)
                    .accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            Button { panelController?.beginSearch(allNotes: true) } label: {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 13, weight: .medium))
                    .frame(width: 26, height: 26).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.secondary)
            .help("Search All Notes")
            .accessibilityLabel("Search All Notes")
            if compact { Spacer(minLength: 0) }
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
            .help("New Note (⌘T)")
            .accessibilityLabel("New Note")
            if compact { Spacer(minLength: 0) }
        }
        .padding(.horizontal, compact ? 6 : 12)
        .padding(.vertical, 8)
    }

    // A click outside Aa dismisses it without changing the note or moving the caret.
    @ViewBuilder private var formattingDismissal: some View {
        if panelState.formatting != nil {
            Color.clear.contentShape(Rectangle()).onTapGesture { panelState.formatting = nil }
                .accessibilityHidden(true)
        }
    }

    private func content(panelWidth: CGFloat) -> some View {
        let layout = panelState.layout(at: panelWidth)
        let split = layout == .split
        let results = panelState.results(in: store)
        let preview = !split && panelState.showingResultList ? nil : panelState.preview(in: store)
        let overlay = !split && panelState.showingLibrary && preview == nil
        let width = split ? min(panelWidth - 300, PanelSizes.sidebarWidth(wanted: sidebarWidth, panelWidth: panelWidth)) : panelWidth
        let compact = width < 172
        // Search replaces its preview immediately as the query changes.
        let slide = layout == .compact && !panelState.searchVisible && !Glide.reduced(reduceMotion)
        let motion = slide ? Glide.animation(reduceMotion: reduceMotion) : nil
        return VStack(spacing: 0) {
            if panelState.searchVisible {
                NoteSearchBar(state: panelState, store: store)
                    .accessibilityHidden(panelState.formatting != nil)
                    .overlay { formattingDismissal }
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
                                       action: (label: split ? "New Note (⌘T)" : "Show Notes", perform: {
                                           if split { createNote() } else { panelState.showingLibrary = true }
                                       }))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(.textBackgroundColor))
                // Leave the native scroll view in place. Moving its backing layer while
                // swapping text storage can leave a stale region below a shorter note.
                .opacity(preview != nil || (overlay && !slide) ? 0 : 1)
                .animation(motion) { pane in
                    pane.opacity(overlay && slide ? 0 : 1)
                }
                .disabled(overlay || preview != nil)
                .allowsHitTesting(!overlay && preview == nil)
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Note editor")
                .accessibilityHidden(overlay || preview != nil)
                .overlay {
                    if let preview {
                        SearchPreviewView(note: preview, query: panelState.libraryQuery,
                                          originalTitle: preview.id == selectedNote?.id ? nil : selectedNote?.title,
                                          showList: split ? nil : { panelState.showingResultList = true },
                                          cancel: { panelController?.closeSearch() },
                                          open: { panelController?.openSearchResult(preview.id) })
                    }
                }
                .padding(.leading, split ? width : 0)

                ZStack {
                    SidebarSurface()
                    VStack(spacing: 0) {
                        if !panelState.searchingLibrary {
                            header(compact: compact, overlay: overlay)
                        } else if !results.isEmpty {
                            HStack {
                                Text("Results").font(.system(size: 15, weight: .bold))
                                Spacer(minLength: 2)
                                if !split && panelState.showingResultList {
                                    Button { panelState.showingResultList = false } label: {
                                        Label("Preview", systemImage: "eye").font(.system(size: 12, weight: .medium))
                                    }
                                    .buttonStyle(.plain).foregroundStyle(.tint)
                                } else {
                                    Text(results.count == 1 ? "1 note" : "\(results.count) notes")
                                        .font(.system(size: 12)).foregroundStyle(.secondary)
                                }
                            }
                            .lineLimit(1).minimumScaleFactor(0.8)
                            .padding(.horizontal, 12).frame(height: 42)
                        }
                        NoteListView(store: store, selectedID: $panelState.selectedNoteID, query: Binding(get: { panelState.libraryQuery }, set: { panelState.searchQuery = $0 }),
                                     newFolderRequest: panelState.newFolderRequest, renamingFolder: $panelState.renamingFolder,
                                     openResult: { panelController?.openSearchResult($0) },
                                     panelState: panelState, resultsHidden: !split && preview != nil)
                    }
                }
                .accessibilityElement(children: .contain)
                .accessibilityLabel("Notes")
                .accessibilityHidden((!split && !overlay) || panelState.formatting != nil)
                .frame(width: width)
                .overlay(alignment: .trailing) {
                    if split { sidebarDividerHandle(panelWidth: panelWidth) }
                }
                .overlay { formattingDismissal }
                .opacity(split || overlay || slide ? 1 : 0)
                .geometryGroup()
                .offset(x: slide && !overlay ? -panelWidth : 0)
                .animation(motion, value: panelState.showingLibrary)
                .allowsHitTesting(split || overlay)
            }
        }
        .overlay(alignment: .bottom) {
            ZStack {
                if let id = panelState.deleteToastID {
                    UndoDeleteToast(undo: {
                        guard panelState.newestDeleteID == id else { return }
                        undoLastDelete(store: store, panelState: panelState)
                    }, dismiss: { panelState.dismissDeleteToast(for: id) })
                    .id(id)
                    .transition(Glide.reduced(reduceMotion) ? .opacity : .opacity.combined(with: .offset(y: 8)))
                }
            }
            .animation(Glide.animation(reduceMotion: reduceMotion), value: panelState.deleteToastID)
            .padding(.bottom, overlay ? 14 : 50)
        }
        .onChange(of: panelState.pendingDeleteID) { _, id in
            panelController?.presentDeleteConfirmation(for: id)
        }
        .onChange(of: split) { _, isSplit in
            panelState.showingLibrary = !isSplit && (panelState.libraryFocus != nil || (panelState.searchFocused && panelState.searchScope == .all) || panelState.renamingFolder != nil)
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
            panelState.dismissEditorControls()
            panelState.pendingDeleteID = nil
            guard let id, !NoteSearch.terms(panelState.libraryQuery).isEmpty,
                  !NoteSearch.results(store.notes, query: panelState.searchQuery).contains(where: { $0.id == id })
            else { return }
            panelState.searchQuery = ""
        }
        .onChange(of: store.folderMissing) { _, missing in
            if missing { showMissingFolderSheet = true }
        }
        // A manual summon can race the initial scan. Restore on the first non-empty publish.
        // Guard relaxed to also reassign when selectedID references a
        // UUID no longer in newNotes (post-delete or post-external-deletion
        // reconcile). This also covers external deletions via the folder watcher.
        .onChange(of: store.notes) { oldNotes, newNotes in
            // A rename, move or external deletion must not leave the question pointing to another file.
            if let id = panelState.pendingDeleteID,
               oldNotes.map(\.filename) != newNotes.map(\.filename) || !newNotes.contains(where: { $0.id == id }) {
                panelState.pendingDeleteID = nil
            }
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

/// Opens Settings inside the panel.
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
