import AppKit
import ScreenCaptureKit

/// Screenshots of the display under the cursor, with the cursor position circled so Claude
/// can see what "here" refers to.
@MainActor
enum ScreenCapturer {
    static var hasPermission: Bool { CGPreflightScreenCaptureAccess() }

    @discardableResult
    static func requestPermission() -> Bool { CGRequestScreenCaptureAccess() }

    /// - Parameters:
    ///   - cursor: the spot to circle, in AppKit screen coordinates (origin bottom-left).
    ///   - showingCursor: whether the pointer itself is drawn; left out when it has moved away
    ///     from `cursor`, so that only the circle marks the spot.
    static func capture(cursor: CGPoint, showingCursor: Bool = true, maxWidth: CGFloat = 1568) async -> Data? {
        guard hasPermission,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true),
              let primaryHeight = NSScreen.screens.first?.frame.height else { return nil }

        // ScreenCaptureKit uses a top-left origin.
        let point = CGPoint(x: cursor.x, y: primaryHeight - cursor.y)
        guard let display = content.displays.first(where: { $0.frame.contains(point) }) ?? content.displays.first else { return nil }

        // Leave Daydream's own notch and ring windows out of the picture.
        let own = content.applications.filter { $0.bundleIdentifier == Bundle.main.bundleIdentifier }
        let filter = SCContentFilter(display: display, excludingApplications: own, exceptingWindows: [])

        let scale = min(2, maxWidth / display.frame.width)
        let configuration = SCStreamConfiguration()
        configuration.width = Int(display.frame.width * scale)
        configuration.height = Int(display.frame.height * scale)
        configuration.showsCursor = showingCursor

        guard let image = try? await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration) else { return nil }

        let local = CGPoint(x: (point.x - display.frame.minX) * scale, y: (point.y - display.frame.minY) * scale)
        return jpeg(image, ringAt: local)
    }

    private static func jpeg(_ image: CGImage, ringAt point: CGPoint) -> Data? {
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }

        let height = CGFloat(image.height)
        context.draw(image, in: CGRect(x: 0, y: 0, width: CGFloat(image.width), height: height))

        let radius: CGFloat = 26
        let ring = CGRect(x: point.x - radius, y: height - point.y - radius, width: radius * 2, height: radius * 2)
        context.setLineWidth(7)
        context.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
        context.strokeEllipse(in: ring)
        context.setLineWidth(4)
        context.setStrokeColor(CGColor(red: 0.95, green: 0.2, blue: 0.15, alpha: 1))
        context.strokeEllipse(in: ring)

        guard let marked = context.makeImage() else { return nil }
        return NSBitmapImageRep(cgImage: marked).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }
}
