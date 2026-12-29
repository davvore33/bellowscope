import XCTest
@testable import Rangefinder

final class ExposureMathTests: XCTestCase {
    func testFitGrowsToMinimumKeepingCenter() {
        let fitted = ExposureMath.fit(CGRect(x: 0.45, y: 0.45, width: 0.1, height: 0.1), minSize: CGSize(width: 0.2, height: 0.2))!
        XCTAssertEqual(fitted.width, 0.2, accuracy: 1e-9)
        XCTAssertEqual(fitted.midX, 0.5, accuracy: 1e-9)
        XCTAssertEqual(fitted.midY, 0.5, accuracy: 1e-9)
    }

    func testFitStaysInsideFrameAtTheEdges() {
        let fitted = ExposureMath.fit(CGRect(x: -0.05, y: 0.95, width: 0.2, height: 0.2), minSize: .zero)!
        XCTAssertEqual(fitted.minX, 0, accuracy: 1e-9)
        XCTAssertEqual(fitted.maxY, 1, accuracy: 1e-9)
    }

    func testFitRejectsEmptyRect() {
        XCTAssertNil(ExposureMath.fit(.null, minSize: .zero))
        XCTAssertNil(ExposureMath.fit(.zero, minSize: .zero))
    }

    func testSnapUsesThirdsAndClamps() {
        XCTAssertEqual(ExposureMath.snap(0.3), 1.0 / 3.0, accuracy: 1e-6)
        XCTAssertEqual(ExposureMath.snap(9), 3)
        XCTAssertEqual(ExposureMath.snap(-0.1), 0)
    }
}
