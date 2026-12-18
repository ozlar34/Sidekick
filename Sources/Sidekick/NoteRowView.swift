import AppKit
import Foundation
import NoteDocument
import SwiftUI

/// Pure-function formatters for note row title + preview. Extracted so
/// formatting can be unit-tested without SwiftUI view instantiation.
enum NoteRowFormatting {
    static let unsorted = "Unsorted"

    /// A real folder called Unsorted is still a separate destination on disk.
    static func location(_ folder: String?) -> String {
        guard let folder else { return unsorted }
        return folder.localizedCaseInsensitiveCompare(unsorted) == .orderedSame ? "\(folder) (folder)" : folder
    }

    struct CompactTitle {
        let label: String
        let keyword: String
        let datedLabel: String?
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
                // Keep a useful subject for dated series, e.g. "Weekly review · 17".
                var datedLabel: String?
                if word.allSatisfy(\.isNumber), let dash = title.prefix(shared).firstIndex(where: { "–—".contains($0) }),
                   let last = title[..<dash].split(whereSeparator: \.isWhitespace).last, last != first {
                    datedLabel = "\(first) \(last) · \(word)"
                }
                labels[title] = CompactTitle(label: label, keyword: word, datedLabel: datedLabel)
            }
        }
        return labels
    }

    /// Browsing only needs the file timestamp. Search can fall back to a
    /// short body preview when the title alone matched.
    static func subtitle(for note: Note, searching: Bool, snippet: String?, now: Date) -> String? {
        if searching {
            return String((snippet ?? preview(for: note) ?? "Empty note").prefix(256))
        }
        return note.modified.map { formattedModifiedTime($0, now: now) }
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

/// A separate cue from the open note's folder-colored stripe. The stroke stays
/// visible even when the background tint is hard to distinguish.
struct LibraryHighlight: ViewModifier {
    let active: Bool
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        let dark = scheme == .dark
        let ring = dark ? Color(red: 0.54, green: 0.74, blue: 1) : Color(red: 0.10, green: 0.39, blue: 0.80)
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        content
            .background { shape.fill(Color.blue.opacity(active ? (dark ? 0.21 : 0.10) : 0)) }
            .overlay {
                shape.strokeBorder(contrast == .increased ? Color.primary : ring,
                                   lineWidth: contrast == .increased ? 2 : 1.5)
                    .opacity(active ? 1 : 0).allowsHitTesting(false)
            }
            .animation(Glide.reduced(reduceMotion) ? nil : .easeOut(duration: 0.10), value: active)
    }
}

struct NoteRowView: View {
    let note: Note
    @ObservedObject var store: NoteStore
    let selectedID: UUID?
    var selection: Namespace.ID?
    var referenceDay = Date()
    /// While searching: the note's first line that matches, shown under the title.
    var snippet: String? = nil
    var compactTitle: NoteRowFormatting.CompactTitle?
    var searchTerms: [String] = []
    var first = true
    var last = true
    var keyboardFocused = false
    /// Shows why a move did not work.
    var report: (String) -> Void = { _ in }

    var requestDelete: () -> Void = {}

    @State private var isHovered = false
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var searching: Bool { !searchTerms.isEmpty }
    private var tint: Color {
        guard !searching, !note.pinned, let folder = note.folder else { return .accentColor }
        return FolderRowView.color(for: folder)
    }

    private var isSelected: Bool { note.id == selectedID }

    private var title: String { note.title.isEmpty ? "Untitled" : note.title }
    private var folder: String { NoteRowFormatting.location(note.folder) }
    private var fullLabel: String { "\(title) · \(folder)" }

    private var secondaryInk: Color { Color(white: scheme == .dark ? 0.73 : 0.38) }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Group {
                    if searching {
                        SearchMatchText(text: title, terms: searchTerms)
                            .lineLimit(2)
                    } else if let compactTitle {
                        ViewThatFits(in: .horizontal) {
                            Text(title).fixedSize()
                            if let label = compactTitle.datedLabel { Text(label).fixedSize() }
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
                .accessibilityLabel(!searching && note.pinned ? "\(title), Pinned, \(folder)" : fullLabel)
                if searching && note.pinned {
                    Spacer(minLength: 0)
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9))
                        .foregroundStyle(.secondary)
                        .accessibilityLabel("Pinned")
                }
            }

