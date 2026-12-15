import SwiftUI

struct NoteListView: View {
    @ObservedObject var store: NoteStore
    @Binding var selectedID: UUID?
    /// The sidebar's search text. Not empty: a flat list of the matching notes, pinned first, with no reordering.
    @Binding var query: String
    /// Goes up by one to ask for a new folder (`PanelState.newFolderRequest`).
    var newFolderRequest: Int = 0
    /// The folder being renamed; Escape clears it (`PanelController`).
    @Binding var renamingFolder: String?

    @AppStorage(Defaults.collapsedFolders) private var collapsedFolders: String = ""
    @State private var dragged: SidebarItem?
    @State private var problem: String?

    private var pinnedNotes: [Note] { store.notes.filter(\.pinned) }
    /// The notes at the top level that are not pinned.
    private var looseNotes: [Note] { notes(in: nil) }
    private func notes(in folder: String?) -> [Note] { store.notes.filter { !$0.pinned && $0.folder == folder } }

    var body: some View {
        Group {
            if NoteSearch.terms(query).isEmpty {
                allNotes
            } else {
                searchResults
            }
        }
        .onChange(of: newFolderRequest) { _, _ in createFolder() }
        // The panel can be open without the keyboard (the user works in another app); the name field needs it.
        .onChange(of: renamingFolder) { _, name in
            if name != nil { (NSApp.delegate as? AppDelegate)?.panelController.panel?.makeKey() }
        }
        // A note selected from elsewhere (a search, a new note, an undone delete) must show: its folder opens.
        .onChange(of: selectedID) { _, id in
            if let note = store.notes.first(where: { $0.id == id }), !note.pinned, let folder = note.folder { setOpen(folder, true) }
        }
        .alert("That did not work", isPresented: Binding(get: { problem != nil }, set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(problem ?? "")
        }
    }

    private var searchResults: some View {
        let matches = NoteSearch.results(store.notes, query: query)
        return List {
            ForEach(matches) { row($0, snippet: NoteSearch.snippet(for: $0, query: query)) }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)
        .overlay {
            if matches.isEmpty {
                EmptyStateView(symbol: "magnifyingglass", title: "No Matches",
                               message: "No note holds every word you typed.",
                               action: (label: "Clear Search", perform: { query = "" }), compact: true)
            }
        }
    }

    private var allNotes: some View {
        // List(selection:) is backed by NSTableView, which
        // absorbs the first click as a first-responder/focus event in a
        // .nonactivatingPanel — so the first click never reached the
        // selection binding. A plain List + per-row .onTapGesture handles
        // the tap at the SwiftUI level before AppKit's table focus
        // machinery, so the very first click switches the note.
        List {
            if !pinnedNotes.isEmpty {
                Section {
                    ForEach(pinnedNotes) { draggableRow($0) }
                } header: {
                    heading("Pinned", .pinnedHeading)
                }
            }
            ForEach(store.folders, id: \.self) { name in
                folderRow(name)
                if isOpen(name) {
                    ForEach(notes(in: name)) { draggableRow($0) }
                }
            }
            if pinnedNotes.isEmpty && store.folders.isEmpty {
                ForEach(looseNotes) { draggableRow($0) }
            } else {
                // The heading stays when no note is left here: it is where a note is dropped to leave its folder.
                Section {
                    ForEach(looseNotes) { draggableRow($0) }
                } header: {
                    heading("Notes", .notesHeading)
                }
            }
        }
        .listStyle(.sidebar)
        .scrollContentBackground(.hidden)   // let sidebar vibrancy show through
        .animation(.easeInOut(duration: 0.15), value: selectedID)
    }

    // One builder for every note row, so styling and tap behaviour cannot
    // diverge between pinned, folder, top-level and search rows.
    @ViewBuilder
    private func row(_ note: Note, snippet: String? = nil) -> some View {
        // The row draws its own selection and hover highlight.
        NoteRowView(note: note, store: store, selectedID: $selectedID, snippet: snippet, report: { problem = $0 })
            .contentShape(Rectangle())
            .onTapGesture { selectedID = note.id }
    }

    private func draggableRow(_ note: Note) -> some View {
        row(note)
            .onDrag { startDrag(.note(note.id)) }
            .modifier(dropTarget(.note(note.id)))
    }

    private func heading(_ title: String, _ target: SidebarRow) -> some View {
        SidebarSectionLabel(title: title)
            .padding(.leading, 8)   // a List section header sits further left than its rows: line it up with the note titles
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .modifier(dropTarget(target))
    }

    @ViewBuilder
    private func folderRow(_ name: String) -> some View {
        let folder = FolderRowView(
            name: name, count: notes(in: name).count, isOpen: isOpen(name), isRenaming: renamingFolder == name,
            toggle: { withAnimation(.easeInOut(duration: 0.15)) { setOpen(name, !isOpen(name)) } },
            newNote: { run { selectedID = try await store.create(in: name).id } },
            startRename: { renamingFolder = name },
            endRename: { endRename(name, $0) },
            delete: { run { try await store.deleteFolder(name) } })
        if renamingFolder == name {
            folder   // not draggable: a drag in the text field selects text
        } else {
            folder.onDrag { startDrag(.folder(name)) }.modifier(dropTarget(.folder(name)))
        }
    }

    // MARK: - Drag and drop

    private func dropTarget(_ row: SidebarRow) -> SidebarDropTarget {
        SidebarDropTarget(row: row, store: store, dragged: $dragged) { drop in
            run {
                switch drop {
                case .note(let id, let folder, let pinned, let before):
                    try await store.place(id, in: folder, pinned: pinned, before: before)
                case .folder(let name, let before):
                    try await store.moveFolder(name, before: before)
                }
            }
        }
    }

    private func startDrag(_ item: SidebarItem) -> NSItemProvider {
        dragged = item
        let provider = NSItemProvider()
        provider.registerDataRepresentation(forTypeIdentifier: SidebarItem.dragType.identifier, visibility: .all) { done in
            done(Data(), nil)   // the drop reads `dragged`
            return nil
        }
        return provider
    }

    // MARK: - Folders

    private func isOpen(_ name: String) -> Bool { !collapsedFolders.split(separator: "/").contains { $0 == name } }

    private func setOpen(_ name: String, _ open: Bool) {
        guard isOpen(name) != open else { return }
        var closed = collapsedFolders.split(separator: "/").map(String.init).filter { $0 != name }
        if !open { closed.append(name) }
        collapsedFolders = closed.joined(separator: "/")
    }

    private func createFolder() {
        query = ""   // search results do not show folders
        run {
            let name = try await store.createFolder()
            setOpen(name, true)
            renamingFolder = name
        }
    }

    private func endRename(_ name: String, _ typed: String) {
        guard renamingFolder == name else { return }   // Return and the focus leaving both end it
        renamingFolder = nil
        guard !typed.trimmingCharacters(in: .whitespaces).isEmpty, typed != name else { return }
        let wasOpen = isOpen(name)
        run {
            let new = try await store.renameFolder(name, to: typed)
            setOpen(name, true)   // forget the old name
            setOpen(new, wasOpen)
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        Task { @MainActor in
            do { try await work() } catch { problem = Self.message(for: error) }
        }
    }

    static func message(for error: Error) -> String {
        if case NoteStoreError.folderHoldsOtherFiles = error {
            return "The folder holds other files, maybe hidden ones, so it was not deleted. Open the notes folder in Finder to see them (⇧⌘. shows hidden files)."
        }
        return error.localizedDescription
    }
}
