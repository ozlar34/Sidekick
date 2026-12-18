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
    @ObservedObject var store: NoteStore
    @ObservedObject var panelState: PanelState
    let back: () -> Void
    @AppStorage(Defaults.panelWidth) private var panelWidth: Double = Double(PanelSizes.defaultPanelWidth)
    @AppStorage(Defaults.showInDock) private var showInDock: Bool = true
    @AppStorage(Defaults.showSiteIcons) private var showSiteIcons: Bool = false
    @State private var launchAtLogin: Bool = (SMAppService.mainApp.status == .enabled)

    // Conflict detection state.
    @State private var conflictAppName: String? = nil
    @State private var previousShortcut: KeyboardShortcuts.Shortcut? = nil

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var expanded = false
    @AccessibilityFocusState private var accessible: SettingsItem?
    @FocusState private var recording: Bool
    private var focus: SettingsItem? { panelState.settingsFocus }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text("Settings").font(.system(size: 15, weight: .semibold)).accessibilityAddTraits(.isHeader)
                HStack {
                    Button(action: back) {
                        HStack(spacing: 5) { Image(systemName: "chevron.left"); Text("Notes") }
                            .frame(height: 32).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).foregroundStyle(.tint).help("Back to Notes (Esc)")
                    .disabled(store.changingFolder)
                    .accessibilityLabel("Back to Notes")
                    .accessibilityFocused($accessible, equals: .back)
                    .controlOutline(focus == .back, x: -6)
                    Spacer()
                }
            }
            .padding(.horizontal, 16).frame(height: 48)
            Divider()
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 14) {
                        HStack(spacing: 10) {
                            Image(nsImage: NSApp.applicationIconImage).resizable()
                                .frame(width: 45, height: 45).accessibilityHidden(true)
                            VStack(alignment: .leading, spacing: 3) {
                                Text("Sidekick").font(.system(size: 17, weight: .semibold))
                                Button(action: openGuide) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "book")
                                        Text("Discover Sidekick")
                                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                                    }
                                }.buttonStyle(.plain).foregroundStyle(.tint)
                                .accessibilityLabel("Discover Sidekick")
                                .accessibilityFocused($accessible, equals: .guide)
                                .controlOutline(focus == .guide, x: -5, y: -3).id(SettingsItem.guide)
                            }
                            Spacer()
                        }
                        group {
                            row(.shortcut, "keyboard", "Global shortcut") {
                                KeyboardShortcuts.Recorder(for: .togglePanel, onChange: handleShortcutChange)
                                    .fixedSize().accessibilityLabel("Global shortcut")
                                    .focused($recording)
                                    .accessibilityHint("Press Return to record a new shortcut.")
                            }
                            if let app = conflictAppName {
                                Text("Already used by \(app)").foregroundStyle(.red).padding(.bottom, 8)
                            }
                            Divider()
                            row(.login, "power", "Launch at login") {
                                Toggle("Launch at login", isOn: $launchAtLogin)
                                    .onChange(of: launchAtLogin) { _, enabled in setLaunchAtLogin(enabled) }
                            }
                            Divider()
                            row(.dock, "dock.rectangle", "Show in Dock") {
                                Toggle("Show in Dock", isOn: $showInDock)
                                    .onChange(of: showInDock) { _, enabled in applyDockVisibility(enabled) }
                            }
                            Divider()
                            widthSlider
                        }
                        group {
                            folderRow
                            Divider()
                            row(.icons, "globe", "Show site icons", detail: "Contacts linked sites to get icons.") {
                                Toggle("Show site icons", isOn: $showSiteIcons)
                                    .accessibilityHint("Contacts linked sites to get icons.")
                                    .onChange(of: showSiteIcons) { _, _ in
                                        NotificationCenter.default.post(name: SiteIcons.didChange, object: nil)
                                    }
                            }
                        }
                    }
                    .padding(15)
                }
                .onChange(of: focus) { _, value in
                    accessible = value
                    if let value, value != .back { reader.scrollTo(value) }
                }
            }
        }
        .font(.system(size: 13))
        .toggleStyle(.switch).controlSize(.small)
        .background(Color(.windowBackgroundColor))
        .accessibilityAction(.escape, back)
        .onReceive(panelState.settingsKeys, perform: navigate)
        .onAppear { previousShortcut = KeyboardShortcuts.getShortcut(for: .togglePanel) }
    }

    private func group<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: 0, content: content).padding(.horizontal, 13)
            .background(Color(.textBackgroundColor), in: RoundedRectangle(cornerRadius: 12))
            .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(Color.primary.opacity(0.06)) }
    }

    private func row<Control: View>(_ item: SettingsItem, _ symbol: String, _ title: String, detail: String? = nil,
                                    @ViewBuilder control: () -> Control) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.system(size: 14)).foregroundStyle(.secondary)
                .frame(width: 18).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fixedSize(horizontal: true, vertical: false).accessibilityHidden(true)
                if let detail {
                    Text(detail).font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true).accessibilityHidden(true)
                }
            }
            Spacer(minLength: 0)
            control().labelsHidden().accessibilityFocused($accessible, equals: item)
        }
        .padding(.vertical, 9).frame(minHeight: 46)
        .controlOutline(focus == item, x: -9, y: 3)
        .id(item)
    }

    private var folderRow: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button(action: toggleFolder) {
                row(.folder, "folder", "Notes folder") {
                    Text(store.notesFolderURL.lastPathComponent).lineLimit(1).truncationMode(.middle)
                        .foregroundStyle(.secondary)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold))
                        .rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(.secondary)
                }.contentShape(Rectangle())
            }
            .accessibilityLabel("Notes folder, " + store.notesFolderURL.lastPathComponent)
            .accessibilityFocused($accessible, equals: .folder)
            .buttonStyle(.plain).accessibilityValue(expanded ? "Expanded" : "Collapsed")
            .help(store.notesFolderURL.path)
            if expanded {
                VStack(alignment: .leading, spacing: 12) {
                    Text((store.notesFolderURL.path as NSString).abbreviatingWithTildeInPath)
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                    if store.changingFolder {
                        ProgressView("Updating notes folder…").controlSize(.small)
                    } else {
                        Button("Reveal in Finder", action: reveal)
                            .accessibilityFocused($accessible, equals: .reveal)
                            .controlOutline(focus == .reveal, x: -5, y: -3).id(SettingsItem.reveal)
                        folderAction(.move, "Move my notes…", "Transfer notes and pins to an empty folder.", .move)
                        folderAction(.open, "Open another folder…", "Leave these notes where they are.", .open)
                    }
                }
                .buttonStyle(.link).font(.system(size: 12)).padding(.bottom, 14)
                .transition(.opacity)
            }
        }.disabled(store.changingFolder)
    }

    private func folderAction(_ item: SettingsItem, _ title: String, _ detail: String, _ action: NotesFolderPicker.Action) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Button(title) { NotesFolderPicker.choose(action, store: store) }
                .accessibilityFocused($accessible, equals: item)
                .accessibilityHint(detail)
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .accessibilityHidden(true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .controlOutline(focus == item, x: -9, y: -4).id(item)
    }

    private func openGuide() { (NSApp.delegate as? AppDelegate)?.openGuide() }
    private func reveal() { NSWorkspace.shared.open(store.notesFolderURL) }
    private func toggleFolder() {
        withAnimation(Glide.animation(reduceMotion: reduceMotion)) { expanded.toggle() }
    }

    private func navigate(_ key: ControlKey) {
        guard panelState.showingSettings, !store.changingFolder else { return }
        let order = SettingsItem.order(expanded: expanded, width: panelWidth)
        if focus == .width, key == .left || key == .right {
            apply(panelWidth + (key == .left ? -1 : 1))
            return
        }
        if focus == .folder, key == .left || key == .right {
            if expanded != (key == .right) { toggleFolder() }
            return
        }
        let item = key.target(in: order, from: focus)
        guard key == .activate else { panelState.settingsFocus = item; return }
        switch item {
        case .back: back()
        case .guide: openGuide()
        case .shortcut: recording = true
        case .login: launchAtLogin.toggle()
        case .dock: showInDock.toggle()
        case .reset: panelState.settingsFocus = .width; apply(PanelSizes.defaultPanelWidth)
        case .folder: toggleFolder()
        case .reveal: reveal()
        case .move: NotesFolderPicker.choose(.move, store: store)
        case .open: NotesFolderPicker.choose(.open, store: store)
        case .icons: showSiteIcons.toggle()
        case .width, nil: break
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
        guard !HeadlessMode.isOn else { return }
        // Live effect: if the panel is currently open, apply immediately.
        if let ctrl = (NSApp.delegate as? AppDelegate)?.panelController,
           ctrl.panel?.isVisible == true {
            NSApp.setActivationPolicy(show ? .regular : .accessory)
        }
        NSLog("[Sidekick] Show in Dock set to \(show)")
    }

    private static let range = Double(PanelSizes.minPanelWidth)...Double(PanelSizes.maxPanelWidth)

    private var widthSlider: some View {
        VStack(spacing: 6) {
            HStack(spacing: 6) {
                Text("Panel width").accessibilityHidden(true)
                Spacer()
                Text("\(Int(panelWidth)) pt").monospacedDigit().foregroundStyle(.secondary).accessibilityHidden(true)
                Button { apply(PanelSizes.defaultPanelWidth) } label: {
                    Image(systemName: "arrow.counterclockwise").frame(width: 18, height: 20)
                }.buttonStyle(.plain).foregroundStyle(.secondary)
                    .accessibilityLabel("Reset panel width").help("Reset to 480 pt")
                    .disabled(panelWidth == PanelSizes.defaultPanelWidth)
                    .accessibilityFocused($accessible, equals: .reset)
                    .controlOutline(focus == .reset, x: -6, y: -4).id(SettingsItem.reset)
            }
            HStack(spacing: 9) {
                Text("\(Int(Self.range.lowerBound))").accessibilityHidden(true)
                Slider(value: Binding(get: { panelWidth }, set: apply), in: Self.range) { Text("Panel width") }
                    .labelsHidden().accessibilityValue("\(Int(panelWidth)) points")
                    .accessibilityHint("Use the left and right arrows to adjust the width from 320 to 560 points.")
                    .accessibilityFocused($accessible, equals: .width)
                Text("\(Int(Self.range.upperBound))").accessibilityHidden(true)
            }.font(.system(size: 11)).foregroundStyle(.secondary)
                .controlOutline(focus == .width, x: -9, y: -4).id(SettingsItem.width)
        }.padding(.vertical, 11)
    }

    /// Stores the width and gives it to the panel: resized now if it is on screen, used at the next summon if not.
    private func apply(_ value: Double) {
        let clamped = Double(PanelSizes.panelWidth(CGFloat(value.rounded())))
        guard clamped != panelWidth else { return }
        panelWidth = clamped
        guard let ctrl = (NSApp.delegate as? AppDelegate)?.panelController else { return }
        if ctrl.panel?.isVisible == true {
            ctrl.resizePanel(to: clamped)
        } else {
            ctrl.panelWidth = clamped
        }
    }
}
