import XCTest
@testable import Rangefinder

final class ZoomControlViewTests: XCTestCase {
    func testLabelFormatting() {
        let view = ZoomControlView(stops: [0.5, 1, 2, 5, 10], current: 1, onSelect: { _ in })
        XCTAssertEqual(view.label(for: 0.5), ".5")
        XCTAssertEqual(view.label(for: 1.0), "1")
        XCTAssertEqual(view.label(for: 10.0), "10")
    }

    func testIsActiveToleratesSmallDrift() {
        let view = ZoomControlView(stops: [1], current: 1.02, onSelect: { _ in })
        XCTAssertTrue(view.isActive(1.0))
        XCTAssertFalse(view.isActive(2.0))
    }
}
