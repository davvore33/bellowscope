import CoreImage
import XCTest
@testable import Rangefinder

/// Una LUT .cube si aspetta in ingresso valori con gamma (sRGB/Rec.709), come in DaVinci Resolve,
/// non i valori lineari dello spazio di lavoro di Core Image.
final class LUTFilterTests: XCTestCase {
    /// LUT "negativo" 2×2×2: ogni canale diventa 1 - ingresso.
    private let invert: LUT3D = {
        var values: [Float] = []
        for b in 0..<2 {
            for g in 0..<2 {
                for r in 0..<2 {
                    values += [Float(1 - r), Float(1 - g), Float(1 - b), 1]
                }
            }
        }
        return LUT3D(title: "invert", size: 2, rgbaData: values)
    }()

    func testSavedPhotoAppliesLUTOnGammaEncodedValues() throws {
        let context = CIContext()
        let sRGB = try XCTUnwrap(CGColorSpace(name: CGColorSpace.sRGB))
        let gray = CIImage(color: CIColor(red: 0.25, green: 0.5, blue: 0.75, colorSpace: sRGB)!)
            .cropped(to: CGRect(x: 0, y: 0, width: 16, height: 16))
        let jpeg = try XCTUnwrap(context.jpegRepresentation(of: gray, colorSpace: sRGB))

        let output = PhotoProcessor.process(jpeg, lut: invert, target: nil, context: context)

        var pixel = [UInt8](repeating: 0, count: 4)
        let image = try XCTUnwrap(CIImage(data: output))
        context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: CGRect(x: 8, y: 8, width: 1, height: 1), format: .RGBA8, colorSpace: sRGB)
        XCTAssertEqual(Double(pixel[0]), 191, accuracy: 3)
        XCTAssertEqual(Double(pixel[1]), 127, accuracy: 3)
        XCTAssertEqual(Double(pixel[2]), 64, accuracy: 3)
    }
}
