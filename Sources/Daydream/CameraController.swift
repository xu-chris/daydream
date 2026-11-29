@preconcurrency import AVFoundation
import CoreImage

/// Keeps the latest camera frame around so Claude can be shown exactly what was on the desk
/// at the moment the user said "here".
final class CameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "daydream.camera")
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private let context = CIContext()

    static func devices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.deskViewCamera, .builtInWideAngleCamera, .continuityCamera, .external],
            mediaType: .video,
            position: .unspecified
        ).devices
    }

    /// Starts capturing. Returns the name of the camera in use, or nil if none could be opened.
    /// - Parameter deviceID: a specific camera's `uniqueID`; nil or unknown means choose automatically.
    func start(preferDeskView: Bool, deviceID: String? = nil) async -> String? {
        await withCheckedContinuation { continuation in
            queue.async { [self] in
                let devices = Self.devices()
                let desk = devices.first { $0.deviceType == .deskViewCamera }
                let regular = devices.first { $0.deviceType == .builtInWideAngleCamera } ?? devices.first { $0.deviceType != .deskViewCamera }
                let chosenByUser = devices.first { $0.uniqueID == deviceID }
                let candidates = ([chosenByUser] + (preferDeskView ? [desk, regular] : [regular, desk])).compactMap { $0 }

                session.beginConfiguration()
                session.inputs.forEach(session.removeInput)
                session.outputs.forEach(session.removeOutput)
                session.sessionPreset = .high

                var chosen: AVCaptureDevice?
                for device in candidates {
                    if let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) {
                        session.addInput(input)
                        chosen = device
                        break
                    }
                }
                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.setSampleBufferDelegate(self, queue: queue)
                if session.canAddOutput(output) { session.addOutput(output) }
                session.commitConfiguration()

                guard let chosen else {
                    continuation.resume(returning: nil)
                    return
                }
                session.startRunning()
                continuation.resume(returning: chosen.localizedName)
            }
        }
    }

    func stop() {
        queue.async { [self] in
            if session.isRunning { session.stopRunning() }
            lock.withLock { latest = nil }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = sampleBuffer.imageBuffer else { return }
        lock.withLock { latest = pixels }
    }

    /// Width over height of what the camera delivers, once a frame has arrived.
    var aspectRatio: CGFloat? {
        lock.withLock {
            guard let latest, CVPixelBufferGetHeight(latest) > 0 else { return nil }
            return CGFloat(CVPixelBufferGetWidth(latest)) / CGFloat(CVPixelBufferGetHeight(latest))
        }
    }

    /// A tiny brightness fingerprint of the current frame, for noticing that the view changed
    /// (a new sketch, a page turned) without comparing whole images.
    func signature() -> [UInt8]? {
        guard let pixels = lock.withLock({ latest }) else { return nil }
        CVPixelBufferLockBaseAddress(pixels, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixels, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixels) else { return nil }
        let width = CVPixelBufferGetWidth(pixels), height = CVPixelBufferGetHeight(pixels)
        let rowBytes = CVPixelBufferGetBytesPerRow(pixels)
        let grid = 12
        var result: [UInt8] = []
        result.reserveCapacity(grid * grid)
        for row in 0..<grid {
            for column in 0..<grid {
                let x = (column * 2 + 1) * width / (grid * 2)
                let y = (row * 2 + 1) * height / (grid * 2)
                let pixel = base.advanced(by: y * rowBytes + x * 4).assumingMemoryBound(to: UInt8.self)
                // BGRA → rough luminance
                result.append(UInt8((Int(pixel[0]) + Int(pixel[1]) * 2 + Int(pixel[2])) / 4))
            }
        }
        return result
    }

    /// The most recent frame as JPEG, scaled so its longest side is at most `maxDimension`.
    func snapshotJPEG(maxDimension: CGFloat = 1280) -> Data? {
        guard let pixels = lock.withLock({ latest }) else { return nil }
        var image = CIImage(cvPixelBuffer: pixels)
        let longest = max(image.extent.width, image.extent.height)
        if longest > maxDimension {
            let scale = maxDimension / longest
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        return context.jpegRepresentation(
            of: image,
            colorSpace: CGColorSpace(name: CGColorSpace.sRGB)!,
            options: [kCGImageDestinationLossyCompressionQuality as CIImageRepresentationOption: 0.8]
        )
    }
}
