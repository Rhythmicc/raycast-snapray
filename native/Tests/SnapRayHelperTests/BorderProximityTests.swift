import CoreGraphics
import SnapRayCore
import XCTest

final class BorderProximityTests: XCTestCase {
    func testWindowBorderProximityLeavesInteriorFreeAndTriggersAllFourEdges() {
        let win = CGRect(x: 100, y: 50, width: 1200, height: 800)

        // Open interior of window -> must NOT auto-select window
        XCTAssertFalse(BorderProximity.isNearWindowBorder(point: CGPoint(x: 700, y: 450), rect: win))
        XCTAssertFalse(BorderProximity.isNearWindowBorder(point: CGPoint(x: 200, y: 200), rect: win))

        // Far outside window -> false
        XCTAssertFalse(BorderProximity.isNearWindowBorder(point: CGPoint(x: 50, y: 450), rect: win))

        // Near all 4 edges (inside innerBand 24pt and outside outerBand 8pt) -> true
        XCTAssertTrue(BorderProximity.isNearWindowBorder(point: CGPoint(x: 112, y: 450), rect: win)) // left inside
        XCTAssertTrue(BorderProximity.isNearWindowBorder(point: CGPoint(x: 95, y: 450), rect: win))  // left outside
        XCTAssertTrue(BorderProximity.isNearWindowBorder(point: CGPoint(x: 1290, y: 450), rect: win)) // right inside
        XCTAssertTrue(BorderProximity.isNearWindowBorder(point: CGPoint(x: 700, y: 60), rect: win))   // bottom inside
        XCTAssertTrue(BorderProximity.isNearWindowBorder(point: CGPoint(x: 700, y: 840), rect: win))  // top inside
    }

    func testElementBorderProximityLeavesLargeInteriorFree() {
        let panel = CGRect(x: 200, y: 100, width: 600, height: 500)
        XCTAssertFalse(BorderProximity.isNearElementBorder(point: CGPoint(x: 500, y: 350), rect: panel))
        XCTAssertTrue(BorderProximity.isNearElementBorder(point: CGPoint(x: 206, y: 350), rect: panel))
        XCTAssertTrue(BorderProximity.isNearElementBorder(point: CGPoint(x: 795, y: 350), rect: panel))
    }

    func testScreenEdgeProximity() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        XCTAssertFalse(BorderProximity.isNearScreenEdge(point: CGPoint(x: 720, y: 450), screenBounds: screen))
        XCTAssertTrue(BorderProximity.isNearScreenEdge(point: CGPoint(x: 4, y: 450), screenBounds: screen))
        XCTAssertTrue(BorderProximity.isNearScreenEdge(point: CGPoint(x: 1435, y: 450), screenBounds: screen))
        XCTAssertTrue(BorderProximity.isNearScreenEdge(point: CGPoint(x: 720, y: 896), screenBounds: screen))
        XCTAssertTrue(BorderProximity.isNearScreenEdge(point: CGPoint(x: 720, y: 5), screenBounds: screen))
    }
}
