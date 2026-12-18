#if DEBUG
import AppKit
import Foundation

/// Input half of `DebugHarness`: editor mutation plus synthesized mouse and
/// keyboard events routed through the production `mouseDown` / `keyDown`
/// paths. Command routing lives in `DebugHarness.swift`.
extension DebugHarness {

    // MARK: - Editor mutation

    func setText(_ json: [String: Any]) throws -> [String: Any] {
        let tv = try textView()
        guard let text = json["text"] as? String else { throw fail("text required") }
        tv.replaceAllWithMarkdown(text)
        return ["length": (tv.string as NSString).length]
    }

    func select(_ json: [String: Any]) throws -> [String: Any] {
        let tv = try textView()
        let loc = json["location"] as? Int ?? 0
        let len = json["length"] as? Int ?? 0
        tv.setSelectedRange(NSRange(location: loc, length: len))
        let sel = tv.selectedRange()
        return ["selection": ["location": sel.location, "length": sel.length]]
    }

    /// Real left-click through the full `NoteTextView.mouseDown` path.
    /// Coordinates default to TEXT-CONTAINER space (what /glyphs reports);
    /// pass `space: "window"` for window coordinates. The matching mouseUp is
    /// queued FIRST so NSTextView's drag-tracking loop returns immediately
    /// (same trick as Tests/SidekickTests/Support/SyntheticMouse.swift).
    func click(_ json: [String: Any]) throws -> [String: Any] {
        let tv = try textView()
        guard let panel, let x = json["x"] as? Double, let y = json["y"] as? Double else {
            throw fail("x, y required")
        }
        let count = json["count"] as? Int ?? 1
        let mods = Self.modifiers(json["mods"])
        let space = json["space"] as? String ?? "text"
        let winPoint = try windowPoint(x: x, y: y, space: space, in: tv)
        let name = json["window"] as? String ?? "panel"
        let target = try window(named: name)
        guard target === panel || ((target === deletePopover || name == "guide") && space == "window") else {
            throw fail("use window coordinates for the delete confirmation or guide")
        }
        if !HeadlessMode.isOn { panel.makeKey() }
        let ts = ProcessInfo.processInfo.systemUptime
        func ev(_ type: NSEvent.EventType, _ p: NSPoint, _ t: TimeInterval) throws -> NSEvent {
            guard let e = NSEvent.mouseEvent(with: type, location: p, modifierFlags: mods, timestamp: t,
                                             windowNumber: target.windowNumber, context: nil,
                                             eventNumber: 0, clickCount: count, pressure: 1)
            else { throw fail("event creation failed") }
            return e
        }
        if json["moveOnly"] as? Bool == true {
            target.sendEvent(try ev(.mouseMoved, winPoint, ts))
            return ["windowPoint": ["x": winPoint.x, "y": winPoint.y]]
        }
        if json["button"] as? String == "middle" {
            // NSEvent.mouseEvent defaults to button 0 even for otherMouseDown. Change a local
            // copy and deliver it directly to the debug panel, never to the system event stream.
            for type in [NSEvent.EventType.otherMouseDown, .otherMouseUp] {
                guard let copy = try ev(type, winPoint, ts).cgEvent?.copy() else { throw fail("no mouse event") }
                copy.setIntegerValueField(.mouseEventButtonNumber, value: 2)
                guard let event = NSEvent(cgEvent: copy) else { throw fail("no middle click") }
                target.sendEvent(event)
            }
            return ["windowPoint": ["x": winPoint.x, "y": winPoint.y]]
        }
        let down = try ev(.leftMouseDown, winPoint, ts)
        if let dragTo = json["drag_to"] as? [String: Any],
           let dx = dragTo["x"] as? Double, let dy = dragTo["y"] as? Double {
            let p2 = try windowPoint(x: dx, y: dy, space: space, in: tv)
            target.postEvent(try ev(.leftMouseDragged, p2, ts + 0.03), atStart: false)
            target.postEvent(try ev(.leftMouseUp, p2, ts + 0.06), atStart: false)
        } else {
            target.postEvent(try ev(.leftMouseUp, winPoint, ts + 0.05), atStart: false)
        }
        let before = tv.selectedRange()
        // Route through the window so the scroll view / hit-testing path is
        // exercised; the down lands on whichever view owns the point.
        target.sendEvent(down)
        if let lm = tv.layoutManager, let tc = tv.textContainer { lm.ensureLayout(for: tc) }
        let after = tv.selectedRange()
        return [
            "before": ["location": before.location, "length": before.length],
            "selection": ["location": after.location, "length": after.length],
            "windowPoint": ["x": winPoint.x, "y": winPoint.y],
            "hitView": String(describing: target.contentView?.hitTest(winPoint).map { Swift.type(of: $0) } as Any),
        ]
    }

