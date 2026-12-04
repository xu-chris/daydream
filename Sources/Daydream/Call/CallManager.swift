import AppKit
@preconcurrency import AVFoundation
import DaydreamCore
import Observation
import Speech
import os

struct ToolOutput: Sendable {
    var text: String
    var images: [Data] = []
    var isError = false
}

/// The call itself: ringing, the live conversation, what the user says and points at.
///
/// The one who answers is the chat the user called, over MCP: `listen` hands it what was just
/// said and shown, and what it sends with `tell` is spoken word for word at the next pause. There
/// is no model of Daydream's own on the line. While the chat works, the island shows it at work.
///
/// This class wires the hardware (microphone, speaker, camera) to the logic. The decisions —
/// when a turn is over, when the user is cutting in, how a message splits into sentences — are
/// made by small value types in `DaydreamCore`, where they are tested.
@MainActor @Observable
final class CallManager {
    enum Phase: Equatable {
        case idle
        /// The user asked for a call and is being asked whom to call.
        case choosing
        /// The user is placing a call.
        case dialing
        /// An assistant is calling the user.
        case ringing(reason: String)
        case connecting
        case active
    }

    private struct Pointing {
        enum Source { case camera, screen }
        var occurrence: Int
        var source: Source
        var jpeg: Data
    }

    private struct Turn {
        var text: String
        var pointings: [Pointing]
    }

    /// Everything that belongs to one call. A new call starts from a fresh value, so nothing
    /// from the previous one can linger.
    private struct Conversation {
        var turns = TurnTaker()
        var gate = EchoGate()
        var transcript = CallTranscript()
        /// What the user pointed at, for the call's record.
        var images: [Data] = []
        /// Pointing captures of the turn being spoken right now.
        var pointings: [Pointing] = []
        var lastPointingAt = Date.distantPast
        /// Where the cursor has been lately (host seconds): "here" is recognised about a second
        /// after it was said, and the cursor may have moved on by then.
        var cursor = TimedRing<CGPoint>(span: 3)
        /// How many moments the user has pointed at so far; each gets its own number, [☞n].
        var pointed = 0
        /// Changes with every turn, so a slow screenshot can't land in the next one.
        var generation = 0
        /// The thinking sound is repeating (see `Chimes.startThinking`).
        var thinkingSound = false
        var endedBy = "the user"
        /// The voice fell silent for a sound that might be the user; undecided since then.
        var cutInPausedAt: Date?
        /// When the first word of the turn being spoken was said, on the recogniser's clock: where
        /// Whisper starts reading it again.
        var turnHeardFrom: Double?
        /// The turn last handed over, while Whisper is still reading it: the next one waits, so
        /// the chat gets them in order.
        var handingOver: Task<Void, Never>?
    }

    /// Enough of a running call to pick it up again after the app was restarted.
    private struct Resumable: Codable {
        var peer: String
        var language: String
        var lines: [String]
        var owner: String?
        var ownerName: String?
    }

    /// A chat (one MCP session of a coding agent) that can be called.
    struct Chat: Identifiable, Equatable {
        /// The MCP session id.
        let id: String
        /// What the chat says it is working on, e.g. "Daydream".
        var name: String
        /// Which assistant it is: "Claude", "Codex", …
        var client: String
        var lastSeen: Date
        /// How many `listen` calls of this chat are waiting right now.
        var waiting = 0

        var title: String { name.isEmpty ? client : "\(name) – \(client)" }
    }

    // MARK: Observable state

    private(set) var phase: Phase = .idle { didSet { changed.notify() } }
    private(set) var userCaption = ""
    /// True from the user's first word until their turn has been handed over.
    private(set) var userTalking = false { didSet { changed.notify() } }
    private(set) var claudeCaption = ""
    private(set) var claudeSpeaking = false
    /// The user's turn has been handed over and the reply hasn't started yet.
    private(set) var thinking = false { didSet { changed.notify() } }
    /// What the agent is busy with in the background, as it wants it shown.
    enum AgentActivity: String, CaseIterable {
        case working, thinking, searching, reading, building
    }

    /// Set while the agent has picked up what was said and is working on it; nil when it is
    /// simply listening.
    private(set) var agentActivity: AgentActivity?
    /// A few words on what it is doing ("Baue die App neu"), shown under the bubbles.
    private(set) var agentActivityLabel = ""
    var agentWorking: Bool { agentActivity != nil }
    /// The call is being picked back up after the app restarted (as opposed to a new call).
    private(set) var reconnecting = false
    private(set) var micLevel: Float = 0
    /// The microphone is picking up the user's voice at this moment — known well before the
    /// first word has been recognised.
    private(set) var userAudible = false { didSet { changed.notify() } }
    private(set) var notice: String?
    private(set) var startedAt: Date?
    private(set) var cameraName: String?
    /// Width over height of the live camera picture, so the preview can show all of it.
    private(set) var cameraAspect: CGFloat = 4.0 / 3.0
    /// Counts what the user has pointed at; each step is a "got it" the interface can show.
    private(set) var captures = 0
    var muted = false { didSet { audio.feeder.setMuted(muted) } }

    var cameraRunning: Bool { cameraName != nil }
    /// Shown on the island: who asked for the call ("Claude", "Codex", …).
    private(set) var peerName = "Claude"
    /// Who is calling, as the island names them: the chat's own name when it gave one
    /// ("Daydream site"), otherwise the assistant ("Claude").
    var callerName: String {
        let name = chats.first { $0.id == owner }?.name ?? ""
        return name.isEmpty ? peerName : name
    }
    /// The voice's four bands right now, 0…1 each, for the level bars — read on every frame
    /// they draw while it speaks, straight from what is playing.
    func voiceBands() -> SIMD4<Float> { audio.outputBands() }
    /// Every chat that has listened for calls recently.
    private(set) var chats: [Chat] = []

