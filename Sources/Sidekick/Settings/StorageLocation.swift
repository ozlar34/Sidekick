import Foundation

enum StorageLocation {
    private static let home = FileManager.default.homeDirectoryForCurrentUser
    private static let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent(Defaults.isPreview ? "Sidekick Preview" : (Defaults.isolated ? "Sidekick Debug" : "Sidekick"))

    static var defaultNotesFolder: URL {
        Defaults.isolated ? support : home.appendingPathComponent("Sidekick")
    }

    /// The chooser is the only place that looks for iCloud Drive. Never manufacture a cloud directory.
    static var iCloudDrive: URL? {
        let url = home.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs")
        var directory: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &directory) && directory.boolValue ? url : nil
    }

    static var startupFolder: URL {
        let configured = Defaults.store.string(forKey: Defaults.notesFolder)
        if let configured, !configured.isEmpty { return URL(fileURLWithPath: configured) }
        guard !Defaults.isolated else { return defaultNotesFolder }
        return initialFolder(home: home, support: support)
    }

    /// Keep both generations of existing libraries in place. A fresh install must never
    /// take ownership of an unrelated project called Sidekick (or run a migration in it).
    static func initialFolder(home: URL, support: URL) -> URL {
        for url in [support, home.appendingPathComponent("Documents/Sidekick")] {
            var directory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &directory), directory.boolValue { return url }
        }
        var candidate = home.appendingPathComponent("Sidekick")
        var number = 2
        while FileOps.exists(candidate) {
            candidate = home.appendingPathComponent("Sidekick \(number)")
            number += 1
        }
        return candidate
    }
}
