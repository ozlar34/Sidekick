#if DEBUG
import AppKit
import Foundation
import Network

/// In-process debug control server. Dormant unless the process is launched with
/// `--debug-port <n>`; then a tiny HTTP server on 127.0.0.1:<n> exposes the live
/// panel, editor, and store so an external driver (curl, a script, an agent)
/// can summon the panel, open notes, synthesize real clicks and keystrokes,
/// read caret / glyph geometry, and capture pixel screenshots of the panel.
///
/// Companion flag `--debug-notes-folder <path>` points the NoteStore at a
/// throwaway folder for that process only (never written to UserDefaults), so
/// a harness-driven instance can never touch the user's real notes.
///
/// Class: verifier (standing component). Attention saved: editor bugs can be
/// reproduced, screenshotted, and regression-checked without a human at the
/// keyboard. Compiled into DEBUG builds only (`#if DEBUG`): a release build has no harness.
///
/// Endpoints (all JSON; POST bodies are JSON objects):
///   GET  /state                 → panel/window/editor/store snapshot
///   GET  /accessibility         → in-process accessibility tree for the visible panel
///   GET  /glyphs                → per-character glyph rects (text-container coords)
///   POST /summon  /dismiss      → toggle the panel
///   POST /open   {id|title}     → select a note
///   POST /set    {text}         → replace editor body through the user edit path (markdown text; new editor: parsed through the note document)
///   POST /click  {x,y,count?,space?,drag_to?,button?} → NSEvent click (button "left" or "middle")
///   POST /key    {key,mods?} | {chars,mods?}    → real NSEvent key press
///   POST /type   {text}         → one key event per character
///   POST /select {location,length}              → programmatic caret placement
///   POST /screenshot {path,region?,window?}     → PNG of the panel, or of Settings or the welcome window
///   POST /focus  {target: title|search}         → caret into the title or the search field
///   POST /menu   {path: ["Note","Pin"]}         → choose a main-menu item
///   /key and /type take `to: "focused"` (the first responder as it is) and `window: "settings"|"welcome"`.
///
/// With `--debug-headless` (see HeadlessMode) the app never activates and its windows sit behind the desktop, so a
/// run does not take the person's keyboard or screen. Every endpoint works the same; events go to the windows
/// directly.
@MainActor
final class DebugHarness {

    // MARK: - Launch-argument parsing

    static var port: UInt16? {
        argValue("--debug-port").flatMap { UInt16($0) }
    }

    static var notesFolderOverride: URL? {
        argValue("--debug-notes-folder").map { URL(fileURLWithPath: $0) }
    }

    private static func argValue(_ flag: String) -> String? {
        let args = ProcessInfo.processInfo.arguments
        guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
        return args[i + 1]
    }

    // MARK: - Lifetime

    private unowned let app: AppDelegate
    var listener: NWListener?
    var connections: [ObjectIdentifier: NWConnection] = [:]

    init(app: AppDelegate) {
        self.app = app
    }

    func start(port: UInt16) {
        // `NWEndpoint.Port(rawValue: 0)` is not nil — it is the "any" port, so
        // the failable guard below would let 0 bind an ephemeral port that no
        // driver can find. Reject it explicitly.
        guard port != 0 else {
            NSLog("[Sidekick.debug] invalid --debug-port 0; harness not started")
            return
        }
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else {
            NSLog("[Sidekick.debug] invalid --debug-port \(port); harness not started")
            return
        }
        do {
            let params = NWParameters.tcp
            params.requiredInterfaceType = .loopback
            let l = try NWListener(using: params, on: endpointPort)
            l.newConnectionHandler = { [weak self] conn in
                Task { @MainActor in self?.accept(conn) }
            }
            l.stateUpdateHandler = { state in
                NSLog("[Sidekick.debug] listener \(state)")
            }
            l.start(queue: .main)
            listener = l
            NSLog("[Sidekick.debug] control server on 127.0.0.1:\(port)")
        } catch {
            NSLog("[Sidekick.debug] failed to start: \(error)")
        }
    }

    // MARK: - Routing

