import CoreLocation
import ImageIO
import XCTest
@testable import Rangefinder

final class GeotagTests: XCTestCase {
    private func location(_ latitude: Double, _ longitude: Double, age: TimeInterval = 0, accuracy: Double = 5) -> CLLocation {
        CLLocation(coordinate: CLLocationCoordinate2D(latitude: latitude, longitude: longitude), altitude: 120,
                   horizontalAccuracy: accuracy, verticalAccuracy: 3, timestamp: Date(timeIntervalSinceNow: -age))
    }

    func testExifUsesHemisphereReferences() {
        let exif = Geotag.exif(for: location(-33.5, -70.25))
        XCTAssertEqual(exif[kCGImagePropertyGPSLatitude as String] as? Double, 33.5)
        XCTAssertEqual(exif[kCGImagePropertyGPSLatitudeRef as String] as? String, "S")
        XCTAssertEqual(exif[kCGImagePropertyGPSLongitudeRef as String] as? String, "W")
    }

    func testISO6709PadsDegrees() {
        XCTAssertEqual(Geotag.iso6709(for: location(45.4642, 9.19)), "+45.4642+009.1900+120.000/")
        XCTAssertEqual(Geotag.iso6709(for: location(-5, -70.25)), "-05.0000-070.2500+120.000/")
    }

    func testStaleOrInvalidFixIsIgnored() {
        XCTAssertTrue(Geotag.isUsable(location(1, 1)))
        XCTAssertFalse(Geotag.isUsable(location(1, 1, age: 600)))
        XCTAssertFalse(Geotag.isUsable(location(1, 1, accuracy: -1)))
    }
}
