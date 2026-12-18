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
    let openResult: (UUID) -> Void
    @ObservedObject var panelState: PanelState
    var resultsHidden = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @AppStorage(Defaults.collapsedFolders) private var collapsedFolders: String = ""
    // A single day-change observer keeps all visible timestamps current across midnight.
    @State private var referenceDay = Date()
    @State private var dragged: SidebarItem?
    @State private var lastPinChange: UUID?
    @State private var problem: String?
    @State private var creatingFromSearch = false

    private var pinnedNotes: [Note] { store.notes.filter(\.pinned) }
    @Namespace private var selection
    @AccessibilityFocusState private var accessibleRow: LibraryRow.ID?
    private func notes(in folder: String?) -> [Note] { store.notes.filter { !$0.pinned && $0.folder == folder } }

    var body: some View {
        ScrollViewReader { reader in
            if NoteSearch.terms(query).isEmpty {
                allNotes
                    .onChange(of: selectedID, initial: true) { _, id in
                        guard let id else { return }
                        // Wait for a newly inserted row or an opened folder. A nil anchor
                        // scrolls only far enough to reveal a row outside the viewport.
                        DispatchQueue.main.async { reader.scrollTo(LibraryRow.ID.note(id)) }
                    }
                    .onChange(of: panelState.libraryFocus, initial: true) { _, focus in
                        guard let focus else { accessibleRow = nil; return }
                        DispatchQueue.main.async {
                            guard panelState.libraryFocus == focus else { return }
                            reader.scrollTo(focus)
                            accessibleRow = focus
                        }
                    }
                    .onChange(of: renamingFolder) { _, name in
                        // A new folder below the viewport needs to mount before its text field can focus.
                        guard let name else { return }
                        DispatchQueue.main.async { reader.scrollTo(LibraryRow.ID.folder(name)) }
                    }
            } else if panelState.results(in: store).isEmpty {
                SearchEmptyView(title: TitleRules.fileBase(forTitle: query), create: createFromSearch) {
                    query = ""
                    panelState.searchFocusRequest += 1
                }
                .disabled(creatingFromSearch)
            } else if !resultsHidden {
                searchResults
                    .onChange(of: panelState.preview(in: store)?.id, initial: true) { _, id in
                        if let id { DispatchQueue.main.async { reader.scrollTo(id) } }
                    }
            }
        }
        .onReceive(panelState.libraryCommands, perform: navigate)
        .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged)) { _ in
            referenceDay = Date()
        }
        .onChange(of: newFolderRequest) { _, _ in createFolder() }
        // The panel can be open without the keyboard (the user works in another app); the name field needs it.
        .onChange(of: renamingFolder) { _, name in
            if name != nil {
                panelState.libraryFocus = nil
                if !HeadlessMode.isOn { (NSApp.delegate as? AppDelegate)?.panelController.panel?.makeKey() }
            }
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
        let matches = panelState.results(in: store)
        let active = panelState.preview(in: store)?.id
        let terms = NoteSearch.terms(query)
        return List {
            ForEach(matches) { note in
                row(note, compactTitle: nil, terms: terms,
                    resultID: active, first: matches.first?.id == note.id, last: matches.last?.id == note.id)
                    .id(note.id)
                    .listRowInsets(EdgeInsets(top: 0, leading: 1, bottom: 0, trailing: 1))
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
    }

    private var collapsed: Set<String> { Set(collapsedFolders.split(separator: "/").map(String.init)) }
    private var visibleRows: [LibraryRow] {
        LibraryRow.visible(notes: store.notes, folders: store.folders, collapsed: collapsed, renaming: renamingFolder)
    }

    private func navigate(_ command: LibraryNavigation.Command) {
        let navigation = LibraryNavigation(entries: visibleRows, collapsed: collapsed)
        let selected = store.notes.first { $0.id == selectedID }
        switch navigation.action(command, focus: panelState.libraryFocus, selected: selected) {
        case .focus(let id): panelState.libraryFocus = id
        case .expand(let name, let open):
            panelState.libraryFocus = .folder(name)
            setOpen(name, open)
        case .open(let id):
            if let note = store.notes.first(where: { $0.id == id }) { activate(note, searching: false) }
        case .create(let name): createNote(in: name)
        case nil: break
        }
    }

    private var allNotes: some View {
        let entries = visibleRows
        let motion = Glide.animation(reduceMotion: reduceMotion)
        return ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(entries) { entry in
                    libraryItem(entry)
                        .accessibilityFocused($accessibleRow, equals: entry.id)
                        // A moving note must cover the rows and folder labels it passes over.
                        .zIndex(entry.id == lastPinChange.map(LibraryRow.ID.note) ? 1 : 0)
                        .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: -8)),
                                                removal: .opacity.combined(with: .offset(x: -12))))
                }
            }
            .padding(.horizontal, 9)
            .padding(.bottom, 8)
            .animation(motion, value: entries.map(\.id))
            .animation(motion, value: selectedID)
            .onChange(of: entries.map(\.id)) { _, ids in
                guard let focus = panelState.libraryFocus, !ids.contains(focus) else { return }
                if ids.isEmpty || ids == [.unsorted] {
                    panelState.libraryFocus = nil
                    if !panelState.showingLibrary { (NSApp.delegate as? AppDelegate)?.panelController.focusEditor() }
                } else {
                    navigate(.begin)
                }
            }
            .onChange(of: pinnedNotes.map(\.id)) { old, new in
                lastPinChange = Set(old).symmetricDifference(new).first
            }
        }
    }

    @ViewBuilder
    private func libraryItem(_ entry: LibraryRow) -> some View {
        switch entry {
        case .pinned:
            heading("Pinned", icon: "pin.fill", .pinnedHeading)
        case .folder(let name, let count):
            folderRow(name, count: count)
                .modifier(LibraryHighlight(active: panelState.libraryFocus == entry.id))
                .padding(.vertical, 4)
        case .empty(let name):
            Button { createNote(in: name) } label: {
                ViewThatFits(in: .horizontal) {
                    Label("New note here", systemImage: "plus").fixedSize()
                    Text("New note")
                }
                .font(.system(size: 11))
                .foregroundStyle(.secondary)
                .padding(.leading, 6)
                .frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .modifier(LibraryHighlight(active: panelState.libraryFocus == entry.id))
            .accessibilityLabel("New note in \(name)")
            .modifier(dropTarget(.folder(name)))
        case .unsorted:
            // Keep the drop target even when every note is in a folder.
            heading(NoteRowFormatting.unsorted, icon: "tray.fill", .notesHeading)
        case .note(let note, let label, let first, let last):
            let reduced = Glide.reduced(reduceMotion)
            row(note, compactTitle: label, first: first, last: last)
                .onDrag { startDrag(.note(note.id)) }
                .modifier(dropTarget(.note(note.id)))
                .keyframeAnimator(initialValue: 0.0, trigger: note.pinned) { row, lift in
                    let amount = reduced ? 0 : lift
                    row.scaleEffect(1 + 0.015 * amount)
                        .shadow(color: .black.opacity(0.14 * amount), radius: 5, y: 3)
                } keyframes: { _ in
                    CubicKeyframe(1, duration: Glide.duration * 0.4)
                    CubicKeyframe(0, duration: Glide.duration * 0.6)
                }
        }
    }

    // One builder for every note row, so styling and tap behaviour cannot
    // diverge between pinned, folder, top-level and search rows.
    @ViewBuilder
    private func row(_ note: Note, compactTitle: NoteRowFormatting.CompactTitle?,
                     terms: [String] = [], resultID: UUID? = nil,
                     first: Bool = true, last: Bool = true) -> some View {
        // The row draws its own selection and hover highlight.
        let active = terms.isEmpty ? selectedID : resultID
        NoteRowView(note: note, store: store, selectedID: active, selection: terms.isEmpty ? selection : nil, referenceDay: referenceDay,
                    snippet: terms.isEmpty ? nil : NoteSearch.rowSnippet(for: note, query: query),
                    compactTitle: compactTitle, searchTerms: terms,
                    first: first, last: last, keyboardFocused: terms.isEmpty && panelState.pendingDeleteID == nil && panelState.libraryFocus == .note(note.id),
                    report: { problem = $0 },
                    requestDelete: { panelState.pendingDeleteID = note.id })
            .background(NoteRowTarget(id: note.id))
            .overlay {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(Color.red.opacity(0.06))
                    .strokeBorder(Color.red.opacity(0.45), lineWidth: 1)
                    .opacity(panelState.pendingDeleteID == note.id ? 1 : 0)
                    .animation(Glide.animation(reduceMotion: reduceMotion), value: panelState.pendingDeleteID)
                    .allowsHitTesting(false)
            }
            .contentShape(Rectangle())
            .onTapGesture { activate(note, searching: !terms.isEmpty) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(active == note.id ? [.isButton, .isSelected] : .isButton)
            .accessibilityAction { activate(note, searching: !terms.isEmpty) }
            .accessibilityAction(named: Text("Move Up")) { move(note, down: false) }
            .accessibilityAction(named: Text("Move Down")) { move(note, down: true) }
    }

    private func move(_ note: Note, down: Bool) {
        let group = note.pinned ? pinnedNotes : notes(in: note.folder)
        guard let i = group.firstIndex(where: { $0.id == note.id }),
              group.indices.contains(i + (down ? 1 : -1)) else { return }
        let target = i + (down ? 2 : -1)
        let before = group.indices.contains(target) ? group[target].id : nil
        run { try await store.place(note.id, in: note.folder, pinned: note.pinned, before: before) }
    }

    private func activate(_ note: Note, searching: Bool) {
        let controller = (NSApp.delegate as? AppDelegate)?.panelController
        controller?.focusEditor()  // finish editing the old filename before switching bindings
        panelState.showingLibrary = false
        if searching { openResult(note.id) }
        else { selectedID = note.id }
    }

    private func heading(_ title: String, icon: String, _ target: SidebarRow) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.system(size: target == .pinnedHeading ? 11 : 13))
                .foregroundStyle(.secondary)
                .frame(width: 15)
                .accessibilityHidden(true)
            SidebarSectionLabel(title: title)
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 25, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityAddTraits(.isHeader)
        .modifier(dropTarget(target))
        .padding(.vertical, 4)
    }

    @ViewBuilder
    private func folderRow(_ name: String, count: Int) -> some View {
        let folder = FolderRowView(
            name: name, count: count, isOpen: isOpen(name), isRenaming: renamingFolder == name,
            toggle: { setOpen(name, !isOpen(name)) },
            newNote: { createNote(in: name) },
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

    private func createFromSearch() {
        guard !creatingFromSearch, panelState.searchingLibrary, panelState.results(in: store).isEmpty else { return }
        let title = query
        creatingFromSearch = true
        run {
            defer { creatingFromSearch = false }
            panelState.selectNew(try await store.create(title: title).id)
        }
    }

    // MARK: - Folders

    private func createNote(in name: String) {
        run { panelState.selectNew(try await store.create(in: name).id) }
    }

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
