import AppKit
import SwiftUI
import KeyboardShortcuts

/// Dismissing the welcome window marks it as seen. The preview menu can reopen it.
final class FirstRunWindowController: NSWindowController, NSWindowDelegate {
    private let defaults: UserDefaults

    init(folder: URL, defaults: UserDefaults = .standard,
         openSettings: @escaping () -> Void, startWriting: @escaping () -> Void) {
        self.defaults = defaults
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 362, height: 300),
                              styleMask: [.titled, .closable, .fullSizeContentView], backing: .buffered, defer: false)
        window.title = Defaults.isPreview ? "Welcome to Sidekick Preview" : "Welcome to Sidekick"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.isMovableByWindowBackground = true
        window.isReleasedWhenClosed = false
        super.init(window: window)
        window.delegate = self

        let view = FirstRunView(
            shortcut: KeyboardShortcuts.getShortcut(for: .togglePanel)?.description,
            sampleLibrary: Defaults.isPreview && folder.standardizedFileURL == StorageLocation.defaultNotesFolder.standardizedFileURL,
            onOpenSettings: { [weak self] in self?.dismiss(); openSettings() },
            onStart: { [weak self] in self?.dismiss(); startWriting() })
        let hosting = NSHostingView(rootView: view)
        hosting.safeAreaRegions = []
        window.contentView = hosting
        window.setContentSize(hosting.fittingSize)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { fatalError("not used") }

    func show() {
        guard let window else { return }
        let pointer = NSEvent.mouseLocation
        if let screen = NSScreen.screens.first(where: { $0.frame.contains(pointer) }) ?? NSScreen.main {
            let frame = screen.visibleFrame
            window.setFrameOrigin(NSPoint(x: (frame.midX - window.frame.width / 2).rounded(),
                                          y: (frame.midY - window.frame.height / 2).rounded()))
        }
        HeadlessMode.hideIfOn(window)
        window.makeKeyAndOrderFront(nil)
        if !HeadlessMode.isOn { NSApp.activate(ignoringOtherApps: true) }
    }

    private func dismiss() { window?.close() }

    func windowWillClose(_ notification: Notification) { FirstRun.markSeen(defaults: defaults) }
}