    func route(_ req: Request) -> (Int, [String: Any]) {
        do {
            switch (req.method, req.path) {
            case ("GET", "/state"):        return (200, try state())
            case ("GET", "/accessibility"): return (200, try accessibilitySnapshot())
            case ("GET", "/glyphs"):       return (200, try glyphs())
            case ("POST", "/summon"):      return (200, summon(true))
            case ("POST", "/dismiss"):     return (200, summon(false))
            case ("POST", "/open"):        return (200, try open(req.json))
            case ("POST", "/set"):         return (200, try setText(req.json))
            case ("POST", "/click"):       return (200, try click(req.json))
            case ("POST", "/key"):         return (200, try key(req.json))
            case ("POST", "/type"):        return (200, try type(req.json))
            case ("POST", "/select"):      return (200, try select(req.json))
            case ("POST", "/screenshot"):  return (200, try screenshot(req.json))
            case ("POST", "/appearance"):  return (200, try appearance(req.json))
            case ("POST", "/search"):      return (200, search(req.json))
            case ("POST", "/focus"):       return (200, try focus(req.json))
            case ("POST", "/delete"):      return (200, deleteSelected())
            case ("POST", "/settings"):    return (200, openSettings())
            case ("POST", "/menu"):        return (200, try menu(req.json))
            default:                      return (404, ["error": "no route \(req.method) \(req.path)"])
            }
        } catch let e as HarnessError {
            return (400, ["error": e.message])
        } catch {
            return (500, ["error": "\(error)"])
        }
    }

    struct HarnessError: Error { let message: String }
    func fail(_ m: String) -> HarnessError { HarnessError(message: m) }

    // MARK: - Lookups

    var showingSettings: Bool { app.panelController.panelState.showingSettings }
    var panel: SidekickPanel? { app.panelController.panel }
    var deletePopover: DeleteNotePopover? { app.panelController.deletePopover }

    /// The editor's text view (`NoteTextView`).
    func textView() throws -> NoteTextView {
        guard let panel, let tv = Self.findTextView(in: panel.contentView) else {
            throw fail("editor not mounted (summon the panel and open a note first)")
        }
        return tv
    }

    static func findTextView(in view: NSView?) -> NoteTextView? {
        PanelController.editor(in: view)
    }

    func rect(_ r: NSRect) -> [String: Any] {
        ["x": r.origin.x, "y": r.origin.y, "w": r.size.width, "h": r.size.height]
    }

    // MARK: - GET /state

