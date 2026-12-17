/// Settings form — six rows: Global Shortcut, Notes Folder, Panel Width, Show in Dock, Show Site Icons in Links,
/// Launch at Login.
///
/// Pattern sources:
///   - SidebarView.swift (analog — top-level SwiftUI view with @AppStorage)
import SwiftUI
import KeyboardShortcuts
import ServiceManagement
import AppKit
import Carbon.HIToolbox

// Check whether a shortcut matches any system-reserved hotkey using Carbon CopySymbolicHotKeys.
// KeyboardShortcuts.Shortcut.isTakenBySystem is internal; replicate the check here using the same Carbon API.
// Carbon modifier mask bits (from HIToolbox/Events.h): cmdKey=256, shiftKey=512, optionKey=2048, controlKey=4096.
// We normalize by masking to just these four bits so minor variant bits don't cause false negatives.
private let carbonModifierMask: Int = cmdKey | shiftKey | optionKey | controlKey

private func isShortcutTakenBySystem(_ shortcut: KeyboardShortcuts.Shortcut) -> Bool {
    var shortcutsUnmanaged: Unmanaged<CFArray>?
    guard CopySymbolicHotKeys(&shortcutsUnmanaged) == noErr,
          let shortcuts = shortcutsUnmanaged?.takeRetainedValue() as? [[String: Any]] else {
        return false
    }
    let shortcutMods = shortcut.carbonModifiers & carbonModifierMask
    return shortcuts.contains { dict in
        guard
            let enabled = dict[kHISymbolicHotKeyEnabled as String] as? Bool, enabled,
            let keyCode = dict[kHISymbolicHotKeyCode as String] as? Int,
            let modifiers = dict[kHISymbolicHotKeyModifiers as String] as? Int
        else { return false }
        return keyCode == shortcut.carbonKeyCode && (modifiers & carbonModifierMask) == shortcutMods
    }
}