            let subtitle = NoteRowFormatting.subtitle(for: note, searching: searching, snippet: snippet, now: referenceDay)
            if searching, let subtitle {
                SearchMatchText(text: subtitle, terms: searchTerms)
                    .font(.system(size: 12)).foregroundStyle(secondaryInk)
                    .lineLimit(2)
            } else if !searching && (subtitle != nil || keyboardFocused) {
                HStack(spacing: 3) {
                    if let subtitle {
                        Text(subtitle)
                            .font(.system(size: 11.5)).foregroundStyle(secondaryInk)
                            .lineLimit(1)
                            .accessibilityLabel("Last edited \(subtitle)")
                    }
                    if keyboardFocused {
                        Spacer(minLength: 0)
                        Image(systemName: "return")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(scheme == .dark ? Color(red: 0.75, green: 0.85, blue: 1) : Color(red: 0.08, green: 0.29, blue: 0.62))
                            .accessibilityHidden(true)
                    }
                }
            }
            if searching {
                HStack(spacing: 5) {
                    Image(systemName: note.folder == nil ? "tray.fill" : "folder.fill")
                        .foregroundStyle(note.folder.map(FolderRowView.color(for:)) ?? .secondary)
                    Text(folder).lineLimit(1)
                }
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(.secondary).padding(.top, 3)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, searching ? 9 : 6)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .modifier(LibraryHighlight(active: keyboardFocused))
        .background { rowBackground }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isHovered)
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
                        Button(NoteRowFormatting.location(name)) { move(to: name) }
                    }
                    if note.folder != nil {
                        Divider()
                        Button(NoteRowFormatting.unsorted) { move(to: nil) }
                    }
                }
            }
            Button("Delete", role: .destructive, action: requestDelete)
        }
    }

    /// Only the outer ends are rounded, so notes in one section read as a single card.
    private var rowBackground: some View {
        let dark = scheme == .dark
        let shape = UnevenRoundedRectangle(topLeadingRadius: first ? 10 : 0, bottomLeadingRadius: last ? 10 : 0,
                                          bottomTrailingRadius: last ? 10 : 0, topTrailingRadius: first ? 10 : 0)
        return shape.fill(dark ? Color(white: 0.2) : Color.white)
            .overlay(shape.fill(isSelected && !keyboardFocused ? tint.opacity(dark ? 0.18 : 0.13) : Color.primary.opacity(isHovered && !keyboardFocused ? 0.055 : 0)))
            .overlay(alignment: .leading) {
                if isSelected {
                    let bar = Capsule().fill(tint).frame(width: 3).padding(.vertical, searching ? 11 : 6)
                    if let selection, !Glide.reduced(reduceMotion) {
                        bar.matchedGeometryEffect(id: "selection", in: selection, properties: .position)
                    } else {
                        bar
                    }
                }
            }
            .overlay(alignment: .bottom) {
                if !last && !keyboardFocused {
                    Rectangle().fill(Color.primary.opacity(0.09)).frame(height: 1).padding(.horizontal, 10)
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

/// A passive anchor for middle clicks and the confirmation popover. Leave normal clicks, context menus and drags to SwiftUI.
struct NoteRowTarget: NSViewRepresentable {
    let id: UUID

    final class Marker: NSView {
        var noteID: UUID?
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Marker { Marker() }
    func updateNSView(_ view: Marker, context: Context) { view.noteID = id }

    static func find(in view: NSView, matching: (Marker) -> Bool) -> Marker? {
        guard !view.isHidden, !view.visibleRect.isEmpty else { return nil }
        if let marker = view as? Marker, matching(marker) { return marker }
        for child in view.subviews {
            if let marker = find(in: child, matching: matching) { return marker }
        }
        return nil
    }
}

// MARK: - Previews

#if DEBUG
#Preview("Regular") {
    let note = Note(
        id: UUID(),
        filename: "example.md",
        body: "Sample note body.",
        pinned: false,
        order: 0,
        modified: Date().addingTimeInterval(-3600)
    )
    let store = PreviewFixtures.makeStore(notes: [note])
    return NoteRowView(note: note, store: store, selectedID: nil)
        .frame(width: 220)
}

#Preview("Pinned") {
    let note = PreviewFixtures.pinnedNote()
    let store = PreviewFixtures.makeStore(notes: [note])
    return NoteRowView(note: note, store: store, selectedID: note.id)
        .frame(width: 220)
}

#Preview("Long title (truncated)") {
    let note = PreviewFixtures.longTitleNote()
    let store = PreviewFixtures.makeStore(notes: [note])
    return NoteRowView(note: note, store: store, selectedID: nil)
        .frame(width: 220)
}
#endif
