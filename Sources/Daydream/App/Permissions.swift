@preconcurrency import AVFoundation
import AppKit
import ServiceManagement
import SwiftUI

/// What Daydream needs from macOS, and where each stands right now.
@MainActor @Observable
final class Permissions {
    enum State: Equatable {
        case granted, notAsked, denied
    }

    private(set) var microphone: State = .notAsked
    private(set) var camera: State = .notAsked
    private(set) var screen: State = .notAsked

    init() { refresh() }

    func refresh() {
        microphone = Self.state(of: AVCaptureDevice.authorizationStatus(for: .audio))
        camera = Self.state(of: AVCaptureDevice.authorizationStatus(for: .video))
        // macOS only says yes or no for screen recording; "no" may simply mean "never asked".
        screen = ScreenCapturer.hasPermission ? .granted : .notAsked
    }

    func askForMicrophone() async {
        if microphone == .denied { Self.openPrivacySettings("Privacy_Microphone") }
        else { _ = await AVCaptureDevice.requestAccess(for: .audio) }
        refresh()
    }

    func askForCamera() async {
        if camera == .denied { Self.openPrivacySettings("Privacy_Camera") }
        else { _ = await AVCaptureDevice.requestAccess(for: .video) }
        refresh()
    }

    func askForScreen() {
        // The first request shows the system's own prompt; after that only System Settings can change it.
        if !ScreenCapturer.requestPermission() { Self.openPrivacySettings("Privacy_ScreenCapture") }
        refresh()
    }

    private static func state(of status: AVAuthorizationStatus) -> State {
        switch status {
        case .authorized: .granted
        case .notDetermined: .notAsked
        default: .denied
        }
    }

    private static func openPrivacySettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
            NSWorkspace.shared.open(url)
        }
    }
}

/// One permission with what it is for, its state, and the button that changes it.
struct PermissionRow: View {
    var symbol: String
    var title: LocalizedStringKey
    var purpose: LocalizedStringKey
    var state: Permissions.State
    var required = false
    var action: () -> Void

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(.secondary)
                .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title).font(.body.weight(.medium))
                    if !required {
                        Text("Optional").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Text(purpose).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            if state == .granted {
                Label("Allowed", systemImage: "checkmark.circle.fill")
                    .labelStyle(.iconOnly)
                    .font(.system(size: 18))
                    .foregroundStyle(.green)
                    .accessibilityLabel(Text("\(Text(title)) is allowed"))
            } else {
                Button(state == .denied ? "Open Settings…" : "Allow…", action: action)
            }
        }
        .padding(.vertical, 2)
    }
}

/// Starting Daydream when the Mac starts.
@MainActor
enum LaunchAtLogin {
    static var isEnabled: Bool { SMAppService.mainApp.status == .enabled }

    /// Returns what went wrong, if anything.
    @discardableResult
    static func set(_ enabled: Bool) -> String? {
        do {
            if enabled { try SMAppService.mainApp.register() } else { try SMAppService.mainApp.unregister() }
            return nil
        } catch {
            return error.localizedDescription
        }
    }
}