    func windowPoint(x: Double, y: Double, space: String, in tv: NSTextView) throws -> NSPoint {
        switch space {
        case "text":
            let viewPoint = NSPoint(x: x + tv.textContainerOrigin.x, y: y + tv.textContainerOrigin.y)
            return tv.convert(viewPoint, to: nil)
        case "view":
            return tv.convert(NSPoint(x: x, y: y), to: nil)
        case "window":
            return NSPoint(x: x, y: y)
        default:
            throw fail("space must be text|view|window")
        }
    }

    static func modifiers(_ raw: Any?) -> NSEvent.ModifierFlags {
        var m: NSEvent.ModifierFlags = []
        for s in (raw as? [String]) ?? [] {
            switch s.lowercased() {
            case "cmd", "command": m.insert(.command)
            case "shift": m.insert(.shift)
            case "opt", "option", "alt": m.insert(.option)
            case "ctrl", "control": m.insert(.control)
            default: break
            }
        }
        return m
    }

    /// Named special keys → (keyCode, characters). Characters follow what
    /// AppKit delivers for the physical key so `interpretKeyEvents` maps them
    /// to the right selector (moveLeft:, deleteBackward:, insertNewline:, …).
    static let namedKeys: [String: (UInt16, String)] = [
        "return": (36, "\r"), "enter": (36, "\r"),
        "tab": (48, "\t"),
        "space": (49, " "),
        "delete": (51, "\u{7F}"), "backspace": (51, "\u{7F}"),
        "forwarddelete": (117, "\u{F728}"),
        "escape": (53, "\u{1B}"),
        "left": (123, "\u{F702}"), "right": (124, "\u{F703}"),
        "down": (125, "\u{F701}"), "up": (126, "\u{F700}"),
        "home": (115, "\u{F729}"), "end": (119, "\u{F72B}"),
    ]

    /// Where a key goes. Default: the note editor of the panel (made first responder). `"to": "focused"` sends it to
    /// the first responder as it is (the title or search field after `/focus`); `"window": "settings"` or
    /// `"welcome"` sends it to that window's first responder.
    private func keyTarget(_ json: [String: Any]) throws -> (NSWindow, NSTextView?) {
        switch json["window"] as? String ?? "panel" {
        case "panel":
            guard let panel else { throw fail("no panel") }
            return (panel, showingSettings || json["to"] as? String == "focused" ? nil : try textView())
        case let name:
            return (try window(named: name), nil)
        }
    }

    func key(_ json: [String: Any]) throws -> [String: Any] {
        let (window, tv) = try keyTarget(json)
        let mods = Self.modifiers(json["mods"])
        var keyCode: UInt16 = 0
        var chars: String
        if let name = json["key"] as? String, let k = Self.namedKeys[name.lowercased()] {
            keyCode = k.0
            chars = name.lowercased() == "tab" && mods.contains(.shift) ? "\u{19}" : k.1
        } else if let c = json["chars"] as? String {
            chars = c
            keyCode = json["keyCode"] as? UInt16 ?? 0
        } else {
            throw fail("key (named) or chars required")
        }
        let route = try sendKey(chars: chars, keyCode: keyCode, mods: mods, window: window, tv: tv)
        return keyResult(window).merging(["route": route]) { a, _ in a }
    }

