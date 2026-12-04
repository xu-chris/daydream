import AppKit
import DaydreamCore

/// Notices when Daydream is run from somewhere it won't last (its disk image, Downloads) and
/// offers to move it into Applications.
@MainActor
enum Installer {
    static var location: InstallLocation {
        InstallLocation.of(bundlePath: Bundle.main.bundlePath, home: NSHomeDirectory())
    }

    /// Asked once per launch, until the user says not to ask again.
    static func offerIfNeeded() {
        let defaults = UserDefaults.standard
        guard location.shouldOfferInstalling, !defaults.bool(forKey: "staysWhereItIs") else { return }

        let alert = NSAlert()
        alert.icon = AppIcon.image
        alert.messageText = String(localized: "Move Daydream to your Applications folder?")
        alert.informativeText = location == .diskImage || location == .translocated
            ? String(localized: "Daydream is running from its disk image. It will stop working once the image is ejected, and the assistants you connect would lose it.")
            : String(localized: "Daydream is running from a place where it is easily moved or deleted, and the assistants you connect would lose it.")
        alert.addButton(withTitle: String(localized: "Move to Applications"))
        alert.addButton(withTitle: String(localized: "Not Now"))
        alert.addButton(withTitle: String(localized: "Don't Ask Again"))
        NSApp.activate()
        switch alert.runModal() {
        case .alertFirstButtonReturn:
            do {
                try moveAndRelaunch()
            } catch {
                let failure = NSAlert(error: error)
                failure.messageText = String(localized: "Daydream couldn't be moved")
                failure.informativeText = error.localizedDescription + "\n\n" + String(localized: "You can drag it into Applications yourself.")
                failure.runModal()
            }
        case .alertThirdButtonReturn:
            defaults.set(true, forKey: "staysWhereItIs")
        default:
            break
        }
    }

    /// Copies the app into Applications (the Mac's, or the user's own if that one can't be
    /// written to), starts the copy and quits this one.
    private static func moveAndRelaunch() throws {
        let manager = FileManager.default
        let source = Bundle.main.bundleURL
        var folder = URL(fileURLWithPath: "/Applications", isDirectory: true)
        if !manager.isWritableFile(atPath: folder.path) {
            folder = manager.homeDirectoryForCurrentUser.appendingPathComponent("Applications", isDirectory: true)
            try manager.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        let destination = folder.appendingPathComponent(source.lastPathComponent)
        if manager.fileExists(atPath: destination.path) {
            // An older copy goes to the Trash, where it can be found again, not out of existence.
            try manager.trashItem(at: destination, resultingItemURL: nil)
        }
        try manager.copyItem(at: source, to: destination)

        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: destination, configuration: configuration) { _, error in
            Task { @MainActor in
                if let error {
                    NSAlert(error: error).runModal()
                } else {
                    NSApp.terminate(nil)
                }
            }
        }
    }
}
