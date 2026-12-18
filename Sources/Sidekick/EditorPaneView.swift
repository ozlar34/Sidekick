import AppKit
import SwiftUI

struct EditorPaneView: View {
    @ObservedObject var store: NoteStore
    @ObservedObject var panelState: PanelState
    let note: Note
    @Binding var selectedID: UUID?
    var layout: PanelState.Layout = .split
    var toggleSidebar: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var localTitle: String = ""
    @Environment(\.setDocumentEdited) private var setDocumentEdited
    /// The open note whose callbacks this pane currently listens to.
    @State private var boundOpenNote: OpenNote?

    /// Publishes the editor's text view (toolbar commands, focus) and what the toolbar shows for the caret.
    @StateObject private var editorController = EditorController()

    // The title is an NSViewRepresentable wrapping NSTextField so we can
    // intercept Tab via NSTextFieldDelegate.control(_:textView:doCommandBy:).
    // SwiftUI's .onKeyPress(.tab) on TextField does not fire on macOS — the
    // underlying NSTextField field editor consumes Tab as `insertTab:` for
    // focus traversal before the SwiftUI modifier sees the key.
    @StateObject private var titleController = TitleFieldController()

    // Whether the open note has unsaved edits (reported by `OpenNote.onDirtyChange`). Decides external-change
    // handling: a note with nothing to lose reloads silently, the conflict banner shows only when a reload
    // would discard edits.
    @State private var hasPendingEdits: Bool = false

    /// The open note owns the text: nothing about it passes through view state.
    @ViewBuilder private var editorBody: some View {
        if let open = store.openNote(note.id) {
            NoteEditorView(openNote: open, controller: editorController)
        }
    }

    private var hasOptionalTitle: Bool {
        note.body.isEmpty && TitleRules.isPlaceholder(localTitle)
    }

