import AppKit
import SwiftUI

/// A single field stays mounted above both panes while the search scope changes.
struct NoteSearchBar: View {
    @ObservedObject var state: PanelState
    @ObservedObject var store: NoteStore
    @FocusState private var focused: Bool
    @State private var replacing = false
    @State private var replacement = ""

    private var controller: PanelController? { (NSApp.delegate as? AppDelegate)?.panelController }
    private var local: Bool { state.searchScope == .note }

    var body: some View {
        let count = local ? state.localMatches.count :
            (NoteSearch.terms(state.searchQuery).isEmpty ? 0 : NoteSearch.matches(store.notes, query: state.searchQuery).count)
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                    TextField(local ? "Find in this note" : "Find in all notes", text: $state.searchQuery)
                        .textFieldStyle(.plain)
                        .focused($focused)
                        .accessibilityLabel("Find")
                    if !state.searchQuery.isEmpty {
                        Button { state.searchQuery = ""; focused = true } label: {
                            Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                        }.buttonStyle(.plain).accessibilityLabel("Clear search")
                    }
                }
                .padding(.horizontal, 8).frame(height: 27)
                .background(.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 7))
                .overlay(RoundedRectangle(cornerRadius: 7).stroke(.tint.opacity(focused ? 0.65 : 0)))
                Button("Done") { controller?.closeSearch() }
                    .buttonStyle(.plain).foregroundStyle(.tint).help("Close search (Esc)")
            }
            HStack(spacing: 4) {
                Picker("Search scope", selection: $state.searchScope) {
                    Text("This note").tag(PanelState.SearchScope.note)
                    Text("All notes").tag(PanelState.SearchScope.all)
                }
                .pickerStyle(.segmented).labelsHidden().controlSize(.small).fixedSize()
                if local {
                    Button { replacing.toggle() } label: {
                        Text("Replace").font(.system(size: 11, weight: .medium))
                            .frame(height: 22).padding(.horizontal, 4).contentShape(Rectangle())
                    }
                    .foregroundStyle(replacing ? Color.accentColor : Color.secondary)
                    .help("Find and replace").accessibilityLabel("Find and replace")
                }
                Spacer(minLength: 0)
                if !state.searchQuery.isEmpty {
                    Text(count == 0 ? "No results" : local ? "\(state.localIndex + 1) of \(count)" : "\(count) \(count == 1 ? "note" : "notes")")
                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary)
                        .lineLimit(1).minimumScaleFactor(0.8)
                }
                ForEach([-1, 1], id: \.self) { step in
                    Button { controller?.stepSearch(step) } label: {
                        Image(systemName: step < 0 ? "chevron.up" : "chevron.down")
                            .frame(width: 21, height: 22).contentShape(Rectangle())
                    }
                    .help(step < 0 ? "Previous result (⇧⌘G)" : "Next result (⌘G)")
                    .accessibilityLabel(step < 0 ? "Previous result" : "Next result")
                    .disabled(count == 0)
                }
            }.buttonStyle(.plain)
            if local && replacing {
                HStack {
                    TextField("Replace with", text: $replacement).textFieldStyle(.roundedBorder)
                    Button("Replace") { controller?.replaceSearch(with: replacement, all: false) }
                    Button("All") { controller?.replaceSearch(with: replacement, all: true) }
                        .help("Replace all matches in this note")
                }.controlSize(.small).disabled(count == 0)
            }
        }
        .font(.system(size: 13))
        .padding(.horizontal, 12).padding(.vertical, 9)
        .background(Color(.textBackgroundColor))
        .onChange(of: state.searchFocusRequest, initial: true) { _, _ in
            DispatchQueue.main.async {
                guard state.searchVisible else { return }
                if focused, let field = controller?.panel?.firstResponder as? NSTextView, field.isFieldEditor {
                    field.selectAll(nil)
                }
                focused = true
            }
        }
        .onChange(of: focused) { _, value in
            state.searchFocused = value
            if value && !local { controller?.showResults() }
        }
        .onChange(of: state.searchScope) { _, _ in
            focused = true
            controller?.updateSearch()
        }
        .onChange(of: state.searchQuery, initial: true) { _, _ in controller?.updateSearch() }
        .onChange(of: state.selectedNoteID) { _, _ in
            if local { DispatchQueue.main.async { controller?.updateSearch() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSText.didChangeNotification)) { event in
            guard local, let tv = event.object as? NoteTextView, tv.window === controller?.panel else { return }
            DispatchQueue.main.async { controller?.updateSearch(scroll: false) }
        }
    }
}

