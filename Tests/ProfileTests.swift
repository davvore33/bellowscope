import XCTest
@testable import Rangefinder

final class ProfileTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "ProfileTests")
        defaults.removePersistentDomain(forName: "ProfileTests")
    }

    func testEmptySlotLoadsNothing() {
        XCTAssertNil(ProfileSlot.c1.load(from: defaults))
    }

    func testSavedProfileRoundTripsAndStaysInItsSlot() {
        var profile = CameraProfile.base
        profile.zoom = 2
        profile.lut = "Importate/Warm Film.cube"
        profile.lensPosition = 0.4
        profile.zoomRing = true
        ProfileSlot.c2.save(profile, to: defaults)

        XCTAssertEqual(ProfileSlot.c2.load(from: defaults), profile)
        XCTAssertNil(ProfileSlot.c3.load(from: defaults))
    }

    func testZoomAndUnusedValuesDoNotMarkAProfileAsModified() {
        var changed = CameraProfile.base
        changed.zoom = 3
        changed.zoneX = 0.2
        changed.iso = 1600
        changed.kelvin = 3200
        XCTAssertTrue(changed.matches(.base))

        changed.lut = "Importate/Look.cube"
        XCTAssertFalse(changed.matches(.base))
    }

    func testViewSettingsAreOffAfterReset() {
        defaults.set(true, forKey: ViewSettings.grid)
        defaults.set(true, forKey: RingSettings.showZoom)

        ViewSettings.reset(defaults)

        XCTAssertFalse(defaults.bool(forKey: ViewSettings.grid))
        XCTAssertFalse(defaults.bool(forKey: RingSettings.showZoom))
    }

    func testLUTPathIsRelativeToTheLibrary() {
        let url = URL(fileURLWithPath: "/var/x/Documents/LUTs/Importate/Look.cube")
        XCTAssertEqual(LUTLibrary.relativePath(of: url), "Importate/Look.cube")
    }
}
