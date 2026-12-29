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

final class ExposureProgramTests: XCTestCase {
    func testShutterLabels() {
        XCTAssertEqual(ExposureMath.shutterLabel(1.0 / 125), "1/125")
        XCTAssertEqual(ExposureMath.shutterLabel(0.5), "0.5 s")
        XCTAssertEqual(ExposureMath.shutterLabel(1), "1 s")
    }

    func testNearestStopIsLogarithmic() {
        XCTAssertEqual(ExposureMath.nearest(1.0 / 118, in: ExposureMath.shutterStops), 1.0 / 125)
        XCTAssertEqual(ExposureMath.nearest(Float(415), in: ExposureMath.isoStops), 400)
    }

    func testStopsKeepDeviceLimits() {
        XCTAssertEqual(ExposureMath.stops(ExposureMath.isoStops, from: 32, to: 100), [32, 40, 50, 64, 80, 100])
    }

    func testShotISOKeepsPreviewBrightness() {
        XCTAssertEqual(ExposureMath.shotISO(previewISO: 1500, previewShutter: 1.0 / 15, shutter: 1, offset: 0, range: 25...3200), 100, accuracy: 0.1)
    }

    func testShotISORecoversWhenPreviewIsMaxedOut() {
        XCTAssertEqual(ExposureMath.shotISO(previewISO: 3200, previewShutter: 1.0 / 15, shutter: 1, offset: -2, range: 25...3200), 853.3, accuracy: 0.1)
    }

    func testStopsBetweenShotAndPreview() {
        XCTAssertEqual(ExposureMath.stopsBetween(shutter: 1, iso: 200, previewShutter: 1.0 / 15, previewISO: 3000), 0, accuracy: 0.001)
        XCTAssertEqual(ExposureMath.stopsBetween(shutter: 1, iso: 400, previewShutter: 1.0 / 15, previewISO: 3000), 1, accuracy: 0.001)
    }

    func testAutoISOLowersWhenTooBright() {
        XCTAssertEqual(ExposureMath.autoISO(current: 400, offset: 2, range: 25...3200), 200, accuracy: 0.01)
        XCTAssertEqual(ExposureMath.autoISO(current: 400, offset: 0.1, range: 25...3200), 400)
        XCTAssertEqual(ExposureMath.autoISO(current: 3000, offset: -3, range: 25...3200), 3200)
    }
}
