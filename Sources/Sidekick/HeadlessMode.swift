import AppKit

/// Debug-harness headless mode: `--debug-headless`, honoured in DEBUG builds only (a release build has it off).
/// Lets a verification run drive the app while the person at the Mac keeps working. The app never activates, the
/// panel never becomes the system's key window (so the hardware keyboard keeps typing into the person's own app), and
/// every window it shows sits behind the desktop picture with mouse events passed through: it is drawn and can be
/// captured, but no one sees or clicks it. The harness delivers its events to the windows directly.
enum HeadlessMode {
    #if DEBUG
    static let isOn = ProcessInfo.processInfo.arguments.contains("--debug-headless")
    #else
    static let isOn = false
    #endif

    /// One level below the desktop picture: the window server still keeps the window's pixels, so a window capture
    /// works, but every other window and the desktop cover it.
    static let behindDesktopLevel = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.desktopWindow)) - 1)

    /// Puts `window` behind the desktop and lets clicks pass through it. Unconditional; tests use it for their
    /// host windows.
    static func moveBehindDesktop(_ window: NSWindow) {
        window.level = behindDesktopLevel
        window.ignoresMouseEvents = true
    }

    /// `moveBehindDesktop` when headless mode is on; otherwise nothing.
    static func hideIfOn(_ window: NSWindow?) {
        guard isOn, let window else { return }
        moveBehindDesktop(window)
    }
}
