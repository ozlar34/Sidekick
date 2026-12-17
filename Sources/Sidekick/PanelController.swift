import AppKit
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
    var store: NoteStore?
    let panelState = PanelState()
    private var escMonitor: Any?
    private var screenChanges: AnyCancellable?
    /// The delete that is still the newest undoable action: set by a delete, cleared by any text the user changes
    /// after it, so ⌘Z undoes whatever came last.
    private var newestDeleteID: UUID?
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

        store.$lastDeleted.sink { [weak self] deleted in self?.newestDeleteID = deleted?.id }.store(in: &deleteTracking)
        // Any text the user changes after the delete (note body or title) is newer than the delete.
        NotificationCenter.default.publisher(for: NSText.didChangeNotification)
            .sink { [weak self] _ in self?.newestDeleteID = nil }
            .store(in: &deleteTracking)
        panel.undoDeleteIfPending = { [weak self, weak store, panelState] in
            guard let store, let deleted = store.lastDeleted, self?.newestDeleteID == deleted.id else { return false }
            undoLastDelete(store: store, panelState: panelState)
            return true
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
    private let slideOffset: CGFloat = 20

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
        DispatchQueue.main.async {
            Self.editor(in: panel.contentView)?.focusIfPanelOwnsFocus()
        }

        NSAnimationContext.runAnimationGroup { ctx in
            ctx.duration = slideDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
            panel.animator().setFrame(finalFrame, display: true)
            panel.animator().alphaValue = 1.0
        }
    }

    private func slideOut() {
        guard let panel, panel.isVisible else { return }
        // Panel dismiss writes the pending saves of the open notes.
        if let store { Task { await store.flushOpenNotes() } }
        let endFrame = NSRect(x: panel.frame.origin.x + slideOffset,
                              y: panel.frame.origin.y,
                              width: panel.frame.width,
                              height: panel.frame.height)

        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = slideDuration
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            panel.animator().setFrame(endFrame, display: true)
            panel.animator().alphaValue = 0
        }, completionHandler: { [weak self] in
            panel.orderOut(nil)
            panel.alphaValue = 1.0  // reset for next appearance
            self?.removeDismissHandlers()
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
                    // An open find bar closes first, then a search being typed clears or a folder rename is dropped; the next Escape hides the panel.
                    if self?.closeFindBar() == true { return nil }
                    if self?.clearSearchBeingTyped() == true { return nil }
                    if self?.cancelFolderRename() == true { return nil }
                    self?.slideOut()
                    return nil   // swallow so Escape doesn't leak further
                }
                return event
            }
        }
    }

    /// Closes the editor's find bar and puts the caret back in the note. False when no find bar is open.
    private func closeFindBar() -> Bool {
        guard let tv = Self.editor(in: panel?.contentView),
              let scrollView = tv.enclosingScrollView, scrollView.isFindBarVisible else { return false }
        let hide = NSMenuItem()
        hide.tag = NSTextFinder.Action.hideFindInterface.rawValue
        tv.performTextFinderAction(hide)
        panel?.makeFirstResponder(tv)
        return true
    }

    /// Empties the sidebar's search while its field has the caret, and puts the caret back in the note. False when
    /// the field is not being typed in or is already empty.
    private func clearSearchBeingTyped() -> Bool {
        guard !panelState.searchQuery.isEmpty,
              let fieldEditor = panel?.firstResponder as? NSTextView, fieldEditor.isFieldEditor else { return false }
        panelState.searchQuery = ""
        focusEditor()
        return true
    }

    /// Escape while a folder is renamed keeps its old name. Returns false when no rename has the caret.
    private func cancelFolderRename() -> Bool {
        guard panelState.renamingFolder != nil,
              let fieldEditor = panel?.firstResponder as? NSTextView, fieldEditor.isFieldEditor else { return false }
        panelState.renamingFolder = nil
        focusEditor()
        return true
    }

    /// Puts the caret in the open note.
    func focusEditor() {
        guard let tv = Self.editor(in: panel?.contentView) else { return }
        panel?.makeFirstResponder(tv)
    }

    func openSearchResult(_ id: UUID) {
        let query = panelState.searchQuery
        let switching = panelState.selectedNoteID != id
        panelState.selectedNoteID = id
        // Wait for SwiftUI to attach the new storage. Ignore an activation superseded by another search.
        DispatchQueue.main.async { [weak self] in
            guard let self, self.panelState.selectedNoteID == id, self.panelState.searchQuery == query,
                  let tv = Self.editor(in: self.panel?.contentView),
                  tv.content === self.store?.openNote(id)?.content else { return }
            if !switching { tv.content.savedScrollOrigin = tv.visibleRect.origin }
            self.panel?.makeFirstResponder(tv)
            tv.revealSearchResult(query)
        }
    }

    private static func editor(in view: NSView?) -> NoteTextView? {
        guard let view else { return nil }
        if let tv = view as? NoteTextView { return tv }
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
