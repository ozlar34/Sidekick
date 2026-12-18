import SwiftUI

/// Pause the remaining time without restarting the full delay when the pointer leaves.
struct DeleteToastCountdown {
    private var remaining: Duration = .seconds(3)
    private(set) var deadline: ContinuousClock.Instant?

    init(now: ContinuousClock.Instant = .now) {
        deadline = now + remaining
    }

    mutating func setPaused(_ paused: Bool, now: ContinuousClock.Instant = .now) {
        if paused, let deadline {
            remaining = max(.zero, now.duration(to: deadline))
            self.deadline = nil
        } else if !paused && deadline == nil {
            deadline = now + remaining
        }
    }
}

struct UndoDeleteToast: View {
    let undo: () -> Void
    let dismiss: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var countdown = DeleteToastCountdown()
    @State private var hovered = false
    @State private var overButton = false
    @FocusState private var focused: Bool
    @AccessibilityFocusState private var accessibilityFocused: Bool

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let deadline = countdown.deadline
        HStack(spacing: 0) {
            Image(systemName: "trash")
                .font(.system(size: 13))
                .foregroundStyle(.secondary)
                .frame(width: 16)
                .padding(.trailing, 8)
                .accessibilityHidden(true)
            Text("Note deleted").font(.system(size: 13, weight: .medium))
            Button(action: undo) {
                HStack(spacing: 7) {
                    Text("Undo")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(dark ? Color(red: 0.39, green: 0.69, blue: 1) : Color(red: 0, green: 0.39, blue: 0.85))
                    Text("⌘Z").font(.system(size: 12, weight: .medium)).foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .frame(height: 32)
                .background(Color.accentColor.opacity(overButton ? 0.1 : 0), in: RoundedRectangle(cornerRadius: 9))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Undo delete")
            .accessibilityFocused($accessibilityFocused)
            .focused($focused)
            .onHover { overButton = $0 }
            .padding(.leading, 16)
        }
        .padding(.leading, 15)
        .padding(.trailing, 5)
        .frame(height: 42)
        .fixedSize()
        .background(shape.fill(dark ? Color(white: 0.235).opacity(0.98) : Color(white: 0.99).opacity(0.965)))
        .overlay(shape.strokeBorder(Color.primary.opacity(dark ? 0.15 : 0.105), lineWidth: 0.8).allowsHitTesting(false))
        .compositingGroup()
        .shadow(color: .black.opacity(dark ? 0.32 : 0.125), radius: 8, y: 4)
        .shadow(color: .black.opacity(0.045), radius: 1.4, y: 1)
        .contentShape(shape)
        .onHover { hovered = $0 }
        .onChange(of: hovered || focused || accessibilityFocused) { _, paused in
            countdown.setPaused(paused)
        }
        .task(id: deadline) {
            guard let deadline else { return }
            do { try await Task.sleep(until: deadline, clock: .continuous) }
            catch { return }
            if countdown.deadline == deadline { dismiss() }
        }
    }
}

/// The toast and ⌘Z both restore the last deleted note and select it.
@MainActor
func undoLastDelete(store: NoteStore, panelState: PanelState) {
    Task { @MainActor in
        do {
            if let id = try await store.undoDelete() { panelState.selectedNoteID = id }
        } catch {
            panelState.problem = "Couldn’t restore the note. Check the Trash in Finder. \(error.localizedDescription)"
        }
    }
}
