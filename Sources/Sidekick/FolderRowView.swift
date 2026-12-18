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
        HStack(spacing: 6) {
            Image(systemName: "folder.fill")
                .font(.system(size: 13))
                .foregroundStyle(Self.color(for: name))
                .frame(width: 15)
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
                SidebarSectionLabel(title: NoteRowFormatting.location(name))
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
                        .foregroundStyle(.secondary)
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .semibold))
                    .rotationEffect(.degrees(isOpen ? 90 : 0))
                    .foregroundStyle(.secondary)
                    .frame(width: 10)
            }
        }
        .padding(.horizontal, 8)
        .frame(maxWidth: .infinity, minHeight: 25, alignment: .leading)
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
    /// The folder's colour is picked from its name, so a folder keeps its colour between launches (a
    /// renamed folder can get another one). `hashValue` changes per launch, so the sum of the characters is used.
    static func color(for name: String) -> Color {
        let palette: [Color] = [.orange, .green, .blue, .purple, .pink, .teal,
                                Color(red: 0.12, green: 0.66, blue: 0.57), .red]
        let sum = name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }
        return palette[sum % palette.count]
    }
}

/// The folder name keeps its original capitalization.
struct SidebarSectionLabel: View {
    let title: String

    var body: some View {
        Text(title)
            .font(.system(size: 12, weight: .semibold))
            .foregroundStyle(.primary)
    }
}
