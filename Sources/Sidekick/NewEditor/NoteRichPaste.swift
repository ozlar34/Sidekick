import AppKit
import NoteDocument

/// Rich text on a pasteboard (from a web page or a mail) read as note markdown: its plain text, with each web or mail
/// link written as a note link (`[text](address)`, the markdown a Cmd+K link writes). Other rich formatting is dropped.
enum NoteRichPaste {
    /// The schemes a pasted link keeps. Any other link becomes plain text: `javascript:` runs code, `file:` points into
    /// the copying machine, Mail's data detectors (`x-apple-data-detectors:`) mark dates and places, and a relative link
    /// has no page to resolve against.
    static let keptSchemes: Set<String> = ["http", "https", "mailto"]

    /// The rich text of a pasteboard: its RTF, RTFD or HTML, the first that reads.
    static func richText(from pboard: NSPasteboard) -> NSAttributedString? {
        for (type, documentType) in [(NSPasteboard.PasteboardType.rtf, NSAttributedString.DocumentType.rtf),
                                     (.rtfd, .rtfd), (.html, .html)] {
            guard let data = pboard.data(forType: type),
                  let rich = try? NSAttributedString(data: data, options: [.documentType: documentType], documentAttributes: nil) else { continue }
            return rich
        }
        return nil
    }

    /// The text of `rich` with its kept links as note links; nil when it holds no link that is kept. The text outside
    /// the links is as `rich.string` gives it (it is read as markdown, like any pasted text). The object character of a
    /// text attachment (a linked image) is dropped: it is the buffer's pill.
    static func markdown(keepingLinksOf rich: NSAttributedString) -> String? {
        let ns = rich.string as NSString
        var out = "", linked = false
        rich.enumerateAttribute(.link, in: NSRange(location: 0, length: ns.length), options: []) { value, range, _ in
            let text = ns.substring(with: range).replacingOccurrences(of: objectCharacter, with: "")
            guard let address = address(of: value), let written = link(text, to: address) else { out += text; return }
            linked = true
            out += written
        }
        return linked ? out : nil
    }

    private static let objectCharacter = "\u{FFFC}"

    /// The address of a `.link` value (a URL or a string) if its scheme is kept, as a note link keeps it.
    static func address(of value: Any?) -> String? {
        let url = (value as? URL) ?? (value as? String).flatMap { URL(string: $0) }
        guard let url, let scheme = url.scheme?.lowercased(), keptSchemes.contains(scheme) else { return nil }
        let address = Run.linkAddress(url.absoluteString)
        return address.isEmpty ? nil : address
    }

    /// `text` as a link to `address`, one link per line (a note link is one line); the blanks around a line stay outside
    /// its link. A line that is the address itself and reads back as one pill is written bare, so it becomes a pill as a
    /// pasted address does (the HTML reader adds a `/` to an address that ends at its host, so the text may lack that
    /// one). Nil when no line has text to carry the link.
    private static func link(_ text: String, to address: String) -> String? {
        var linked = false
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines).map { line in
            let core = line.trimmingCharacters(in: .whitespaces)
            guard !core.isEmpty, let at = line.range(of: core) else { return line }
            linked = true
            let bare = (core == address || core + "/" == address) && readsAsOnePill(core)
            let written = bare ? core : NoteDocument.markdown(kind: .paragraph, runs: [Run(core, link: address)])
            return line.replacingCharacters(in: at, with: written)
        }
        return linked ? lines.joined(separator: "\n") : nil
    }

    /// Whether bare `text` reads back as one pill that holds all of it (the reader ends an address before `~`, `*` and
    /// some trailing punctuation).
    private static func readsAsOnePill(_ text: String) -> Bool {
        let runs = NoteDocument(markdown: text).blocks.flatMap(\.runs)
        return runs.count == 1 && runs[0].pill != nil && runs[0].text == text
    }
}
