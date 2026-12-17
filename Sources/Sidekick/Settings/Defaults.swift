/// UserDefaults key constants for the settings.
import Foundation

/// The panel's sizes in points: the defaults of a first launch and the limits of the two drag handles. One home, so the
/// panel, the sidebar and the settings form cannot disagree.
enum PanelSizes {
    static let defaultPanelWidth: CGFloat = 480
    static let minPanelWidth: CGFloat = 320
    static let maxPanelWidth: CGFloat = 560
    static let defaultSidebarWidth: CGFloat = 180
    static let minSidebarWidth: CGFloat = 120
    static let maxSidebarWidth: CGFloat = 280
    /// The editor always keeps this width: the sidebar gives way first.
    static let minEditorWidth: CGFloat = 200
    /// The panel is never shorter than this, even on a usable screen area too small for the margins: a height of 0 or
    /// less would leave no panel to see.
    static let minPanelHeight: CGFloat = 200
    /// Gap between the panel and the screen's right, top and bottom edges: the panel floats, so all four rounded
    /// corners show.
    static let screenMargin: CGFloat = 8

    /// The panel's frame on a screen whose usable area (menu bar and Dock left out) is `visible`. On an area too short
    /// for `minPanelHeight` the panel keeps that height and runs past the top of the area.
    static func panelFrame(width: CGFloat, in visible: CGRect) -> CGRect {
        CGRect(x: visible.maxX - width - screenMargin,
               y: visible.minY + screenMargin,
               width: width,
               height: max(minPanelHeight, visible.height - 2 * screenMargin))
    }

    static func panelWidth(_ wanted: CGFloat) -> CGFloat {
        max(minPanelWidth, min(maxPanelWidth, wanted))
    }

    /// Spanning a gap between displays can leave the editor or sidebar unreachable.
    static func fitsOnScreen(_ frame: CGRect, visibleFrames: [CGRect]) -> Bool {
        visibleFrames.contains { $0.contains(frame) }
    }

    /// The width the sidebar is shown with in a panel of `panelWidth`: the wanted width inside its own limits, and
    /// never so wide that the editor gets less than `minEditorWidth`.
    static func sidebarWidth(wanted: CGFloat, panelWidth: CGFloat) -> CGFloat {
        let room = max(minSidebarWidth, min(maxSidebarWidth, panelWidth - minEditorWidth))
        return max(minSidebarWidth, min(room, wanted))
    }
}

enum Defaults {
    static let isPreview = Bundle.main.bundleIdentifier == "com.oguzoral.SidekickPreview"
    static let isolated = isPreview || Bundle.main.bundleIdentifier == "com.oguzoral.SidekickDebug"

    static let panelWidth = "panelWidth"
    static let notesFolder = "notesFolder"
    /// The last selected note, by filename (a note's id only lives for one session).
    static let lastSelectedNoteFilename = "lastSelectedNoteFilename"
    static let sidebarWidth = "sidebarWidth"
    /// The folders the user closed in the sidebar, joined with "/" (no folder name holds one).
    static let collapsedFolders = "collapsedFolders"
    static let showInDock = "showInDock"
    /// Pills show the linked site's icon, fetched from the site (off by default: it contacts every linked site).
    static let showSiteIcons = "showSiteIcons"
    // launchAtLogin is NOT stored in UserDefaults — read from SMAppService.mainApp.status
    // hotkey stored automatically by KeyboardShortcuts library

    /// Fixed UserDefaults suite for the notes-folder location, shared across
    /// launch identities (the `.app` bundle's `.standard` domain
    /// `com.oguzoral.Sidekick` vs a bare `swift run` executable's `Sidekick`
    /// domain). Routing the `notesFolder` key here means every build resolves
    /// the SAME notes folder, closing the dual-folder data-loss hazard (RC2).
    /// NOTE: the suite name must NOT be the app bundle id, or init returns nil.
    static let store: UserDefaults = {
        if isolated { return .standard }
        let suite = UserDefaults(suiteName: "com.oguzoral.Sidekick.shared") ?? .standard
        // One-time migration: if the shared suite has no notesFolder yet but a
        // legacy custom path was set under .standard, copy it across so a user
        // who had picked a custom folder doesn't get silently reset to default.
        if suite.string(forKey: notesFolder) == nil,
           let legacy = UserDefaults.standard.string(forKey: notesFolder),
           !legacy.isEmpty {
            suite.set(legacy, forKey: notesFolder)
        }
        return suite
    }()
}
