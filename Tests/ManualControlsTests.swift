import AVFoundation
import CoreImage
import ImageIO
import XCTest
@testable import Rangefinder

final class ManualControlsTests: XCTestCase {
    func testLensSelectionOnDualWide() {
        let starts = ZoomMath.lensStarts(switchOvers: [2], base: 2)
        XCTAssertEqual(starts, [0.5, 1])
        XCTAssertEqual(ZoomMath.lensIndex(forDisplayZoom: 0.7, starts: starts), 0)
        XCTAssertEqual(ZoomMath.lensIndex(forDisplayZoom: 1, starts: starts), 1)
        XCTAssertEqual(ZoomMath.lensIndex(forDisplayZoom: 5, starts: starts), 1)
    }

    func testLensSelectionOnTriple() {
        let starts = ZoomMath.lensStarts(switchOvers: [2, 6], base: 2)
        XCTAssertEqual(starts, [0.5, 1, 3])
        XCTAssertEqual(ZoomMath.lensIndex(forDisplayZoom: 3, starts: starts), 2)
    }

    func testZoomRingIsLogarithmicAndRoundTrips() {
        XCTAssertEqual(ZoomMath.zoom(forRingPosition: 0.5, min: 1, max: 4), 2, accuracy: 0.0001)
        XCTAssertEqual(ZoomMath.ringPosition(forZoom: 2, min: 1, max: 4), 0.5, accuracy: 0.0001)
        XCTAssertEqual(ZoomMath.ringPosition(forZoom: 20, min: 0.5, max: 10), 1, accuracy: 0.0001)
        XCTAssertEqual(ZoomMath.ringPosition(forZoom: 1, min: 1, max: 1), 0)
    }

    func testVideoColorSpaceFallsBackWhenUnsupported() {
        let supported: [AVCaptureColorSpace] = [.sRGB, .P3_D65]
        XCTAssertEqual(VideoColorSpace.appleLog.resolved(supported: supported, hdrPreferred: false), .P3_D65)
        XCTAssertEqual(VideoColorSpace.sRGB.resolved(supported: supported, hdrPreferred: true), .sRGB)
        XCTAssertEqual(VideoColorSpace.auto.resolved(supported: [.P3_D65, .HLG_BT2020], hdrPreferred: true), .HLG_BT2020)
    }

    func testCodecNeverRecordsTenBitAsH264() {
        XCTAssertEqual(VideoCodec.h264.resolved(available: [.h264, .hevc], tenBit: true), .hevc)
        XCTAssertEqual(VideoCodec.proRes.resolved(available: [.h264, .hevc], tenBit: false), .h264)
        XCTAssertEqual(VideoCodec.proRes.resolved(available: [.proRes422, .hevc], tenBit: true), .proRes422)
    }

    func testPhotoConversionEmbedsProfileAndKeepsMetadata() throws {
        let context = CIContext()
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let source = CIImage(color: CIColor(red: 0.8, green: 0.2, blue: 0.1, colorSpace: p3)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
            .settingProperties([
                // Chiave 17: identificativo che abbina foto e video di una Live Photo.
                kCGImagePropertyMakerAppleDictionary as String: ["17": "8F1C2A9E-4B7D-4E11-9C3A-2D5E6F7A8B9C"],
                kCGImagePropertyOrientation as String: 6,
                kCGImagePropertyExifDictionary as String: [kCGImagePropertyExifLensModel as String: "TestLens"],
            ])
        let jpeg = try XCTUnwrap(context.jpegRepresentation(of: source, colorSpace: p3))

        for space in [PhotoColorSpace.sRGB, .adobeRGB] {
            let output = PhotoProcessor.process(jpeg, lut: nil, target: space.conversionTarget, context: context)
            let properties = try properties(of: output)
            let profile = try XCTUnwrap(properties[kCGImagePropertyProfileName as String] as? String)
            XCTAssertTrue(profile.contains(space == .sRGB ? "sRGB" : "Adobe RGB"), profile)
            XCTAssertEqual(properties[kCGImagePropertyOrientation as String] as? Int, 6)
            let exif = properties[kCGImagePropertyExifDictionary as String] as? [String: Any]
            XCTAssertEqual(exif?[kCGImagePropertyExifLensModel as String] as? String, "TestLens")
            let maker = properties[kCGImagePropertyMakerAppleDictionary as String] as? [String: Any]
            XCTAssertEqual(maker?["17"] as? String, "8F1C2A9E-4B7D-4E11-9C3A-2D5E6F7A8B9C")
        }
    }

    func testNothingToDoReturnsOriginalData() {
        let data = Data([1, 2, 3])
        XCTAssertEqual(PhotoProcessor.process(data, lut: nil, target: nil, context: CIContext()), data)
    }

    private func properties(of data: Data) throws -> [String: Any] {
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        return try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any])
    }

    func testContinuousFocusStaysContinuousAfterTap() {
        XCTAssertEqual(FocusMode.continuous.deviceModeOnTap, .continuousAutoFocus)
        XCTAssertEqual(FocusMode.continuous.deviceModeToApply(current: .locked), .continuousAutoFocus)
        XCTAssertNil(FocusMode.continuous.deviceModeToApply(current: .continuousAutoFocus))
    }

    func testSingleFocusMovesOnlyOnTap() {
        XCTAssertEqual(FocusMode.single.deviceModeOnTap, .autoFocus)
        // Un fuoco già bloccato non va rifatto quando cambia, per esempio, il WB.
        XCTAssertNil(FocusMode.single.deviceModeToApply(current: .locked))
        XCTAssertNil(FocusMode.single.deviceModeToApply(current: .autoFocus))
        XCTAssertEqual(FocusMode.single.deviceModeToApply(current: .continuousAutoFocus), .autoFocus)
    }

    func testManualFocusIgnoresTap() {
        XCTAssertNil(FocusMode.manual.deviceModeOnTap)
        XCTAssertNil(FocusMode.manual.deviceModeToApply(current: .continuousAutoFocus))
    }
}
