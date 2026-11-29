import Sparkle

/// Keeps Daydream up to date.
///
/// Sparkle does the work it is trusted for across the Mac — fetching the list of versions,
/// checking each download's signature, replacing the app and starting it again. What Daydream
/// adds is manners: an update found in the background is not announced by a window that takes
/// the screen, but by a line in the island with one button. Only once that is clicked does
/// Sparkle's own sheet appear, with the release notes and the install.
@MainActor
final class Updates: NSObject, SPUUpdaterDelegate, SPUStandardUserDriverDelegate {
    /// The version waiting to be installed, as found by a background check.
    private(set) var available: String?
    /// Told when `available` changes, to show or clear the island's line.
    var changed: ((String?) -> Void)?

    private var controller: SPUStandardUpdaterController?

    /// Starts checking in the background (once a day, as Sparkle schedules it). Nothing happens
    /// in a build without a feed address — a developer's own build has none to update from.
    func start() {
        let info = Bundle.main.infoDictionary
        guard let feed = info?["SUFeedURL"] as? String, !feed.isEmpty,
              let key = info?["SUPublicEDKey"] as? String, !key.isEmpty else { return }
        controller = SPUStandardUpdaterController(startingUpdater: true, updaterDelegate: self, userDriverDelegate: self)
    }

    var canCheck: Bool { controller?.updater.canCheckForUpdates ?? false }

    /// The user asked: shows what there is, or that Daydream is up to date.
    func check() {
        controller?.checkForUpdates(nil)
    }

    /// Carries on with the update the island announced: Sparkle's sheet with notes and install.
    func install() {
        available = nil
        changed?(nil)
        controller?.checkForUpdates(nil)
    }

    // MARK: Gentle reminders — an update found in the background is Daydream's to announce.

    nonisolated var supportsGentleScheduledUpdateReminders: Bool { true }

    nonisolated func standardUserDriverShouldHandleShowingScheduledUpdate(_ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool) -> Bool {
        // Sparkle may show it itself only when Daydream was just opened and has the user's eye.
        immediateFocus
    }

    nonisolated func standardUserDriverWillHandleShowingUpdate(_ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState) {
        guard !handleShowingUpdate else { return }
        let version = update.displayVersionString
        Task { @MainActor in
            self.available = version
            self.changed?(version)
        }
    }

    nonisolated func standardUserDriverWillFinishUpdateSession() {
        Task { @MainActor in
            self.available = nil
            self.changed?(nil)
        }
    }
}
