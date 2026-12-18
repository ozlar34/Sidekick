import XCTest
import AppKit
@testable import Sidekick

/// Site icons in pills (`SiteIcons`, `NotePillCell`): opt-in, cached by host outside the notes folder, fetched off the
/// main thread, and without an icon the pill is today's pill exactly.
@MainActor
final class NewEditorSiteIconTests: XCTestCase {

    private final class Fetches: @unchecked Sendable {
        private let lock = NSLock()
        private var hosts: [String] = []
        func add(_ host: String) { lock.lock(); hosts.append(host); lock.unlock() }
        var all: [String] { lock.lock(); defer { lock.unlock() }; return hosts }
    }

    private var saved: SiteIcons!
    private var directory: URL!

    override func setUp() {
        super.setUp()
        saved = SiteIcons.shared
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("site-icons-\(UUID().uuidString)")
    }

    override func tearDown() {
        SiteIcons.shared = saved
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private static let redPNG: Data = {
        let image = NSImage(size: NSSize(width: 16, height: 16), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
        return SiteIcons.normalizedPNG(image.tiffRepresentation!)!
    }()

    /// Installs a `SiteIcons` with its own folder; `fetch` answers every fetch and records its host.
    @discardableResult
    private func install(enabled: Bool, answer: Data?, fetches: Fetches = Fetches(), arrived: XCTestExpectation? = nil) -> Fetches {
        SiteIcons.shared = SiteIcons(directory: directory, isEnabled: { enabled }, fetch: { host in
            fetches.add(host)
            arrived?.fulfill()
            return answer
        })
        return fetches
    }

    private func pillRect(_ h: NewEditorHost) -> NSRect {
        h.textView.layoutManager?.ensureLayout(for: h.textView.textContainer!)
        return h.textView.hoverTargets.first(where: { $0.address.contains("example") })?.rects.first ?? .zero
    }

    private func todaysPill(_ markdown: String, size: CGSize = CGSize(width: 900, height: 600)) -> NSRect {
        install(enabled: false, answer: nil)
        return pillRect(NewEditorHost(markdown: markdown, size: size))
    }

    func testHostIsTheCacheKey() {
        XCTAssertEqual(SiteIcons.host(ofAddress: "https://www.Example.com/a?b"), "www.example.com")
        XCTAssertEqual(SiteIcons.host(ofAddress: "http://example.com:8080/"), "example.com")
        XCTAssertEqual(SiteIcons.host(ofAddress: "github.com/x"), "github.com", "a bare address is a web address")
        XCTAssertNil(SiteIcons.host(ofAddress: "mailto:a@b.co"))
        XCTAssertNil(SiteIcons.host(ofAddress: "a@b.co"))
        XCTAssertNil(SiteIcons.host(ofAddress: "file:///etc/passwd"))
        XCTAssertNil(SiteIcons.host(ofAddress: "https://localhost/"), "no dot: not a site")
        XCTAssertEqual(SiteIcons.host(ofAddress: "medium.com/@user"), "medium.com", "an @ in the path is not a mail address")
        for local in ["http://192.168.1.1/", "10.0.0.2", "https://router.local/", "http://nas.lan", "printer.home.arpa", "http://[::1]/"] {
            XCTAssertNil(SiteIcons.host(ofAddress: local), "\(local): the local network is never asked")
        }
        for bad in ["https://a..b.com/", "https://-x.com.", "https://x.com%2F..%2F/", "https://exa mple.com/", "https://bücher.de/"] {
            XCTAssertNil(SiteIcons.host(ofAddress: bad).flatMap { $0.contains("/") || $0.contains("..") ? $0 : nil }, bad)
        }
    }

    func testAWideIconIsFittedNotStretched() throws {
        let wide = NSImage(size: NSSize(width: 64, height: 16), flipped: false) { r in NSColor.red.setFill(); r.fill(); return true }
        let png = try XCTUnwrap(SiteIcons.normalizedPNG(wide.tiffRepresentation!))
        let rep = try XCTUnwrap(NSBitmapImageRep(data: png))
        XCTAssertEqual(rep.pixelsWide, 32)
        XCTAssertEqual(rep.colorAt(x: 16, y: 16)?.alphaComponent ?? 0, 1, accuracy: 0.01, "the middle row is the icon")
        XCTAssertEqual(rep.colorAt(x: 16, y: 2)?.alphaComponent ?? 1, 0, accuracy: 0.01, "above it is empty, not stretched")
    }

    func testSettingOffNeverFetchesAndKeepsTodaysPill() {
        let markdown = "go https://example.com/a now\n"
        let today = todaysPill(markdown)
        let fetches = install(enabled: false, answer: Self.redPNG)
        let h = NewEditorHost(markdown: markdown)
        XCTAssertEqual(pillRect(h), today)
        XCTAssertEqual(fetches.all, [])
        XCTAssertEqual(h.markdown, markdown)
    }

    func testCacheHitShowsTheIconWithoutAFetch() throws {
        let markdown = "go https://example.com/a now\n"
        let today = todaysPill(markdown)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.redPNG.write(to: directory.appendingPathComponent("example.com.png"))
        let fetches = install(enabled: true, answer: nil)
        let h = NewEditorHost(markdown: markdown)
        let pill = pillRect(h)
        XCTAssertEqual(fetches.all, [], "the icon on disk needs no fetch")
        XCTAssertEqual(pill.width, today.width + NotePillCell.iconSize + NotePillCell.iconGap, accuracy: 0.5, "wider by the icon")
        XCTAssertEqual(pill.height, today.height, "same height")
        XCTAssertEqual(pill.minY, today.minY, accuracy: 0.01, "same baseline")
        XCTAssertEqual(h.markdown, markdown, "the note is not touched")
        // The icon is drawn at the start of the chip: red there.
        h.textView.display()
        let rep = try XCTUnwrap(h.textView.bitmapImageRepForCachingDisplay(in: h.textView.bounds))
        h.textView.cacheDisplay(in: h.textView.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / h.textView.bounds.width
        let c = try XCTUnwrap(rep.colorAt(x: Int((pill.minX + NotePillCell.horizontalPadding + NotePillCell.iconSize / 2) * scale),
                                          y: Int(pill.midY * scale))?.usingColorSpace(.deviceRGB))
        XCTAssertGreaterThan(c.redComponent, 0.8); XCTAssertLessThan(c.greenComponent, 0.3)
    }

    func testAFetchedIconWidensThePillAndIsCached() throws {
        let markdown = "go https://www.example.com/a now and https://example.com/b\n"
        let today = todaysPill(markdown)
        let changed = expectation(forNotification: SiteIcons.didChange, object: nil)
        let fetches = install(enabled: true, answer: Self.redPNG)
        let h = NewEditorHost(markdown: markdown)
        XCTAssertEqual(pillRect(h).width, today.width, accuracy: 0.5, "no icon yet: today's pill")
        wait(for: [changed], timeout: 5)
        XCTAssertEqual(pillRect(h).width, today.width + NotePillCell.iconSize + NotePillCell.iconGap, accuracy: 0.5,
                       "the pill is laid out again when its icon arrives")
        XCTAssertEqual(Set(fetches.all), ["www.example.com", "example.com"], "one fetch per host")
        XCTAssertEqual(fetches.all.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("www.example.com.png").path))
        XCTAssertEqual(h.markdown, markdown)
        // A new session (new SiteIcons, same folder) reads the disk and fetches nothing.
        let again = install(enabled: true, answer: nil)
        XCTAssertEqual(pillRect(NewEditorHost(markdown: markdown)).width, today.width + NotePillCell.iconSize + NotePillCell.iconGap, accuracy: 0.5)
        XCTAssertEqual(again.all, [])
    }

    func testOfflineGivesTodaysPillAndNoSecondFetch() {
        let markdown = "go https://example.com/a now\n"
        let today = todaysPill(markdown)
        let asked = expectation(description: "fetched")
        let fetches = install(enabled: true, answer: nil, arrived: asked)
        let h = NewEditorHost(markdown: markdown)
        wait(for: [asked], timeout: 5)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        h.textView.siteIconChanged(host: nil)
        XCTAssertEqual(pillRect(h), today)
        XCTAssertNil(SiteIcons.shared.icon(forAddress: "https://example.com/zzz"))
        XCTAssertEqual(fetches.all, ["example.com"], "a failed host is not asked again in this session")
        XCTAssertFalse(FileManager.default.fileExists(atPath: directory.path), "nothing is written")
    }

    func testALongPillWithAnIconStaysWithinItsLimits() throws {
        let long = "https://example.com/document/d/1AbCdEfGhIjKlMnOpQrStUvWxYz0123456789abcdEFGH/edit"
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Self.redPNG.write(to: directory.appendingPathComponent("example.com.png"))
        for (markdown, width) in [("see \(long) end\n", CGFloat(900)), ("- item \(long)\n", 180)] {
            install(enabled: true, answer: nil)
            let h = NewEditorHost(markdown: markdown, size: CGSize(width: width, height: 400))
            let pill = pillRect(h)
            let tc = h.textView.textContainer!
            XCTAssertLessThanOrEqual(pill.width, NotePillCell.maxWidth + 0.5, markdown)
            XCTAssertLessThanOrEqual(pill.maxX, h.textView.textContainerOrigin.x + tc.size.width - tc.lineFragmentPadding + 0.5)
            // The hover target covers one line, including the body or list line spacing.
            let line = try XCTUnwrap(h.textView.textStorage?.attribute(.paragraphStyle, at: 0, effectiveRange: nil) as? NSParagraphStyle)
            XCTAssertEqual(pill.height, line.maximumLineHeight, accuracy: 0.01)
        }
    }
}
