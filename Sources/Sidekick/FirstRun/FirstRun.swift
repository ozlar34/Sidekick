import Foundation

/// The inline welcome and the existing-library welcome share one first-launch flag.
enum FirstRun {
    static let seenKey = "firstRunSeen"

    /// Keys that only exist after the app was used once. An install that has any of them predates the welcome window,
    /// so its owner is not greeted after an update.
    private static let earlierUseKeys = [Defaults.panelWidth, Defaults.lastSelectedNoteFilename]

    static func shouldShow(defaults: UserDefaults = .standard) -> Bool {
        if defaults.bool(forKey: seenKey) { return false }
        return !earlierUseKeys.contains { defaults.object(forKey: $0) != nil }
    }

    static func markSeen(defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: seenKey)
    }
}
