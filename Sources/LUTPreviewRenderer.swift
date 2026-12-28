import AVFoundation
import CoreImage
import Metal
import MetalKit
import SwiftUI

/// Cattura i fotogrammi dal proprio `AVCaptureVideoDataOutput` dedicato e applica la LUT attiva
/// (CIColorCube) producendo una `CIImage` filtrata, letta poi dal render loop Metal della view.
/// Attivo solo quando `isActive` è vero (una LUT selezionata): altrimenti l'anteprima normale
/// (AVCaptureVideoPreviewLayer) resta l'unica in funzione, più leggera e senza rischio.
final class LUTPreviewRenderer: NSObject {
    let output = AVCaptureVideoDataOutput()

    private let queue = DispatchQueue(label: "local.rangefinder.Rangefinder.lutPreview")
    private let lock = NSLock()
    private var latestImage: CIImage?
    private var filter: CIFilter?

    var isActive = false

    override init() {
        super.init()
        output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        output.alwaysDiscardsLateVideoFrames = true
        output.setSampleBufferDelegate(self, queue: queue)
    }

    func setLUT(_ lut: LUT3D?) {
        lock.lock()
        defer { lock.unlock() }
        guard let lut else {
            filter = nil
            return
        }
        let data = lut.rgbaData.withUnsafeBufferPointer { Data(buffer: $0) }
        let f = CIFilter(name: "CIColorCube")
        f?.setValue(lut.size, forKey: "inputCubeDimension")
        f?.setValue(data, forKey: "inputCubeData")
        filter = f
    }

    /// L'anteprima diretta mirror-a automaticamente la fotocamera anteriore; questo output
    /// separato no, va impostato esplicitamente per restare coerente con essa.
    func setMirrored(_ mirrored: Bool) {
        guard let connection = output.connection(with: .video) else { return }
        connection.automaticallyAdjustsVideoMirroring = false
        if connection.isVideoMirroringSupported {
            connection.isVideoMirrored = mirrored
        }
    }

    func consumeLatestImage() -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        return latestImage
    }
}

extension LUTPreviewRenderer: AVCaptureVideoDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard isActive, let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let image = CIImage(cvPixelBuffer: pixelBuffer)
        lock.lock()
        let activeFilter = filter
        lock.unlock()
        guard let activeFilter else { return }
        activeFilter.setValue(image, forKey: kCIInputImageKey)
        let result = activeFilter.outputImage
        lock.lock()
        latestImage = result
        lock.unlock()
    }
}

/// MTKView con render loop proprio (non guidato da setNeedsDisplay): ad ogni tick legge l'ultima
/// CIImage filtrata e la disegna in modalità aspect-fill, come fa AVCaptureVideoPreviewLayer.
final class LUTMetalView: MTKView, MTKViewDelegate {
    private let renderer: LUTPreviewRenderer
    private let ciContext: CIContext?
    private let metalCommandQueue: MTLCommandQueue?

    init(renderer: LUTPreviewRenderer) {
        self.renderer = renderer
        let mtlDevice = MTLCreateSystemDefaultDevice()
        self.metalCommandQueue = mtlDevice?.makeCommandQueue()
        self.ciContext = mtlDevice.map { CIContext(mtlDevice: $0) }
        super.init(frame: .zero, device: mtlDevice)
        delegate = self
        framebufferOnly = false
        isPaused = false
        enableSetNeedsDisplay = false
        preferredFramesPerSecond = 30
        isOpaque = true
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("init(coder:) not supported")
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {}

    func draw(in view: MTKView) {
        guard let image = renderer.consumeLatestImage(),
              let drawable = currentDrawable,
              let commandBuffer = metalCommandQueue?.makeCommandBuffer(),
              let ciContext else { return }

        let targetSize = drawableSize
        guard targetSize.width > 0, targetSize.height > 0, image.extent.width > 0, image.extent.height > 0 else { return }

        let scale = max(targetSize.width / image.extent.width, targetSize.height / image.extent.height)
        let scaled = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let originX = scaled.extent.minX + (scaled.extent.width - targetSize.width) / 2
        let originY = scaled.extent.minY + (scaled.extent.height - targetSize.height) / 2
        let cropped = scaled.cropped(to: CGRect(x: originX, y: originY, width: targetSize.width, height: targetSize.height))

        // `bounds` è nello spazio di coordinate dell'immagine, non del target: deve essere
        // l'extent reale del ritaglio (che non parte da zero), non un rettangolo a parte
        // altrimenti si campiona una zona vuota/sbagliata e il risultato appare tagliato.
        ciContext.render(
            cropped,
            to: drawable.texture,
            commandBuffer: commandBuffer,
            bounds: cropped.extent,
            colorSpace: CGColorSpaceCreateDeviceRGB()
        )
        commandBuffer.present(drawable)
        commandBuffer.commit()
    }
}

struct LUTPreviewView: UIViewRepresentable {
    let renderer: LUTPreviewRenderer

    func makeUIView(context: Context) -> LUTMetalView {
        LUTMetalView(renderer: renderer)
    }

    func updateUIView(_ uiView: LUTMetalView, context: Context) {}
}