    var body: some View {
        let fade = layout == .split && !Glide.reduced(reduceMotion)
        VStack(spacing: 0) {
            if let notice = store.migrationNotice { MigrationNoticeStrip(text: notice) }
            // External-edit conflict banner, top of editor: shown when the file changed on disk and the open
            // note has unsaved edits (reloading would discard them). The safe case reloads silently via
            // autoReloadIfSafe(). A closing Divider separates the strip from the title zone.
            if let open = store.openNote(note.id) {
                ConflictBannerView(openNote: open) {
                    Task {
                        do {
                            if let copy = try await store.saveConflictCopy(open), selectedID == open.id { selectedID = copy }
                        } catch { panelState.problem = error.localizedDescription }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    if layout == .compact {
                        Button(action: toggleSidebar) {
                            Label("Notes", systemImage: "sidebar.left")
                                .font(.system(size: 12, weight: .medium))
                        }.buttonStyle(.plain).foregroundStyle(Color.accentColor)
                        .fixedSize().help("Browse Notes (⌥⌘S)")
                        .accessibilityHint("Option Command S")
                    }
                    TitleField(
                        text: $localTitle,
                        placeholder: "Untitled",
                        font: NSFont.systemFont(ofSize: 20, weight: hasOptionalTitle ? .medium : .bold),
                        textColor: hasOptionalTitle ? .secondaryLabelColor : .labelColor,
                        controller: titleController, onTab: focusBody, onSubmit: focusBody, onCommit: commitTitle
                    )
                    .accessibilityLabel("Note title")
                    .help("Rename “" + localTitle + ".md”")
                    .frame(height: 29)
                    .overlay {
                        let accent = colorScheme == .dark ? Color.panelAction(in: colorScheme) : Color.accentColor
                        let outline = RoundedRectangle(cornerRadius: 8, style: .continuous)
                        outline.strokeBorder(accent, lineWidth: 2)
                            .background(outline.stroke(accent.opacity(0.12), lineWidth: 4))
                            .padding(.horizontal, -5)
                            .padding(.vertical, -1)
                            .opacity(titleController.hasFocus ? 1 : 0)
                            .animation(Glide.animation(reduceMotion: reduceMotion), value: titleController.hasFocus)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    .onChange(of: localTitle) { _, value in
                        guard value != note.title, boundOpenNote?.id == note.id else { return }
                        boundOpenNote?.setTitle(value)
                    }
                    .onChange(of: note.title) { _, name in
                        if localTitle != name { localTitle = name }
                    }
                }
                HStack(spacing: 8) {
                    if hasOptionalTitle && note.id != store.draft.id {
                        Text(note.folder.map { "Title optional · " + $0 } ?? "Title optional · ⇧Tab to rename")
                            .font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    } else if let meta = Self.meta(for: note) {
                        Text(meta).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    } else if note.id == store.draft.id {
                        Text("Saves on this Mac as you type").font(.system(size: 12)).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if let open = store.openNote(note.id) {
                        NoteChecklistBadge(content: open.content)
                    }
                }
            }
            .padding(.bottom, 14)
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.primary.opacity(0.13)).frame(height: 1)
                    .allowsHitTesting(false).accessibilityHidden(true)
            }
            .padding(.horizontal, NoteBuffer.editorMargin)
            .padding(.top, 14)
            .background(Color(.textBackgroundColor))

            if let open = store.openNote(note.id) {
                OpenNoteStatusView(openNote: open)
            }

            editorBody
                .background(Color(.textBackgroundColor))
                .overlay(alignment: .bottom) {
                    if panelState.showingWelcome && note.id == store.draft.id {
                        InlineWelcome(store: store, dismiss: {
                            panelState.showingWelcome = false
                            focusBody()
                        }, focusEditor: focusBody)
                        .padding(.horizontal, 16).padding(.bottom, 18)
                        .transition(.opacity)
                        .onAppear { FirstRun.markSeen() }
                    }
                }
                .animation(reduceMotion ? nil : .easeOut(duration: 0.18), value: panelState.showingWelcome)
                .overlay(alignment: .topLeading) {
                    SelectionBubble(state: editorController.selectionBubble, controller: editorController)
                }
                .onChange(of: panelState.showingLibrary || panelState.searchFocused || panelState.pendingDeleteID != nil) { _, covered in
                    if covered { editorController.selectionBubble.dismiss() }
                }

            // Formatting toolbar: a full-width bar under the text. Its commands act on the note document through
            // the editor view. A hairline on top separates it from the text.
            FormattingToolbarView(
                panelState: panelState,
                perform: perform,
                checklistActive: editorController.activeLinePrefix == .checklist,
                toggleFormatting: { (NSApp.delegate as? AppDelegate)?.panelController.toggleFormatting(keyboard: $0) },
                link: { editorController.textView?.beginLinkEdit() },
                canLink: editorController.canLink,
                layout: layout,
                toggleSidebar: toggleSidebar,
                addNote: { (NSApp.delegate as? AppDelegate)?.newNote(nil) },
                toggleSearch: {
                    guard let panel = (NSApp.delegate as? AppDelegate)?.panelController else { return }
                    if panelState.searchVisible { panel.closeSearch() } else { panel.beginSearch() }
                }
            )

            // Save-failure toast, bottom of editor. Every note whose save failed counts, not only the one shown.
            if !store.failedSaveIDs.isEmpty {
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 8) {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.system(size: 12))
                            .foregroundStyle(.orange)
                        Text("Couldn’t save " + (store.notes.first { store.failedSaveIDs.contains($0.id) }?.title ?? "Untitled"))
                            .font(.system(size: 13)).lineLimit(2)
                        Spacer()
                        Button("Retry") { Task { await store.retryFailedSaves() } }
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.controlBackgroundColor))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityHidden(panelState.formatting != nil)
        .overlay(alignment: .bottomLeading) {
            if let menu = panelState.formatting {
                ZStack(alignment: .bottomLeading) {
                    Color.clear.contentShape(Rectangle()).onTapGesture { panelState.formatting = nil }
                        .accessibilityHidden(true)
                    FormattingPopoverView(editor: editorController, focus: menu.focus) { command in
                        panelState.formatting = nil
                        perform(command)
                    }
                    .accessibilityAction(.escape) { panelState.formatting = nil }
                    .padding(.leading, 9).padding(.bottom, 52)
                }
            }
        }
        // Keep the text view mounted so typing and undo always target the new note immediately.
        .keyframeAnimator(initialValue: 1.0, trigger: note.id) { pane, opacity in
            pane.opacity(fade ? opacity : 1)
        } keyframes: { _ in
            MoveKeyframe(0.72)
            CubicKeyframe(1, duration: Glide.duration)
        }
        .onAppear {
            localTitle = note.title
            bindOpenNote()
            seedFocusForCurrentNote()
            // Shift-Tab at the start of the body returns focus to the title (Tab in the title does the reverse).
            editorController.onShiftTabAtBodyStart = { titleController.focus() }
            autoReloadIfSafe()
        }
        .onChange(of: panelState.searchQuery) { _, query in
            if query.isEmpty { editorController.textView?.clearSearchHighlight() }
        }
        .onChange(of: hasPendingEdits) { _, dirty in
            if dirty && panelState.showingWelcome { panelState.showingWelcome = false }
        }
        .onChange(of: note.id) { _, _ in
            panelState.showingWelcome = false
            editorController.selectionBubble.dismiss()
            // The open notes keep their own text and undo history; switching writes pending saves now.
            let storeRef = store
            Task { await storeRef.flushOpenNotes() }
            localTitle = note.title
            bindOpenNote()
            seedFocusForCurrentNote()
            autoReloadIfSafe()
        }
        .onChange(of: store.externallyChangedIDs) { _, _ in
            autoReloadIfSafe()
        }
    }

