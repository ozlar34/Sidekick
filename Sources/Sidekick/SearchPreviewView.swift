import AppKit
import SwiftUI

/// Render a snapshot over the still-mounted editor. Reading a result must never
/// switch the active OpenNote, borrow its text storage or move its caret.
struct SearchPreviewView: View {
    @State private var taskCount = TaskCount()
    let note: Note
    let query: String
    let originalTitle: String?
    let showList: (() -> Void)?
    let cancel: () -> Void
    let open: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 0) {
            if let showList {
                Button(action: showList) {
                    HStack(spacing: 6) {
                        Label("Show all results", systemImage: "list.bullet")
                            .fontWeight(.medium).fixedSize()
                        Spacer(minLength: 0)
                        Image(systemName: "chevron.down").font(.caption2)
                    }
                    .padding(.horizontal, 15).frame(height: 32).contentShape(Rectangle())
                }
                .buttonStyle(.plain).foregroundStyle(.tint).font(.system(size: 12))
                .background(SidebarSurface()).help("Show all results")
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    SearchMatchText(text: note.title, terms: NoteSearch.terms(query))
                        .font(.system(size: 20, weight: .bold)).lineLimit(3)
                        .truncationMode(.middle).help(note.title)
                    Spacer(minLength: 0)
                    Label("Preview", systemImage: "eye")
                        .labelStyle(.titleAndIcon)
                        .font(.system(size: 11, weight: .medium)).foregroundStyle(.tint)
                        .padding(.horizontal, 7).padding(.vertical, 4)
                        .background(.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 6))
                        .fixedSize()
                }
                HStack(spacing: 8) {
                    if let meta = EditorPaneView.meta(for: note) {
                        Text(meta).font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    ChecklistBadge(count: taskCount)
                }
            }
            .padding(.bottom, 14)
            .overlay(alignment: .bottom) { Divider() }
            .padding(.horizontal, NoteBuffer.editorMargin).padding(.top, 14)

            SearchPreviewBody(markdown: note.body, query: query, taskCount: $taskCount)
                .overlay(alignment: .topLeading) {
                    if note.body.isEmpty {
                        Text("Empty note").foregroundStyle(.secondary).padding(NoteBuffer.editorMargin)
                    }
                }
            HStack(spacing: 12) {
                Button(action: cancel) {
                    Text(originalTitle.map { "Back to " + $0 } ?? "Cancel").lineLimit(1)
                }
                .buttonStyle(.plain).foregroundStyle(.tint).help("Cancel search (Esc)")
                Spacer(minLength: 0)
                Button(action: open) {
                    HStack(spacing: 6) { Text("Open"); Image(systemName: "return") }
                        .padding(.horizontal, 12).frame(height: 26)
                        .foregroundStyle(.white)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 7))
                }
                .buttonStyle(.plain).fixedSize().help("Open note (Return)")
            }
            .font(.system(size: 12, weight: .medium))
            .padding(.horizontal, 15).frame(height: 42)
            .background(SidebarSurface())
            .overlay(alignment: .top) { Divider() }
        }
        .background(Color(.textBackgroundColor))
        .id(note.id)
        .transition(.opacity)
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: note.id)
    }
}

struct SearchMatchText: View {
    let text: String
    let terms: [String]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        var styled = AttributedString(text)
        for term in terms {
            for hit in NoteSearch.ranges(in: text, query: term) {
                guard let range = Range(hit, in: styled) else { continue }
                styled[range].backgroundColor = Color.yellow.opacity(scheme == .dark ? 0.32 : 0.48)
                styled[range].foregroundColor = Color.primary
            }
        }
        return Text(styled)
    }
}

private struct SearchPreviewBody: NSViewRepresentable {
    let markdown: String
    let query: String

    @Binding var taskCount: TaskCount

    final class Coordinator {
        var markdown: String?
        var query: String?
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        NoteEditorView.makeScrollView(for: NoteTextView.makeSearchPreview())
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) {
        guard let tv = scroll.documentView as? NoteTextView else { return }
        let last = context.coordinator
        guard last.markdown != markdown || last.query != query else { return }
        tv.clearSearchHighlight()
        if last.markdown != markdown { tv.load(markdown: markdown) }
        last.markdown = markdown
        last.query = query
        // The text container gets its actual width after the representable mounts.
        DispatchQueue.main.async { [weak tv] in
            guard let tv, last.query == query, last.markdown == markdown else { return }
            taskCount = tv.content.progress.header
            tv.scroll(.zero)
            tv.showLocalMatch(NoteSearch.editorRange(in: tv.document, query: query))
        }
    }
}
