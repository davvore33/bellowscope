import AVFoundation
import CoreImage
import Metal

/// Imprime la LUT nei fotogrammi prima di scriverli, con lo stesso filtro di anteprima e foto.
/// Solo SDR a 8 bit. Usato dalla coda del registratore.
final class VideoBurner {
    private let filter: CIFilter
    private let context: CIContext
    private var pool: CVPixelBufferPool?
    private var poolKey = ""

    /// I formati di ripresa in cui si può imprimere: solo 8 bit 4:2:0.
    static func canBurn(formatSubtype: OSType) -> Bool {
        formatSubtype == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            || formatSubtype == kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
    }

    init?(lut: LUT3D) {
        guard let filter = lut.makeFilter() else { return nil }
        self.filter = filter
        context = MTLCreateSystemDefaultDevice().map { CIContext(mtlDevice: $0, options: [.cacheIntermediates: false]) } ?? CIContext()
    }

    /// Il fotogramma con la LUT, stessi orari; `nil` se non si è potuto elaborare.
    func burn(_ sample: CMSampleBuffer) -> CMSampleBuffer? {
        guard let source = CMSampleBufferGetImageBuffer(sample) else { return nil }
        let image = CIImage(cvPixelBuffer: source)
        filter.setValue(image, forKey: kCIInputImageKey)
        guard let output = filter.outputImage, let target = buffer(like: source) else { return nil }
        // Stessa etichetta di colore dell'originale, e si scrive nello stesso spazio.
        CVBufferPropagateAttachments(source, target)
        let colorSpace = image.colorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)
        context.render(output, to: target, bounds: image.extent, colorSpace: colorSpace)

        var format: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: target, formatDescriptionOut: &format)
        var timing = CMSampleTimingInfo()
        guard let format, CMSampleBufferGetSampleTimingInfo(sample, at: 0, timingInfoOut: &timing) == noErr else { return nil }
        var burned: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: target, formatDescription: format,
                                                 sampleTiming: &timing, sampleBufferOut: &burned)
        return burned
    }

    /// Stesse dimensioni e gamma del sorgente, non compresso.
    private func buffer(like source: CVPixelBuffer) -> CVPixelBuffer? {
        let width = CVPixelBufferGetWidth(source)
        let height = CVPixelBufferGetHeight(source)
        let format: OSType
        switch CVPixelBufferGetPixelFormatType(source) {
        case kCVPixelFormatType_32BGRA: format = kCVPixelFormatType_32BGRA
        case kCVPixelFormatType_420YpCbCr8BiPlanarFullRange, kCVPixelFormatType_Lossless_420YpCbCr8BiPlanarFullRange:
            format = kCVPixelFormatType_420YpCbCr8BiPlanarFullRange
        default: format = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
        }
        let key = "\(width)x\(height)-\(format)"
        if key != poolKey {
            let attributes: [String: Any] = [
                kCVPixelBufferPixelFormatTypeKey as String: format,
                kCVPixelBufferWidthKey as String: width,
                kCVPixelBufferHeightKey as String: height,
                kCVPixelBufferIOSurfacePropertiesKey as String: [:] as [String: Any],
            ]
            pool = nil
            CVPixelBufferPoolCreate(nil, nil, attributes as CFDictionary, &pool)
            poolKey = key
        }
        guard let pool else { return nil }
        var buffer: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
        return buffer
    }
}
