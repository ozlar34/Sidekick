import Foundation
import NoteDocument

/// Search across all notes. A note matches when every word of the query is in its title, its text or a link's
/// address; case and accents do not count. The text is what the editor shows, not the markdown: a link shows its
/// label, a pill its address, and markers such as `**`, `- [ ]` or `](` never match. A link's address is searched
/// as a separate string, so a word never spans label and address. Pure functions over the store's notes: no disk reads.
enum NoteSearch {
    private static let options: String.CompareOptions = [.caseInsensitive, .diacriticInsensitive]

    /// Non-overlapping literal matches in the editor's visible UTF-16 text, including across inline styles.
    static func ranges(in text: String, query: String) -> [NSRange] {
        guard !query.isEmpty else { return [] }
        let source = text as NSString
        var hits: [NSRange] = []
        var start = 0
        while start < source.length {
            let hit = source.range(of: query, options: options, range: NSRange(location: start, length: source.length - start))
            guard hit.location != NSNotFound, hit.length > 0 else { break }
            hits.append(hit)
            start = NSMaxRange(hit)
        }
        return hits
    }

    /// The query's words. An empty list means "no search": show every note.
    static func terms(_ query: String) -> [String] {
        query.split(whereSeparator: \.isWhitespace).map(String.init)
    }

    /// The notes that match `query`, in their given order.
    static func matches(_ notes: [Note], query: String) -> [Note] {
        let terms = terms(query)
        guard !terms.isEmpty else { return notes }
        return notes.filter { note in
            let lines = visibleLines(of: note)
            let text = (lines.map(\.text) + lines.flatMap(\.addresses)).joined(separator: "\n")
            return terms.allSatisfy { contains(note.title, $0) || contains(text, $0) }
        }
    }

    /// The sidebar's search results: the matching notes, pinned ones first, each group in the store's order.
    static func results(_ notes: [Note], query: String) -> [Note] {
        matches(notes.filter(\.pinned) + notes.filter { !$0.pinned }, query: query)
    }

    /// The first line of the note's text that holds a query word, in its text or in a link's address; nil when only
    /// the title matches. When the line's text holds no query word, each link whose address holds one shows that
    /// address in parentheses after its label: "see the repo (https://github.com/x)", and the match counts from the
    /// start of that label. A match far into the line starts the snippet a few words before it, after "…", so a
    /// one-line row still shows the match.
    static func snippet(for note: Note, query: String) -> String? {
        let terms = terms(query)
        guard !terms.isEmpty else { return nil }
        for visible in visibleLines(of: note) {
            let line: String, hit: String.Index
            if let textHit = firstHit(in: visible.text, terms: terms) {
                line = visible.text
                hit = textHit.lowerBound
            } else if let shown = visible.showingAddresses(matching: terms) {
                line = shown.line
                hit = shown.label
            } else {
                continue
            }
            guard line.distance(from: line.startIndex, to: hit) > snippetLead else { return line }
            // Back up `snippetLead` characters, then forward to the start of a word.
            let back = line.index(hit, offsetBy: -snippetLead)
            let wordStart = line[back..<hit].firstIndex(of: " ").map { line.index(after: $0) } ?? back
            return "…" + line[wordStart...]
        }
        return nil
    }

    /// How many characters of the line a snippet keeps before the match.
    private static let snippetLead = 16

    /// A URL may match well after a long link label. Keep the matching token visible.
    static func rowSnippet(for note: Note, query: String) -> String? {
        guard let line = snippet(for: note, query: query) else { return nil }
        guard let match = firstHit(in: line, terms: terms(query)),
              line.distance(from: line.startIndex, to: match.lowerBound) > snippetLead + 1 else { return line }
        return "…" + line[line.index(match.lowerBound, offsetBy: -6)...]
    }

    private static func firstHit(in text: String, terms: [String]) -> Range<String.Index>? {
        terms.compactMap { text.range(of: $0, options: options) }.min { $0.lowerBound < $1.lowerBound }
    }

    /// Resolve against the live document on activation. Every block occupies one editor
    /// paragraph, but a URL pill occupies just one UTF-16 unit, regardless of its address.
    static func editorRange(in document: NoteDocument, query: String) -> NSRange? {
        let terms = terms(query)
        guard !terms.isEmpty else { return nil }
        var start = 0
        for block in document.blocks {
            let text = block.runs.map(\.text).joined()
            let hit = firstHit(in: text, terms: terms).map { NSRange($0, in: text) }
            var source = 0
            var rendered = start
            var result: NSRange?
            var matchedAddress: String?
            for run in block.runs {
                if let matchedAddress, run.link != matchedAddress || run.pill != nil { break }
                let length = run.text.utf16.count
                let width = run.pill == nil ? length : 1
                if let hit {
                    // A word can cross bold/italic boundaries or include part of a pill.
                    let part = NSIntersectionRange(hit, NSRange(location: source, length: length))
                    if part.length > 0 {
                        let piece = run.pill == nil
                            ? NSRange(location: rendered + part.location - source, length: part.length)
                            : NSRange(location: rendered, length: 1)
                        result = result.map { NSUnionRange($0, piece) } ?? piece
                    }
                } else if let address = run.link, run.pill == nil, firstHit(in: address, terms: terms) != nil {
                    // The address is hidden. Highlight its visible label, including styled runs.
                    matchedAddress = address
                    let piece = NSRange(location: rendered, length: width)
                    result = result.map { NSUnionRange($0, piece) } ?? piece
                }
                source += length
                rendered += width
            }
            if let result, result.length > 0 { return result }
            start = rendered + 1
        }
        return nil
    }

    /// One block as the editor shows it.
    private struct VisibleLine {
        let runs: [Run]
        /// The block's text, trimmed.
        var text: String { Self.trimmed(runs.map(\.text).joined()) }
        /// The addresses of its links (not of its pills: a pill's text is its address).
        var addresses: [String] { runs.compactMap { $0.pill == nil ? $0.link : nil } }

        /// The text with each link whose address holds one of `terms` followed by " (address)", and where the
        /// first such link's label starts; nil when no address holds a term. A label spread over several runs (part
        /// of it bold) gets the address once, after its last run.
        func showingAddresses(matching terms: [String]) -> (line: String, label: String.Index)? {
            var out = ""
            var label: Int?  // characters before the first matching label
            var labelStart = 0
            for (i, run) in runs.enumerated() {
                let previous = i > 0 ? runs[i - 1] : nil
                if run.link == nil || previous?.pill != nil || previous?.link != run.link { labelStart = out.count }
                out += run.text
                guard run.pill == nil, let address = run.link,
                      terms.contains(where: { NoteSearch.contains(address, $0) }) else { continue }
                let next = runs.indices.contains(i + 1) ? runs[i + 1] : nil
                guard next?.pill != nil || next?.link != address else { continue }
                out += " (\(address))"
                if label == nil { label = labelStart }
            }
            guard let label else { return nil }
            let line = Self.trimmed(out)
            let lead = out.prefix { $0.isWhitespace || $0.isNewline }.count
            return (line, line.index(line.startIndex, offsetBy: max(0, label - lead)))
        }

        private static func trimmed(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    /// Each block as the editor shows it, without empty lines.
    private static func visibleLines(of note: Note) -> [VisibleLine] {
        NoteDocument(markdown: note.body).blocks
            .map { VisibleLine(runs: $0.runs) }
            .filter { !$0.text.isEmpty }
    }

    private static func contains(_ text: String, _ term: String) -> Bool {
        text.range(of: term, options: options) != nil
    }
}
