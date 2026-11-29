import CoreGraphics
import SnapRayCore
import XCTest

final class EdgeSnapperTests: XCTestCase {
    func testSnapsWithinThresholdAndEmitsGuides() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let targetWin = CGRect(x: 200, y: 150, width: 600, height: 450)
        // maxX = 800, maxY = 600. Dragging right & top edges near 800 and 600.
        let dragged = CGRect(x: 300, y: 200, width: 495, height: 396) // maxX = 795 (within 5), maxY = 596 (within 4)

        let res = EdgeSnapper.snapRect(
            dragged,
            movingEdges: [.maxX, .maxY],
            isMovingWholeRect: false,
            against: [targetWin],
            screenBounds: screen,
            threshold: 8.0,
            disabled: false
        )

        XCTAssertEqual(res.rect.maxX, 800, accuracy: 0.01)
        XCTAssertEqual(res.rect.maxY, 600, accuracy: 0.01)
        XCTAssertEqual(res.guides.count, 2)
    }

    func testNoSnapOutsideThresholdOrWhenDisabled() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let targetWin = CGRect(x: 200, y: 150, width: 600, height: 450)
        let farRect = CGRect(x: 300, y: 200, width: 450, height: 350)

        let outside = EdgeSnapper.snapRect(
            farRect,
            movingEdges: [.maxX, .maxY],
            against: [targetWin],
            screenBounds: screen,
            threshold: 8.0,
            disabled: false
        )
        XCTAssertEqual(outside.rect, farRect)
        XCTAssertTrue(outside.guides.isEmpty)

        let nearRect = CGRect(x: 300, y: 200, width: 497, height: 398)
        let disabled = EdgeSnapper.snapRect(
            nearRect,
            movingEdges: [.maxX, .maxY],
            against: [targetWin],
            screenBounds: screen,
            threshold: 8.0,
            disabled: true
        )
        XCTAssertEqual(disabled.rect, nearRect)
        XCTAssertTrue(disabled.guides.isEmpty)
    }

    func testWholeRectMoveSnapsPreservingSize() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let targetWin = CGRect(x: 100, y: 100, width: 500, height: 400)
        let box = CGRect(x: 105, y: 250, width: 200, height: 120)

        let res = EdgeSnapper.snapRect(
            box,
            movingEdges: .moveAll,
            isMovingWholeRect: true,
            against: [targetWin],
            screenBounds: screen,
            threshold: 8.0
        )
        XCTAssertEqual(res.rect.origin.x, 100, accuracy: 0.01)
        XCTAssertEqual(res.rect.width, 200, accuracy: 0.01)
        XCTAssertEqual(res.rect.height, 120, accuracy: 0.01)
        XCTAssertFalse(res.guides.isEmpty)
    }
}
