import CoreImage
import ImageIO
import UniformTypeIdentifiers

/// Elaborazione della foto prima del salvataggio: LUT (opzionale) e conversione di spazio colore
/// (opzionale), ricodificando nello stesso contenitore (HEIC/JPEG). Se non c'è nulla da fare, o
/// qualcosa fallisce, restituisce i dati originali.
enum PhotoProcessor {
    static func process(_ data: Data, lut: LUT3D?, target: CGColorSpace?, context: CIContext) -> Data {
        guard lut != nil || target != nil, var image = CIImage(data: data) else { return data }
        let sourceSpace = image.colorSpace ?? CGColorSpaceCreateDeviceRGB()

        if let lut {
            guard let filter = lut.makeFilter() else { return data }
            filter.setValue(image, forKey: kCIInputImageKey)
            guard let output = filter.outputImage?.cropped(to: image.extent) else { return data }
            image = output.settingProperties(image.properties)
        }

        let colorSpace = target ?? sourceSpace
        let sourceType = CGImageSourceCreateWithData(data as CFData, nil).flatMap(CGImageSourceGetType) as String?
        if sourceType == UTType.heic.identifier,
           let heif = context.heifRepresentation(of: image, format: .RGBA8, colorSpace: colorSpace) {
            return heif
        }
        return context.jpegRepresentation(of: image, colorSpace: colorSpace) ?? data
    }
}

extension LUT3D {
    /// Filtro condiviso da anteprima live e foto salvata. Le LUT .cube vanno applicate sui valori
    /// con gamma sRGB: il semplice `CIColorCube` lavorerebbe nello spazio lineare di Core Image.
    func makeFilter() -> CIFilter? {
        guard let filter = CIFilter(name: "CIColorCubeWithColorSpace"),
              let sRGB = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        filter.setValue(size, forKey: "inputCubeDimension")
        filter.setValue(rgbaData.withUnsafeBufferPointer { Data(buffer: $0) }, forKey: "inputCubeData")
        filter.setValue(sRGB, forKey: "inputColorSpace")
        return filter
    }
}
