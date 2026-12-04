import AppKit
import SwiftUI

/// The parts every settings pane is built from, so that each row reads the same way: a symbol,
/// the setting's name with one short line underneath, and its control on the right. Anything
/// longer than that line waits behind an ⓘ.

/// The top of a pane: its name, large and centred, and one sentence on what it is for.
struct PaneHeader: View {
    var title: LocalizedStringKey
    var summary: LocalizedStringKey

    var body: some View {
        // A section's header, not its content: content gets a card behind it, a header doesn't.
        Section {
            EmptyView()
        } header: {
            VStack(spacing: 6) {
                Text(title).font(.system(size: 22, weight: .bold)).foregroundStyle(.primary)
                Text(summary)
                    .font(.system(size: 13, weight: .regular))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 24)
            // Clear of a heading on the section that follows.
            .padding(.bottom, 10)
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isHeader)
        }
    }
}

/// A setting's name, its symbol in front, and a short line underneath saying what it does.
struct SettingLabel: View {
    var symbol: String
    /// A maker's logo in place of the symbol, for a setting that is that maker's thing.
    var logo: ImageResource?
    var title: LocalizedStringKey
    var detail: LocalizedStringKey?
    /// For a line that warns rather than explains.
    var detailTint: Color?

    var body: some View {
        // The symbol sits on the name's line, not in the middle of name and explanation.
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Group {
                if let logo {
                    IconImage(icon: .logo(logo), size: 14)
                        // A picture has no baseline: its middle goes level with the middle of the
                        // capitals, where a symbol's sits.
                        .alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4.5 }
                } else {
                    Image(systemName: symbol)
                        .font(.system(size: 14))
                        .accessibilityHidden(true)
                }
            }
            .foregroundStyle(.secondary)
            // As wide as the symbols of the assistant and permission rows, so all line up.
            .frame(width: 26)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                if let detail {
                    Text(detail)
                        .font(.callout)
                        .foregroundStyle(detailTint.map(AnyShapeStyle.init) ?? AnyShapeStyle(.secondary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}

/// One setting: its label on the left, its control on the right, and the ⓘ after it when there
/// is more to say.
struct SettingRow<Control: View>: View {
    var symbol: String
    var logo: ImageResource?
    var title: LocalizedStringKey
    var detail: LocalizedStringKey?
    var detailTint: Color?
    var info: LocalizedStringKey?
    @ViewBuilder var control: Control

    var body: some View {
        LabeledContent {
            HStack(spacing: 8) {
                control
                if let info { InfoButton(text: info, topic: title) }
            }
        } label: {
            SettingLabel(symbol: symbol, logo: logo, title: title, detail: detail, detailTint: detailTint)
        }
    }
}

/// An on/off setting, as a row.
struct SettingToggle: View {
    var symbol: String
    var title: LocalizedStringKey
    var detail: LocalizedStringKey?
    var info: LocalizedStringKey?
    @Binding var isOn: Bool

    var body: some View {
        SettingRow(symbol: symbol, title: title, detail: detail, info: info) {
            Toggle(title, isOn: $isOn).labelsHidden().toggleStyle(.switch)
        }
    }
}

/// The longer story of a setting, on demand, so that its row can stay one short line.
struct InfoButton: View {
    var text: LocalizedStringKey
    var topic: LocalizedStringKey
    @State private var shown = false

    var body: some View {
        Button { shown.toggle() } label: {
            Image(systemName: "info.circle").foregroundStyle(.secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(Text("More about \(Text(topic))"))
        .popover(isPresented: $shown, arrowEdge: .bottom) {
            Text(text)
                .font(.callout)
                // The popover would otherwise take on the right-aligned column its button sits in.
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .frame(width: 260, alignment: .leading)
                .padding(14)
        }
    }
}

/// A row that opens something: its name, and a chevron on the right.
struct LinkRow: View {
    var title: LocalizedStringKey
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressDim())
    }
}

/// For buttons drawn without a bezel: they dim the moment they are pressed.
struct PressDim: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.55 : 1)
    }
}

extension LocalizedStringKey {
    /// Words shown as they are, in no catalog: a name, or what macOS or an assistant wrote.
    static func verbatim(_ text: String) -> LocalizedStringKey { "\(text)" }
}

/// The version Daydream is, as the bundle says.
enum AppVersion {
    static var short: String { Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "–" }

    /// With the build number: what a bug report needs.
    static var full: String {
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "–"
        return "\(short) (\(build))"
    }
}

/// Who made Daydream and where its things are: opened from the icon at the foot of the sidebar.
struct AboutSheet: View {
    let app: AppModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            Form {
                // A header, so that no card is drawn behind the icon (see `PaneHeader`).
                Section {
                    EmptyView()
                } header: {
                    VStack(spacing: 8) {
                        Image(nsImage: AppIcon.image)
                            .resizable()
                            .frame(width: 88, height: 88)
                            .accessibilityHidden(true)
                        HStack(alignment: .firstTextBaseline, spacing: 6) {
                            Text(verbatim: "Daydream").font(.system(size: 20, weight: .semibold)).foregroundStyle(.primary)
                            Text(AppVersion.short).font(.system(size: 20, weight: .regular)).foregroundStyle(.secondary)
                        }
                        Text("Talk it through with your AI assistant.")
                            .font(.system(size: 13, weight: .regular)).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.bottom, 6)
                }

                Section {
                    LabeledContent("Version") {
                        Text(AppVersion.full).monospacedDigit().textSelection(.enabled)
                    }
                    if app.updates.canCheck {
                        LinkRow(title: "Check for Updates") { app.updates.check() }
                    }
                }

                Section {
                    LinkRow(title: "Welcome Guide") {
                        dismiss()
                        app.showWelcome()
                    }
                    LinkRow(title: "Call Transcripts") { reveal("Calls") }
                    LinkRow(title: "Diagnostics Log") { reveal("daydream.log") }
                }

                Section("Privacy") {
                    Text("Speech is recognised on this Mac. What you say and show on a call goes only to the chat you called, and what it writes back is read out by your Mac. Transcripts are kept on this Mac.")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .formStyle(.grouped)

            Divider()
            HStack {
                Spacer()
                Button("Done") { dismiss() }.keyboardShortcut(.defaultAction)
            }
            .padding(14)
        }
        .frame(width: 400, height: 580)
    }

    private func reveal(_ name: String) {
        let folder = AppFolder.url
        let target = folder.appendingPathComponent(name)
        NSWorkspace.shared.activateFileViewerSelecting([FileManager.default.fileExists(atPath: target.path) ? target : folder])
    }
}
