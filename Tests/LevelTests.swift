import XCTest
@testable import Rangefinder

final class LevelTests: XCTestCase {
    func testLevelIsMeasuredFromNearestUprightOrientation() {
        XCTAssertEqual(LevelController.deviation(fromLevel: 0.4), 0.4, accuracy: 0.001)
        XCTAssertEqual(LevelController.deviation(fromLevel: -90.5), -0.5, accuracy: 0.001)
        XCTAssertEqual(LevelController.deviation(fromLevel: 88), -2, accuracy: 0.001)
        XCTAssertEqual(LevelController.deviation(fromLevel: 179), -1, accuracy: 0.001)
    }
}
