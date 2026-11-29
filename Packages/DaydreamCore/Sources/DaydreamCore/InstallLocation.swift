/// Where the running copy of Daydream sits on disk.
///
/// An app run straight from its disk image, or from Downloads, works — until the image is
/// ejected or the download tidied away. And what other programs were told about it (the
/// connector entry in an assistant, the login item) points at a place that then no longer
/// exists. So Daydream wants to live in one of the two Applications folders, and says so.
public nonisolated enum InstallLocation: Equatable, Sendable {
    /// The Mac's Applications folder, shared by everyone using it.
    case applications
    /// The Applications folder in the user's own home folder.
    case userApplications
    /// Still on the disk image it was downloaded as.
    case diskImage
    /// Run by macOS from a hidden, read-only copy, because the downloaded app was opened
    /// without being moved first.
    case translocated
    /// A build folder: a developer running what they just built.
    case development
    case elsewhere

    /// - Parameters:
    ///   - bundlePath: the app bundle's path, e.g. `/Applications/Daydream.app`.
    ///   - home: the user's home folder.
    public static func of(bundlePath: String, home: String) -> InstallLocation {
        let path = bundlePath.hasSuffix("/") ? String(bundlePath.dropLast()) : bundlePath
        let home = home.hasSuffix("/") ? String(home.dropLast()) : home
        if path.contains("/AppTranslocation/") { return .translocated }
        if path.hasPrefix("/Applications/") { return .applications }
        if path.hasPrefix(home + "/Applications/") { return .userApplications }
        if path.hasPrefix("/Volumes/") { return .diskImage }
        let folders = path.split(separator: "/").dropLast()
        if folders.contains("DerivedData") || folders.contains(".build") || folders.last == "build" { return .development }
        return .elsewhere
    }

    public var isInstalled: Bool { self == .applications || self == .userApplications }

    /// Whether to offer moving the app into Applications: not when it is there already, and
    /// not to a developer running a build.
    public var shouldOfferInstalling: Bool { !isInstalled && self != .development }
}
