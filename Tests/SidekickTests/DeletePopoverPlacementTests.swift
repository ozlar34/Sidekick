import XCTest
@testable import Sidekick

final class DeletePopoverPlacementTests: XCTestCase {
    // A secondary screen to the left of the main display with a different vertical origin.
    private let screen = CGRect(x: -1440, y: 120, width: 1440, height: 860)

    func testPointsAtTheRowWithoutCoveringThePanel() throws {
        let panel = PanelSizes.panelFrame(width: 480, in: screen)
        for y in [panel.minY + 36, panel.midY, panel.maxY - 36] {
            let placement = DeletePopoverPlacement(panel: panel, anchorY: y, screen: screen)
            XCTAssertTrue(screen.contains(placement.frame))
            XCTAssertLessThan(placement.frame.maxX, panel.minX)
            XCTAssertEqual(placement.frame.maxY - (try XCTUnwrap(placement.pointerY)), y, accuracy: 0.5)
        }
    }

    func testAtDisplayEdgesPointerStaysClearOfRoundedCorners() throws {
        let panel = PanelSizes.panelFrame(width: 320, in: screen)
        for y in [panel.minY, panel.maxY] {
            let placement = DeletePopoverPlacement(panel: panel, anchorY: y, screen: screen)
            XCTAssertTrue(screen.contains(placement.frame))
            let pointer = try XCTUnwrap(placement.pointerY)
            XCTAssertGreaterThanOrEqual(min(pointer, placement.frame.height - pointer), 26)
        }
    }

    func testVeryNarrowScreenKeepsConfirmationOnScreen() {
        let narrow = CGRect(x: 100, y: 0, width: 650, height: 480)
        let panel = PanelSizes.panelFrame(width: 480, in: narrow)
        let placement = DeletePopoverPlacement(panel: panel, anchorY: panel.midY, screen: narrow)
        XCTAssertTrue(narrow.contains(placement.frame))
        XCTAssertNil(placement.pointerY)
    }
}
