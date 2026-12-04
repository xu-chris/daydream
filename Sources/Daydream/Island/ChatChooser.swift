@preconcurrency import AVFoundation
import DaydreamCore
import SwiftUI

/// The question the island asks before a call: every chat that is waiting. With none waiting it
/// says how one gets there, instead of quietly calling nobody.
struct ChatChooser: View {
    let call: CallManager
    let model: NotchModel

    var body: some View {
        let chats = call.reachableChats
        let setup = model.clients
        let connected = setup.anyConnected
        VStack(alignment: .leading, spacing: 0) {
            IslandTitle(text: !chats.isEmpty ? "Who do you want to call?"
                        : connected ? "No chat is waiting for your call"
                        : "Connect an assistant first", size: .small)
                .padding(.bottom, 10)
                .padding(.leading, 4)

            if !chats.isEmpty {
                let rows = VStack(spacing: NotchModel.chooserRowSpacing) {
                    ForEach(chats) { chat in
                        ChooserRow(icon: .symbol("bubble.left.and.text.bubble.right.fill"),
                                   title: .verbatim(chat.name.isEmpty ? chat.client : chat.name),
                                   detail: chat.name.isEmpty ? "Waiting for your call" : .verbatim(chat.client)) { call.choose(chat: chat.id) }
                    }
                }
                if chats.count > CallChoice.visibleChats {
                    ScrollView { rows }
                        .scrollIndicators(.hidden)
                        .clipShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
                } else {
                    rows
                }
            } else if connected {
                hint("In the chat you want to talk to, say “wait for my call”. It then shows up here, and what you say on the call reaches it.")
                    .frame(height: NotchModel.chooserHintHeight, alignment: .top)
            } else {
                // Nothing can follow a call yet: offer what would, right where the call was asked for.
                hint("Daydream talks to the AI assistant you work with. Connect one, then tell a chat to wait for your call.")
                    .frame(height: 40, alignment: .top)
                VStack(spacing: NotchModel.chooserRowSpacing) {
                    ForEach(model.assistantsToConnect(for: call)) { client in
                        ChooserRow(icon: client.icon, title: .verbatim(client.name), detail: "On this Mac", trailing: .connect) {
                            call.cancelChoosing()
                            Task { await setup.act(on: client) }
                        }
                    }
                    ChooserRow(icon: .symbol("ellipsis.circle"), title: "All assistants", detail: "Open Daydream's settings", trailing: .symbol("chevron.right"), quiet: true) {
                        call.cancelChoosing()
                        AppModel.shared.settingsPage = 3
                        AppModel.shared.showSettings()
                    }
                }
            }

        }
        .onAppear { setup.refresh() }
    }

    private func hint(_ text: LocalizedStringKey) -> some View {
        IslandNote(text: text).padding(.horizontal, 4)
    }
}

struct ChooserRow: View {
    /// The chat's or the assistant's sign: a symbol, or an assistant's own logo.
    var icon: Icon
    var title: LocalizedStringKey
    var detail: LocalizedStringKey
    /// What the row does, shown at its end: place a call, connect an assistant, or open something.
    enum Trailing { case call, connect, symbol(String) }
    var trailing = Trailing.call
    /// The fallback choice sits back a little from the chats.
    var quiet = false
    var action: () -> Void

    private var accessibilityTitle: Text {
        switch trailing {
        case .call: Text("Call \(Text(title))")
        case .connect: Text("Connect \(Text(title))")
        case .symbol: Text(title)
        }
    }

    var body: some View {
        IslandButton(RoundedRectangle(cornerRadius: NotchModel.innerRadius, style: .continuous), action: action) {
            HStack(spacing: 10) {
                IconImage(icon: icon, size: 13, weight: .semibold)
                    .foregroundStyle(.white.opacity(quiet ? 0.7 : 1))
                    .frame(width: 24)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.system(size: 11)).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                }
                Spacer(minLength: 6)
                switch trailing {
                case .call:
                    Image(systemName: "phone.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 30, height: 22)
                        .background(Theme.accept.opacity(quiet ? 0.55 : 1), in: Capsule())
                case .connect:
                    Text("Connect")
                        .font(.system(size: 11, weight: .semibold))
                        .padding(.horizontal, 10)
                        .frame(height: 22)
                        .background(Theme.mine, in: Capsule())
                case .symbol(let name):
                    Image(systemName: name)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.6))
                        .frame(width: 30, height: 22)
                }
            }
            .padding(.horizontal, 10)
            .frame(height: NotchModel.tileHeight)
            .frame(maxWidth: .infinity)
            .background(Color.white.opacity(quiet ? 0.09 : 0.16), in: RoundedRectangle(cornerRadius: NotchModel.innerRadius, style: .continuous))
        }
        .accessibilityLabel(accessibilityTitle)
        .accessibilityHint(detail)
    }
}
