import AVFoundation
import XCTest
@testable import Rangefinder

final class ProfileTests: XCTestCase {
    private var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "ProfileTests")
        defaults.removePersistentDomain(forName: "ProfileTests")
    }

    func testEmptySlotLoadsNothing() {
        XCTAssertNil(ProfileSlot.c1.load(for: .photo, from: defaults))
    }

    func testSavedProfileRoundTripsAndStaysInItsSlot() {
        var profile = CameraProfile.base
        profile.zoom = 2
        profile.lut = "Importate/Warm Film.cube"
        profile.lensPosition = 0.4
        profile.zoomRing = true
        ProfileSlot.c2.save(profile, for: .photo, to: defaults)

        XCTAssertEqual(ProfileSlot.c2.load(for: .photo, from: defaults), profile)
        XCTAssertNil(ProfileSlot.c3.load(for: .photo, from: defaults))
    }

    func testZoomAndUnusedValuesDoNotMarkAProfileAsModified() {
        var changed = CameraProfile.base
        changed.zoom = 3
        changed.zoneX = 0.2
        changed.iso = 1600
        changed.kelvin = 3200
        XCTAssertTrue(changed.matches(.base, in: .photo))

        changed.lut = "Importate/Look.cube"
        XCTAssertFalse(changed.matches(.base, in: .photo))
    }

    func testPhotoAndVideoHaveSeparateSlots() {
        var photo = CameraProfile.base
        photo.exposureBias = 1
        var video = CameraProfile.base
        video.exposureBias = -1
        ProfileSlot.c1.save(photo, for: .photo, to: defaults)

        XCTAssertNil(ProfileSlot.c1.load(for: .video, from: defaults))
        ProfileSlot.c1.save(video, for: .video, to: defaults)

        XCTAssertEqual(ProfileSlot.c1.load(for: .photo, from: defaults), photo)
        XCTAssertEqual(ProfileSlot.c1.load(for: .video, from: defaults), video)
    }

    func testSettingsOfTheOtherModeDoNotMarkAProfileAsModified() {
        var videoOnly = CameraProfile.base
        videoOnly.monitor = true
        videoOnly.guide = "2.39"
        XCTAssertTrue(videoOnly.matches(.base, in: .photo))
        XCTAssertFalse(videoOnly.matches(.base, in: .video))

        var photoOnly = CameraProfile.base
        photoOnly.livePhoto = true
        photoOnly.timer = 10
        XCTAssertTrue(photoOnly.matches(.base, in: .video))
        XCTAssertFalse(photoOnly.matches(.base, in: .photo))
    }

    func testFlashBelongsToPhotoAndTorchToVideo() {
        var torch = CameraProfile.base
        torch.torch = true
        XCTAssertTrue(torch.matches(.base, in: .photo))
        XCTAssertFalse(torch.matches(.base, in: .video))

        var flash = CameraProfile.base
        flash.flash = AVCaptureDevice.FlashMode.on.rawValue
        XCTAssertTrue(flash.matches(.base, in: .video))
        XCTAssertFalse(flash.matches(.base, in: .photo))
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
