import XCTest
@testable import Rangefinder

final class ZoomMathTests: XCTestCase {
    func testDisplayDeviceRoundTrip() {
        XCTAssertEqual(ZoomMath.deviceZoom(fromDisplay: 2.0, base: 2.0), 4.0)
        XCTAssertEqual(ZoomMath.displayZoom(fromDevice: 4.0, base: 2.0), 2.0)
    }

    func testBaseOfOneIsNoOp() {
        XCTAssertEqual(ZoomMath.deviceZoom(fromDisplay: 3.0, base: 1.0), 3.0)
        XCTAssertEqual(ZoomMath.displayZoom(fromDevice: 3.0, base: 1.0), 3.0)
    }

    func testZoomStopsFullRangeWithUltraWide() {
        XCTAssertEqual(ZoomMath.zoomStops(minZoom: 0.5, maxZoom: 10), [0.5, 1, 2, 5, 10])
    }

    func testZoomStopsFrontCameraRange() {
        XCTAssertEqual(ZoomMath.zoomStops(minZoom: 1, maxZoom: 2), [1, 2])
    }

    func testZoomStopsDegenerateRange() {
        XCTAssertEqual(ZoomMath.zoomStops(minZoom: 1, maxZoom: 1), [1])
    }
}
