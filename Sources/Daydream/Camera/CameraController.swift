@preconcurrency import AVFoundation
import CoreImage
import DaydreamCore

/// Keeps the latest camera frame around so Claude can be shown exactly what was on the desk
/// at the moment the user said "here".
final class CameraController: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    let session = AVCaptureSession()

    private let queue = DispatchQueue(label: "daydream.camera")
    private let lock = NSLock()
    private var latest: CVPixelBuffer?
    private let context = CIContext()
    /// The last two seconds of frames, ten a second, scaled down to the size a pointing picture
    /// is sent at: "here" is recognised about a second after it was said, and by then the hand
    /// has often moved on. Copies, because the camera reuses its own buffers. Guarded by `lock`.
    private var recent = TimedRing<CGImage>(span: 2, spacing: 0.09)
    private static let recentSize: CGFloat = 896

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
            lock.withLock {
                latest = nil
                recent.removeAll()
            }
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard let pixels = sampleBuffer.imageBuffer else { return }
        lock.withLock { latest = pixels }

        let time = hostTime(of: sampleBuffer)
        if lock.withLock({ recent.wants(at: time) }), let frame = scaledCopy(of: pixels) {
            lock.withLock { recent.append(frame, at: time) }
        }

        guard lock.withLock({ collector != nil }) else { return }
        let image = CIImage(cvPixelBuffer: pixels)
        guard let copy = context.createCGImage(image, from: image.extent) else { return }
        let finished = lock.withLock { () -> Collector? in
            guard var running = collector else { return nil }
            running.frames.append(copy)
            if running.frames.count >= running.wanted {
                collector = nil
                return running
            }
            collector = running
            return nil
        }
        finished?.continuation.resume(returning: finished?.frames ?? [])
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

    /// The next few frames, each as a picture of its own (the camera reuses its buffers, so
    /// frames can't simply be held on to). Several frames of a still page can be averaged into
    /// one that is far less grainy than any single frame.
    func burst(_ count: Int) async -> [CGImage] {
        await withCheckedContinuation { continuation in
            let id = lock.withLock { () -> Int in
                // One burst at a time; a second request while one is running gets what is there.
                if let running = collector {
                    running.continuation.resume(returning: running.frames)
                }
                burstCount += 1
                collector = Collector(id: burstCount, wanted: count, continuation: continuation)
                return burstCount
            }
            // The camera may stop delivering (switched off, unplugged): don't wait for ever.
            queue.asyncAfter(deadline: .now() + 1.5) { [self] in
                let stalled = lock.withLock { () -> Collector? in
                    guard let running = collector, running.id == id else { return nil }
                    collector = nil
                    return running
                }
                stalled?.continuation.resume(returning: stalled?.frames ?? [])
            }
        }
    }

    private struct Collector {
        var id: Int
        var wanted: Int
        var frames: [CGImage] = []
        var continuation: CheckedContinuation<[CGImage], Never>
    }

    /// Guarded by `lock`.
    private var collector: Collector?
    /// Guarded by `lock`.
    private var burstCount = 0

    /// The frame taken closest to `time` (host seconds) within the last two seconds, as JPEG
    /// (those frames are kept at most 896 across); the most recent frame when there is no time
    /// or no such frame.
    func snapshotJPEG(at time: Double?, maxDimension: CGFloat) -> Data? {
        guard let time, let frame = lock.withLock({ recent.nearest(to: time) }) else {
            return snapshotJPEG(maxDimension: maxDimension)
        }
        return jpeg(CIImage(cgImage: frame), maxDimension: maxDimension)
    }

    /// The most recent frame as JPEG, scaled so its longest side is at most `maxDimension`.
    func snapshotJPEG(maxDimension: CGFloat = 1280) -> Data? {
        guard let pixels = lock.withLock({ latest }) else { return nil }
        return jpeg(CIImage(cvPixelBuffer: pixels), maxDimension: maxDimension)
    }

    private func jpeg(_ image: CIImage, maxDimension: CGFloat) -> Data? {
        var image = image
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

    /// When a frame was taken, in host seconds: the session stamps frames by its own clock.
    private func hostTime(of sampleBuffer: CMSampleBuffer) -> Double {
        let stamp = sampleBuffer.presentationTimeStamp
        guard stamp.isNumeric else { return HostClock.now }
        guard let clock = session.synchronizationClock else { return stamp.seconds }
        let host = CMSyncConvertTime(stamp, from: clock, to: CMClockGetHostTimeClock())
        return host.isNumeric ? host.seconds : HostClock.now
    }

    /// A copy of the frame at most `recentSize` across, rendered now (not when first drawn),
    /// so it no longer depends on the camera's buffer.
    private func scaledCopy(of pixels: CVPixelBuffer) -> CGImage? {
        var image = CIImage(cvPixelBuffer: pixels)
        let longest = max(image.extent.width, image.extent.height)
        if longest > Self.recentSize {
            let scale = Self.recentSize / longest
            image = image.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        }
        return context.createCGImage(image, from: image.extent, format: .RGBA8,
                                     colorSpace: CGColorSpace(name: CGColorSpace.sRGB), deferred: false)
    }
}
