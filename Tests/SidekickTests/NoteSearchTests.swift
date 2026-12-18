import XCTest
@testable import Sidekick

final class NoteSearchTests: XCTestCase {
    private func note(_ title: String, _ body: String) -> Note {
        Note(id: UUID(), filename: title + ".md", title: title, body: body, pinned: false, order: 0)
    }

    private lazy var groceries = note("Groceries", "- milk\n- Café beans\n")
    private lazy var trip = note("Tbilisi trip", "Flights booked.\n> ask about the café near the hotel\n")
    private lazy var empty = note("Empty", "")

    func testEmptyOrBlankQueryShowsEveryNote() {
        XCTAssertEqual(NoteSearch.matches([groceries, trip, empty], query: "").count, 3)
        XCTAssertEqual(NoteSearch.matches([groceries, trip, empty], query: "   ").count, 3)
    }

    func testTitleOrTextMatchesIgnoringCaseAndAccents() {
        XCTAssertEqual(NoteSearch.matches([groceries, trip, empty], query: "tbilisi").map(\.title), ["Tbilisi trip"])
        XCTAssertEqual(NoteSearch.matches([groceries, trip, empty], query: "CAFE").map(\.title), ["Groceries", "Tbilisi trip"])
    }

    func testEveryWordMustMatchInAnyField() {
        // "trip" is in the title, "hotel" in the text: both words match, so the note matches.
        XCTAssertEqual(NoteSearch.matches([groceries, trip], query: "trip hotel").map(\.title), ["Tbilisi trip"])
        XCTAssertEqual(NoteSearch.matches([groceries, trip], query: "milk hotel"), [])
    }

    func testResultsPutPinnedNotesFirst() {
        var pinnedTrip = trip
        pinnedTrip.pinned = true
        XCTAssertEqual(NoteSearch.results([groceries, pinnedTrip], query: "cafe").map(\.title), ["Tbilisi trip", "Groceries"])
    }

    func testSnippetIsFirstMatchingLineWithoutMarkers() {
        XCTAssertEqual(NoteSearch.snippet(for: trip, query: "cafe"), "ask about the café near the hotel")
        XCTAssertEqual(NoteSearch.snippet(for: groceries, query: "beans"), "Café beans")
        XCTAssertNil(NoteSearch.snippet(for: trip, query: "tbilisi"), "a title-only match has no snippet")
        XCTAssertNil(NoteSearch.snippet(for: trip, query: ""))
    }

    func testSnippetStartsNearALateMatch() {
        let sentence = note("Weekly", "We picked the blue cover for the launch.")
        XCTAssertEqual(NoteSearch.rowSnippet(for: sentence, query: "launch"), "…cover for the launch.")
        let long = note("Long", "One two three four five six seven eight nine ten eleven needle here.\n")
        XCTAssertEqual(NoteSearch.snippet(for: long, query: "needle"), "…ten eleven needle here.")
    }

    /// Search sees the text the editor shows, not markdown: a link shows its label; no markers match.
    func testMatchesShownTextNotMarkdown() {
        let linked = note("Linked", "- [ ] check **the** [docs](https://example.com/guide)\n")
        XCTAssertEqual(NoteSearch.snippet(for: linked, query: "docs"), "check the docs")
        for syntax in ["**", "[docs]", "](", "- [ ]", "(https"] {
            XCTAssertEqual(NoteSearch.matches([linked], query: syntax), [], syntax)
        }
    }

    /// A link also matches by its address. A snippet whose match is only in an address shows that address in
    /// parentheses after the link's label, and the snippet's lead counts from that label.
    func testLinkMatchesByAddress() {
        let repo = note("Code", "Intro line.\nsee the [repo](https://github.com/x) for **details**\n")
        XCTAssertEqual(NoteSearch.matches([repo, groceries], query: "github").map(\.title), ["Code"])
        XCTAssertEqual(NoteSearch.matches([repo], query: "repo github"), [repo], "label and address words together")
        XCTAssertEqual(NoteSearch.snippet(for: repo, query: "github"), "see the repo (https://github.com/x) for details")
        XCTAssertEqual(NoteSearch.snippet(for: repo, query: "repo"), "see the repo for details", "a label match shows no address")
        XCTAssertEqual(NoteSearch.snippet(for: repo, query: "for github"), "see the repo for details",
                       "a shown match wins: the address is not added")
    }

