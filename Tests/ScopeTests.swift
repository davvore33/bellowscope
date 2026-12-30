import SwiftUI
import XCTest
@testable import Rangefinder

final class ScopeTests: XCTestCase {
    func testValuesRunBottomToTopAndGrowFromTheirEdge() {
        let size = CGSize(width: 60, height: 200)
        let left = ScopeShape.path([0, 1], size: size, fromTrailing: false).boundingRect
        XCTAssertEqual(left, CGRect(x: 0, y: 0, width: 60, height: 200))
        let bottom = ScopeShape.path([0.5, 0.5], size: size, fromTrailing: true)
        XCTAssertEqual(bottom.boundingRect.minX, 30, accuracy: 0.001)
        XCTAssertEqual(bottom.cgPath.currentPoint, CGPoint(x: 30, y: 0))
    }

    func testClippingIsReportedAtEitherEnd() {
        let histogram = ChannelHistogram(red: [0, 0.5, 0], green: [0, 1, 0.9], blue: [0, 0.5, 0])
        let clips = HistogramScope.clips(histogram)
        XCTAssertFalse(clips.shadows)
        XCTAssertTrue(clips.highlights)
    }

    @MainActor func testHistogramScopeDraws() {
        let histogram = ChannelHistogram(red: [0.3, 1, 0.3], green: [], blue: [])
        let scope = HistogramScope(histogram: histogram).frame(width: 60, height: 260)
        XCTAssertEqual(ImageRenderer(content: scope).uiImage?.size, CGSize(width: 60, height: 260))
    }

    func testTappingARingLabelPicksThatStop() {
        let ring = ArcRingView(side: .leading, position: 0, readout: "", marks: [(0, "1"), (0.2, "2")],
                               accessibilityTitle: "Zoom", onChange: { _ in })
        // La seconda etichetta sta sotto l'indice, a 0,35 radianti, sul raggio delle scritte.
        let angle: CGFloat = 0.2 * 1.75
        let point = CGPoint(x: 62 - 250 + 224 * cos(angle), y: 150 + 224 * sin(angle))
        XCTAssertEqual(ring.markIndex(at: point), 1)
        XCTAssertNil(ring.markIndex(at: CGPoint(x: 0, y: 0)))
    }
}
