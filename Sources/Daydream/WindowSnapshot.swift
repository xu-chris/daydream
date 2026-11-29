import AppKit

/// Pictures of Daydream's own windows, drawn from their contents (no screen recording). They
/// let an agent that is building the interface see what it built.
@MainActor
enum WindowSnapshot {
    static func jpeg(of window: NSWindow) -> Data? {
        // The frame view, so that the title bar and toolbar are part of the picture.
        guard let view = window.contentView?.superview ?? window.contentView,
              let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return nil }
        view.cacheDisplay(in: view.bounds, to: bitmap)
        return bitmap.representation(using: .jpeg, properties: [.compressionFactor: 0.85])
    }

    /// For finding out why a window was not found.
    static var inventory: String {
        NSApp.windows.map { "\($0.identifier?.rawValue ?? "-")|\($0.title)|visible:\($0.isVisible)|\(type(of: $0))" }.joined(separator: "; ")
    }

    /// The settings window, if it is open.
    static var settingsWindow: NSWindow? {
        NSApp.windows.first { $0.isVisible && ($0.identifier?.rawValue.contains("Settings") == true || $0.title.contains("Settings")
            || ["General", "Voice", "Camera & Screen", "Assistants", "About"].contains($0.title)) }
    }
}
