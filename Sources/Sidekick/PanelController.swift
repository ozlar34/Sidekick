import AppKit
import KeyboardShortcuts
import Combine
import SwiftUI

/// Owns the `SidekickPanel` lifecycle: lazy creation, slide-in/slide-out
/// animation, panel-scoped Escape monitor, and screen-under-cursor anchoring.
///
/// `@MainActor`-isolated because `toggle()`, `resizePanel(to:)`,
/// `saveWidth()`, `slideIn(to:)`, and `installDismissHandlers()` all touch
/// `NSPanel` / `NSEvent` / `NSAnimationContext`, which must run on the main
/// thread. KeyboardShortcuts delivers callbacks on main today, so this works
/// in practice — the annotation makes it a compile-time guarantee and will
/// reject future misuse (e.g. calls from `Task.detached`).
@MainActor
final class PanelController {

    private(set) var panel: SidekickPanel?
    private(set) var deletePopover: DeleteNotePopover?
    var store: NoteStore?
    let panelState = PanelState()
    private var escMonitor: Any?
    private var screenChanges: AnyCancellable?
    private var deleteTracking: [AnyCancellable] = []

    var panelWidth: CGFloat = {
        let saved = UserDefaults.standard.double(forKey: Defaults.panelWidth)
        return PanelSizes.panelWidth(saved > 0 ? saved : PanelSizes.defaultPanelWidth)
    }()
    private let slideDuration: TimeInterval = 0.20 // 200ms slide

    // MARK: - Public API

    /// Toggles visibility with slide animation. Safe to call from the main
    /// queue (the expected caller is `HotkeyManager.onPress`).
    func toggle() {
        if let panel, panel.isVisible {
            slideOut()
            return
        }
        if panel == nil {
            panel = makePanel()
        }
        // Screens/resolutions may have changed since the last summon —
        // recompute the anchored frame every time.
        let target = anchoredFrame()
        slideIn(to: target)
        installDismissHandlers()
    }

    func showSettings() {
        guard store != nil else { return }
        if panel?.isVisible != true { toggle() }
        if !HeadlessMode.isOn { panel?.makeKeyAndOrderFront(nil) }
        guard !panelState.showingSettings else { return }
        panelState.pendingDeleteID = nil
        panelState.libraryFocus = nil
        panelState.dismissEditorControls()
        closeSearch()
        let editor = Self.editor(in: panel?.contentView)
        editor?.selectionBubble?.dismiss()
        editor?.linkField?.dismiss()
        panel?.makeFirstResponder(nil)
        panelState.settingsFocus = nil
        panelState.showingSettings = true
    }

    func closeSettings() {
        guard !storeIsBusy else { return }
        panel?.makeFirstResponder(nil)
        panelState.settingsFocus = nil
        panelState.showingSettings = false
        if !panelState.showingLibrary || panelState.layout(at: panelWidth) == .split { focusEditor() }
    }

    private var storeIsBusy: Bool { store?.changingFolder == true || panel?.attachedSheet != nil }

    /// Exposed for downstream tests. True iff `window` is the panel instance.
    func panelIsKey(_ window: NSWindow?) -> Bool {
        window === panel
    }

    // MARK: - Frame math