    /// Chats that would notice a call right now: waiting in `listen`, or only just busy.
    var reachableChats: [Chat] {
        chats.filter { $0.waiting > 0 || Date.now.timeIntervalSince($0.lastSeen) < 60 }
            .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    // MARK: Collaborators

    let settings: Settings
    let camera = CameraController()
    @ObservationIgnored private let audio = AudioPipeline()
    @ObservationIgnored private let models = SpeechModelStore.shared
    /// Apple's recogniser: the one built into macOS, and what every call falls back to.
    @ObservationIgnored private let apple: LiveTranscriber
    /// Nemotron, when it is chosen in settings and downloaded; kept between calls, as its model is.
    @ObservationIgnored private var nemotron: NemotronRecogniser?
    /// Whisper reading each turn again, when it is chosen in settings and downloaded.
    @ObservationIgnored private var whisper: WhisperRereader?
    /// Who hears the user in the current call.
    @ObservationIgnored private var transcriber: any Recogniser
    @ObservationIgnored private let chimes = Chimes()
    /// Rung whenever something a waiter might be waiting for has changed.
    @ObservationIgnored private let changed = Signal()

    // MARK: Call state

    /// The state of the current call; replaced wholesale when a call connects or ends.
    @ObservationIgnored private var talk = Conversation()
    /// The ticker and the conversation loop of the current call. Cancelling it stops both.
    @ObservationIgnored private var callTask: Task<Void, Never>?
    /// Counts up with every call attempt; work started for an earlier one checks it and stops.
    @ObservationIgnored private var callID = 0
    /// Why the most recent call failed to connect, if it did.
    @ObservationIgnored private var lastFailure: String?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var preparation: Task<(format: AVAudioFormat, feed: RecogniserFeed), Error>?
    @ObservationIgnored private var noticeTask: Task<Void, Never>?
    @ObservationIgnored private var choosingTimeout: Task<Void, Never>?
    /// The previous call's audio still winding down; a new call waits for it.
    @ObservationIgnored private var audioStopping: Task<Void, Never>?
    @ObservationIgnored private var lastMouse = CGPoint.zero
    @ObservationIgnored private var lastMouseMove = Date.distantPast

    // MARK: What outlives a call

    /// The live feeds agents follow with `listen`: one per chat, plus one (under "") for calls
    /// that belong to no particular chat and go to whoever listens first.
    @ObservationIgnored private var feeds: [String: LiveFeed<Data>] = [:]
    /// The chat the current call belongs to: the one the user chose, or the one that rang.
    @ObservationIgnored private var owner: String?
    /// After a restart: the name of the chat the resumed call belonged to, until that chat has
    /// shown up again. Its MCP session id may be a new one.
    @ObservationIgnored private var ownerAwaited: String?
    @ObservationIgnored private var lastListenAt = Date.distantPast
    /// What the agent wants said, waiting for a gap in the conversation.
    @ObservationIgnored private var agentNotes: [(text: String, at: Date)] = []
    /// The most recent finished call, for `last_call`.
    @ObservationIgnored private var lastCall: ToolOutput?
    @ObservationIgnored private var resumeSavedAt = Date.distantPast

    init(settings: Settings) {
        self.settings = settings
        let apple = LiveTranscriber()
        self.apple = apple
        transcriber = apple
        voicesChanged()
    }

    private var language: CallLanguage { CallLanguage(storedValue: settings.language) }

    // MARK: - User actions (menu bar, notch)

    /// The user wants a call. With one chat waiting it is called; otherwise the island asks whom.
    func startCall() {
        guard phase == .idle else { return }
        let chats = reachableChats
        switch CallChoice.when(chatsWaiting: chats.count) {
        case .direct: dial(chat: chats[0].id)
        case .ask: askWhomToCall()
        }
    }

    /// Shows the question in the island. It goes away by itself if it is left unanswered.
    func askWhomToCall() {
        guard phase == .idle else { return }
        phase = .choosing
        choosingTimeout?.cancel()
        choosingTimeout = Task { [weak self] in
            try? await Task.sleep(for: .seconds(30))
            if !Task.isCancelled { self?.cancelChoosing() }
        }
    }

    /// The answer: the chat to call.
    func choose(chat id: String) {
        guard phase == .choosing else { return }
        choosingTimeout?.cancel()
        phase = .idle
        dial(chat: id)
    }

    func cancelChoosing() {
        guard phase == .choosing else { return }
        choosingTimeout?.cancel()
        phase = .idle
    }

    /// Calls a chat that is waiting: it is the one who answers.
    func dial(chat id: String) {
        guard phase == .idle, let chat = chats.first(where: { $0.id == id }) else { return }
        callID += 1
        owner = chat.id
        peerName = chat.client
        lastFailure = nil
        phase = .dialing
        chimes.startRinging(.outgoingRing)
        warmUp()
        Task { await connect() }
    }

    func accept() {
        guard case .ringing = phase else { return }
        Task { await connect() }
    }

    func decline() {
        guard case .ringing = phase else { return }
        endCall()
    }

    func hangUp() {
        guard phase != .choosing else { return cancelChoosing() }
        guard phase != .idle else { return }
        talk.endedBy = "the user"
        endCall()
    }

    func toggleCamera() {
        settings.cameraEnabled.toggle()
        guard phase == .active else { return }
        if settings.cameraEnabled {
            Task { await startCamera() }
        } else {
            camera.stop()
            cameraName = nil
        }
    }

    /// Cameras the user can switch between: (uniqueID, name).
    var cameraChoices: [(id: String, name: String)] {
        CameraController.devices().map { ($0.uniqueID, $0.localizedName) }
    }

    /// Switches camera — immediately, if one is live. An empty id means "choose automatically".
    func selectCamera(_ id: String) {
        settings.cameraID = id
        guard phase == .active, settings.cameraEnabled else { return }
        Task { await startCamera() }
    }

    func toggleScreenSharing() {
        settings.shareScreen.toggle()
        if settings.shareScreen, !ScreenCapturer.hasPermission {
            ScreenCapturer.requestPermission()
        }
    }

    /// Applies the chosen voices; `preview` plays a sample when no call is running.
    func voicesChanged(preview language: String? = nil) {
        audio.preferredVoices = ["de": settings.voiceDE, "en": settings.voiceEN].filter { !$0.value.isEmpty }
        audio.useSystemVoice = settings.systemVoice
        if let language, phase == .idle { audio.preview(language: language) }
    }

    /// Says a line aloud while no call is running (the welcome's greeting).
    func say(_ line: String) {
        guard phase == .idle else { return }
        voicesChanged()
        audio.say(line, language: settings.language)
    }

    // MARK: - The agents' side (MCP tools)

    /// An agent asks for a call. Rings, and returns as soon as the user has picked up (or not).
    func ring(reason: String, from peer: String, session: String?) async -> ToolOutput {
        // Someone calling beats the question of whom to call.
        cancelChoosing()
        guard phase == .idle else {
            return phase == .active
                ? ToolOutput(text: "A call with the user is already in progress. Follow it with `listen`; speak with `tell`.")
                : ToolOutput(text: "The user's phone is already ringing or connecting. Try `listen` in a moment.", isError: true)
        }
        callID += 1
        let id = callID
        lastFailure = nil
        peerName = peer
        owner = session
        if let session { touch(session, name: nil, client: peer) }
        phase = .ringing(reason: reason)
        chimes.startRinging(.incomingRing)
        warmUp()

        _ = await changed.wait(timeout: 40) { self.callID != id || self.phase == .active || self.phase == .connecting }
        if case .ringing = phase, callID == id {
            // The caller giving up is still the end of a call: it gets the same closing sound.
            endCall(notice: String(localized: "Missed call from \(peerName)"))
            return ToolOutput(text: "The user didn't answer. Continue in text, or try again later.")
        }
        _ = await changed.wait(timeout: 20) { self.callID != id || self.phase == .active }
        if let failure = lastFailure {
            return ToolOutput(text: "The user accepted, but the call couldn't be connected: \(failure)", isError: true)
        }
        if phase == .connecting, callID == id {
            // Picked up, but not connected yet (the first call in a language downloads its speech model).
            return ToolOutput(text: "The user picked up; the call is still connecting. Call `listen` — it returns once the call is up.")
        }
        guard phase == .active, callID == id else {
            return ToolOutput(text: "The user declined the call. Continue in text.")
        }
        lastListenAt = .now
        return ToolOutput(text: """
        The user picked up. Greet them and say why you called, in a sentence or two with `tell`: it is spoken word for word. \
        The call stays open — it is a working session, not a single question. Call `listen` now, and again after \
        everything you do, for as long as the call lasts.
        """)
    }

    /// The agent's ear on the call: waits until the user has said or shown something new (or a
    /// call has started or ended) and returns it. Called in a loop for as long as the agent works.
    func listen(timeout: TimeInterval, session: String?, name: String?, client: String) async -> ToolOutput {
        lastListenAt = .now
        let key = session ?? ""
        // Asking for more means the agent has finished whatever it was doing.
        if owner == nil || owner == session { showActivity(nil) }
        if let session {
            touch(session, name: name, client: client, waiting: 1)
        }
        let woke = await changed.wait(timeout: timeout) {
            self.feeds[key]?.hasNews == true || self.feeds[""]?.hasNews == true
        }
        if let session { touch(session, name: nil, client: client, waiting: -1) }
        if Task.isCancelled { return ToolOutput(text: "Cancelled.") }
        lastListenAt = .now
        guard woke else {
            return ToolOutput(text: phase == .active
                ? "Nothing new on the call in the last \(Int(timeout)) s; it is still open. Call `listen` again."
                : "No call is in progress, and none started. Call `listen` again to keep waiting, or `call_user` to ring them.")
        }
        // If they are still talking, let the rest of the thought arrive before handing it over.
        _ = await changed.wait(timeout: 1.2) { self.phase != .active || !self.userTalking }
        // Given up on while waiting: what was said stays undelivered, for the next `listen`.
        if Task.isCancelled { return ToolOutput(text: "Cancelled.") }

        // What was meant for this chat, then what was meant for anyone.
        var batch = feeds[key]?.takeUndelivered() ?? []
        if !key.isEmpty { batch += feeds[""]?.takeUndelivered() ?? [] }
        var images: [Data] = []
        for entry in batch { images.append(contentsOf: entry.attachments.prefix(max(0, 6 - images.count))) }
        var text = LiveFeed<Data>.lines(for: batch).joined(separator: "\n")
        if phase == .active {
            // From here until it listens again, the agent is busy with what it was just given.
            if batch.contains(where: { $0.kind == .user }) {
                // The chat has what was said: the island stops waiting and shows it at work.
                thinking = false
                if agentActivity == nil { showActivity(.working) }
            }
            if !images.isEmpty { text += "\n\nAttached: what the user pointed at ([☞n]), in order." }
            if cameraRunning, batch.contains(where: { $0.kind == .user }), images.count < 7,
               let frame = camera.snapshotJPEG(maxDimension: 1024) {
                images.append(frame)
                text += "\nLast image: what their camera shows right now."
            }
            text += """
            \n\nThe call is still open and the user is waiting for you. Answer with `tell` now, before any other tool \
            call: it is spoken word for word, so one or two plain spoken sentences. If the work takes more than a few \
            seconds, that first `tell` says what you will do; then do it, and call `listen` again.
            """
        }
        return ToolOutput(text: text, images: images)
    }

    /// The chat speaks: its words are spoken as they are, at the next gap in the conversation.
    func tell(_ message: String, session: String?, client: String) -> ToolOutput {
        let message = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty else { return ToolOutput(text: "Nothing to say.", isError: true) }
        adoptReturningOwner(session, client: client)
        if let owner, let session, owner != session {
            let other = chats.first { $0.id == owner }?.title ?? "another chat"
            return ToolOutput(text: "The user is on a call with \(other), not with you. Wait with `listen` until they call this chat.", isError: true)
        }
        if let session { touch(session, name: nil, client: chats.first { $0.id == session }?.client ?? "Assistant") }
        // While the call is reconnecting after a restart, the note simply waits for it.
        guard phase == .active || phase == .connecting else {
            return ToolOutput(text: "No call is in progress, so nobody would hear it. Use `call_user` to ring them, or answer in text.", isError: true)
        }
        agentNotes.append((message, .now))
        changed.notify()
        return ToolOutput(text: "It will be spoken word for word at the next pause. Call `listen` to hear how they react.")
    }

    /// The agent says what it is doing right now; the island shows it until it listens again.
    func showActivity(named name: String, label: String, session: String?, client: String) -> ToolOutput {
        guard phase == .active else { return ToolOutput(text: "No call is in progress.", isError: true) }
        adoptReturningOwner(session, client: client)
        if let owner, let session, owner != session {
            return ToolOutput(text: "The user is on a call with another chat.", isError: true)
        }
        guard let activity = AgentActivity(rawValue: name) else {
            return ToolOutput(text: "Unknown activity. Use one of: \(AgentActivity.allCases.map(\.rawValue).joined(separator: ", ")).", isError: true)
        }
        showActivity(activity, label: label)
        return ToolOutput(text: "Shown on the island until you call `listen` again.")
    }

    private func showActivity(_ activity: AgentActivity?, label: String = "") {
        if agentActivity != activity { agentActivity = activity }
        let label = String(label.trimmingCharacters(in: .whitespacesAndNewlines).prefix(48))
        if agentActivityLabel != label { agentActivityLabel = label }
    }

    func lastCallOutput() -> ToolOutput {
        lastCall ?? ToolOutput(text: "There has been no call since Daydream was started.")
    }

    /// An agent asked for the live feed recently enough that it is evidently following along.
    private var agentIsListening: Bool {
        if let owner { return chats.contains { $0.id == owner && ($0.waiting > 0 || Date.now.timeIntervalSince($0.lastSeen) < 240) } }
        return Date.now.timeIntervalSince(lastListenAt) < 240
    }

    /// After Daydream restarts mid-call, the chat the call belongs to comes back under a new
    /// session id. `listen` recognises it by its name; `tell` and `show_activity` carry no name,
    /// so until it has listened again the same assistant speaking up is taken to be that chat —
    /// otherwise its first words after the restart ("I'm back, here is what I did") are refused.
    private func adoptReturningOwner(_ session: String?, client: String) {
        guard let session, let awaited = ownerAwaited, let old = owner, old != session,
              chats.first(where: { $0.id == old })?.client == client,
              !chats.contains(where: { $0.id == session }) else { return }
        if let pending = feeds.removeValue(forKey: old) { feeds[session] = pending }
        chats.removeAll { $0.id == old }
        chats.append(Chat(id: session, name: awaited, client: client, lastSeen: .now))
        owner = session
        ownerAwaited = nil
    }

    /// Notes that a chat is alive (and, with `waiting`, that one of its `listen` calls began or ended).
    private func touch(_ session: String, name: String?, client: String, waiting delta: Int = 0) {
        let name = name?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let index = chats.firstIndex(where: { $0.id == session }) {
            chats[index].lastSeen = .now
            chats[index].waiting = max(0, chats[index].waiting + delta)
            if let name, !name.isEmpty { chats[index].name = String(name.prefix(40)) }
        } else {
            chats.append(Chat(id: session, name: String((name ?? "").prefix(40)), client: client, lastSeen: .now, waiting: max(0, delta)))
            // The chat this call belongs to has reconnected under a new session id: the call,
            // and what it has not heard yet, move with it.
            if let awaited = ownerAwaited, let name, !name.isEmpty, name == awaited, let old = owner, old != session {
                if let pending = feeds.removeValue(forKey: old) { feeds[session] = pending }
                chats.removeAll { $0.id == old }
                owner = session
                ownerAwaited = nil
            }
        }
        if session == owner { ownerAwaited = nil }
        // Chats that went away long ago don't need remembering (the open call's chat always does).
        chats.removeAll { $0.waiting == 0 && $0.id != owner && Date.now.timeIntervalSince($0.lastSeen) > 1800 }
    }

    /// A careful look at what the camera shows right now (see `CloseLook`).
    func lookClosely(region: CGRect?, enhance: Bool) async -> ToolOutput {
        guard cameraRunning else {
            return ToolOutput(text: "The camera is off, so there is nothing to look at. Ask the user to turn it on.", isError: true)
        }
        let frames = await camera.burst(8)
        guard !frames.isEmpty else {
            return ToolOutput(text: "The camera isn't delivering a picture right now. Try again in a moment.", isError: true)
        }
        let result = await CloseLook.examine(frames, region: region, enhance: enhance)
        let size = "\(Int(result.nativeSize.width))×\(Int(result.nativeSize.height))"
        let layout = region == nil
            ? "First the whole view, then its four quarters (top left, top right, bottom left, bottom right), each enlarged."
            : "The part you asked for, enlarged."
        let text = result.text.isEmpty
            ? "The Mac's text recognition found no writing it could read."
            : "What the Mac's text recognition reads (handwriting is often misread; trust the pictures over it):\n" + result.text.joined(separator: "\n")
        return ToolOutput(text: "The camera's view at full size (\(size)), \(frames.count) frames averaged\(enhance ? " and cleaned up for reading" : ""). \(layout) If the page was moving the picture is smeared: look again.\n\n\(text)", images: result.images)
    }

    func status() -> ToolOutput {
        let state = switch phase {
        case .idle: "No call in progress."
        case .choosing: "The user is choosing whom to call."
        case .dialing: "The user is placing a call."
        case .ringing: "The user's phone is ringing."
        case .connecting: "A call is connecting."
        case .active: "A call is in progress."
        }
        return ToolOutput(text: """
        \(state)
        Camera: \(cameraRunning ? "on (\(cameraName ?? ""))" : settings.cameraEnabled ? "enabled, starts with the call" : "off")
        Screen sharing: \(settings.shareScreen ? (ScreenCapturer.hasPermission ? "on" : "on, but macOS permission is missing") : "off")
        Language: \(language == .german ? "German" : "English")
        Agent following the call: \(agentIsListening ? "yes" : "no")
        Call belongs to: \(owner.flatMap { id in chats.first { $0.id == id }?.title } ?? "no particular chat")
        """)
    }

    // MARK: - Connecting and ending

    /// Loads the speech model while the phone is still ringing, so picking up feels instant.
    private func warmUp() {
        guard preparation == nil else { return }
        let language = settings.language
        audio.warmUpVoice(language: language)
        let chosen = chooseRecogniser()
        transcriber = chosen
        let rereading = whisper != nil
        preparation = Task { [weak self, apple] in
            let onResult: @MainActor (String, [TimedRun], Bool) -> Void = { text, runs, isFinal in
                self?.heard(text, runs: runs, isFinal: isFinal)
            }
            let started: (format: AVAudioFormat, feed: RecogniserFeed)
            do {
                started = try await chosen.start(language: language, onResult: onResult)
            } catch where chosen !== apple {
                // A downloaded model that fails to load must not cost the call: Apple's takes over.
                Logger.daydream.error("Recogniser failed, using Apple's: \(String(describing: error), privacy: .public)")
                Diagnostics.note("downloaded recogniser failed to start; using Apple's")
                self?.transcriber = apple
                started = try await apple.start(language: language, onResult: onResult)
            }
            if rereading { started.feed.keepRecentAudio() }
            return started
        }
    }

    /// Who hears the user in the call about to start: what was chosen in settings, if its model
    /// is downloaded, and Apple's otherwise. A model no longer chosen gives its memory back.
    private func chooseRecogniser() -> any Recogniser {
        let recognition = settings.recognition
        let file = models.file(for: recognition)
        if recognition != .nemotron || file == nil { nemotron = nil }
        if recognition != .whisper || file == nil { whisper = nil }
        guard let file else { return apple }
        switch recognition {
        case .apple:
            return apple
        case .nemotron:
            let nemotron = nemotron ?? NemotronRecogniser(model: file)
            self.nemotron = nemotron
            Diagnostics.note("recogniser: Nemotron")
            return nemotron
        case .whisper:
            let whisper = whisper ?? WhisperRereader(model: file)
            whisper.prepare()
            self.whisper = whisper
            Diagnostics.note("recogniser: Apple's, re-read by Whisper")
            return apple
        }
    }

    private func connect() async {
        chimes.stopRinging()
        phase = .connecting
        let id = callID
        do {
            guard await AVCaptureDevice.requestAccess(for: .audio) else { throw CallError.microphoneDenied }
            // The user may have hung up while macOS asked for the microphone.
            guard callID == id, phase == .connecting else { return }
            warmUp()
            guard let preparation else { return }
            let (format, feed) = try await preparation.value
            guard callID == id, phase == .connecting else { return }
            // Two voice-processing engines can't hold the device at once.
            await audioStopping?.value
            guard callID == id, phase == .connecting else { return }
            // Right after a restart the audio device can still be settling from the previous
            // instance, and the first attempt fails to initialise. A moment later it works.
            var attempt = 0
            while true {
                do {
                    try await audio.start(analyzerFormat: format, input: feed)
                    break
                } catch {
                    attempt += 1
                    Diagnostics.note("audio start failed (attempt \(attempt)): \(error.localizedDescription)")
                    guard attempt < 4, callID == id, phase == .connecting else { throw error }
                    await audio.stop().value
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
            guard callID == id, phase == .connecting else {
                await audio.stop().value
                return
            }
            audio.feeder.setMuted(muted)
        } catch {
            guard callID == id else { return }
            lastFailure = error.localizedDescription
            Logger.daydream.error("Connect failed: \(error.localizedDescription, privacy: .public)")
            endCall(notice: error.localizedDescription)
            return
        }

        talk = Conversation()
        userCaption = ""
        userTalking = false
        claudeCaption = ""
        startedAt = .now
        reconnecting = false
        phase = .active
        Diagnostics.note("call active (peer \(peerName), language \(settings.language))")
        log(.status, "A call with the user is now in progress.")
        chimes.play(.connected)
        // A menu bar app is a prime candidate for App Nap and timer coalescing; a live call
        // must not be throttled, and the display should stay on while the user sketches.
        activity = ProcessInfo.processInfo.beginActivity(
            options: [.userInitiated, .latencyCritical, .idleDisplaySleepDisabled],
            reason: "Voice call"
        )

        // Everything that runs for the length of the call lives in one task: ending the call
        // cancels it, and both loops stop.
        callTask = Task { [weak self] in
            await withTaskGroup(of: Void.self) { group in
                group.addTask { await self?.runTicker() }
                group.addTask { await self?.converse(call: id) }
            }
        }
        if settings.cameraEnabled { await startCamera() }
    }

    private func runTicker() async {
        while !Task.isCancelled {
            tick()
            try? await Task.sleep(for: .milliseconds(80))
        }
    }

    private func startCamera() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            show(notice: String(localized: "Camera access is off for Daydream."))
            return
        }
        Diagnostics.note("camera starting")
        let name = await camera.start(preferDeskView: settings.preferDeskView, deviceID: settings.cameraID.isEmpty ? nil : settings.cameraID)
        Diagnostics.note("camera started: \(name == nil ? "none" : "ok")")
        if phase == .active, settings.cameraEnabled {
            cameraName = name
        } else {
            camera.stop()
        }
    }

    private func endCall(notice: String? = nil, silent: Bool = false) {
        let wasLive = phase != .idle
        let wasActive = phase == .active
        callID += 1
        callTask?.cancel()
        callTask = nil
        chimes.stopRinging()
        chimes.stopThinking()
        Diagnostics.note("call ended (was active: \(wasActive), by \(talk.endedBy), notice: \(notice ?? "-"))")
        // Stopping a capture session blocks for a moment, and the preview on screen waits for
        // it. Let the island fold away first, then stop — unless another call has begun.
        let endedCall = callID
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            if callID == endedCall, phase == .idle { camera.stop() }
        }
        if let activity {
            ProcessInfo.processInfo.endActivity(activity)
            self.activity = nil
        }
        if wasActive {
            recordCall()
            log(.status, "The call has ended (hung up by \(talk.endedBy)).")
        }
        try? FileManager.default.removeItem(at: Self.resumeFile)

        talk = Conversation()
        agentNotes = []
        showActivity(nil)
        owner = nil
        ownerAwaited = nil
        reconnecting = false
        cameraName = nil
        claudeSpeaking = false
        thinking = false
        userTalking = false
        micLevel = 0
        startedAt = nil
        phase = .idle
        if let notice { show(notice: notice) }

        let pending = preparation
        preparation = nil
        // Let go of the engine now, not whenever the task below gets to run: a call started in
        // between must not have its audio stopped by the previous call's teardown.
        // The closing sound belongs to the click, not to a moment later. It plays at once, and
        // the audio device is only given up when it has rung out (see `stop(releasingAfter:)`).
        let chime = wasLive && !silent
        if chime { chimes.play(.ended) }
        let audioStopped = audio.stop(releasingAfter: chime ? 1.6 : 0)
        audioStopping = audioStopped
        Task {
            await audioStopped.value
            _ = try? await pending?.value
            if preparation == nil { await transcriber.stop() }
        }
    }

