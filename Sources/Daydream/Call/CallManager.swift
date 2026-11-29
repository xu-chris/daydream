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
/// Two parts make up the "Claude" on the line. A fast streaming voice session (`VoiceBrain`)
/// does the talking, so replies start within about a second. The coding agent — which can
/// actually build things — follows along live over MCP: `listen` hands it what was just said and
/// shown, `tell` lets it speak through the voice. The call stays open while it works.
///
/// This class wires the hardware (microphone, speaker, camera) to the logic. The decisions —
/// when a turn is over, when the user is cutting in, how a reply splits into sentences — are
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
        /// Changes with every turn, so a slow screenshot can't land in the next one.
        var generation = 0
        /// Finished turns waiting to be sent to the voice.
        var completedTurns: [Turn] = []
        var lastSentSignature: [UInt8]?
        var userTurnsSent = 0
        var endedBy = "the user"
        var voiceRestarts = 0
        /// Waiting for the voice to start answering; if the user speaks again first, the reply is dropped.
        var awaitingReply = false
        var replyDropped = false
        var lastTurnCompletedAt = Date.distantPast
        /// The reply to the turn just handed over may be thought about at once, but not spoken
        /// before this moment: only then is it clear the user has really finished.
        var speakNotBefore = Date.distantPast
        /// The voice fell silent for a sound that might be the user; undecided since then.
        var cutInPausedAt: Date?
    }

    /// Enough of a running call to pick it up again after the app was restarted.
    private struct Resumable: Codable {
        var peer: String
        var briefing: String?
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

    private struct Reply {
        /// Everything the voice wrote, markers removed.
        var full = ""
        /// What was actually audible, if the user cut in.
        var heardOnly: String?
        /// The user kept talking before anything was spoken, so the reply was dropped.
        var dropped = false
        var wantsHangUp = false
        var failure: String?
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
    private(set) var userAudible = false
    /// How loud the voice is right now, 0…1.
    private(set) var voiceLevel: Float = 0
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
    @ObservationIgnored private let transcriber = LiveTranscriber()
    @ObservationIgnored private let chimes = Chimes()
    /// The voice of the call; which assistant speaks is settled when a call starts.
    @ObservationIgnored private var brain: any VoiceEngine = VoiceBrain()
    /// Rung whenever something a waiter might be waiting for has changed.
    @ObservationIgnored private let changed = Signal()

    // MARK: Call state

    /// The state of the current call; replaced wholesale when a call connects or ends.
    @ObservationIgnored private var talk = Conversation()
    /// The ticker and the conversation loop of the current call. Cancelling it stops both.
    @ObservationIgnored private var callTask: Task<Void, Never>?
    /// The greeting, already being written while the phone rings.
    @ObservationIgnored private var opening: AsyncStream<VoiceBrain.Event>?
    @ObservationIgnored private var briefing: String?
    /// Counts up with every call attempt; work started for an earlier one checks it and stops.
    @ObservationIgnored private var callID = 0
    /// Why the most recent call failed to connect, if it did.
    @ObservationIgnored private var lastFailure: String?
    @ObservationIgnored private var activity: NSObjectProtocol?
    @ObservationIgnored private var preparation: Task<(format: AVAudioFormat, input: AsyncStream<AnalyzerInput>.Continuation), Error>?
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
    @ObservationIgnored private var resumeContext: String?

    init(settings: Settings) {
        self.settings = settings
        voicesChanged()
    }

    private var language: CallLanguage { CallLanguage(storedValue: settings.language) }

    // MARK: - User actions (menu bar, notch)

    /// The user phones Claude — a particular chat, or (with nil) just the voice.
    /// The user wants a call. With one chat waiting it is called; otherwise the island asks whom.
    func startCall() {
        guard phase == .idle else { return }
        let chats = reachableChats
        switch CallChoice.when(chatsWaiting: chats.count) {
        case .direct: dial(chat: chats.first?.id)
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

    /// The answer: a chat, or nil for the voice alone.
    func choose(chat id: String?) {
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

    func dial(chat id: String? = nil) {
        guard phase == .idle else { return }
        callID += 1
        let chat = chats.first { $0.id == id }
        owner = chat?.id
        peerName = chat?.client ?? "Claude"
        lastFailure = nil
        phase = .dialing
        chimes.startRinging(.outgoingRing)
        warmUp()
        briefing = nil
        guard startBrain(briefing: nil, caller: nil) else { return }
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
    func ring(reason: String, briefing: String, from peer: String, session: String?) async -> ToolOutput {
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
        self.briefing = briefing.isEmpty ? reason : briefing
        guard startBrain(briefing: self.briefing, caller: peer) else {
            return ToolOutput(text: "The call couldn't be started: \(lastFailure ?? "unknown error")", isError: true)
        }

        _ = await changed.wait(timeout: 40) { self.callID != id || self.phase == .active || self.phase == .connecting }
        if case .ringing = phase, callID == id {
            // The caller giving up is still the end of a call: it gets the same closing sound.
            endCall(notice: "Missed call from \(peerName)")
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
        The user picked up; the voice is greeting them now. The call stays open — it is a working session, not a single question.
        Call `listen` now, and again after everything you do, for as long as the call lasts.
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
        // Let the rest of the thought (and the voice's short answer) arrive before handing it over.
        _ = await changed.wait(timeout: 1.2) { self.phase != .active || (!self.userTalking && !self.thinking) }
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
            if batch.contains(where: { $0.kind == .user }), agentActivity == nil { showActivity(.working) }
            if !images.isEmpty { text += "\n\nAttached: what the user pointed at ([☞n]), in order." }
            if cameraRunning, batch.contains(where: { $0.kind == .user }), images.count < 7,
               let frame = camera.snapshotJPEG(maxDimension: 1024) {
                images.append(frame)
                text += "\nLast image: what their camera shows right now."
            }
            text += """
            \n\nThe call is still open and the user is waiting for you to act. Do the work now; say anything they should \
            hear with `tell` (start with a short one if the work takes more than a few seconds); then call `listen` again.
            """
        }
        return ToolOutput(text: text, images: images)
    }

    /// The agent speaks: the voice passes this on at the next gap in the conversation.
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
        return ToolOutput(text: "The voice will say this at the next pause. Call `listen` to hear how they react.")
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
        preparation = Task { [weak self, transcriber] in
            try await transcriber.start(language: language) { text, isFinal in
                self?.heard(text, isFinal: isFinal)
            }
        }
    }

    /// Starts the voice session and has it write its first words right away, so that they are
    /// ready to be spoken the moment the call connects.
    private func startBrain(briefing: String?, caller: String?) -> Bool {
        do {
            // A voice left over from the last call must not keep running beside a different one.
            let engine = try VoiceEngines.make(calling: caller ?? chats.first { $0.id == owner }?.client, override: settings.voiceEngine)
            if engine.name != brain.name {
                brain.stop()
                brain = engine
            }
            // Calling the voice alone, it is whoever speaks; a chat keeps its own name.
            if owner == nil, caller == nil { peerName = brain.name }
            try brain.start(
                systemPrompt: VoicePrompt.system(language: language, briefing: briefing, caller: caller, name: caller ?? brain.name),
                folder: settings.callFolder
            )
            let first = resumeContext.map { VoicePrompt.resumeCue(conversation: $0) } ?? VoicePrompt.greetingCue
            resumeContext = nil
            opening = brain.send(text: first, images: [])
            return true
        } catch {
            lastFailure = error.localizedDescription
            endCall(notice: error.localizedDescription)
            return false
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
            let (format, input) = try await preparation.value
            guard callID == id, phase == .connecting else { return }
            // Two voice-processing engines can't hold the device at once.
            await audioStopping?.value
            guard callID == id, phase == .connecting else { return }
            // Right after a restart the audio device can still be settling from the previous
            // instance, and the first attempt fails to initialise. A moment later it works.
            var attempt = 0
            while true {
                do {
                    try await audio.start(analyzerFormat: format, input: input)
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
        // Thinking starts after a short pause; speaking waits until the pause has proved to be
        // the end (see `speakNotBefore`). People plan their answer while still listening.
        talk.turns.endOfTurnSilence = 0.35
        talk.turns.unfinishedSilence = 0.9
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
            show(notice: "Camera access is off for Daydream.")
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
        opening = nil
        resumeContext = nil
        brain.stop()
        chimes.stopRinging()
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
        let state = Resumable(peer: peerName, briefing: briefing, language: settings.language,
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
        briefing = state.briefing
        owner = state.owner
        if let owner {
            touch(owner, name: state.ownerName, client: state.peer)
            ownerAwaited = state.ownerName
        }
        lastFailure = nil
        lastListenAt = .now
        resumeContext = state.lines.isEmpty ? "(nothing had been said yet)" : state.lines.joined(separator: "\n")
        reconnecting = true
        Diagnostics.note("resuming a call interrupted \(Int(Date.now.timeIntervalSince(saved))) s ago")
        phase = .connecting
        warmUp()
        guard startBrain(briefing: state.briefing, caller: state.peer) else { return }
        Task { await connect() }
    }

    // MARK: - The conversation

    /// Reply, listen, reply, listen — until someone hangs up.
    private func converse(call id: Int) async {
        Diagnostics.note("conversation loop started")
        var reply = opening ?? brain.send(text: VoicePrompt.greetingCue, images: [])
        opening = nil
        /// What the agent asked to have said in the message being answered right now.
        var notesInFlight: [(text: String, at: Date)] = []

        while phase == .active, callID == id, !Task.isCancelled {
            let result = await speak(reply)
            guard phase == .active, callID == id, !Task.isCancelled else { return }

            if let failure = result.failure {
                // What the agent wanted said was not said: it goes back to the front of the queue
                // for the new session.
                agentNotes.insert(contentsOf: notesInFlight, at: 0)
                notesInFlight = []
                // The voice session died or went silent. The call is meant to stay up, so start
                // a fresh session with the conversation so far instead of hanging up.
                talk.voiceRestarts += 1
                Diagnostics.note("voice session failed (\(failure)); restart \(talk.voiceRestarts)")
                guard talk.voiceRestarts <= 3 else {
                    talk.endedBy = "an error"
                    endCall(notice: failure)
                    return
                }
                resumeContext = talk.transcript.recentLines(30).joined(separator: "\n")
                guard startBrain(briefing: briefing, caller: peerName) else { return }
                reply = opening ?? brain.send(text: "[You are back on the line.]", images: [])
                opening = nil
                continue
            }
            // A reply that was dropped or cut off never delivered what the agent wanted said:
            // those notes go back to the front of the queue.
            // A reply came through: the voice is healthy again, however often it failed before.
            talk.voiceRestarts = 0
            if result.dropped || result.heardOnly != nil, !notesInFlight.isEmpty {
                agentNotes.insert(contentsOf: notesInFlight, at: 0)
            }
            notesInFlight = []
            if let heardOnly = result.heardOnly {
                if !heardOnly.isEmpty { log(.voice, heardOnly + " — (interrupted)") }
            } else if !result.full.isEmpty, !result.dropped {
                log(.voice, result.full)
            }
            if result.wantsHangUp, result.heardOnly == nil, !result.dropped {
                talk.endedBy = brain.name
                endCall()
                return
            }

            _ = await changed.wait(timeout: 24 * 3600) {
                !self.talk.completedTurns.isEmpty || self.phase != .active || self.callID != id
                    // What the agent wants said waits for a gap: never over the user.
                    || (!self.agentNotes.isEmpty && !self.userTalking)
            }
            guard phase == .active, callID == id, !Task.isCancelled else { return }

            var (text, images) = collectTurns()
            if !agentNotes.isEmpty {
                notesInFlight = agentNotes
                agentNotes = []
                // The agent takes a while; by the time its note arrives the talk may have moved
                // on. The voice is told how old a note is, so it doesn't answer the past.
                let notes = notesInFlight.map { note -> String in
                    let age = Int(Date.now.timeIntervalSince(note.at))
                    return age < 20 ? note.text
                        : "\(note.text) (Written \(age) seconds ago. If the conversation has moved on since, mention it in half a sentence at most, or leave it out.)"
                }
                text = text.isEmpty
                    ? VoicePrompt.agentNotes(notes, userSpoke: false)
                    : text + "\n" + VoicePrompt.agentNotes(notes, userSpoke: true)
            } else if !agentIsListening, talk.userTurnsSent == 1 {
                text += "\n" + VoicePrompt.noAgentNote
            }
            if let heardOnly = result.heardOnly {
                text = VoicePrompt.cutInNote(heardOnly: heardOnly) + "\n" + text
            } else if result.dropped {
                text = VoicePrompt.droppedReplyNote + "\n" + text
            }
            reply = brain.send(text: text, images: images)
        }
    }

    /// Speaks a reply while it is still being written.
    private func speak(_ stream: AsyncStream<VoiceBrain.Event>) async -> Reply {
        var result = Reply()
        var parser = ReplyParser()
        var first = true
        talk.awaitingReply = true
        talk.replyDropped = false
        thinking = true

        let (sentences, feed) = AsyncStream<String>.makeStream()
        let fallback = settings.language
        async let outcome = audio.speak(sentences: sentences, fallbackLanguage: fallback)

        func voice(_ sentence: String) {
            guard !sentence.isEmpty, !talk.replyDropped else { return }
            if first {
                first = false
                claudeCaption = ""
                claudeSpeaking = true
                talk.awaitingReply = false
                thinking = false
            }
            claudeCaption += (claudeCaption.isEmpty ? "" : " ") + sentence
            result.full += (result.full.isEmpty ? "" : " ") + sentence
            feed.yield(sentence)
        }

        // A reply that hasn't begun after this long isn't coming.
        let startedWaiting = Date.now
        let watchdog = Task { [brain] in
            try? await Task.sleep(for: .seconds(10))
            if !Task.isCancelled { brain.giveUp("The voice didn't answer.") }
        }
        var gotFirst = false

        events: for await event in stream {
            if !gotFirst {
                gotFirst = true
                watchdog.cancel()
                Diagnostics.note("reply began after \(Int(Date.now.timeIntervalSince(startedWaiting) * 1000)) ms")
            }
            switch event {
            case .text(let delta):
                for sentence in parser.consume(delta) {
                    if first { await holdWhileUserIsAudible() }
                    voice(sentence)
                }
            case .done:
                break events
            case .failed(let message):
                result.failure = message
                break events
            }
        }
        if let rest = parser.finish() {
            if first { await holdWhileUserIsAudible() }
            voice(rest)
        }
        feed.finish()
        watchdog.cancel()
        result.wantsHangUp = parser.wantsHangUp

        if case .interrupted(let spoken) = await outcome { result.heardOnly = spoken }
        // Which voice actually spoke — the first thing to check when it "sounds different".
        if !first { Diagnostics.note("spoken with: \(Set(audio.lastRoutes).sorted().joined(separator: " | "))") }
        claudeSpeaking = false
        talk.awaitingReply = false
        thinking = false
        result.dropped = talk.replyDropped
        // A stray "mhm" while the voice was talking isn't a turn of its own.
        if !first, result.heardOnly == nil, !result.dropped,
           Deixis.wordCount(talk.turns.currentText) < 2, talk.pointings.isEmpty {
            abandonTurn()
        }
        return result
    }

    /// Before the first word of a reply: if the microphone hears the user right now, they are
    /// still talking and the recogniser just hasn't caught up. Wait a moment — if words follow,
    /// the reply is dropped (see `heard`) and the whole thought is answered instead.
    private func holdWhileUserIsAudible() async {
        let began = Date.now
        while phase == .active, !talk.replyDropped {
            let now = Date.now
            let lastVoice = talk.turns.lastVoiceAt
            let userIsAudible = lastVoice > talk.lastTurnCompletedAt
                && now.timeIntervalSince(lastVoice) < 0.4
                && now.timeIntervalSince(began) < 1.5
            // Still inside the pause that has to pass before the turn counts as finished.
            let tooEarly = now < talk.speakNotBefore
            guard userIsAudible || tooEarly else { return }
            try? await Task.sleep(for: .milliseconds(40))
        }
    }

    /// Everything the user said since the last reply, with what they showed.
    private func collectTurns() -> (text: String, images: [Data]) {
        let turns = talk.completedTurns
        talk.completedTurns = []

        var lines: [String] = []
        var legend: [String] = []
        var images: [Data] = []
        for turn in turns {
            var markers: [Int: Int] = [:]
            let firstImage = images.count
            for pointing in turn.pointings.sorted(by: { $0.occurrence < $1.occurrence }) {
                images.append(pointing.jpeg)
                if talk.images.count < 8 { talk.images.append(pointing.jpeg) }
                markers[pointing.occurrence] = images.count
                legend.append(VoicePrompt.pointingLegend(index: images.count, isScreen: pointing.source == .screen))
            }
            let annotated = Deixis.annotate(turn.text, markers: markers)
            lines.append(annotated)
            log(.user, annotated, images: Array(images[firstImage...]))
        }

        // A plain camera frame costs about a second of thinking time, so it is only sent when it
        // is likely to matter: on the first turn, when the view changed, or when they refer to it.
        if images.isEmpty, cameraRunning, !turns.isEmpty {
            let signature = camera.signature()
            let said = lines.joined(separator: " ").lowercased()
            let refersToIt = VoicePrompt.lookWords.contains { said.contains($0) }
            // A changed view alone is not a reason any more: hands move all the time, and every
            // image delays the answer by seconds. A changed view is only sent along when the
            // user has paused long enough for it not to cost the flow of the conversation.
            let changedAndUnhurried = Self.differs(signature, talk.lastSentSignature) && lines.joined().count < 25
            if talk.userTurnsSent == 0 || refersToIt || changedAndUnhurried,
               let frame = camera.snapshotJPEG(maxDimension: 640) {
                images.append(frame)
                talk.lastSentSignature = signature
                legend.append(VoicePrompt.cameraLegend)
            }
        }
        if !turns.isEmpty { talk.userTurnsSent += 1 }
        // Every image costs the voice about a second before it can answer. It gets the two
        // most recent; the agent following along still receives all of them.
        if images.count > 2 {
            let total = images.count
            images = Array(images.suffix(2))
            legend = ["[They pointed \(total) times. Attached are only the last two moments: image 1 is ☞\(total - 1), image 2 is ☞\(total).]"]
        }
        return ((lines + legend).joined(separator: "\n"), images)
    }

    private static func differs(_ a: [UInt8]?, _ b: [UInt8]?) -> Bool {
        guard let a, let b, a.count == b.count, !a.isEmpty else { return a != nil }
        let total = zip(a, b).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
        return total / a.count > 12
    }

    // MARK: - Hearing the user

    /// The recogniser's output, in-progress and final.
    private func heard(_ text: String, isFinal: Bool) {
        guard phase == .active else { return }
        // The voice's own words coming back through the microphone are not the user.
        if audio.isSpeaking, Deixis.isEcho(text, of: audio.spokenText) {
            talk.turns.discardEcho(isFinal: isFinal)
            return
        }

        for event in talk.turns.heard(text, isFinal: isFinal, now: .now) {
            switch event {
            case .userSpoke:
                // They went on talking before the voice had said anything: drop the reply that
                // is being written and wait for the whole thought instead.
                if talk.awaitingReply, !talk.replyDropped {
                    talk.replyDropped = true
                    brain.interrupt()
                }
            case .pointingWord(let occurrence):
                capturePointing(occurrence: occurrence)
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
            brain.interrupt()
        }
    }

    /// The user just said "here" / "da": freeze what they are showing.
    private func capturePointing(occurrence: Int) {
        let now = Date.now
        guard now.timeIntervalSince(talk.lastPointingAt) > 0.35, talk.pointings.count < 6 else { return }
        talk.lastPointingAt = now

        let mouse = NSEvent.mouseLocation
        let usingMouse = now.timeIntervalSince(lastMouseMove) < 4
        let canSeeScreen = settings.shareScreen && ScreenCapturer.hasPermission

        if canSeeScreen, usingMouse || !cameraRunning {
            PointerRing.show(at: mouse)
            let call = callID
            let generation = talk.generation
            Task {
                if let jpeg = await ScreenCapturer.capture(cursor: mouse, maxWidth: 1280),
                   call == callID, generation == talk.generation {
                    talk.pointings.append(Pointing(occurrence: occurrence, source: .screen, jpeg: jpeg))
                    captures += 1
                }
            }
        } else if cameraRunning, let jpeg = camera.snapshotJPEG(maxDimension: 896) {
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
        let level = audio.outputLevel()
        if level != voiceLevel { voiceLevel = level }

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
        if let paused = talk.cutInPausedAt, now.timeIntervalSince(paused) > 1.1 {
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

        let lastVoice = talk.turns.lastVoiceAt
        for event in talk.turns.tick(now: now) {
            switch event {
            case .requestFinalize:
                transcriber.finalizeNow()
            case .turnCompleted(let text, let forced):
                talk.completedTurns.append(Turn(text: text, pointings: talk.pointings))
                talk.lastTurnCompletedAt = now
                talk.speakNotBefore = lastVoice.addingTimeInterval(Deixis.looksFinished(text) ? 0.7 : 1.5)
                // The answer to an earlier turn has no place under this new one.
                claudeCaption = ""
                talk.pointings = []
                talk.generation += 1
                userTalking = false
                // Heard without looking: "got it, thinking" — once the pause has proved to be the
                // end of the turn, and only if the answer isn't already on its way out.
                let call = callID, generation = talk.generation, settled = talk.speakNotBefore
                Task {
                    let wait = settled.timeIntervalSinceNow
                    if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
                    if call == callID, phase == .active, generation == talk.generation, thinking, !userTalking, !talk.replyDropped {
                        if settings.cueSounds { chimes.play(.sent) }
                    }
                }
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
        talk.pointings = []
        talk.generation += 1
        // With the turn gone nothing will ever report it finished, so "the user is talking" has
        // to end here — while it stays set, what the agent wants said is held back.
        userTalking = false
        userCaption = ""
    }
}
