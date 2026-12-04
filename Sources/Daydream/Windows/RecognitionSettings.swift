import DaydreamCore
import SwiftUI

/// Who hears the user during a call: the recogniser built into macOS, or a model downloaded here
/// with one click. Nothing is downloaded unless the user asks, and a model that isn't there (any
/// more) leaves it to the one built into macOS.
struct RecognitionSection: View {
    @Bindable var settings: Settings
    let models: SpeechModelStore

    /// What the next call uses: the choice, if its model is here.
    private var inUse: Recognition {
        settings.recognition.model == nil || models.file(for: settings.recognition) != nil ? settings.recognition : .apple
    }

    var body: some View {
        Section {
            SettingRow(symbol: "apple.logo", title: "Built into macOS", detail: "Instant, and nothing to download.") {
                choice(.apple)
            }
            ModelRow(
                recognition: .nemotron, logo: .logoNvidia, title: .verbatim("Nemotron"),
                detail: "Hears you live. Better in English, a little weaker in German.",
                info: "Nemotron 3.5 by NVIDIA, downloaded once and run on this Mac. It hears you in place of the recogniser built into macOS: in tests it got far fewer words wrong in English, and a few more in German.",
                settings: settings, models: models, inUse: inUse == .nemotron
            )
            ModelRow(
                recognition: .whisper, logo: .logoOpenai, title: .verbatim("Whisper"),
                detail: "Reads each turn again before the chat gets it. The most accurate, a moment later.",
                info: "Whisper large-v3-turbo by OpenAI, downloaded once and run on this Mac. The recogniser built into macOS still hears you live, so pointing and the end of your turn are as quick as ever. Whisper then reads the whole turn again, in about half a second, and the chat gets its text.",
                settings: settings, models: models, inUse: inUse == .whisper
            )
        } header: {
            Text("Who hears you")
        } footer: {
            Text("Everything runs on this Mac: what you say never leaves it. A call that is already on keeps what it started with.")
        }
    }

    @ViewBuilder private func choice(_ recognition: Recognition) -> some View {
        if inUse == recognition {
            InUseMark()
        } else {
            Button("Use") { settings.recognition = recognition }
        }
    }
}

/// A model that can be downloaded: its download, then the choice to use it, and a way to delete it.
private struct ModelRow: View {
    let recognition: Recognition
    /// The maker's logo: NVIDIA's for Nemotron, OpenAI's for Whisper.
    let logo: ImageResource
    let title: LocalizedStringKey
    let detail: LocalizedStringKey
    let info: LocalizedStringKey
    @Bindable var settings: Settings
    let models: SpeechModelStore
    let inUse: Bool

    private var model: SpeechModel { recognition.model! }

    var body: some View {
        let state = models.state(of: model)
        SettingRow(symbol: "waveform", logo: logo, title: title, detail: failure(state).map { .verbatim($0) } ?? detail,
                   detailTint: failure(state) == nil ? nil : .red, info: info) {
            switch state {
            case .absent:
                Button("Download \(ByteCountFormatter.string(fromByteCount: model.bytes, countStyle: .file))") { download() }
            case .failed:
                Button("Try Again") { download() }
            case .downloading(let share):
                ProgressView(value: share).frame(width: 80)
                Text(share, format: .percent.precision(.fractionLength(0)))
                    .monospacedDigit().foregroundStyle(.secondary).frame(width: 36, alignment: .trailing)
                Button { models.cancel(model) } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Stop the download")
                .accessibilityLabel("Stop the download")
            case .verifying:
                ProgressView().controlSize(.small)
                Text("Checking…").foregroundStyle(.secondary)
            case .ready:
                if inUse {
                    InUseMark()
                } else {
                    Button("Use") { settings.recognition = recognition }
                }
                Button { delete() } label: {
                    Image(systemName: "trash").foregroundStyle(.secondary)
                }
                .buttonStyle(.borderless)
                .help("Delete the model")
                .accessibilityLabel("Delete the model")
            }
        }
    }

    private func failure(_ state: SpeechModelStore.State) -> String? {
        if case .failed(let message) = state { message } else { nil }
    }

    /// One click: it downloads, and is used as soon as it is here.
    private func download() {
        settings.recognition = recognition
        models.download(model)
    }

    private func delete() {
        if settings.recognition == recognition { settings.recognition = .apple }
        models.delete(model)
    }
}

/// The recogniser the next call uses.
private struct InUseMark: View {
    var body: some View {
        Label("In Use", systemImage: "checkmark")
            .foregroundStyle(.secondary)
    }
}
