import AppKit

/// All folder changes are user initiated. iCloud Drive is a shortcut to the Mac's
/// folder picker, so the user can choose an existing library or create one there.
@MainActor
enum NotesFolderPicker {
    enum Action { case open, cloud, move }

    static func choose(_ action: Action, store: NoteStore) {
        guard !HeadlessMode.isOn, !store.changingFolder,
              let controller = (NSApp.delegate as? AppDelegate)?.panelController,
              let window = controller.panel, window.attachedSheet == nil else { return }
        let picker = NSOpenPanel()
        picker.canChooseDirectories = true
        picker.canChooseFiles = false
        picker.canCreateDirectories = true
        picker.allowsMultipleSelection = false
        picker.prompt = "Choose"
        switch action {
        case .cloud:
            picker.directoryURL = StorageLocation.iCloudDrive
            picker.message = "In iCloud Drive, choose or create a folder for your Sidekick notes."
        case .open:
            picker.message = "Choose a notes folder. Your current notes will stay where they are."
        case .move:
            picker.message = "Choose or create an empty folder for your notes."
        }
        picker.beginSheetModal(for: window) { response in
            guard response == .OK, let url = picker.url else { return }
            if action == .move {
                let alert = NSAlert()
                alert.messageText = "Move your notes?"
                alert.informativeText = """
                From  \((store.notesFolderURL.path as NSString).abbreviatingWithTildeInPath)
                To  \((url.path as NSString).abbreviatingWithTildeInPath)

                Sidekick will copy notes, folders, pins and order, verify the copies, then put the original note files in the Trash. Other files stay in place.
                """
                alert.addButton(withTitle: "Move Notes")
                alert.addButton(withTitle: "Cancel").keyEquivalent = "\u{1b}"
                alert.beginSheetModal(for: window) { choice in
                    if choice == .alertFirstButtonReturn { apply(url, moving: true, store: store, window: window) }
                }
            } else {
                apply(url, moving: false, store: store, window: window)
            }
        }
    }

    private static func apply(_ url: URL, moving: Bool, store: NoteStore, window: NSWindow) {
        Task {
            do {
                if moving {
                    try await store.moveLibrary(to: url)
                } else {
                    try await store.applyNotesFolderSetting(url.path)
                }
            } catch {
                let alert = NSAlert()
                alert.messageText = "Notes folder"
                alert.informativeText = error.localizedDescription
                _ = await alert.beginSheetModal(for: window)
            }
        }
    }
}
