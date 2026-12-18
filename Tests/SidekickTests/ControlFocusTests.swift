import XCTest
@testable import Sidekick

final class ControlFocusTests: XCTestCase {
    func testSettingsSkipsDisabledResetAndCollapsedFolderActions() {
        let collapsed = SettingsItem.order(expanded: false, width: PanelSizes.defaultPanelWidth)
        XCTAssertEqual(collapsed, [.back, .guide, .shortcut, .login, .dock, .width, .folder, .icons])
        let expanded = SettingsItem.order(expanded: true, width: 320)
        XCTAssertEqual(expanded, [.back, .guide, .shortcut, .login, .dock, .reset, .width,
                                  .folder, .reveal, .move, .open, .icons])
        XCTAssertNil(ControlKey.activate.target(in: collapsed, from: .move))
        XCTAssertNil(ControlKey.activate.target(in: collapsed, from: nil))
        XCTAssertEqual(ControlKey.next.target(in: collapsed, from: .reset), .back)
    }

    func testToolbarSkipsUnavailableActionsAndWrapsInEachLayout() {
        let compact = EditorTool.order(layout: .compact, canLink: false)
        XCTAssertEqual(compact, [.formatting, .checklist, .find, .newNote])
        XCTAssertEqual(ControlKey.right.target(in: compact, from: .checklist), .find)
        XCTAssertNil(ControlKey.activate.target(in: compact, from: .link))
        XCTAssertEqual(ControlKey.left.target(in: compact, from: .formatting), .newNote)
        let split = EditorTool.order(layout: .split, canLink: true)
        XCTAssertEqual(split, [.formatting, .checklist, .link, .find, .sidebar])
        XCTAssertEqual(ControlKey.next.target(in: split, from: .sidebar), .formatting)
        XCTAssertEqual(EditorTool.order(layout: .focused, canLink: true),
                       [.formatting, .checklist, .link, .find, .newNote, .sidebar])
    }

    func testHintsStayWithinTheNarrowestEditor() {
        XCTAssertEqual(EditorTool.hintOrigin(center: 27, width: 130, available: 300), 9)
        XCTAssertEqual(EditorTool.hintOrigin(center: 150, width: 90, available: 300), 105)
        XCTAssertEqual(EditorTool.hintOrigin(center: 275, width: 110, available: 300), 181)
        XCTAssertEqual(EditorTool.sidebar.info(layout: .focused, searching: false).name, "Show sidebar")
        XCTAssertEqual(EditorTool.sidebar.info(layout: .split, searching: false).name, "Hide sidebar")
        XCTAssertEqual(EditorTool.find.info(layout: .compact, searching: true).name, "Close Find")
    }

    func testFormattingHelpIncludesEveryShortcutAndDescribesTheDivider() {
        let commands = FormattingMenuState.order
        XCTAssertEqual(commands.map(\.accessibilityHint), [
            "Command B", "Command I", "Command U", "Shift Command X", "Option Command C",
            "Option Command 1", "Option Command 2", "Option Command 3", "Option Command 0",
            "Shift Command 8", "Shift Command 7", "Shift Command 9", "Shift Command L",
            "Insert a divider between paragraphs."
        ])
        XCTAssertNil(NoteFormatCommand.rule.shortcut)
    }

    func testToolbarShortcutHelpMatchesTheVisibleKeys() {
        let tools = EditorTool.order(layout: .focused, canLink: true)
        let hints = tools.map { $0.info(layout: .focused, searching: false).shortcut.map(shortcutHint) }
        XCTAssertEqual(hints, ["Shift Command F", "Shift Command L", "Command K", "Command F", "Command T", nil])
        XCTAssertNil(EditorTool.find.info(layout: .compact, searching: true).shortcut)
    }

    func testFormattingNavigationWrapsAndPreservesBodyAsDistinctCommand() {
        var menu = FormattingMenuState(focus: nil)
        menu.move(.previous)
        XCTAssertEqual(menu.focus, .rule)
        menu.move(.next)
        XCTAssertEqual(menu.focus, .bold)
        menu.move(.right)
        XCTAssertEqual(menu.focus, .italic)
        menu.move(.last)
        XCTAssertEqual(menu.focus, .rule)
        menu.move(.first)
        XCTAssertEqual(menu.focus, .bold)
        menu.focus = .heading(3)
        menu.move(.next)
        XCTAssertEqual(menu.focus, .heading(nil))
        menu.move(.next)
        XCTAssertEqual(menu.focus, .bullet)
        XCTAssertEqual(Set(FormattingMenuState.order).count, 14)
    }
}
