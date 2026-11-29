import AppKit

/// Daydream's mark in the menu bar: the four level bars of a call, as drawn on the app icon's paper.
/// A template, so the menu bar tints it; during a call it sits knocked out of a filled tile.
enum MenuBarIcon {
    static func image(onCall: Bool) -> NSImage {
        let image = NSImage(size: NSSize(width: 18, height: 18), flipped: false) { _ in
            draw(onCall: onCall)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = onCall ? "Daydream, on a call" : "Daydream"
        return image
    }

    private static func draw(onCall: Bool) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        NSColor.black.set()
        if onCall {
            NSBezierPath(roundedRect: NSRect(x: 0, y: 0, width: 18, height: 18), xRadius: 4.5, yRadius: 4.5).fill()
            context.setBlendMode(.destinationOut)
        }
        // On the tile the bars are a little smaller, to keep an even margin.
        let heights: [CGFloat] = onCall ? [4.5, 8, 11, 6.5] : [5.5, 10, 14, 8]
        let width: CGFloat = onCall ? 2 : 2.5
        let pitch: CGFloat = onCall ? 3.3 : 4.2
        for (index, height) in heights.enumerated() {
            let x = 9 + (CGFloat(index) - 1.5) * pitch - width / 2
            NSBezierPath(roundedRect: NSRect(x: x, y: 9 - height / 2, width: width, height: height),
                         xRadius: width / 2, yRadius: width / 2).fill()
        }
    }
}

/// The app's own icon, read from the icon file in the bundle. AppKit and the workspace hand out a
/// placeholder for this icon format from inside the running app, so alerts and the About page ask here.
@MainActor
enum AppIcon {
    static let image: NSImage = Bundle.main.url(forResource: "AppIcon", withExtension: "icns").flatMap(NSImage.init(contentsOf:))
        ?? NSImage(named: NSImage.applicationIconName) ?? NSImage()
}
