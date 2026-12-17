import AppKit
import Foundation
import NoteDocument
import SwiftUI

/// Pure-function formatters for note row title + preview. Extracted so
/// formatting can be unit-tested without SwiftUI view instantiation.
enum NoteRowFormatting {
    struct CompactTitle {
        let label: String
        let keyword: String
    }

    /// Only abbreviate shared whole words. Sorted neighbours give the longest shared
    /// prefix for each title without comparing every pair in a large folder.
    static func compactTitles(in notes: [Note]) -> [String: CompactTitle] {
        let titles = Set(notes.map(\.title)).sorted()
        var sharedLengths: [String: Int] = [:]
        for (a, b) in zip(titles, titles.dropFirst()) {
            let prefix = a.commonPrefix(with: b)
            guard prefix.count >= 12, let boundary = prefix.lastIndex(where: { $0.isWhitespace }) else { continue }
            let shared = prefix.distance(from: prefix.startIndex, to: boundary) + 1
            for title in [a, b] {
                sharedLengths[title] = max(shared, sharedLengths[title] ?? 0)
            }
        }
        var labels: [String: CompactTitle] = [:]
        for (title, shared) in sharedLengths {
            let first = title.prefix(while: { !$0.isWhitespace })
            let suffix = title.dropFirst(shared).drop(while: { $0.isWhitespace || "-–—".contains($0) })
            let word = suffix.prefix(while: { !$0.isWhitespace }).trimmingCharacters(in: .punctuationCharacters)
            let label = "\(first)… \(word)"
            if !word.isEmpty, label.count < title.count {
                labels[title] = CompactTitle(label: label, keyword: word)
            }
        }
        return labels
    }

    /// The row's one-line preview: the first line of the note's text as the editor shows it (no markdown markers,
    /// a link by its label), skipping headings, dividers, code blocks and tables. Nil for a note without such a line.
    static func firstMeaningfulLine(for body: String) -> String? {
        for block in NoteDocument(markdown: body).blocks {
            switch block.kind {
            case .heading, .divider, .fence, .table: continue
            case .paragraph, .bullet, .numbered, .checklist, .quote:
                let text = block.text.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty { return text }
            }
        }
        return nil
    }

    static func preview(for note: Note) -> String? {
        let blocks = NoteDocument(markdown: note.body).blocks
        let pending = blocks.filter { $0.kind == .checklist(checked: false) }
        if let first = blocks.first(where: { !$0.text.isEmpty && $0.kind != .divider && !$0.prefix.hasPrefix("#") }),
           case .checklist = first.kind {
            if let next = pending.first { return "\(pending.count) left · " + next.text }
            return "All tasks done"
        }
        for block in blocks where !block.text.isEmpty {
            switch block.kind {
            case .heading, .divider, .table, .fence: continue
            default: return block.text
            }
        }
        for block in blocks where !block.text.isEmpty {
            switch block.kind {
            case .heading where block.text != note.title: return block.text
            case .fence: return block.text.split(whereSeparator: \.isNewline).first.map(String.init)
            case .table: return block.text.components(separatedBy: "\u{2028}")[0].replacingOccurrences(of: "\t", with: " · ")
            default: break
            }
        }
        return blocks.first(where: { !$0.text.isEmpty })?.text
    }

    private static let timeOfDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateStyle = .none
        f.timeStyle = .short
        return f
    }()

    private static let weekdayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.dateFormat = "EEEE"
        return f
    }()

    private static let monthDayFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("MMMd")
        return f
    }()

    private static let monthDayYearFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale.current
        f.setLocalizedDateFormatFromTemplate("MMMdyyyy")
        return f
    }()

    /// Compact relative-modified label for sidebar rows. Apple-Notes / Mail-style:
    /// today → "10:34 AM"; yesterday → "Yesterday"; within 7 days → weekday name;
    /// this year → "Apr 15"; older → "Apr 15, 2024". `now` is injectable for tests.
    static func formattedModifiedTime(_ date: Date, now: Date = Date()) -> String {
        let cal = Calendar.current
        if cal.isDate(date, inSameDayAs: now) {
            return timeOfDayFormatter.string(from: date)
        }
        if let yesterdayStart = cal.date(byAdding: .day, value: -1, to: cal.startOfDay(for: now)),
           cal.isDate(date, inSameDayAs: yesterdayStart) {
            return "Yesterday"
        }
        if let days = cal.dateComponents([.day], from: cal.startOfDay(for: date), to: cal.startOfDay(for: now)).day,
           days >= 0 && days < 7 {
            return weekdayFormatter.string(from: date)
        }
        if cal.component(.year, from: date) == cal.component(.year, from: now) {
            return monthDayFormatter.string(from: date)
        }
        return monthDayYearFormatter.string(from: date)
    }

    /// Successor-selection rule for post-delete reassignment.
    /// - Returns: next note's id if the deleted note is not last; previous note's
    ///   id if the deleted note was last; nil if the deleted note was the only
    ///   one OR not in the list.
    static func successorID(afterDeleting id: UUID, in notes: [Note]) -> UUID? {
        guard let idx = notes.firstIndex(where: { $0.id == id }) else { return nil }
        guard notes.count > 1 else { return nil }
        if idx < notes.count - 1 { return notes[idx + 1].id }
        return notes[idx - 1].id
    }
}

struct NoteRowView: View {
    let note: Note
    @ObservedObject var store: NoteStore
    @Binding var selectedID: UUID?
    /// While searching: the note's first line that matches, shown under the title.
    var snippet: String? = nil
    var compactTitle: NoteRowFormatting.CompactTitle?
    var searchTerms: [String] = []
    var showFolder = false
    /// Shows why a move did not work.
    var report: (String) -> Void = { _ in }