    private func anchoredFrame(on target: NSScreen? = nil) -> NSRect {
        let screen = target ?? NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) }
                   ?? NSScreen.main ?? NSScreen.screens[0]

        // visibleFrame already leaves out the menu bar and the Dock.
        return PanelSizes.panelFrame(width: panelWidth, in: screen.visibleFrame)
    }

    private func recoverPanelIfNeeded() {
        guard let panel, panel.isVisible, !NSScreen.screens.isEmpty,
              !PanelSizes.fitsOnScreen(panel.frame, visibleFrames: NSScreen.screens.map(\.visibleFrame))
        else { return }
        panel.setFrame(anchoredFrame(on: panel.screen), display: true)
    }

    /// Pure helper extracted for unit testing (see OffScreenFrameTests).
    /// Returns the x-coordinate where the panel must start/end to be
    /// fully off-screen to the right of the target screen. Identity
    /// function on `targetScreenMaxX` — the value IS the answer. The
    /// point of the extraction is to pin the contract that we use
    /// `targetScreen.frame.maxX` (the physical edge) not
    /// `visibleFrame.maxX` or the input frame's maxX.
    internal nonisolated static func offScreenX(targetScreenMaxX: CGFloat) -> CGFloat {
        targetScreenMaxX
    }

    /// Just off the right edge of ALL screens — used as slide-in start and slide-out end.
    ///
    /// Multi-monitor correctness: The start x must be beyond every
    /// connected display's right edge. Using only the target screen's `frame.maxX`
    /// is insufficient — when the target is not the rightmost display, `frame.maxX`
    /// is the LEFT edge of the next monitor, so the panel starts visibly on the
    /// neighbor. Taking the global max across all screens guarantees the panel
    /// is off-screen on every display before the animation begins.
    private func offScreenFrame(for frame: NSRect) -> NSRect {
        let rightmostX = NSScreen.screens.map { $0.frame.maxX }.max()
                       ?? NSScreen.main?.frame.maxX
                       ?? frame.maxX
        let offX = PanelController.offScreenX(targetScreenMaxX: rightmostX)
        return NSRect(x: offX,
                      y: frame.origin.y,
                      width: frame.width,
                      height: frame.height)
    }

    // MARK: - Panel construction

    private func makePanel() -> SidekickPanel {
        let initialFrame = anchoredFrame()
        let panel = SidekickPanel(contentRect: initialFrame)

        // AppDelegate only registers the hotkey when the NoteStore is
        // non-nil, so this precondition is enforced at app startup. The
        // fatalError message is sufficient for crash-log diagnosis; the prior
        // NSLog was dead text that never appeared outside of the crash trace.
        guard let store = self.store else {
            fatalError("PanelController.store must be set before toggle() is invoked")
        }

        store.$lastDeleted.map { $0?.id }.removeDuplicates()
            .sink { [panelState] in panelState.trackDelete($0) }
            .store(in: &deleteTracking)
        // Any text the user changes after the delete (note body or title) is newer than the delete.
        NotificationCenter.default.publisher(for: NSText.didChangeNotification)
            .sink { [panelState] _ in panelState.trackDelete(nil) }
            .store(in: &deleteTracking)
        panel.undoDeleteIfPending = { [weak store, panelState] in
            guard !panelState.showingSettings, let store, let deleted = store.lastDeleted, panelState.newestDeleteID == deleted.id else { return false }
            undoLastDelete(store: store, panelState: panelState)
            return true
        }

        panel.leaveKeyboardBrowse = { [weak self, panelState] in
            if panelState.toolbarFocus != nil { panelState.toolbarFocus = nil }
            if panelState.settingsFocus != nil { panelState.settingsFocus = nil }
            guard panelState.libraryFocus != nil else { return }
            panelState.libraryFocus = nil
            if !panelState.showingLibrary { self?.focusEditor() }
        }
        panel.cancelDelete = { [panelState] in
            if panelState.pendingDeleteID != nil { panelState.pendingDeleteID = nil }
        }
        panel.acceptsMouseMovedEvents = true
        panel.hoverResult = { [weak self, panelState] point in
            // Only pointer movement should override keyboard selection. Scrolling
            // a new row under a stationary pointer must not select it.
            guard panelState.searchingLibrary, panelState.pendingDeleteID == nil,
                  let id = self?.visibleRow(at: point), id != panelState.highlightedResult else { return }
            panelState.highlightedResult = id
        }
        panel.middleClickNote = { [weak self, panelState] point in
            guard let id = self?.visibleRow(at: point) else { return false }
            panelState.dismissEditorControls()
            panelState.pendingDeleteID = id
            return true
        }
        panel.dismissEditorControls = { [panelState] in panelState.dismissEditorControls() }
        panel.handleCommandKey = { [weak self, weak panel] event in
            // Keep the modified shortcuts distinct from Find and New Note.
            if panel?.firstResponder is NoteTextView {
                let mods = event.modifierFlags.intersection([.command, .shift, .control, .option])
                let key = event.charactersIgnoringModifiers?.lowercased()
                if mods == [.command, .option], key == "t" {
                    if !event.isARepeat { self?.toggleToolbarFocus() }
                    return true
                }
                if mods == [.command, .shift], key == "f" {
                    if !event.isARepeat { self?.toggleFormatting(keyboard: true) }
                    return true
                }
            }
            panel?.dismissEditorControls?()
            return false
        }
        panel.handlePanelKey = { [weak self, panelState] event in
            if panelState.showingSettings {
                if event.keyCode == 53 { self?.closeSettings(); return true }
                // The recorder and selectable folder path own their text input.
                guard let self, !self.storeIsBusy, !(self.panel?.firstResponder is NSTextView),
                      let key = ControlKey(event) else { return false }
                if key != .activate || !event.isARepeat { panelState.settingsKeys.send(key) }
                return true
            }
            if panelState.pendingDeleteID != nil {
                panelState.pendingDeleteID = nil
                if event.keyCode == 53 { return true }
            }
            if panelState.toolbarFocus != nil {
                if event.keyCode == 53 { panelState.toolbarFocus = nil; return true }
                if self?.panel?.firstResponder is NoteTextView, let key = ControlKey(event) {
                    if key != .activate || !event.isARepeat { panelState.toolbarKeys.send(key) }
                    return true
                }
                // A printable key resumes editing the note at the existing selection.
                panelState.toolbarFocus = nil
            }
            if panelState.formatting != nil {
                if event.keyCode == 53 { panelState.formatting = nil; return true }
                if let key = ControlKey(event) {
                    if key == .activate {
                        if !event.isARepeat, let command = panelState.formatting?.focus {
                            panelState.formatting = nil
                            Self.editor(in: self?.panel?.contentView)?.perform(command)
                        }
                    } else {
                        panelState.formatting?.move(key)
                    }
                    return true
                }
                panelState.formatting = nil
            }
            if event.keyCode == 53, self?.dismissSelectionBubble() == true { return true }
            if self?.handleSearchKey(event) == true { return true }
            return self?.handleLibraryKey(event) ?? false
        }
        let rootView = SidebarView(store: store, panelState: panelState)
            .environment(\.setDocumentEdited) { [weak panel] edited in
                panel?.isDocumentEdited = edited
            }

        let hosting = NSHostingView(rootView: rootView)
        hosting.frame = panel.contentRect(forFrameRect: panel.frame)
        hosting.autoresizingMask = [.width, .height]
        panel.contentView = hosting

        return panel
    }

    private func libraryVisible(in root: NSView) -> Bool {
        if panelState.layout(at: root.bounds.width) == .split { return true }
        guard panelState.showingLibrary, let store else { return false }
        return panelState.showingResultList || panelState.preview(in: store) == nil
    }

    private func visibleRow(at point: NSPoint) -> UUID? {
        guard !panelState.showingSettings, let root = panel?.contentView, libraryVisible(in: root) else { return nil }
        return NoteRowTarget.find(in: root, matching: {
            $0.bounds.intersection($0.visibleRect).contains($0.convert(point, from: nil))
        })?.noteID
    }

    func presentDeleteConfirmation(for id: UUID?) {
        deletePopover?.dismiss()
        deletePopover = nil
        guard let id, let panel, panel.isVisible, let root = panel.contentView,
              let store, let note = store.notes.first(where: { $0.id == id }) else { return }
        let row = libraryVisible(in: root) ? NoteRowTarget.find(in: root, matching: { $0.noteID == id }) : nil
        // Note > Delete also works when the row is filtered out or the library is hidden.
        let anchor: NSView? = row ?? Self.titleField(in: root)
        // An unclipped SwiftUI host can report the whole window as its visible rect.
        let anchorY = anchor.map {
            panel.frame.minY + $0.convert($0.bounds.intersection($0.visibleRect), to: nil).midY
        } ?? panel.frame.maxY - 30
        let popover = DeleteNotePopover(note: note, parent: panel, anchorY: anchorY,
            cancel: { [panelState] in
                if panelState.pendingDeleteID == id { panelState.pendingDeleteID = nil }
            }, confirm: { [panelState] in Task { await panelState.confirmDelete(id, store: store) } })
        deletePopover = popover
        popover.present(beside: panel)
    }

    // MARK: - Resize API

    /// Resizes the panel live, keeping the right edge anchored.
    /// Width is clamped to the limits in `PanelSizes`.
    func resizePanel(to newWidth: CGFloat) {
        guard let panel else { return }
        let clamped = PanelSizes.panelWidth(newWidth)
        var f = panel.frame
        let rightEdge = f.maxX
        f.origin.x = rightEdge - clamped
        f.size.width = clamped
        panel.setFrame(f, display: true)
        panelWidth = clamped
    }

    /// Persists the current panel width to UserDefaults.
    /// Call on drag-end so writes are infrequent.
    func saveWidth() {
        guard let panel else { return }
        UserDefaults.standard.set(panel.frame.width, forKey: Defaults.panelWidth)
        NSLog("[Sidekick] panelWidth saved: \(panel.frame.width)")
    }

    // MARK: - Animation

    // Horizontal slide offset for show/hide animation. Small enough that the
    // brief overlap with an adjacent screen happens only at near-zero alpha,
    // making any bleed imperceptible, while still giving a clear right-to-left
    // slide feel.
    private var slideOffset: CGFloat { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion ? 0 : 20 }

    private func slideIn(to finalFrame: NSRect) {
        guard let panel else { return }
        let startFrame = NSRect(x: finalFrame.origin.x + slideOffset,
                                y: finalFrame.origin.y,
                                width: finalFrame.width,
                                height: finalFrame.height)
        panel.alphaValue = 0
        panel.setFrame(startFrame, display: false)
        // macOS 14+: .accessory + NSApp.activate alone does NOT reliably make
        // the app frontmost for menu-bar display. Switch to .regular while the
        // panel is up, then back to .accessory in slideOut's completion.
        // Only flip to .regular when the user has Dock visibility enabled.
        // When showInDock is OFF the app stays .accessory while the panel is open.
        // Note: menu-bar items and ⌘-shortcuts still function in .accessory mode
        // (keyboard events route via NSApp.mainMenu regardless of policy) — but
        // this is verified in Plan 02 Task 2 checkpoint.
        // Headless (debug harness): no Dock icon, no activation, panel behind the desktop (see HeadlessMode).
        if !HeadlessMode.isOn, UserDefaults.standard.object(forKey: Defaults.showInDock) as? Bool ?? true {
            NSApp.setActivationPolicy(.regular)
        }
        HeadlessMode.hideIfOn(panel)
        panel.orderFrontRegardless()
        if !HeadlessMode.isOn {
            panel.makeKey()
            NSApp.activate(ignoringOtherApps: true)
        }
        DispatchQueue.main.async { [weak self] in
            guard self?.panelState.showingSettings == false else { return }
            Self.editor(in: panel.contentView)?.focusIfPanelOwnsFocus()
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = slideOffset == 0 ? 0.06 : slideDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(finalFrame, display: true)
            panel.animator().alphaValue = 1.0
        }
    }

    private func slideOut() {
        guard let panel, panel.isVisible, !storeIsBusy else { return }
        panelState.dismissEditorControls()
        if panelState.showingSettings { closeSettings() }
        if panelState.libraryFocus != nil { finishBrowsing() }
        Self.editor(in: panel.contentView)?.selectionBubble?.dismiss()
        panelState.pendingDeleteID = nil
        panelState.showingWelcome = false
        // Panel dismiss writes the pending saves of the open notes.
        if let store { Task { await store.flushOpenNotes() } }
        let endFrame = NSRect(x: panel.frame.origin.x + slideOffset,
                              y: panel.frame.origin.y,
                              width: panel.frame.width,
                              height: panel.frame.height)

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = slideOffset == 0 ? 0.06 : slideDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(endFrame, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            panel.orderOut(nil)
            panel.alphaValue = 1.0  // reset for next appearance
            MainActor.assumeIsolated { self?.removeDismissHandlers() }
            // Revert to .accessory so the Dock icon hides until the panel
            // is summoned again. Paired with the .regular flip in slideIn.
            NSApp.setActivationPolicy(.accessory)
        })
    }

    // MARK: - Dismiss handling (panel-scoped Escape only)

    private func installDismissHandlers() {
        screenChanges = NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification)
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.recoverPanelIfNeeded() }
        // Panel-scoped Escape — unchanged from prior installEscapeHandler().
        if escMonitor == nil {
            escMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
                // keyCode 53 == Escape. Gate on panel identity so we don't swallow
                // Escape elsewhere in the process.
                if event.keyCode == 53, event.window === self?.panel {
                    // The shortcut recorder owns Escape while listening for a new combination.
                    if let field = event.window?.firstResponder as? NSTextView, field.isFieldEditor {
                        var responder: NSResponder? = field
                        while let current = responder {
                            if current is KeyboardShortcuts.RecorderCocoa { return event }
                            responder = current.nextResponder
                        }
                    }
                    if self?.panelState.showingSettings == true {
                        self?.closeSettings()
                        return nil
                    }
                    // The panel handles Escape for delete confirmation first, then search.
                    if self?.panelState.pendingDeleteID != nil { return event }
                    if self?.panelState.formatting != nil || self?.panelState.toolbarFocus != nil { return event }
                    if self?.dismissSelectionBubble() == true { return nil }
                    if self?.panelState.searchVisible == true { return event }
                    if let tv = Self.editor(in: self?.panel?.contentView), let card = tv.linkField {
                        card.dismiss()
                        self?.focusEditor()
                        return nil
                    }
                    if self?.cancelFolderRename() == true { return nil }
                    if self?.panelState.libraryFocus != nil || self?.panelState.showingLibrary == true {
                        self?.finishBrowsing()
                        return nil
                    }
                    self?.slideOut()
                    return nil   // swallow so Escape doesn't leak further
                }
                return event
            }
        }
    }

    private func dismissSelectionBubble() -> Bool {
        guard let tv = panel?.firstResponder as? NoteTextView else { return false }
        return tv.selectionBubble?.dismiss() == true
    }

    /// Escape while a folder is renamed keeps its old name. Returns false when no rename has the caret.
    private func cancelFolderRename() -> Bool {
        guard panelState.renamingFolder != nil,
              let fieldEditor = panel?.firstResponder as? NSTextView, fieldEditor.isFieldEditor else { return false }
        panelState.renamingFolder = nil
        focusEditor()
        return true
    }

    /// Move focus to the list without changing the open note or its text selection.
    func browseNotes() {
        guard let panel, panel.isVisible, !storeIsBusy, !panelState.showingSettings,
              panelState.renamingFolder == nil, panelState.pendingDeleteID == nil,
              (panel.firstResponder as? NSTextView)?.hasMarkedText() != true else { return }
        if panelState.libraryFocus != nil { finishBrowsing(); return }
        panelState.dismissEditorControls()
        closeSearch()
        let editor = Self.editor(in: panel.contentView)
        editor?.selectionBubble?.dismiss()
        editor?.linkField?.dismiss()
        guard panel.makeFirstResponder(nil) else { return }
        panelState.showingLibrary = panelState.layout(at: panelWidth) != .split
        panelState.libraryCommands.send(.begin)
        if panelState.libraryFocus == nil && !panelState.showingLibrary { focusEditor() }
    }

    private func finishBrowsing() {
        panelState.libraryFocus = nil
        panelState.showingLibrary = false
        focusEditor()
    }

    private func handleLibraryKey(_ event: NSEvent) -> Bool {
        guard let panel, !storeIsBusy, !panelState.searchVisible, panelState.renamingFolder == nil,
              panelState.libraryFocus != nil || panelState.showingLibrary,
              event.modifierFlags.intersection([.command, .control, .option, .shift]).isEmpty else { return false }
        if event.keyCode == 53 { finishBrowsing(); return true }
        // Native controls (including the title and folder fields) own their own arrows.
        guard panel.firstResponder === panel else { return false }
        let command: LibraryNavigation.Command
        switch event.keyCode {
        case 125: command = .down
        case 126: command = .up
        case 123: command = .left
        case 124: command = .right
        case 36, 76:
            if event.isARepeat { return true }
            command = .activate
        default: return false
        }
        panelState.libraryCommands.send(command)
        return true
    }

    /// Keep the native text selection and undo manager while navigating the toolbar.
    func toggleToolbarFocus() {
        if panelState.toolbarFocus != nil { panelState.toolbarFocus = nil; return }
        guard let panel, panel.isVisible, !storeIsBusy, !panelState.showingSettings,
              !panelState.showingLibrary, !panelState.searchingLibrary, panelState.libraryFocus == nil,
              panelState.pendingDeleteID == nil, let editor = panel.firstResponder as? NoteTextView,
              editor.isEditable, !editor.hasMarkedText() else { return }
        editor.selectionBubble?.dismiss()
        editor.linkField?.dismiss()
        panelState.formatting = nil
        panelState.toolbarFocus = .formatting
    }

    func toggleFormatting(keyboard: Bool) {
        if panelState.toolbarFocus != nil { panelState.toolbarFocus = nil }
        if panelState.formatting != nil { panelState.formatting = nil; return }
        guard let panel, panel.isVisible, !storeIsBusy, !panelState.showingSettings,
              !panelState.showingLibrary, !panelState.searchingLibrary, panelState.libraryFocus == nil,
              panelState.pendingDeleteID == nil, let editor = Self.editor(in: panel.contentView),
              editor.isEditable, !editor.hasMarkedText() else { return }
        editor.selectionBubble?.dismiss()
        editor.linkField?.dismiss()
        guard panel.makeFirstResponder(editor) else { return }
        panelState.formatting = FormattingMenuState(focus: keyboard ? .bold : nil)
    }

    /// Puts the caret in the open note.
    func focusEditor() {
        if panelState.libraryFocus != nil { panelState.libraryFocus = nil }
        guard !panelState.showingSettings, let tv = Self.editor(in: panel?.contentView) else { return }
        panel?.makeFirstResponder(tv)
    }

    func openSearchResult(_ id: UUID) {
        guard let store, panelState.results(in: store).contains(where: { $0.id == id }) else { return }
        let query = panelState.searchQuery
        let switching = panelState.selectedNoteID != id
        panelState.endSearch()
        panelState.selectedNoteID = id
        // Wait for SwiftUI to attach the new storage. Ignore an activation superseded by another search.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panelState.selectedNoteID == id, !self.panelState.searchVisible,
                  let tv = Self.editor(in: self.panel?.contentView),
                  tv.content === self.store?.openNote(id)?.content else { return }
            if !switching { tv.content.savedScrollOrigin = tv.visibleRect.origin }
            self.panel?.makeFirstResponder(tv)
            tv.revealSearchResult(query)
        }
    }

    static func titleField(in view: NSView?) -> NSTextField? {
        guard let view else { return nil }
        if let field = view as? NSTextField, field.delegate is TitleField.Coordinator { return field }
        return view.subviews.lazy.compactMap { titleField(in: $0) }.first
    }

    static func editor(in view: NSView?) -> NoteTextView? {
        guard let view else { return nil }
        if let tv = view as? NoteTextView { return tv.isSearchPreview ? nil : tv }
        return view.subviews.lazy.compactMap { editor(in: $0) }.first
    }

    private func removeDismissHandlers() {
        screenChanges = nil
        if let m = escMonitor {
            NSEvent.removeMonitor(m)
            escMonitor = nil
        }
    }
}