    private func state() throws -> [String: Any] {
        var out: [String: Any] = [:]
        let store = app.store
        out["folders"] = store?.folders ?? []
        out["notes"] = (store?.notes ?? []).map { n -> [String: Any] in
            ["id": n.id.uuidString, "title": n.title, "filename": n.filename, "bodyLength": (n.body as NSString).length]
        }
        out["showingSettings"] = showingSettings
        out["selectedNoteID"] = app.panelController.panelState.selectedNoteID?.uuidString ?? NSNull()
        out["pendingDeleteID"] = app.panelController.panelState.pendingDeleteID?.uuidString ?? NSNull()
        out["deleteToastID"] = app.panelController.panelState.deleteToastID?.uuidString ?? NSNull()
        if let popup = deletePopover, popup.isVisible {
            out["deleteFrame"] = rect(popup.frame)
            out["deleteAlpha"] = popup.alphaValue
        }
        if let id = app.panelController.panelState.selectedNoteID,
           let n = store?.notes.first(where: { $0.id == id }) {
            out["selectedNoteBody"] = n.body
        }
        out["panelVisible"] = panel?.isVisible ?? false
        out["panelIsKey"] = panel?.isKeyWindow ?? false
        out["appIsActive"] = NSApp.isActive
        let search = app.panelController.panelState
        out["settingsFocus"] = search.settingsFocus?.rawValue ?? NSNull() as Any
        out["toolbarFocus"] = search.toolbarFocus?.rawValue ?? NSNull() as Any
        out["formattingVisible"] = search.formatting != nil
        out["formattingFocus"] = search.formatting?.focus.map { String(describing: $0) } ?? NSNull() as Any
        switch search.libraryFocus {
        case .note(let id): out["libraryFocus"] = ["note": id.uuidString]
        case .folder(let name): out["libraryFocus"] = ["folder": name]
        case .empty(let name): out["libraryFocus"] = ["empty": name]
        default: out["libraryFocus"] = NSNull()
        }
        out["search"] = ["visible": search.searchVisible, "focused": search.searchFocused,
                         "resultID": store.flatMap { search.preview(in: $0) }?.id.uuidString ?? NSNull(),
                         "showingResultList": search.showingResultList,
                         "scope": search.searchScope == .note ? "note" : "all", "query": search.searchQuery,
                         "matches": search.localMatches.count, "index": search.localIndex, "library": search.showingLibrary] as [String: Any]
        out["headless"] = HeadlessMode.isOn
        out["screens"] = NSScreen.screens.map { ["frame": rect($0.frame), "visible": rect($0.visibleFrame), "scale": $0.backingScaleFactor] }
        if let panel {
            out["windowFrame"] = rect(panel.frame)
            out["windowAlpha"] = panel.alphaValue
            out["windowOnScreen"] = panel.isOnActiveSpace
            out["windowNumber"] = panel.windowNumber
            out["firstResponder"] = panel.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? NSNull()
        }
        if let panel, let tv = Self.findTextView(in: panel.contentView) {
            var ed: [String: Any] = [:]
            ed["text"] = tv.string
            ed["length"] = (tv.string as NSString).length
            let sel = tv.selectedRange()
            ed["selection"] = ["location": sel.location, "length": sel.length]
            ed["frame"] = rect(tv.frame)
            ed["frameInWindow"] = rect(tv.convert(tv.bounds, to: nil))
            ed["visibleRect"] = rect(tv.visibleRect)
            ed["textContainerOrigin"] = ["x": tv.textContainerOrigin.x, "y": tv.textContainerOrigin.y]
            ed["isFirstResponder"] = panel.firstResponder === tv
            if let bubble = tv.selectionBubble, let placement = bubble.placement {
                ed["selectionBubble"] = rect(placement.frame)
                ed["bubbleExpanded"] = bubble.expanded
                ed["bubbleBelow"] = placement.below
            }
            ed["isHidden"] = tv.isHiddenOrHasHiddenAncestor
            ed["alpha"] = tv.alphaValue
            ed["layerOpacity"] = tv.layer?.opacity ?? NSNull()
            if let lm = tv.layoutManager, let tc = tv.textContainer {
                lm.ensureLayout(for: tc)
                ed["usedRect"] = rect(lm.usedRect(for: tc))
                ed["numberOfGlyphs"] = lm.numberOfGlyphs
                ed["hasNonContiguousLayout"] = lm.hasNonContiguousLayout
                // Caret rect in text-container coords: insertion point for the
                // selection start, from the glyph geometry.
                if sel.location <= (tv.string as NSString).length {
                    let glyph = lm.glyphIndexForCharacter(at: min(sel.location, max(0, lm.numberOfGlyphs - 1)))
                    let frag = lm.lineFragmentRect(forGlyphAt: min(glyph, max(0, lm.numberOfGlyphs - 1)), effectiveRange: nil)
                    let loc = lm.location(forGlyphAt: min(glyph, max(0, lm.numberOfGlyphs - 1)))
                    ed["caretRect"] = rect(NSRect(x: frag.origin.x + loc.x, y: frag.origin.y, width: 1, height: frag.height))
                }
            }
            // Block kinds and the markdown the note document produces.
            ed["blocks"] = tv.blockKinds
            let progress = tv.content.progress
            ed["checklistHeader"] = progress.header.label
            ed["checklistSections"] = progress.sections.keys.sorted().compactMap { progress.sections[$0]?.label }
            if let task = tv.animatedTask { ed["taskFill"] = task.fill }
            ed["markdown"] = tv.markdown
            ed["caretRect"] = rect(NoteTextEngine.caretRect(in: tv, at: sel.location))
            ed["lineCount"] = NoteTextEngine.lineCount(in: tv)
            if let storage = tv.textStorage {
                var attrs: [String: Any] = [:]
                attrs["length"] = storage.length
                attrs["storageClass"] = String(describing: Swift.type(of: storage))
                ed["storage"] = attrs
            }
            if let sv = tv.enclosingScrollView {
                ed["clipBounds"] = rect(sv.contentView.bounds)
                ed["scrollFrameInWindow"] = rect(sv.convert(sv.bounds, to: nil))
            }
            out["editor"] = ed
        } else {
            out["editor"] = NSNull()
        }
        return out
    }

    // MARK: - GET /glyphs

