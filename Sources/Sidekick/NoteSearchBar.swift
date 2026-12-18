import AppKit
import SwiftUI

/// A single field stays mounted above both panes while the search scope changes.
struct NoteSearchBar: View {
    @ObservedObject var state: PanelState
    @ObservedObject var store: NoteStore
    @FocusState private var focused: Bool
    @FocusState private var replacementFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @State private var replacing = false
    @State private var replacement = ""

    private var controller: PanelController? { (NSApp.delegate as? AppDelegate)?.panelController }
    private var local: Bool { state.searchScope == .note }

    var body: some View {
        let results = state.results(in: store)
        let count = local ? state.localMatches.count : results.count
        let index = local ? state.localIndex : state.resultIndex(in: results)
        VStack(spacing: 7) {
            queryRow(index: index, count: count)
            HStack(spacing: 6) {
                Picker("Search scope", selection: $state.searchScope) {
                    Text("This note").tag(PanelState.SearchScope.note)
                    Text("All notes").tag(PanelState.SearchScope.all)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                if local {
                    Button {
                        replacing.toggle()
                        if !replacing { focused = true }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 9, weight: .semibold))
                                .rotationEffect(.degrees(replacing ? 90 : 0))
                            Text("Replace")
                        }
                        .padding(.horizontal, 5)
                    }
                    .buttonStyle(PanelButtonStyle(selected: replacing, height: 28))
                    .help(replacing ? "Hide Replace" : "Find and replace")
                    .accessibilityLabel("Find and replace")
                    .accessibilityValue(replacing ? "Expanded" : "Collapsed")
                }
                Spacer(minLength: 0)
                navigation.disabled(count == 0)
            }
            if local && replacing {
                replacementRow(count: count)
                    .transition(.opacity)
                    .onAppear { replacementFocused = true }
            }
        }
        .font(.system(size: 12, weight: .medium))
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 8)
        .background(PanelBarSurface())
        .animation(Glide.animation(reduceMotion: reduceMotion), value: replacing)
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
            replacing = false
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

    private func queryRow(index: Int, count: Int) -> some View {
        HStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                TextField(local ? "Find in this note" : "Find in all notes", text: $state.searchQuery)
                    .textFieldStyle(.plain)
                    .focused($focused)
                    .accessibilityLabel("Find")
                if !state.searchQuery.isEmpty {
                    Button { state.searchQuery = ""; focused = true } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                            .frame(width: 20, height: 28).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Clear search")
                    Text(count == 0 ? "No results" : "\(index + 1) of \(count)")
                        .font(.system(size: 11.5).monospacedDigit())
                        .foregroundStyle(.primary.opacity(0.7))
                        .fixedSize()
                }
            }
            .font(.system(size: 13))
            .padding(.horizontal, 9)
            .frame(height: 32)
            .background(fieldBackground(active: focused))

            Button("Done") { controller?.closeSearch() }
                .font(.system(size: 13, weight: .medium))
                .buttonStyle(.plain)
                .foregroundStyle(Color.panelAction(in: colorScheme))
                .help("Close search (Esc)")
        }
    }

    private var navigation: some View {
        HStack(spacing: 0) {
            ForEach([-1, 1], id: \.self) { step in
                if step == 1 { Divider().frame(height: 14) }
                Button { controller?.stepSearch(step) } label: {
                    Image(systemName: step < 0 ? "chevron.up" : "chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 30)
                }
                .buttonStyle(PanelButtonStyle(height: 28))
                .help(step < 0 ? "Previous result (⇧⌘G)" : "Next result (⌘G)")
                .accessibilityLabel(step < 0 ? "Previous result" : "Next result")
            }
        }
        .background(fieldBackground(active: false))
    }

    private func replacementRow(count: Int) -> some View {
        HStack(spacing: 6) {
            TextField("Replace with", text: $replacement)
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .focused($replacementFocused)
                .padding(.horizontal, 9)
                .frame(height: 32)
                .background(fieldBackground(active: replacementFocused))
                .onSubmit { if count > 0 { controller?.replaceSearch(with: replacement, all: false) } }
            ForEach([false, true], id: \.self) { all in
                Button { controller?.replaceSearch(with: replacement, all: all) } label: {
                    Text(all ? "Replace all" : "Replace")
                        .fixedSize().padding(.horizontal, 8)
                }
                .buttonStyle(PanelButtonStyle(prominent: all))
                .background(fieldBackground(active: false))
                .help(all ? "Replace all matches in this note" : "Replace this match")
                .disabled(count == 0)
            }
        }
    }

    private func fieldBackground(active: Bool) -> some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return shape.fill(Color(.textBackgroundColor))
            .overlay(shape.strokeBorder(active ? Color.accentColor : Color.primary.opacity(0.13),
                                        lineWidth: active ? 1.5 : 1))
    }
}

extension PanelController {
    private var searchEditor: NoteTextView? { Self.editor(in: panel?.contentView) }

    func beginSearch(useSelection: Bool = false, allNotes: Bool = false) {
        guard panel?.isVisible == true else { return }
        let state = panelState
        state.dismissEditorControls()
        state.libraryFocus = nil
        if allNotes { state.searchScope = .all }
        else if !state.searchVisible || useSelection { state.searchScope = .note }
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
        state.showingResultList = false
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
            guard let store else { return }
            state.stepResult(step, in: store)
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
        let browsingResults = state.searchingLibrary && panel?.firstResponder is NSTableView
        guard state.searchFocused || browsingResults, mods.isEmpty || mods == .shift else { return false }
        switch event.keyCode {
        case 125, 126: stepSearch(event.keyCode == 125 ? 1 : -1)
        case 36, 76:
            if state.searchScope == .all {
                if let store, let note = state.preview(in: store) {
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
