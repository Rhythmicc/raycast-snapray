import CoreGraphics
import SnapRayCore
import XCTest

final class CoordinateSpaceTests: XCTestCase {
    func testPrimaryAndSecondaryMonitorRoundtrip() {
        let primary = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let rightMonitor = CGRect(x: 1440, y: -180, width: 2560, height: 1440)
        let leftMonitor = CGRect(x: -1920, y: 0, width: 1920, height: 1080)
        let aboveMonitor = CGRect(x: 0, y: 900, width: 1440, height: 900)

        let primaryH = CoordinateSpace.primaryDisplayHeight(screenFrames: [rightMonitor, primary, leftMonitor, aboveMonitor])
        XCTAssertEqual(primaryH, 900)

        let rects = [
            CGRect(x: 100, y: 200, width: 400, height: 300),
            CGRect(x: 1600, y: 100, width: 800, height: 600),
            CGRect(x: -500, y: 50, width: 320, height: 240),
            CGRect(x: 200, y: 1100, width: 500, height: 300),
        ]

        for appKitRect in rects {
            let cg = CoordinateSpace.appKitToCG(rect: appKitRect, primaryHeight: primaryH)
            let roundtrip = CoordinateSpace.cgToAppKit(rect: cg, primaryHeight: primaryH)
            XCTAssertEqual(roundtrip, appKitRect)
        }
    }

    func testDisplayLocalSourceRectOnSecondaryDisplay() {
        let primaryH: CGFloat = 900
        let rightScreen = CGRect(x: 1440, y: -180, width: 2560, height: 1440)
        // A 400x300 box near top-left of rightScreen (top of rightScreen in AppKit is y = -180 + 1440 = 1260)
        let selection = CGRect(x: 1440 + 50, y: 1260 - 40 - 300, width: 400, height: 300)

        let localCG = CoordinateSpace.appKitRectToDisplayLocalCG(
            rect: selection,
            screenFrame: rightScreen,
            primaryHeight: primaryH
        )
        XCTAssertEqual(localCG.origin.x, 50, accuracy: 0.01)
        XCTAssertEqual(localCG.origin.y, 40, accuracy: 0.01)
        XCTAssertEqual(localCG.width, 400, accuracy: 0.01)
        XCTAssertEqual(localCG.height, 300, accuracy: 0.01)
    }

    func testEvenPixelDimensionsForH264() {
        let odd1x = CoordinateSpace.evenPixelDimensions(pointSize: CGSize(width: 301, height: 199), scale: 1.0)
        XCTAssertEqual(odd1x.width, 300)
        XCTAssertEqual(odd1x.height, 198)
        XCTAssertEqual(odd1x.width % 2, 0)
        XCTAssertEqual(odd1x.height % 2, 0)

        let retina = CoordinateSpace.evenPixelDimensions(pointSize: CGSize(width: 301.5, height: 200.5), scale: 2.0)
        XCTAssertEqual(retina.width % 2, 0)
        XCTAssertEqual(retina.height % 2, 0)
        XCTAssertGreaterThanOrEqual(retina.width, 602)

        let tiny = CoordinateSpace.evenPixelDimensions(pointSize: CGSize(width: 0.5, height: 0.5), scale: 1.0)
        XCTAssertEqual(tiny.width, 2)
        XCTAssertEqual(tiny.height, 2)
    }

    func testClampPopoverOriginBelowAboveAndFullScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let popSize = CGSize(width: 360, height: 48)

        // Plenty of room below
        let midSel = CGRect(x: 400, y: 300, width: 500, height: 300)
        let below = CoordinateSpace.clampPopoverOrigin(preferredBottomRightOf: midSel, popoverSize: popSize, screenBounds: screen)
        XCTAssertEqual(below.x, 900 - 360)
        XCTAssertEqual(below.y, 300 - 10 - 48)

        // Near bottom -> flips above
        let bottomSel = CGRect(x: 400, y: 12, width: 500, height: 300)
        let above = CoordinateSpace.clampPopoverOrigin(preferredBottomRightOf: bottomSel, popoverSize: popSize, screenBounds: screen)
        XCTAssertEqual(above.y, 312 + 10)

        // Full screen -> docks inside screen bounds safely
        let full = CoordinateSpace.clampPopoverOrigin(preferredBottomRightOf: screen, popoverSize: popSize, screenBounds: screen)
        XCTAssertGreaterThanOrEqual(full.x, screen.minX + 10)
        XCTAssertLessThanOrEqual(full.x + popSize.width, screen.maxX - 10)
        XCTAssertGreaterThanOrEqual(full.y, screen.minY + 10)
        XCTAssertLessThanOrEqual(full.y + popSize.height, screen.maxY - 10)
    }
}