    private func glyphs() throws -> [String: Any] {
        let tv = try textView()
        guard let lm = tv.layoutManager, let tc = tv.textContainer, let storage = tv.textStorage else {
            throw fail("no layout manager")
        }
        lm.ensureLayout(for: tc)
        let ns = storage.string as NSString
        var items: [[String: Any]] = []
        for i in 0..<ns.length {
            let g = lm.glyphIndexForCharacter(at: i)
            var item: [String: Any] = ["index": i, "glyph": g]
            let ch = ns.substring(with: NSRange(location: i, length: 1))
            item["char"] = ch
            if g < lm.numberOfGlyphs {
                let frag = lm.lineFragmentRect(forGlyphAt: g, effectiveRange: nil)
                let loc = lm.location(forGlyphAt: g)
                let br = lm.boundingRect(forGlyphRange: NSRange(location: g, length: 1), in: tc)
                item["fragment"] = rect(frag)
                item["x"] = frag.origin.x + loc.x
                item["bounds"] = rect(br)
                item["hidden"] = lm.propertyForGlyph(at: g).contains(.null)
                item["notShown"] = lm.notShownAttribute(forGlyphAt: g)
            }
            item["markers"] = storage.attribute(.link, at: i, effectiveRange: nil) != nil ? ["link"] : []
            items.append(item)
        }
        return ["length": ns.length, "glyphs": items, "usedRect": rect(lm.usedRect(for: tc))]
    }

    // MARK: - Panel / store

    private func summon(_ show: Bool) -> [String: Any] {
        let visible = panel?.isVisible ?? false
        if show != visible { app.panelController.toggle() }
        return ["panelVisible": panel?.isVisible ?? false]
    }

    /// Forces the app's appearance: `{"mode": "light" | "dark" | "system"}`, so light mode can be checked without
    /// changing the Mac's setting.
    private func appearance(_ json: [String: Any]) throws -> [String: Any] {
        switch json["mode"] as? String {
        case "light":  NSApp.appearance = NSAppearance(named: .aqua)
        case "dark":   NSApp.appearance = NSAppearance(named: .darkAqua)
        case "system": NSApp.appearance = nil
        default:       throw fail("mode must be light, dark or system")
        }
        return ["appearance": NSApp.effectiveAppearance.name.rawValue]
    }

    /// Sets the sidebar's search text: `{"query": "..."}` (empty clears it). The field itself keeps no focus.
    private func search(_ json: [String: Any]) -> [String: Any] {
        app.panelController.panelState.searchVisible = true
        app.panelController.panelState.searchScope = .all
        app.panelController.panelState.searchQuery = json["query"] as? String ?? ""
        return ["query": app.panelController.panelState.searchQuery]
    }

    /// Opens in-panel Settings as Settings… ⌘, does; returns its window number (for `screencapture -l`).
    private func openSettings() -> [String: Any] {
        app.openSettings(nil)
        let window = app.panelController.panel
        return ["windowNumber": window?.windowNumber ?? NSNull()]
    }

    /// Ask for confirmation, just like Note > Delete.
    private func deleteSelected() -> [String: Any] {
        app.deleteNote(nil)
        return ["pendingDeleteID": app.panelController.panelState.pendingDeleteID?.uuidString ?? NSNull()]
    }

    /// Puts the caret in the note's title field: `{"target": "title", "caret": "end"|"start"}` (end by default), or
    /// in the shared search field.
    private func focus(_ json: [String: Any]) throws -> [String: Any] {
        guard let panel else { throw fail("no panel") }
        if json["target"] as? String == "search" {
            app.panelController.beginSearch()
            return ["requested": "search"]
        }
        guard json["target"] as? String == "title" else { throw fail("target must be title or search") }
        guard let field = PanelController.titleField(in: panel.contentView) else { throw fail("title field not mounted") }
        panel.makeFirstResponder(field)
        if let editor = field.currentEditor() {
            let end = (field.stringValue as NSString).length
            editor.selectedRange = NSRange(location: json["caret"] as? String == "start" ? 0 : end, length: 0)
            editor.scrollRangeToVisible(editor.selectedRange)
        }
        return ["firstResponder": panel.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? NSNull()]
    }

    private func open(_ json: [String: Any]) throws -> [String: Any] {
        guard let store = app.store else { throw fail("no store") }
        if json["none"] as? Bool == true {   // no note selected
            app.panelController.panelState.selectedNoteID = nil
            return ["selectedNoteID": NSNull()]
        }
        var target: Note?
        if let s = json["id"] as? String, let id = UUID(uuidString: s) {
            target = store.notes.first { $0.id == id }
        } else if let t = json["title"] as? String {
            target = store.notes.first { $0.title == t }
        }
        guard let target else { throw fail("note not found") }
        app.panelController.panelState.selectedNoteID = target.id
        return ["selectedNoteID": target.id.uuidString]
    }

}
#endif