    @State private var isHovered = false

    // The row's selection and hover fill: one rounded shape. The selected row is a raised card (white in light mode,
    // a lighter gray in dark mode) on the sidebar's frosted surface; hover is a faint primary.
    private static let highlightCornerRadius: CGFloat = 7
    private static let hoverOpacity: Double = 0.06
    private static let cardColor = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? NSColor.white.withAlphaComponent(0.10) : .white
    })

    private var isSelected: Bool { note.id == selectedID }

    /// The line under the title: the search snippet while searching, else the note's first line of text.
    private var detail: String? {
        snippet ?? NoteRowFormatting.preview(for: note)
    }

    private var time: String? {
        note.modified.map { NoteRowFormatting.formattedModifiedTime($0) }
    }

    private var title: String { note.title.isEmpty ? "Untitled" : note.title }
    private var folder: String { note.folder ?? "Notes" }
    private var fullLabel: String { "\(title) · \(folder)" }

    private var preview: Text {
        let text = detail ?? "Empty note"
        var styled = AttributedString(text)
        for term in searchTerms {
            if let range = styled.range(of: term, options: [.caseInsensitive, .diacriticInsensitive]) {
                styled[range].inlinePresentationIntent = .stronglyEmphasized
            }
        }
        let prefix: String? = showFolder ? folder : nil
        let color = isSelected ? Color(nsColor: .textColor).opacity(0.96) : Color.primary.opacity(0.76)
        return Text(prefix.map { $0 + "  " } ?? "").foregroundColor(.secondary)
            + Text(styled).foregroundColor(color)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Group {
                    if let compactTitle {
                        ViewThatFits(in: .horizontal) {
                            Text(title).fixedSize()
                            Text(compactTitle.label).fixedSize()
                            if compactTitle.keyword.count < 4 {
                                Text(title).truncationMode(.middle)
                            } else {
                                Text(compactTitle.keyword)
                            }
                        }
                    } else {
                        Text(title)
                    }
                }
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .accessibilityLabel(fullLabel)
                if searchTerms.isEmpty, let time, !note.pinned {
                    Spacer(minLength: 0)
                    ViewThatFits(in: .horizontal) {
                        Text(time).font(.system(size: 10)).foregroundStyle(.secondary).fixedSize()
                        Color.clear.frame(width: 0, height: 1)
                    }.layoutPriority(-1)
                }
                if note.pinned {
                    Spacer(minLength: 0)
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Pinned")
                }
            }

            // Give the full row width to the preview.
            preview
                .font(.system(size: 12))
                .lineLimit(2)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 6)
        .padding(.trailing, 6)
        // 3 pt above and below: more notes fit in the sidebar; the card still has room around the text.
        .padding(.top, 3)
        .padding(.bottom, 3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Self.highlightCornerRadius)
                .fill(isSelected ? Self.cardColor : isHovered ? Color.primary.opacity(Self.hoverOpacity) : Color.clear)
                .shadow(color: .black.opacity(isSelected ? 0.14 : 0), radius: 1.5, y: 1)
        )
        .onHover { isHovered = $0 }
        .help(fullLabel)
        .contextMenu {
            if note.pinned {
                Button("Unpin") {
                    Task { do { try await store.setPinned(note.id, false) } catch { report(error.localizedDescription) } }
                }
            } else {
                Button("Pin") {
                    Task { do { try await store.setPinned(note.id, true) } catch { report(error.localizedDescription) } }
                }
            }
            if !store.folders.isEmpty {
                Menu("Move to") {
                    ForEach(store.folders.filter { $0 != note.folder }, id: \.self) { name in
                        Button(name) { move(to: name) }
                    }
                    if note.folder != nil {
                        Divider()
                        Button("Notes (No Folder)") { move(to: nil) }
                    }
                }
            }
            Button("Delete", role: .destructive) {
                // Compute successor from the CURRENT snapshot. store.notes is
                // @MainActor + @Published; we read it synchronously here on the main
                // thread before the async delete mutates it.
                let successor = NoteRowFormatting.successorID(afterDeleting: note.id, in: store.notes)
                Task {
                    do {
                        try await store.delete(note.id)
                        if selectedID == note.id { selectedID = successor }
                    } catch { report(error.localizedDescription) }
                }
            }
        }
    }
}

extension NoteRowView {
    /// A pinned note stays pinned.
    private func move(to folder: String?) {
        Task { @MainActor in
            do { try await store.place(note.id, in: folder, pinned: note.pinned, before: nil) } catch { report(NoteListView.message(for: error)) }
        }
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Regular") {
    let note = Note(
        id: UUID(),
        filename: "example.md",
        body: "Sample note body for the regular state preview.\nA second line that should appear in the preview area.",
        pinned: false,
        order: 0,
        modified: Date().addingTimeInterval(-3600)
    )
    let store = PreviewFixtures.makeStore(notes: [note])
    return NoteRowView(note: note, store: store, selectedID: .constant(nil))
        .frame(width: 220)
}

#Preview("Pinned") {
    let note = PreviewFixtures.pinnedNote()
    let store = PreviewFixtures.makeStore(notes: [note])
    return NoteRowView(note: note, store: store, selectedID: .constant(note.id))
        .frame(width: 220)
}

#Preview("Long title (truncated)") {
    let note = PreviewFixtures.longTitleNote()
    let store = PreviewFixtures.makeStore(notes: [note])
    return NoteRowView(note: note, store: store, selectedID: .constant(nil))
        .frame(width: 220)
}
#endif