    func testAddressSnippetKeepsOnlyTheMatchingLinkAndStartsNearIt() {
        let two = note("Two", "Links one two three four five: [a](https://a.example) and [**b**c](https://github.com/b)\n")
        XCTAssertEqual(NoteSearch.snippet(for: two, query: "github"), "…five: a and bc (https://github.com/b)")
    }

    func testPillMatchesByAddress() {
        let pill = note("Pill", "https://github.com/y\nsee [https://gitlab.com/z](https://gitlab.com/z)\n")
        XCTAssertEqual(NoteSearch.snippet(for: pill, query: "github"), "https://github.com/y")
        XCTAssertEqual(NoteSearch.snippet(for: pill, query: "gitlab"), "see https://gitlab.com/z", "a pill shows its address once")
    }

    @MainActor
    func testSearchUsesRenderedUTF16OffsetsAcrossBlocksAndStyledRuns() {
        let content = NoteContent(markdown: "# Introduction\n\n---\n- [ ] 📝 https://a.example/one then **ca**fé\n")
        let rendered = content.storage.string as NSString
        XCTAssertEqual(NoteSearch.editorRange(in: content.document, query: "CAFE"), rendered.range(of: "café"))
        XCTAssertEqual(NoteSearch.editorRange(in: content.document, query: "then introduction"), rendered.range(of: "Introduction"))
        XCTAssertNil(NoteSearch.editorRange(in: content.document, query: "title-only"))
        XCTAssertNil(NoteSearch.editorRange(in: content.document, query: "  "))
    }

    @MainActor
    func testSearchMapsAddressToLabelOrPill() {
        let content = NoteContent(markdown: "Read [**user** guide](https://a.example/help) today\nhttps://b.example/landing\n")
        let rendered = content.storage.string as NSString
        XCTAssertEqual(NoteSearch.editorRange(in: content.document, query: "help"), rendered.range(of: "user guide"))
        XCTAssertEqual(NoteSearch.editorRange(in: content.document, query: "help today"), rendered.range(of: "today"))
        XCTAssertEqual(NoteSearch.editorRange(in: content.document, query: "landing"), rendered.range(of: "\u{fffc}"))
    }

    @MainActor
    func testActivatingDeepResultScrollsAndDoesNotReplaceAnyText() {
        let markdown = String(repeating: "Another paragraph.\n", count: 60) + "The reference is marigold.\n"
        let host = NewEditorHost(markdown: markdown, size: CGSize(width: 300, height: 200))
        let tv = host.textView
        tv.setSelectedRange(NSRange(location: 0, length: 7))
        tv.revealSearchResult("marigold")
        let hit = (host.string as NSString).range(of: "marigold")
        XCTAssertEqual(tv.selectedRange(), NSRange(location: NSMaxRange(hit), length: 0))
        XCTAssertGreaterThan(tv.visibleRect.minY, 0)
        XCTAssertEqual(host.markdown, markdown)
        host.type("!")
        XCTAssertTrue(host.string.hasSuffix("marigold!.\n"))
    }

    @MainActor
    func testTitleOnlyResultRestoresReadingPosition() {
        let host = NewEditorHost(markdown: "", size: CGSize(width: 300, height: 200))
        let tv = host.textView
        let long = NoteContent(markdown: String(repeating: "A paragraph.\n", count: 60))
        tv.attach(long)
        tv.scrollRangeToVisible(NSRange(location: host.length - 1, length: 1))
        let y = tv.visibleRect.minY
        XCTAssertGreaterThan(y, 0)
        tv.attach(NoteContent(markdown: "Short."))
        tv.attach(long)
        tv.revealSearchResult("title-only")
        XCTAssertEqual(tv.visibleRect.minY, y, accuracy: 1)
    }
}
