import SwiftUI

/// A folder's row in the sidebar: a click opens or closes it, and its menu makes a note in it, renames or deletes it.
struct FolderRowView: View {
    let name: String
    let count: Int
    let isOpen: Bool
    /// True while the name is a text field.
    let isRenaming: Bool
    let toggle: () -> Void
    let newNote: () -> Void
    let startRename: () -> Void
    /// The typed name. Escape does not come here: the panel drops the rename itself.
    let endRename: (String) -> Void
    let delete: () -> Void

    @State private var hovering = false
    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(Self.color(for: name))
                .frame(width: 7, height: 7)
            if isRenaming {
                TextField("Folder Name", text: $draft)
                    .textFieldStyle(.plain)
                    .font(.system(size: 13, weight: .semibold))
                    .focused($fieldFocused)
                    .onSubmit { endRename(draft) }
                    .onChange(of: fieldFocused) { was, now in if was && !now { endRename(draft) } }
                    .onAppear {
                        draft = name
                        DispatchQueue.main.async { fieldFocused = true }   // the field is in the window from the next turn
                    }
            } else {
                SidebarSectionLabel(title: name)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                // A closed folder shows how many notes it holds; an open one shows them.
                if hovering {
                    Button(action: newNote) {
                        Image(systemName: "plus").font(.system(size: 11, weight: .semibold))
                            .frame(width: 20, height: 18).contentShape(Rectangle())
                    }.buttonStyle(.plain).help("New note in \(name)").accessibilityLabel("New note in \(name)")
                } else if !isOpen {
                    Text("\(count)")
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.tertiary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .foregroundStyle(.tertiary)
                    .frame(width: 10)
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 4)
        .padding(.top, 10)
        .padding(.bottom, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { if !isRenaming { toggle() } }
        .onHover { hovering = $0 }
        .help(name)
        .accessibilityAction(named: Text("New Note")) { newNote() }
        .accessibilityElement(children: isRenaming ? .contain : .ignore)
        .accessibilityLabel("\(name), folder, \(count) notes")
        .accessibilityValue(isOpen ? "open" : "closed")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { toggle() }
        .contextMenu {
            Button("New Note in Folder", action: newNote)
            Button("Rename", action: startRename)
            Divider()
            Button("Delete Folder, Keep Notes", role: .destructive, action: delete)
        }
    }
}

extension FolderRowView {
    /// The folder's dot colour: picked from its name, so a folder keeps its colour between launches (a
    /// renamed folder can get another one). `hashValue` changes per launch, so the sum of the characters is used.
    static func color(for name: String) -> Color {
        let palette: [Color] = [.orange, .green, .blue, .purple, .pink, .teal, .yellow, .red]
        let sum = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[sum % palette.count]
    }
}

/// A sidebar section heading (Pinned, Notes, a folder's name): small capitals in the secondary colour.
struct SidebarSectionLabel: View {
    let title: String

    var body: some View {
        Text(title.uppercased())
            .font(.system(size: 11, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(Color.primary.opacity(0.73))
    }
}