    /// "Edited 14:02 · Trips": the note's last change, and its folder when it is in one. Nil for a note never saved.
    static func meta(for note: Note) -> String? {
        guard let modified = note.modified else { return note.folder }
        let edited = "Edited " + NoteRowFormatting.formattedModifiedTime(modified)
        return note.folder.map { edited + " · " + $0 } ?? edited
    }

    // MARK: - Title commit

    /// The title field was committed (Return, Tab or focus left it): the file is renamed now, once. A
    /// name that is taken gets a number suffix and `note.title` then carries the real name.
    private func commitTitle() {
        guard localTitle != note.title, let open = boundOpenNote, open.id == note.id else { return }
        open.setTitle(localTitle)
        Task { await open.commitTitle() }
    }

    // MARK: - Focus management

    /// The initial selection may arrive after the panel becomes key.
    private func seedFocusForCurrentNote() {
        DispatchQueue.main.async {
            guard panelState.selectedNoteID == note.id || (store.notes.isEmpty && store.draft.id == note.id),
                  !panelState.searchFocused, panelState.renamingFolder == nil, !panelState.showingLibrary,
                  panelState.libraryFocus == nil else { return }
            focusBody()
        }
    }

    /// Hand off from the title field to the AppKit body editor. Both fields
    /// are AppKit-native, so this is a single makeFirstResponder hop.
    private func focusBody() {
        if !panelState.showingSettings, let tv = editorController.textView {
            tv.window?.makeFirstResponder(tv)
        }
    }

    // MARK: - External changes (banner trigger instead of silent reload)

    /// Silently reload the open note from disk when an external change arrived
    /// and there's nothing local to lose. If the user has unsaved edits the
    /// reload would discard, we leave `externallyChangedIDs` set so the conflict
    /// banner surfaces instead — the user decides via the Reload button.
    private func autoReloadIfSafe() {
        guard store.externallyChangedIDs.contains(note.id) else { return }
        guard !hasPendingEdits else { return }
        Task { await reloadFromDisk() }
    }

    /// Listen to the current open note's dirty reports. Save failures are not bound per
    /// note: the store keeps them (`failedSaveIDs`), so a failure of a note that is no longer shown
    /// still reaches the retry message.
    private func bindOpenNote() {
        boundOpenNote?.onDirtyChange = nil
        guard let open = store.openNote(note.id) else { boundOpenNote = nil; return }
        let setter = setDocumentEdited
        open.onDirtyChange = { dirty in
            setter(dirty)
            hasPendingEdits = dirty
        }
        boundOpenNote = open
        setter(open.isDirty)
        hasPendingEdits = open.isDirty
    }

    private func reloadFromDisk() async {
        await store.reloadNote(id: note.id)
        guard let open = store.openNote(note.id) else { return }
        open.reload()
        store.acknowledgeExternalChange(id: note.id)
        hasPendingEdits = false
    }

    // MARK: - Formatting toolbar

    /// Hand a toolbar command to the editor view (it acts on the note document).
    private func perform(_ command: NoteFormatCommand) {
        editorController.textView?.perform(command)
    }
}

/// "File changed on disk" strip with both choices.
private struct ExternalChangeBannerContent: View {
    let reload: () -> Void
    let keepMine: () -> Void
    let saveCopy: () -> Void

    @ViewBuilder private var actions: some View {
        Button("Keep My Edits", action: keepMine).fixedSize()
        Button("Reload from Disk", action: reload).fixedSize()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text("File changed on disk").font(.headline)
            }
            Text("Keeping your edits replaces the disk version. Reloading discards your unsaved edits.")
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
            Button("Save My Edits as a Copy", action: saveCopy)
                .help("Keep both versions and open a new copy of your edits")
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) { actions }.fixedSize()
                VStack(alignment: .leading, spacing: 6) { actions }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor))
    }
}

/// The banner follows the open note's conflict state (changed on disk, unsaved edits).
private struct ConflictBannerView: View {
    @ObservedObject var openNote: OpenNote
    let saveCopy: () -> Void

    var body: some View {
        if openNote.hasConflict {
            VStack(spacing: 0) {
                ExternalChangeBannerContent(
                    reload: { openNote.reload() },
                    keepMine: { Task { await openNote.keepMine() } }, saveCopy: saveCopy)
                Divider()
            }
        }
    }
}