struct SettingsView: View {
    @AppStorage(Defaults.notesFolder, store: Defaults.store) private var notesFolder: String = ""
    @AppStorage(Defaults.panelWidth) private var panelWidth: Double = Double(PanelSizes.defaultPanelWidth)
    @AppStorage(Defaults.showInDock) private var showInDock: Bool = true
    @AppStorage(Defaults.showSiteIcons) private var showSiteIcons: Bool = false
    @State private var folderError: String?
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)

    // Conflict detection state.
    @State private var conflictAppName: String? = nil
    @State private var previousShortcut: KeyboardShortcuts.Shortcut? = nil

    /// Called when the form changes height (the conflict warning shows or goes), so the window can fit it again.
    var onHeightChange: () -> Void = {}

    var body: some View {
        Form {
            LabeledContent("Global Shortcut") {
                VStack(alignment: .leading, spacing: 4) {
                    KeyboardShortcuts.Recorder(for: .togglePanel, onChange: { newShortcut in
                        handleShortcutChange(newShortcut)
                    })
                    if let app = conflictAppName {
                        Text("⚠ Already used by \(app)")
                            .font(.system(size: 11))
                            .foregroundColor(Color(.systemRed))
                    }
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                Text("Notes Folder").font(.headline)
                Text((displayPath as NSString).abbreviatingWithTildeInPath)
                    .lineLimit(2).truncationMode(.middle).foregroundStyle(.secondary).textSelection(.enabled)
                HStack {
                    Button("Reveal in Finder") { NSWorkspace.shared.open(URL(fileURLWithPath: displayPath)) }
                    Button("Switch Folder…") { browseFolder() }
                }
                Text("Existing notes stay in their current folder.").font(.callout).foregroundStyle(.secondary)
            }
            .alert("Couldn’t switch folders", isPresented: Binding(get: { folderError != nil },
                    set: { if !$0 { folderError = nil } })) { Button("OK") {} }
                message: { Text(folderError ?? "") }
            LabeledContent("Panel Width") {
                HStack {
                    PanelWidthSlider(width: $panelWidth)
                    Text("\(Int(panelWidth)) pt").monospacedDigit().fixedSize()
                    Button("Reset") {
                        panelWidth = PanelSizes.defaultPanelWidth
                        if let ctrl = (NSApp.delegate as? AppDelegate)?.panelController {
                            ctrl.panelWidth = panelWidth
                            if ctrl.panel?.isVisible == true { ctrl.resizePanel(to: panelWidth) }
                        }
                    }.disabled(panelWidth == PanelSizes.defaultPanelWidth)
                }
            }
            Toggle("Show in Dock", isOn: $showInDock)
                .onChange(of: showInDock) { _, newValue in
                    applyDockVisibility(newValue)
                }
            Toggle(isOn: $showSiteIcons) {
                Text("Show Site Icons in Links")
                Text("Fetches each linked site's icon from that site.")
            }
            .onChange(of: showSiteIcons) { _, _ in
                NotificationCenter.default.post(name: SiteIcons.didChange, object: nil)
            }
            Toggle("Launch at Login", isOn: $launchAtLogin)
                .onChange(of: launchAtLogin) { _, newValue in
                    setLaunchAtLogin(newValue)
                }
        }
        .formStyle(.grouped)
        .padding(.horizontal, 12)
        .padding(.vertical, 16)
        .frame(width: 460)
        .onChange(of: conflictAppName) { _, _ in onHeightChange() }
        .onAppear {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            previousShortcut = KeyboardShortcuts.getShortcut(for: .togglePanel)
        }
    }

    // Handle shortcut change; if system-taken, revert and surface warning.
    private func handleShortcutChange(_ newShortcut: KeyboardShortcuts.Shortcut?) {
        guard let shortcut = newShortcut else {
            conflictAppName = nil
            previousShortcut = nil
            return
        }
        if isShortcutTakenBySystem(shortcut) {
            // Surface inline warning. Use a generic label; querying
            // NSWorkspace.shared.runningApplications cannot reliably attribute
            // a system shortcut to a specific app.
            conflictAppName = "another app"
            // Revert: restore previous if we have one, else clear.
            if let prev = previousShortcut {
                KeyboardShortcuts.setShortcut(prev, for: .togglePanel)
            } else {
                KeyboardShortcuts.reset(.togglePanel)
            }
            NSLog("[Sidekick] hotkey conflict detected; reverted")
        } else {
            conflictAppName = nil
            previousShortcut = shortcut
        }
    }

    private var displayPath: String {
        notesFolder.isEmpty
            ? StorageLocation.defaultNotesFolder.path
            : notesFolder
    }

    private func browseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Choose"
        if panel.runModal() == .OK, let url = panel.url {
            // Take effect now: the running store moves to the new folder (pending saves go to the old one first).
            if let store = (NSApp.delegate as? AppDelegate)?.store {
                Task {
                    do { try await store.applyNotesFolderSetting(url.path) }
                    catch { folderError = error.localizedDescription }
                }
            }
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            NSLog("[Sidekick] Launch at Login set to \(enabled)")
        } catch {
            NSLog("[Sidekick] SMAppService error: \(error.localizedDescription)")
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
        }
    }

    private func applyDockVisibility(_ show: Bool) {
        // Live effect: if the panel is currently open, apply immediately.
        if let ctrl = (NSApp.delegate as? AppDelegate)?.panelController,
           ctrl.panel?.isVisible == true {
            NSApp.setActivationPolicy(show ? .regular : .accessory)
        }
        NSLog("[Sidekick] Show in Dock set to \(show)")
    }
}

/// The Panel Width row: a slider from 320 to 560 pt. Dragging it resizes the open panel live.
/// A width set by dragging the panel edge shows here too (the edge drag saves the same default).
private struct PanelWidthSlider: View {
    @Binding var width: Double

    private static let range = Double(PanelSizes.minPanelWidth)...Double(PanelSizes.maxPanelWidth)

    var body: some View {
        Slider(value: Binding(get: { width }, set: { apply($0) }), in: Self.range) {
            Text("Panel Width")
        }
        .labelsHidden()
    }

    /// Stores the width and gives it to the panel: resized now if it is on screen, used at the next summon if not.
    private func apply(_ value: Double) {
        let clamped = Double(PanelSizes.panelWidth(CGFloat(value.rounded())))
        guard clamped != width else { return }
        width = clamped
        guard let ctrl = (NSApp.delegate as? AppDelegate)?.panelController else { return }
        if ctrl.panel?.isVisible == true {
            ctrl.resizePanel(to: clamped)
        } else {
            ctrl.panelWidth = clamped
        }
    }
}