    /// Turns the finished call into what agents receive, and keeps a copy on disk.
    private func recordCall() {
        let seconds = Int(Date.now.timeIntervalSince(startedAt ?? .now))
        let text = talk.transcript.report(durationSeconds: seconds, endedBy: talk.endedBy, imageCount: talk.images.count)
        lastCall = ToolOutput(text: text, images: talk.images)

        let folder = AppFolder.url.appendingPathComponent("Calls", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = Date.now.formatted(.iso8601.year().month().day().time(includingFractionalSeconds: false)).replacingOccurrences(of: ":", with: ".")
        try? text.write(to: folder.appendingPathComponent("\(name).md"), atomically: true, encoding: .utf8)
    }

    private func show(notice text: String) {
        notice = text
        noticeTask?.cancel()
        noticeTask = Task {
            try? await Task.sleep(for: .seconds(5))
            if !Task.isCancelled { notice = nil }
        }
    }

    /// Adds a line to the call's transcript and to the live feed agents follow.
    private func log(_ kind: LiveFeed<Data>.Kind, _ text: String, images: [Data] = []) {
        switch kind {
        case .user: talk.transcript.append(.user, text)
        case .voice: talk.transcript.append(.assistant, text)
        case .status: break
        }
        feeds[owner ?? "", default: LiveFeed()].append(kind, text, attachments: images)
        changed.notify()
    }

    // MARK: - Surviving a restart

    /// While building Daydream on a call, the agent restarts Daydream. The call is written down
    /// every couple of seconds so the relaunched app can pick it straight back up.
    private static var resumeFile: URL {
        AppFolder.url.appendingPathComponent("live-call.json")
    }

    private func saveForResume() {
        guard Date.now.timeIntervalSince(resumeSavedAt) > 2 else { return }
        resumeSavedAt = .now
        let state = Resumable(peer: peerName, language: settings.language,
                              lines: talk.transcript.recentLines(30), owner: owner,
                              ownerName: owner.flatMap { id in chats.first { $0.id == id }?.name })
        guard let data = try? JSONEncoder().encode(state) else { return }
        try? FileManager.default.createDirectory(at: Self.resumeFile.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: Self.resumeFile, options: .atomic)
    }

    /// Quitting Daydream ends the call for good; only a restart (a rebuild, a crash) picks it up again.
    func forgetCallOnQuit() {
        try? FileManager.default.removeItem(at: Self.resumeFile)
    }

    /// Called at launch: if a call was running seconds ago, reconnect without ringing.
    func resumeIfInterrupted() {
        let file = Self.resumeFile
        defer { try? FileManager.default.removeItem(at: file) }
        guard phase == .idle,
              let saved = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
              Date.now.timeIntervalSince(saved) < 25,
              let data = try? Data(contentsOf: file),
              let state = try? JSONDecoder().decode(Resumable.self, from: data) else { return }

        callID += 1
        peerName = state.peer
        owner = state.owner
        if let owner {
            touch(owner, name: state.ownerName, client: state.peer)
            ownerAwaited = state.ownerName
        }
        lastFailure = nil
        lastListenAt = .now
        reconnecting = true
        Diagnostics.note("resuming a call interrupted \(Int(Date.now.timeIntervalSince(saved))) s ago")
        phase = .connecting
        warmUp()
        Task { await connect() }
    }

    // MARK: - The conversation

    /// Speaks what the chat wants said, each time there is a gap, until someone hangs up. What
    /// the user says goes the other way by itself: each finished turn is handed over to the chat
    /// (`handOver`) the moment it ends.
    private func converse(call id: Int) async {
        Diagnostics.note("conversation loop started")
        while phase == .active, callID == id, !Task.isCancelled {
            _ = await changed.wait(timeout: 24 * 3600) {
                self.phase != .active || self.callID != id || self.gapForWords
            }
            guard phase == .active, callID == id, !Task.isCancelled else { return }
            if gapForWords { await speakNotes(call: id) }
        }
    }

    /// Something is waiting to be said, and the user isn't talking: it is never said over them.
    private var gapForWords: Bool {
        !agentNotes.isEmpty && !userTalking && !userAudible
    }

    /// Speaks everything the chat has asked to have said, word for word.
    private func speakNotes(call id: Int) async {
        let sentences = SpokenText.sentences(agentNotes.map(\.text).joined(separator: "\n"))
        agentNotes = []
        guard !sentences.isEmpty else { return }
        let said = sentences.joined(separator: " ")
        thinking = false
        claudeCaption = said
        claudeSpeaking = true
        LevelTrace.record("speaking", [1])
        let (stream, feed) = AsyncStream<String>.makeStream()
        for sentence in sentences { feed.yield(sentence) }
        feed.finish()
        let outcome = await audio.speak(sentences: stream, fallbackLanguage: settings.language)
        claudeSpeaking = false
        LevelTrace.record("speaking", [0])
        guard phase == .active, callID == id else { return }
        // Which voice actually spoke — the first thing to check when it "sounds different".
        Diagnostics.note("spoke the chat's words with: \(Set(audio.lastRoutes).sorted().joined(separator: " | "))")
        if case .interrupted(let spoken) = outcome {
            talk.transcript.append(.assistant, (spoken.isEmpty ? "…" : spoken) + " — (interrupted)")
            // The chat should know what didn't get through.
            log(.status, spoken.isEmpty
                ? "They cut in before any of your last message was spoken."
                : "They cut in; of your last message they heard only: “\(spoken)”")
        } else {
            talk.transcript.append(.assistant, said)
            // A stray "mhm" while it was being spoken isn't a turn of its own.
            if Deixis.wordCount(talk.turns.currentText) < 2, talk.pointings.isEmpty { abandonTurn() }
        }
    }

    /// A finished turn goes to the chat: what was said, with a numbered mark [☞n] where they
    /// said "here", and a picture of each of those moments.
    private func handOver(_ turn: Turn) {
        var markers: [Int: Int] = [:]
        var images: [Data] = []
        for pointing in turn.pointings.sorted(by: { $0.occurrence < $1.occurrence }) {
            talk.pointed += 1
            markers[pointing.occurrence] = talk.pointed
            images.append(pointing.jpeg)
            if talk.images.count < 8 { talk.images.append(pointing.jpeg) }
        }
        let heardFrom = talk.turnHeardFrom
        talk.turnHeardFrom = nil
        guard let whisper else {
            log(.user, Deixis.annotate(turn.text, markers: markers), images: images)
            return
        }

        // Whisper reads the turn again; what was heard live stands if it can't.
        let samples = audio.takeTurn(from: heardFrom)
        let language = settings.language
        let previous = talk.handingOver
        let call = callID
        talk.handingOver = Task {
            let started = HostClock.now
            let reread = await whisper.read(samples, language: language)
            await previous?.value
            guard call == callID else { return }
            let seconds = Double(samples.count) / MonoSamples.rate
            Diagnostics.note(reread == nil
                ? "Whisper had nothing for the turn; sending what was heard live"
                : "Whisper read \(String(format: "%.1f", seconds)) s of turn in \(Int((HostClock.now - started) * 1000)) ms")
            log(.user, Deixis.annotate(reread ?? turn.text, markers: markers), images: images)
        }
    }

    // MARK: - Hearing the user

    /// The recogniser's output, in-progress and final; `runs` is the same text with when each
    /// piece was heard.
    private func heard(_ text: String, runs: [TimedRun], isFinal: Bool) {
        guard phase == .active else { return }
        // The voice's own words coming back through the microphone are not the user.
        if audio.isSpeaking, Deixis.isEcho(text, of: audio.spokenText) {
            talk.turns.discardEcho(isFinal: isFinal)
            return
        }

        if talk.turnHeardFrom == nil,
           let first = runs.first(where: { !$0.text.allSatisfy(\.isWhitespace) })?.audio?.lowerBound {
            talk.turnHeardFrom = first
        }
        for event in talk.turns.heard(text, isFinal: isFinal, now: .now) {
            switch event {
            case .userSpoke:
                // Talking again: no longer waiting for an answer to what came before.
                thinking = false
            case .pointingWord(let occurrence):
                // The new pointing word is the last one in this result: the text grows at its end.
                let said = Deixis.lastPointingWord(in: runs).flatMap { audio.recordedAt(audio: $0.lowerBound) }
                capturePointing(occurrence: occurrence, saidAt: said)
            case .requestFinalize, .turnCompleted:
                break
            }
        }

        let current = talk.turns.currentText
        guard !Deixis.tokens(current).isEmpty else { return }
        userCaption = current
        userTalking = true

        if audio.isSpeaking, talk.gate.userCutIn, settings.allowInterrupt {
            // Words: it really is the user.
            talk.cutInPausedAt = nil
            audio.interrupt()
        }
    }

    /// The user said "here" / "da": freeze what they were showing when they said it.
    /// - Parameter saidAt: when the word was said (host seconds); nil when the recogniser gave
    ///   no time for it, and what is showing now is taken instead.
    private func capturePointing(occurrence: Int, saidAt: Double?) {
        let now = Date.now
        guard now.timeIntervalSince(talk.lastPointingAt) > 0.35, talk.pointings.count < 6 else { return }
        talk.lastPointingAt = now
        if let saidAt {
            Diagnostics.note("pointing word recognised \(Int((HostClock.now - saidAt) * 1000)) ms after it was said")
        } else {
            Diagnostics.note("pointing word recognised without a time; taking what shows now")
        }

        let current = NSEvent.mouseLocation
        let mouse = saidAt.flatMap { talk.cursor.nearest(to: $0) } ?? current
        let usingMouse = now.timeIntervalSince(lastMouseMove) < 4
        let canSeeScreen = settings.shareScreen && ScreenCapturer.hasPermission

        if canSeeScreen, usingMouse || !cameraRunning {
            PointerRing.show(at: mouse)
            // A screenshot can't be taken in the past: the picture is the screen as it is now,
            // circled where the cursor was when the word was said. A pointer that has moved
            // on since is left out of it, so that the circle alone marks the spot.
            let pointerStayed = hypot(current.x - mouse.x, current.y - mouse.y) < 8
            let call = callID
            let generation = talk.generation
            Task {
                if let jpeg = await ScreenCapturer.capture(cursor: mouse, showingCursor: pointerStayed, maxWidth: 1280),
                   call == callID, generation == talk.generation {
                    talk.pointings.append(Pointing(occurrence: occurrence, source: .screen, jpeg: jpeg))
                    captures += 1
                }
            }
        } else if cameraRunning, let jpeg = camera.snapshotJPEG(at: saidAt, maxDimension: 896) {
            talk.pointings.append(Pointing(occurrence: occurrence, source: .camera, jpeg: jpeg))
            // Their eyes are on the paper, so the confirmation has to be heard.
            captures += 1
            if settings.cueSounds { chimes.play(.captured) }
        }
    }

    /// Runs every 80 ms during a call: meters, the echo gate, and the end of the user's turn.
    private func tick() {
        guard phase == .active else { return }
        let now = Date.now
        micLevel = audio.feeder.level

        // A soft sound while the chat works on what it was given; it stops the moment either
        // side speaks.
        let chatAtWork = settings.cueSounds && (thinking || agentWorking)
            && !claudeSpeaking && !audio.isSpeaking && !userTalking
        if chatAtWork != talk.thinkingSound {
            talk.thinkingSound = chatAtWork
            if chatAtWork { chimes.startThinking() } else { chimes.stopThinking() }
            Diagnostics.note("working sound \(chatAtWork ? "on" : "off")")
        }

        // Keep the voice from hearing itself, while still letting the user cut in.
        let actions = talk.gate.tick(
            now: now, speaking: audio.isSpeaking, level: audio.feeder.rms,
            playbackStartedAt: audio.playbackStartedAt, speechEndedAt: audio.speechEndedAt,
            allowInterrupt: settings.allowInterrupt
        )
        for action in actions {
            switch action {
            case .closeGate:
                audio.feeder.closeGate()
            case .openGate(let replayingRecent):
                audio.feeder.openGate(replayingRecent: replayingRecent)
            case .userCutIn:
                // Fall silent the instant something is heard: that silence is the signal "I'm
                // listening". Whether it was the user or just a noise is decided by what follows.
                audio.pausePlayback()
                talk.cutInPausedAt = now
                talk.turns.noteVoice(now: now)
            }
        }

        // No words followed the sound: it was a door, a cup, a cough. Carry on speaking.
        if let paused = talk.cutInPausedAt, now.timeIntervalSince(paused) > transcriber.firstWordsWithin {
            talk.cutInPausedAt = nil
            if audio.isSpeaking, Deixis.tokens(talk.turns.currentText).isEmpty {
                Diagnostics.note("sound was not speech; resuming")
                audio.resumePlayback()
                // A fresh gate closes the microphone again and relearns the room.
                talk.gate = EchoGate()
            }
        }

        saveForResume()
        if cameraRunning, let aspect = camera.aspectRatio, abs(aspect - cameraAspect) > 0.01 { cameraAspect = aspect }

        let mouse = NSEvent.mouseLocation
        talk.cursor.append(mouse, at: HostClock.now)
        if mouse != lastMouse {
            lastMouse = mouse
            lastMouseMove = now
        }

        // The user's turn ends after a pause — but never while the voice is still talking.
        guard !audio.isSpeaking else {
            if userAudible { userAudible = false }
            return
        }
        talk.turns.observeMicrophone(rms: audio.feeder.rms, now: now)
        let audible = !muted && now.timeIntervalSince(talk.turns.lastVoiceAt) < 0.35
        if audible != userAudible { userAudible = audible }
        guard talk.turns.isMidTurn else { return }

        for event in talk.turns.tick(now: now) {
            switch event {
            case .requestFinalize:
                transcriber.finalizeNow()
            case .turnCompleted(let text, let forced):
                handOver(Turn(text: text, pointings: talk.pointings))
                // The answer to an earlier turn has no place under this new one.
                claudeCaption = ""
                talk.pointings = []
                talk.generation += 1
                userTalking = false
                thinking = true
                // Heard without looking: "got it" — the turn is over and on its way to the chat.
                if settings.cueSounds { chimes.play(.sent) }
                Diagnostics.note(forced ? "turn handed over (recogniser never committed)" : "turn handed over")
                changed.notify()
            case .userSpoke, .pointingWord:
                break
            }
        }
    }

    /// Forgets the turn in progress (it turned out not to be one).
    private func abandonTurn() {
        talk.turns.reset()
        talk.turnHeardFrom = nil
        talk.pointings = []
        talk.generation += 1
        // With the turn gone nothing will ever report it finished, so "the user is talking" has
        // to end here — while it stays set, what the agent wants said is held back.
        userTalking = false
        userCaption = ""
    }
}
