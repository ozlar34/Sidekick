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

    @State private var draft = ""
    @FocusState private var fieldFocused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "chevron.right")
                .font(.system(size: 9, weight: .semibold))
                .rotationEffect(.degrees(isOpen ? 90 : 0))
                .foregroundStyle(.secondary)
                .frame(width: 10)
            Image(systemName: "folder")
                .font(.system(size: 12))
                .foregroundStyle(.secondary)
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
                Text(name)
                    .font(.system(size: 13, weight: .semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 0)
                Text("\(count)")
                    .font(.system(size: 11))
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(.horizontal, 4)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .onTapGesture { if !isRenaming { toggle() } }
        .help(name)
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