    func type(_ json: [String: Any]) throws -> [String: Any] {
        let (window, tv) = try keyTarget(json)
        guard let text = json["text"] as? String else { throw fail("text required") }
        for ch in text {
            let s = String(ch)
            if s == "\n" {
                _ = try sendKey(chars: "\r", keyCode: 36, mods: [], window: window, tv: tv)
            } else {
                _ = try sendKey(chars: s, keyCode: 0, mods: [], window: window, tv: tv)
            }
        }
        return keyResult(window)
    }

    /// Selection and text of whatever has the keys now: the note editor, or a field's editor.
    private func keyResult(_ window: NSWindow) -> [String: Any] {
        guard let tv = window.firstResponder as? NSTextView else {
            return ["firstResponder": window.firstResponder.map { String(describing: Swift.type(of: $0)) } ?? NSNull()]
        }
        let sel = tv.selectedRange()
        return ["selection": ["location": sel.location, "length": sel.length], "text": tv.string]
    }

    /// `tv` nil: the key goes to the window's first responder as it is. Returns how it went: "menu" (a key
    /// equivalent), "menu-headless" (see performMenuShortcut) or "event" (a keyDown to the first responder).
    func sendKey(chars: String, keyCode: UInt16, mods: NSEvent.ModifierFlags,
                 window: NSWindow, tv: NSTextView?) throws -> String {
        // Headless the window is never made key: that would route the person's own typing into it.
        if !HeadlessMode.isOn { window.makeKey() }
        if let tv, window.firstResponder !== tv { window.makeFirstResponder(tv) }
        let ts = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: mods, timestamp: ts,
                                          windowNumber: window.windowNumber, context: nil, characters: chars,
                                          charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode),
              let up = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: mods, timestamp: ts + 0.02,
                                        windowNumber: window.windowNumber, context: nil, characters: chars,
                                        charactersIgnoringModifiers: chars, isARepeat: false, keyCode: keyCode)
        else { throw fail("key event creation failed") }
        // Cmd-shortcuts must go through performKeyEquivalent (menu routing);
        // everything else is a plain keyDown to the first responder.
        if mods.contains(.command) {
            // Headless, an item with no fixed target (Undo, Copy, Paste…) would find no key window to act on.
            if HeadlessMode.isOn, let item = menuItem(chars: chars, mods: mods), item.target == nil {
                // ⌘Z right after a delete undoes the delete, as SidekickPanel.performKeyEquivalent does first.
                if item.action == Selector(("undo:")), (window as? SidekickPanel)?.undoDeleteIfPending?() == true {
                    return "menu"
                }
                try sendFirstResponderAction(of: item, in: window)
                return "menu-headless"
            }
            if window.performKeyEquivalent(with: down) || NSApp.mainMenu?.performKeyEquivalent(with: down) == true {
                return "menu"
            }
        }
        window.sendEvent(down)
        window.sendEvent(up)
        return "event"
    }

    /// The main-menu item whose shortcut is this key, matched as AppKit does (an uppercase key equivalent means ⇧).
    private func menuItem(chars: String, mods: NSEvent.ModifierFlags) -> NSMenuItem? {
        let wanted = mods.intersection([.command, .shift, .option, .control])
        func matches(_ item: NSMenuItem) -> Bool {
            guard !item.keyEquivalent.isEmpty, item.action != nil else { return false }
            var itemMods = item.keyEquivalentModifierMask.intersection([.command, .shift, .option, .control])
            if item.keyEquivalent != item.keyEquivalent.lowercased() { itemMods.insert(.shift) }
            return item.keyEquivalent.lowercased() == chars.lowercased() && itemMods == wanted
        }
        func find(_ menu: NSMenu) -> NSMenuItem? {
            for item in menu.items {
                if matches(item) { return item }
                if let sub = item.submenu, let hit = find(sub) { return hit }
            }
            return nil
        }
        return NSApp.mainMenu.flatMap(find)
    }

    /// Headless the app has no key window, so AppKit finds no target for an item that acts on the first responder.
    /// This does what AppKit does when `window` is key: walks its responder chain (then the window, its delegate,
    /// the app and the app delegate) to the first object that handles the action, validates the item there, and
    /// sends the action. Throws when nothing handles it or the item is disabled.
    private func sendFirstResponderAction(of item: NSMenuItem, in window: NSWindow) throws {
        guard let action = item.action else { throw fail("\(item.title) has no action") }
        var chain: [AnyObject] = []
        var r = window.firstResponder
        while let responder = r { chain.append(responder); r = responder.nextResponder }
        chain.append(window)
        if let d = window.delegate { chain.append(d) }
        chain.append(NSApp)
        if let d = NSApp.delegate { chain.append(d) }
        guard let target = chain.first(where: { $0.responds(to: action) }) else {
            throw fail("\(item.title): nothing on the responder chain handles it")
        }
        if let v = target as? NSMenuItemValidation, !v.validateMenuItem(item) { throw fail("\(item.title) is disabled") }
        NSApp.sendAction(action, to: target, from: item)
    }

    /// A shown window by name.
    func window(named name: String) throws -> NSWindow {
        let title: String
        switch name {
        case "panel": guard let panel else { throw fail("no panel") }; return panel
        case "delete":
            guard let popup = deletePopover, popup.isVisible else { throw fail("no delete confirmation") }
            return popup
        case "settings":
            guard let panel, panel.isVisible, showingSettings else {
                throw fail("Settings is not shown")
            }
            return panel
        case "guide": title = "Discover Sidekick"
        case "welcome": title = "Welcome to Sidekick"
        default: throw fail("window must be panel, delete, settings, guide or welcome")
        }
        guard let w = NSApp.windows.first(where: { $0.title == title && $0.isVisible }) else {
            throw fail("\(name) window is not shown")
        }
        return w
    }

    // MARK: - POST /menu

    /// Chooses a main-menu item as a click on it would: `{"path": ["Note", "Pin"]}`. The menu is validated first, so
    /// a disabled item is refused and a title flipped by validation ("Pin" / "Unpin") is the one matched.
    func menu(_ json: [String: Any]) throws -> [String: Any] {
        guard let path = json["path"] as? [String], !path.isEmpty, var menu = NSApp.mainMenu else {
            throw fail("path required, e.g. [\"Note\", \"Pin\"]")
        }
        for (depth, title) in path.enumerated() {
            menu.update()
            // A menu-bar item carries its name on its submenu ("Note"); an item inside a menu on itself ("Pin").
            func name(_ item: NSMenuItem) -> String { depth == 0 ? item.submenu?.title ?? item.title : item.title }
            guard let index = menu.items.firstIndex(where: { name($0) == title }) else {
                throw fail("no menu item \(title) in \(menu.title): \(menu.items.map(name).filter { !$0.isEmpty })")
            }
            let item = menu.items[index]
            if depth == path.count - 1 {
                guard item.isEnabled else { throw fail("\(title) is disabled") }
                if item.action == #selector(NSApplication.terminate(_:)) {
                    // Quit runs a nested AppKit event loop. Leave the harness's main-actor
                    // task first so the asynchronous save and termination reply can run.
                    let quit: @MainActor @Sendable () -> Void = { [menu] in menu.performActionForItem(at: index) }
                    RunLoop.main.perform { MainActor.assumeIsolated { quit() } }
                    return ["queued": path]
                }
                menu.performActionForItem(at: index)
                return ["chose": path]
            }
            guard let sub = item.submenu else { throw fail("\(title) has no submenu") }
            menu = sub
        }
        throw fail("unreachable")
    }

}
#endif
