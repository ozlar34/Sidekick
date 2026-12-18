import AppKit

/// Borderless, nonactivating, always-on-top `NSPanel` subclass that hosts
/// Sidekick's sliding content. `canBecomeKey` must return `true` so that the
/// local Escape monitor in `PanelController` receives key events; `canBecomeMain`
/// stays `false` so the panel never claims main-window status.
///
/// Pattern source: Cindori tutorial.
final class SidekickPanel: NSPanel, NSWindowDelegate {
    /// Required so Escape reaches us. Headless (debug harness) the panel never becomes the system's key window, so
    /// the hardware keyboard keeps typing into the person's own app.
    override var canBecomeKey: Bool { !HeadlessMode.isOn }
    /// Headless the panel draws as the key window it would be (caret, selection colours, focus rings) while it is
    /// shown, though it never takes the keyboard.
    override var isKeyWindow: Bool { HeadlessMode.isOn ? isVisible : super.isKeyWindow }
    override var canBecomeMain: Bool { false } // stays a utility window

    /// Undoes the last delete when it is still the newest undoable action (nothing typed since); returns whether it
    /// did. Set by PanelController.
    var undoDeleteIfPending: (() -> Bool)?

    /// Handle panel-local keys even when a text field would consume them as editing commands.
    var handlePanelKey: ((NSEvent) -> Bool)?
    var handleCommandKey: ((NSEvent) -> Bool)?
    var dismissEditorControls: (() -> Void)?
    var leaveKeyboardBrowse: (() -> Void)?
    var cancelDelete: (() -> Void)?
    var middleClickNote: ((NSPoint) -> Bool)?
    var hoverResult: ((NSPoint) -> Void)?

    override func sendEvent(_ event: NSEvent) {
        if event.type == .mouseMoved { hoverResult?(event.locationInWindow) }
        if event.type == .leftMouseDown || event.type == .rightMouseDown {
            leaveKeyboardBrowse?()
        }
        if event.type == .leftMouseDown || event.type == .rightMouseDown || event.type == .scrollWheel {
            cancelDelete?()
        }
        if event.type == .otherMouseDown, event.buttonNumber == 2,
           middleClickNote?(event.locationInWindow) == true { return }
        if event.type == .keyDown, handlePanelKey?(event) == true { return }
        super.sendEvent(event)
    }

    /// Nonactivating panels bypass Cocoa's global menu-bar key-equivalent
    /// dispatcher — Cmd+Z / Cmd+Shift+Z / Cmd+Q reach the *previously active*
    /// app's menu bar, not ours. Manually scan NSApp.mainMenu so items like
    /// Undo/Redo/Cut/Copy/Paste/Quit route to our first responder (the
    /// NSTextView inside SwiftUI TextEditor).
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if event.modifierFlags.contains(.command), handleCommandKey?(event) == true { return true }
        // ⌘Z right after a delete undoes the delete, when nothing was typed since.
        if event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
           event.charactersIgnoringModifiers == "z", undoDeleteIfPending?() == true {
            return true
        }
        if NSApp.mainMenu?.performKeyEquivalent(with: event) == true {
            return true
        }
        return super.performKeyEquivalent(with: event)
    }

    /// Nonactivating panels carry a private window-server tag that the
    /// input-services daemon uses to route IME / Character Viewer events.
    /// That tag goes stale across hide/show and after the system input
    /// services route through another window. Re-activating the text view's
    /// NSTextInputContext on becomeKey re-binds the daemon to us so the next
    /// emoji-picker invocation lands inside Sidekick's body editor instead of
    /// the previously-targeted app.
    override func becomeKey() {
        super.becomeKey()
        if let tv = firstResponder as? NSTextView {
            tv.inputContext?.activate()
            tv.inputContext?.invalidateCharacterCoordinates()
        }
    }

    /// Discard any in-flight marked-text composition when the
    /// panel resigns key. Without this, a half-committed IME run can persist
    /// into the next show and interact badly with the picker's stale
    /// replacementRange (handled separately on the textView side).
    override func resignKey() {
        super.resignKey()
        dismissEditorControls?()
        cancelDelete?()
        (firstResponder as? NSTextView)?.inputContext?.discardMarkedText()
    }

    init(contentRect: NSRect) {
        super.init(
            contentRect: contentRect,
            styleMask: [.borderless, .nonactivatingPanel, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        setAccessibilityLabel("Sidekick")
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        hidesOnDeactivate = false
        isMovable = false
        backgroundColor = .clear
        isOpaque = false           // required for vibrancy to composite behind the window
        hasShadow = true
        animationBehavior = .none  // we animate frame manually
        delegate = self
    }

    /// The window's own undo history: the title field and anything else that is not the note.
    private let panelUndoManager = UndoManager()

    /// ⌘Z and Edit > Undo send `undo:` to the window, which asks here which undo manager to use. Each note keeps
    /// its own undo history (`NoteContent.undoManager`), so while the editor is focused that is the one.
    func windowWillReturnUndoManager(_ window: NSWindow) -> UndoManager? {
        (firstResponder as? NoteTextView)?.undoManager ?? panelUndoManager
    }

    /// Round the content view's corners to match macOS Sequoia HUD/utility
    /// panel aesthetics. Applied via the contentView setter so the radius
    /// follows whatever SwiftUI hosting view PanelController mounts later.
    /// Window-level shadow (hasShadow=true) renders outside the content layer,
    /// so masksToBounds clipping doesn't suppress it.
    override var contentView: NSView? {
        get { super.contentView }
        set {
            super.contentView = newValue
            newValue?.wantsLayer = true
            newValue?.layer?.cornerRadius = 12
            newValue?.layer?.masksToBounds = true
        }
    }
}