extension PanelController {
    private var searchEditor: NoteTextView? { Self.editor(in: panel?.contentView) }

    func beginSearch(useSelection: Bool = false) {
        guard panel?.isVisible == true else { return }
        let state = panelState
        if !state.searchVisible || useSelection { state.searchScope = .note }
        if useSelection, let tv = searchEditor, tv.selectedRange().length > 0 {
            state.searchQuery = (tv.string as NSString).substring(with: tv.selectedRange())
        }
        state.searchVisible = true
        state.searchFocusRequest += 1
        if state.searchScope == .note { state.showingLibrary = false }
        else { showResults() }
    }

    func closeSearch() {
        guard panelState.searchVisible else { return }
        searchEditor?.clearSearchHighlight()
        panelState.endSearch()
        focusEditor()
    }

    func showResults() {
        panelState.showingLibrary = panelState.layout(at: panelWidth) != .split
    }

    func updateSearch(scroll: Bool = true) {
        let state = panelState
        guard state.searchVisible else { return }
        let tv = searchEditor
        tv?.clearSearchHighlight()
        state.highlightedResult = nil
        state.localIndex = 0
        state.localMatches = []
        state.showingLibrary = state.searchScope == .all && state.layout(at: panelWidth) != .split
        if state.searchScope == .note, let tv {
            state.localMatches = NoteSearch.ranges(in: tv.string, query: state.searchQuery)
            if scroll { tv.showLocalMatch(state.localMatches.first) }
        }
    }

    func stepSearch(_ step: Int) {
        let state = panelState
        guard state.searchVisible else { beginSearch(); return }
        if state.searchScope == .all {
            guard let store, !NoteSearch.terms(state.searchQuery).isEmpty else { return }
            let notes = NoteSearch.results(store.notes, query: state.searchQuery)
            guard !notes.isEmpty else { return }
            let current = notes.firstIndex { $0.id == state.highlightedResult } ?? 0
            let id = notes[(current + step + notes.count) % notes.count].id
            state.highlightedResult = id
            if !state.searchFocused { openSearchResult(id) }
        } else {
            let hits = state.localMatches
            guard !hits.isEmpty else { return }
            state.localIndex = (state.localIndex + hits.count + step) % hits.count
            searchEditor?.showLocalMatch(hits[state.localIndex])
        }
    }

    func handleSearchKey(_ event: NSEvent) -> Bool {
        let mods = event.modifierFlags.intersection([.command, .control, .option, .shift])
        if mods == .control && event.charactersIgnoringModifiers?.lowercased() == "f" {
            beginSearch()
            return true
        }
        let state = panelState
        guard state.searchVisible, (panel?.firstResponder as? NSTextView)?.hasMarkedText() != true else { return false }
        if event.keyCode == 53 { closeSearch(); return true }
        guard state.searchFocused, mods.isEmpty || mods == .shift else { return false }
        switch event.keyCode {
        case 125, 126: stepSearch(event.keyCode == 125 ? 1 : -1)
        case 36, 76:
            if state.searchScope == .all {
                guard let store, !NoteSearch.terms(state.searchQuery).isEmpty else { return true }
                let results = NoteSearch.results(store.notes, query: state.searchQuery)
                if let note = results.first(where: { $0.id == state.highlightedResult }) ?? results.first {
                    openSearchResult(note.id)
                }
            } else { stepSearch(mods == .shift ? -1 : 1) }
        default: return false
        }
        return true
    }

    func replaceSearch(with text: String, all: Bool) {
        let state = panelState
        guard state.searchVisible, state.searchScope == .note, let tv = searchEditor, tv.isEditable else { return }
        let hits = NoteSearch.ranges(in: tv.string, query: state.searchQuery)
        guard hits == state.localMatches, hits.indices.contains(state.localIndex) else { updateSearch(); return }
        let ranges = all ? hits : [hits[state.localIndex]]
        tv.undoManager?.beginUndoGrouping()
        for range in ranges.reversed() {
            guard let storage = tv.textStorage else { break }
            var attributes = storage.attributes(at: range.location, effectiveRange: nil)
            if attributes.removeValue(forKey: .attachment) != nil { attributes.removeValue(forKey: .noteStyle) }
            tv.replace(range, with: NSAttributedString(string: text, attributes: attributes), caret: range.location + text.utf16.count)
        }
        tv.undoManager?.endUndoGrouping()
        updateSearch()
    }
}
