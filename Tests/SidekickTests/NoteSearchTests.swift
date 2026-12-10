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
}
