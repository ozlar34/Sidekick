import SwiftUI

/// The same search can occupy the whole compact panel or a 120-point sidebar.
struct SearchEmptyView: View {
    let title: String
    let create: () -> Void
    let clear: () -> Void
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        GeometryReader { geometry in
            let narrow = geometry.size.width < 155
            let size: CGFloat = narrow ? 50 : 64
            VStack(spacing: 6) {
                if let dash = NSImage(named: "DashSearch") {
                    Image(nsImage: dash).resizable().frame(width: size, height: size)
                        .accessibilityHidden(true)
                } else {
                    Image(systemName: "magnifyingglass").font(.largeTitle).accessibilityHidden(true)
                }
                Text(narrow ? "No matches" : "No notes found")
                    .font(.system(size: 14, weight: .semibold))
                Text("Start a new note in Unsorted.")
                    .font(.system(size: 12)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: create) {
                    HStack(spacing: 5) {
                        if !narrow { Image(systemName: "plus").font(.system(size: 10, weight: .semibold)) }
                        ViewThatFits(in: .horizontal) {
                            Text("Create “\(title)”").fixedSize()
                            Text("Create note")
                        }
                    }
                    .lineLimit(1)
                    .padding(.horizontal, narrow ? 6 : 12).frame(height: 28)
                    .background(colorScheme == .dark ? Color(white: 0.21) : .white, in: RoundedRectangle(cornerRadius: 8))
                    .shadow(color: .black.opacity(0.11), radius: 1.2, y: 1)
                    .contentShape(Rectangle())
                }
                .foregroundStyle(Color.panelAction(in: colorScheme))
                .accessibilityLabel("Create “\(title)” in Unsorted")
                .help("Create “\(title)” in Unsorted")
                .padding(.top, 6)
                Button("Clear search", action: clear).foregroundStyle(Color.panelAction(in: colorScheme)).padding(.top, 5)
            }
            .font(.system(size: 12, weight: .medium))
            .buttonStyle(.plain)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 5).padding(.top, 6)
            .frame(maxWidth: .infinity)
        }
    }
}
