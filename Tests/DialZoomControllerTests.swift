import XCTest
@testable import Rangefinder

@MainActor
final class DialZoomControllerTests: XCTestCase {
    func testLargerAxisWins() {
        let controller = DialZoomController()
        var received: CGFloat?
        controller.onZoomDelta = { received = $0 }
        controller.handleMove(dx: 4, dy: 1)
        XCTAssertEqual(received ?? 0, 4 * 0.02, accuracy: 0.0001)
    }

    func testVerticalAxisUsedWhenLarger() {
        let controller = DialZoomController()
        var received: CGFloat?
        controller.onZoomDelta = { received = $0 }
        controller.handleMove(dx: 0, dy: -3)
        XCTAssertEqual(received ?? 0, -3 * 0.02, accuracy: 0.0001)
    }

    func testAnomalousDeltaIsDiscarded() {
        let controller = DialZoomController()
        var received: CGFloat?
        controller.onZoomDelta = { received = $0 }
        controller.handleMove(dx: -88, dy: 0.5)
        XCTAssertNil(received)
    }

    func testOversizedDeltaTriggersHalfPress() {
        let controller = DialZoomController()
        var fired = 0
        controller.onHalfPress = { fired += 1 }
        controller.handleMove(dx: -88, dy: 0.5)
        XCTAssertEqual(fired, 1)
    }

    func testHalfPressBurstDebouncedToOneFire() {
        let controller = DialZoomController()
        var fired = 0
        controller.onHalfPress = { fired += 1 }
        controller.handleMove(dx: 92, dy: -5)
        controller.handleMove(dx: 10, dy: -160)
        controller.handleMove(dx: 45, dy: 0)
        XCTAssertEqual(fired, 1)
    }

    func testPlausibleDeltaDoesNotTriggerHalfPress() {
        let controller = DialZoomController()
        var fired = 0
        controller.onHalfPress = { fired += 1 }
        controller.handleMove(dx: 4, dy: 1)
        XCTAssertEqual(fired, 0)
    }
}
