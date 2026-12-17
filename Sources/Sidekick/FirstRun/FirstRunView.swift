import SwiftUI

struct FirstRunView: View {
    let shortcut: String?
    let sampleLibrary: Bool
    let onOpenSettings: () -> Void
    let onStart: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .frame(width: 72, height: 72)
                .accessibilityHidden(true)

            Text(Defaults.isPreview ? "Sidekick Preview" : "Welcome to Sidekick")
                .font(.system(size: 22, weight: .semibold))
                .accessibilityAddTraits(.isHeader)
                .padding(.top, 8)
            Text(sampleLibrary ? "Explore sample notes in a separate library."
                               : "Your notes are saved as Markdown files on this Mac.")
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.top, 6)

            HStack(spacing: 10) {
                if let shortcut {
                    HStack(spacing: 4) {
                        ForEach(Array(shortcut.enumerated()), id: \.offset) { _, key in
                            Text(String(key))
                                .font(.system(size: 14, weight: .medium))
                                .frame(minWidth: 24, minHeight: 25)
                                .background(.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6))
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(Text(shortcut))
                    Text("Show or hide from any app")
                } else {
                    Text(Defaults.isPreview ? "Click P in the menu bar to open Sidekick." : "Open Sidekick from the menu bar.")
                }
            }
            .font(.callout)
            .accessibilityElement(children: .combine)
            .padding(.vertical, 26)

            Button(action: onStart) {
                Text("Start writing").fontWeight(.medium).frame(width: 236)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .keyboardShortcut(.defaultAction)
        }
        .padding(.horizontal, 24)
        .padding(.bottom, 28)
        .padding(.top, 38)
        .frame(width: 362)
        .fixedSize(horizontal: false, vertical: true)
        .overlay(alignment: .topTrailing) {
            Button(action: onOpenSettings) {
                Image(systemName: "gearshape").frame(width: 28, height: 28).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Settings and notes folder")
            .accessibilityLabel("Open Settings")
            .padding(.trailing, 12)
            .padding(.top, 2)
        }
    }
}
