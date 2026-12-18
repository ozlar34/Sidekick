import AppKit

/// The small site icons that pills show before their text, when the "Show site icons in links" setting is on (off by
/// default: a fetch contacts the linked site). One icon per host, fetched once from `https://host/favicon.ico` off the
/// main thread and kept as a 32 px PNG in the user's Caches folder, never in the notes folder and never in a note.
/// A host whose fetch failed is not asked again in this session. When an icon arrives, `didChange` is posted with the
/// host, and the text views lay out their pills of that host again.
@MainActor
final class SiteIcons {
    /// Posted on the main thread when an icon arrived (`userInfo["host"]`) or the setting changed (no host: every pill).
    static let didChange = Notification.Name("SidekickSiteIconsDidChange")
    /// The instance the pills ask. Tests put their own here.
    static var shared = SiteIcons(directory: defaultDirectory,
                                  isEnabled: { UserDefaults.standard.bool(forKey: Defaults.showSiteIcons) },
                                  fetch: { await SiteIcons.fetchFavicon(host: $0) })

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("com.oguzoral.Sidekick/SiteIcons", isDirectory: true)
    }

    typealias Fetch = @Sendable (String) async -> Data?

    let directory: URL
    var isEnabled: () -> Bool
    private let fetch: Fetch
    private var memory: [String: NSImage] = [:]
    private var pending: Set<String> = []
    private var failed: Set<String> = []

    init(directory: URL, isEnabled: @escaping () -> Bool, fetch: @escaping Fetch) {
        self.directory = directory
        self.isEnabled = isEnabled
        self.fetch = fetch
    }

    /// The icon for the site of `address`, if it is known now. When it is not and the setting is on, a fetch starts and
    /// this returns nil; `didChange` follows if an icon comes.
    func icon(forAddress address: String) -> NSImage? {
        guard isEnabled(), let host = Self.host(ofAddress: address) else { return nil }
        if let image = memory[host] { return image }
        if pending.contains(host) || failed.contains(host) { return nil }
        if let data = try? Data(contentsOf: file(for: host)), let image = NSImage(data: data) {
            memory[host] = image
            return image
        }
        pending.insert(host)
        let fetch = self.fetch
        Task { [weak self] in
            let data = await fetch(host)
            self?.received(data, for: host)
        }
        return nil
    }

    /// The host of a web address (`https://`, `http://` or none), lowercased; nil for any other scheme, for a mail
    /// address, for a host that is not plain letters, digits, dots and hyphens (it is also the cache file's name), and
    /// for a host on the local network (an IP address, `.local`, `.localhost`, `.internal`, `.lan`, `.home.arpa`).
    nonisolated static func host(ofAddress address: String) -> String? {
        let lower = address.lowercased()
        let beforePath = lower.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
        let full = lower.hasPrefix("https://") || lower.hasPrefix("http://") ? address
            : lower.contains("://") || lower.hasPrefix("mailto:") || beforePath.contains("@") ? nil : "https://" + address
        guard let full, let host = URLComponents(string: full)?.host?.lowercased(), host.contains("."),
              !host.hasPrefix("."), !host.hasSuffix("."), !host.contains(".."),
              host.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }),
              let last = host.split(separator: ".").last, !last.allSatisfy(\.isNumber),
              !["local", "localhost", "internal", "lan", "intranet", "home.arpa"].contains(where: { host == $0 || host.hasSuffix("." + $0) })
        else { return nil }
        return host
    }

    private func file(for host: String) -> URL { directory.appendingPathComponent(host + ".png") }

    private func received(_ data: Data?, for host: String) {
        pending.remove(host)
        guard let data, let png = Self.normalizedPNG(data), let image = NSImage(data: png) else { failed.insert(host); return }
        memory[host] = image
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? png.write(to: file(for: host), options: .atomic)
        NotificationCenter.default.post(name: Self.didChange, object: self, userInfo: ["host": host])
    }

    /// The image in `data` (ICO, PNG, ...) drawn at 32 x 32 px as PNG; nil when it is not an image.
    static func normalizedPNG(_ data: Data) -> Data? {
        guard let image = NSImage(data: data), image.isValid, image.size.width > 0, image.size.height > 0,
              let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 32, pixelsHigh: 32, bitsPerSample: 8,
                                         samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return nil }
        rep.size = NSSize(width: 32, height: 32)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        let scale = min(32 / image.size.width, 32 / image.size.height)
        let w = image.size.width * scale, h = image.size.height * scale
        image.draw(in: NSRect(x: (32 - w) / 2, y: (32 - h) / 2, width: w, height: h))  // fit, never stretched
        NSGraphicsContext.restoreGraphicsState()
        return rep.representation(using: .png, properties: [:])
    }

    /// `https://host/favicon.ico`, without cookies or a shared cache; nil on any failure (offline, not 200, larger than
    /// `maxBytes`: the download stops there).
    nonisolated static func fetchFavicon(host: String) async -> Data? {
        guard let url = URL(string: "https://\(host)/favicon.ico") else { return nil }
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 15
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        guard let (bytes, response) = try? await session.bytes(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200, response.expectedContentLength <= maxBytes else { return nil }
        var data = Data()
        do {
            for try await byte in bytes {
                data.append(byte)
                if data.count > maxBytes { return nil }
            }
        } catch { return nil }
        return data.isEmpty ? nil : data
    }

    nonisolated static let maxBytes = 512 * 1024
}

extension NoteTextView {
    @objc func siteIconsDidChange(_ note: Notification) { siteIconChanged(host: note.userInfo?["host"] as? String) }

    /// A site icon arrived (`host`) or the setting changed (nil): the pills of that host, or all, are laid out again,
    /// so their width and drawing follow. The buffer and the note are not touched.
    func siteIconChanged(host: String?) {
        NoteTextEngine.relayoutPills(in: self) { host == nil || SiteIcons.host(ofAddress: $0.address) == host }
    }
}
