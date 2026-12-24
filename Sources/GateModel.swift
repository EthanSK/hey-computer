import AppKit
import ApplicationServices
import AVFoundation
import Combine
import SwiftUI

// REGRESSION R7: whether an audio shortcut's last guard let its post proceed, and whether the
// operation was then cancelled. The guard can run off the main actor, so the record is locked.
// Found by Gemini 4 Neon; fixed by Claude Opus 5.5. — Claude Opus 5.5
final class ShortcutDispatchRecord: @unchecked Sendable {
    private let lock = NSLock()
    private var passed = false, wasCancelled = false
    func passGuard() { lock.lock(); passed = true; lock.unlock() }
    func cancel() { lock.lock(); wasCancelled = true; lock.unlock() }
    var guardPassed: Bool { lock.lock(); defer { lock.unlock() }; return passed }
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return wasCancelled }
}

#if DEBUG
// OI199 actual-owner witness: one constructor-validated execution mode may exercise only the
// speaker queue with its required injected selector. Every other action stays at the sink, and
// no armed or unarmed fixture can fall back to the native selector. Not a setting or global flag.
// Owning tests: CommandRegressionIntegrationTests.testSpeakerOwner*. — GPT-6.1 Sol

// Constructor-only, exact combined-Chat capability. These seven operations are mandatory; the
// factory below supplies traps for EVERY other NativeVoice port, never Transport.live/default
// input, clock, wait or process discovery. This is test configuration, not an app setting.
// Owning tests: testChatOwner*. Proposal by GPT-6.1 Sol.
struct CommandFixtureChatAudioPorts {
    let read: (TimeInterval) async -> VoiceCallAudioReading
    let recheck: (TimeInterval) -> VoiceCallAudioReading
    let post: (String, Int32, @escaping () throws -> Void) async throws -> Void
    let input: () -> [UInt32]
    let clock: () -> TimeInterval
    let wait: (TimeInterval) async throws -> Void
    let session: () -> DesktopSessionState
    let forbidden: (String) -> Never
    // Optional, nil by default: the mixed spoken-audio witness (8 December 2026 review fix) also
    // lets this owner take the two raw speaker-only toggles, so one task can be shown delivering a
    // directional mic step and a later-admitted speaker step in order. Only the speaker command is
    // accepted, at a fixture-only target; spoken mic can never reach it. — Claude Opus 5.5
    var rawSpeakers: ((String) throws -> Void)? = nil
    static let rawSpeakerTarget: Int32 = 55_002
    // Review r3 (F2/F3) witnesses, nil by default and used only with rawSpeakers. The preparation
    // hook runs where the live sender prepares bindings and events: after setAudio starts and
    // before its final permission check. It can hold (F2) or throw a definite pre-guard failure
    // (F3). — Claude Opus 5.5
    var rawSpeakerPreparation: (() async throws -> Void)? = nil
    // An inert manual End for the same witnesses: NativeVoice's direct End port reporting that no
    // call is present, so End's real cancel/replace path runs without any host End, snapshot or
    // wait. Nil keeps End forbidden. — Claude Opus 5.5
    var inertEnd: (() -> Void)? = nil
    var savedCall: (() -> VoicePeerReceipt)? = nil

    @MainActor func makeVoice() -> NativeVoice {
        var transport = NativeVoice.Transport(
            snapshot: { forbidden("chatOwner.snapshot") },
            send: { _, _ in forbidden("chatOwner.send") },
            activate: { _ in forbidden("chatOwner.activate") })
        if let inertEnd { transport.requestEnd = { inertEnd(); return nil } }
        else { transport.requestEnd = { forbidden("chatOwner.requestEnd") } }
        transport.retryEnd = { _ in forbidden("chatOwner.retryEnd") }
        transport.launch = { forbidden("chatOwner.launch") }
        transport.unmute = { _ in forbidden("chatOwner.unmute") }
        if rawSpeakers != nil { transport.audioTargetPID = { Self.rawSpeakerTarget } }
        else { transport.audioTargetPID = { forbidden("chatOwner.audioTargetPID") } }
        transport.prepareNewVoiceSpeed = { _, _ in forbidden("chatOwner.prepareNewVoiceSpeed") }
        transport.finishLaunchDefaults = { _, _ in forbidden("chatOwner.finishLaunchDefaults") }
        transport.prepareReuse = { _, _ in forbidden("chatOwner.prepareReuse") }
        transport.currentCall = { forbidden("chatOwner.currentCall") }
        transport.savedCallStatus = savedCall
        transport.startSession = session
        transport.now = clock
        transport.wait = wait
        transport.physicalInput = input
        transport.readCallAudio = read
        transport.recheckCallAudio = recheck
        if let rawSpeakers {
            transport.guardedShortcut = { [post, forbidden, rawSpeakerPreparation] command, pid, check in
                guard pid == Self.rawSpeakerTarget else { return try await post(command, pid, check) }
                guard command == VoiceBridge.outputMuteCommand else { forbidden("chatOwner.rawMicrophone") }
                try await rawSpeakerPreparation?()
                try check()
                try rawSpeakers(command)
            }
        } else {
            transport.guardedShortcut = post
        }
        return NativeVoice(transport: transport, diagnostics: nil)
    }
}

// Findings 7/8 owner witness (8 December 2026): fake Codex Voice calls for the REAL spoken End and
// Wake owners (GateModel → NativeVoice → VoiceBridge.revalidateEnd). Constructor-only test
// configuration, not an app setting. `snapshot` is the fake call as Codex's controls; `identity`
// is its thread:session:pid identity (live: VoiceCallMembership.identity and VoicePeerControl's
// currentCall). The End path runs the real revalidateEnd with these closures in place of AX, and
// mirrors the live same-call validator with `identity`. Effects (activation, End, unmute, Start)
// are the test's own logged fakes: none reaches a process, key, AX element or audio device. Every
// port runs off the main actor as in production, so a test may hold one. Owning tests:
// CommandRegressionIntegrationTests.testSpokenEnd* / testSpokenWake*. — Claude Opus 5.5
struct CommandFixtureVoiceCallPorts {
    let snapshot: @Sendable () -> VoiceSnapshot
    let identity: @Sendable () -> String?
    let activateForEnd: @Sendable () throws -> Void
    let sendEnd: @Sendable () throws -> Void
    // `beforePress` is the production check run after the End control is found and before the
    // press (VoiceBridge.pressEnd's contract); the fake must call it at that point. — Claude Opus 5.5
    let pressEnd: @Sendable (Int32, () throws -> Void) throws -> Void
    let unmute: @Sendable (Int32) throws -> Void
    let start: @Sendable () throws -> Void
    let clock: @Sendable () -> TimeInterval

    // The direct native End: VoiceBridge.requestActiveEnd's decision, with the fake call in place
    // of the AX tree and the saved-call ledger.
    static func directEnd(_ ports: CommandFixtureVoiceCallPorts, request: SpokenEndRequest?) throws -> Int32? {
        func evidence() -> VoiceBridge.EndEvidence {
            let state = ports.snapshot()
            return state.pid != nil && (state.microphone != nil || state.endControlAvailable) ? .active : .inactive
        }
        let pid = ports.snapshot().pid
        let initial = ports.identity()
        let sameCall: (() -> Bool)? = initial.map { expected in { ports.identity() == expected } }
        let sent = try VoiceBridge.revalidateEnd(initial: evidence(), activate: ports.activateForEnd, read: evidence,
            sameCall: sameCall, request: request, identity: ports.identity, send: { _ in try ports.sendEnd() })
        return sent ? pid : nil
    }

    @MainActor func makeVoice() -> NativeVoice {
        let ports = self
        var transport = NativeVoice.Transport(
            snapshot: { await Task.detached { ports.snapshot() }.value },
            send: { _, _ in try await Task.detached { try ports.start() }.value },
            activate: { _ in try ports.activateForEnd() })
        transport.requestEnd = { try await Task.detached { try Self.directEnd(ports, request: nil) }.value }
        transport.requestBoundEnd = { request in try await Task.detached { try Self.directEnd(ports, request: request) }.value }
        transport.retryEnd = { pid in try await Task.detached { try ports.pressEnd(pid, {}) }.value }
        // Finding 7 residual: the production retry guard, with this fixture's identity port standing
        // in for the End ledger. — Claude Opus 5.5
        transport.retryBoundEnd = { pid, request in
            try await Task.detached {
                try ports.pressEnd(pid, { try VoiceBridge.admitEndRetry(request, identity: ports.identity) })
            }.value
        }
        transport.launch = { try await Task.detached { try ports.start() }.value }
        transport.unmute = { pid in try await Task.detached { try ports.unmute(pid) }.value }
        transport.guardedShortcut = { _, _, check in
            try await Task.detached { try check(); try ports.start() }.value
        }
        transport.currentCall = {
            await Task.detached { () -> VoicePeerReceipt in
                guard let token = ports.identity(), let call = VoicePeerCall(token: token) else { return .init(status: .inactive) }
                return .init(status: .active, call: call)
            }.value
        }
        transport.startSession = { .interactive }
        transport.now = ports.clock
        transport.wait = { _ in await Task.yield() }
        transport.physicalInput = { [0, 0, 0, 0] }
        return NativeVoice(transport: transport, diagnostics: nil)
    }
}

enum CommandFixtureExecution {
    case sink
    // Findings 7/8: spoken End and Wake run their real owners on fake calls. — Claude Opus 5.5
    case voiceCallOwner(ports: CommandFixtureVoiceCallPorts)
    func ownsVoiceCall(_ action: String) -> Bool {
        guard case .voiceCallOwner = self else { return false }
        return action == PhraseSlot.sleepPhrase.rawValue || action == PhraseSlot.wakePhrase.rawValue
    }
    case chatAudioOwner(ports: CommandFixtureChatAudioPorts)
    // VoiceAudioPhraseIntegrationTests exercise the raw single-toggle shortcuts, which are now
    // only the two speaker-only actions (spoken mic is directional since 8 December 2026 and
    // belongs to the reading owner below). The sender is mandatory and never receives a real
    // Codex process. Found by GPT-6.1 Sol. Fixed by GPT-6.2 Astra. — GPT-6.2 Astra; Claude Opus 5.5
    case singleChannelOwner(post: (String) -> Void)
    // `transport` is the injected relay status/Stop port for the real Headset departure that now
    // runs before this final edge (review r2, 8 December 2026). Without one, any provider launch
    // is a counted refusal, never a real relayctl. — Claude Opus 5.5
    // `nativeRoute` (review r3, F2): when given, the final edge is the REAL CoreAudio router with
    // these injected fake devices instead of `select`, so owner tests reach its no-write "already
    // uses" path and its write count. A destination's own saved command is still refused there.
    case speakerOutputOwner(select: @Sendable (String, SpeakerDestinationCommand?, Double?) async -> SpeakerSwitchOutcome,
                            transport: SpeakerModeTransport? = nil, nativeRoute: SpeakerFixtureRouter? = nil)
    // Visible findings 4–6 (8 December 2026): Set volume and Switch input run their real owners,
    // writer and selector on these injected fake devices instead of the sink. — Claude Opus 5.5
    case deviceValueOwner(output: SystemOutputVolume.Hardware, input: SystemInputSwitch.Hardware)
    func ownsDeviceValue(_ action: String) -> Bool {
        guard case .deviceValueOwner = self else { return false }
        return action == PhraseSlot.outputVolumePhrase.rawValue || action == PhraseSlot.switchInputPhrase.rawValue
    }
    // Finding 9: spoken Spotify volume runs its real owners (GateModel, SpotifyVoiceVolume's
    // serial queue, SpotifyVolumeSession) on this injected fake player instead of the sink. The
    // fake never sends an Apple event. — Claude Opus 5.5
    case spotifyVolumeOwner(access: SpotifyVolumeSession.Access)
    // Only a constructor-armed model with the private fixture's inert DesktopCommands ports
    // can exercise the real spoken app queue. All other commands stay at the sink. — GPT-6.2 Astra
    case appOwner
    case agentFlowOwner(client: AgentFlowRecording)
    func ownsAgentFlow(_ action: String) -> Bool {
        guard case .agentFlowOwner = self else { return false }
        return action == PhraseSlot.agentFlowPhrase.rawValue || action == PhraseSlot.stopAgentFlowPhrase.rawValue || action == PhraseSlot.sendAgentFlowPhrase.rawValue
    }
    func ownsApp(_ action: String) -> Bool {
        guard case .appOwner = self else { return false }
        return action == "app"
    }
    // R6: spoken Show Voice runs its real owner (GateModel.repeatShowVoice and
    // ShowVoiceCommand.perform) on these injected fake ports: no call read, URL, focus or AX.
    // Owning tests: CommandRegressionIntegrationTests.testShowVoice*. — Claude Opus 5.5
    case showVoiceOwner(ports: ShowVoiceCommand.Ports)
    func ownsShowVoice(_ action: String) -> Bool {
        guard case .showVoiceOwner = self else { return false }
        return action == PhraseSlot.showVoicePhrase.rawValue
    }
    var fixtureShowVoicePorts: ShowVoiceCommand.Ports? {
        guard case .showVoiceOwner(let ports) = self else { return nil }
        return ports
    }
    func ownsSpotifyVolume(_ action: String) -> Bool {
        guard case .spotifyVolumeOwner = self else { return false }
        return action == PhraseSlot.spotifyVolumePhrase.rawValue
    }
    var fixtureSpotifyAccess: SpotifyVolumeSession.Access? {
        guard case .spotifyVolumeOwner(let access) = self else { return nil }
        return access
    }

    // The reading owner owns every directional phrase: Chat and spoken mic. — Claude Opus 5.5
    func ownsChatAudio(_ action: String) -> Bool {
        guard case .chatAudioOwner = self else { return false }
        return VoiceAudioPhrase(rawValue: action)?.direction != nil
    }
    func ownsVoiceAudio(_ action: String) -> Bool {
        switch self {
        case .singleChannelOwner: return VoiceAudioAction(rawValue: action)?.controlsSpeakers == true
        case .chatAudioOwner(let ports):
            return ownsChatAudio(action) || ((ports.rawSpeakers != nil || ports.savedCall != nil)
                && VoiceAudioAction(rawValue: action)?.controlsSpeakers == true)
        case .sink, .speakerOutputOwner, .deviceValueOwner, .voiceCallOwner, .spotifyVolumeOwner, .showVoiceOwner, .appOwner, .agentFlowOwner: return false
        }
    }
    @MainActor var fixtureVoice: NativeVoice? {
        switch self {
        case .sink, .speakerOutputOwner, .deviceValueOwner, .spotifyVolumeOwner, .showVoiceOwner, .appOwner, .agentFlowOwner: return nil
        case .voiceCallOwner(let ports): return ports.makeVoice()
        case .chatAudioOwner(let ports): return ports.makeVoice()
        case .singleChannelOwner(let post):
            let pid = getpid()
            let transport = NativeVoice.Transport(
                snapshot: { preconditionFailure("Single-channel shortcuts must not read a call") },
                send: { _, _ in preconditionFailure("Unguarded shortcut") },
                activate: { _ in preconditionFailure("Unexpected activation") },
                startSession: { .interactive },
                wait: { _ in preconditionFailure("Unexpected confirmation wait") },
                guardedShortcut: { command, target, check in
                    // Spoken mic is no longer owned here, but the manual/API raw mic toggle (performShortcut,
                    // Agent Control shortcut.*) still is, so its compatibility can be proven. — Claude Opus 5.5
                    precondition(target == pid && (command == VoiceBridge.muteCommand || command == VoiceBridge.outputMuteCommand))
                    try check()
                    post(command)
                }, audioTargetPID: { pid }, physicalInput: { preconditionFailure("Unexpected input read") })
            return NativeVoice(transport: transport, diagnostics: nil)
        }
    }
    func ownsSpeakerOutput(_ action: String) -> Bool {
        guard case .speakerOutputOwner = self else { return false }
        return action == HomeCommand.speakerOutput.id
    }
}

// Counts relay launches a speaker-owner fixture refused because it supplied no relay port. Read
// back on the main actor after the detached departure. — Claude Opus 5.5
final class SpeakerFixtureRefusals: @unchecked Sendable {
    private let lock = NSLock()
    private var refused = 0
    func count() { lock.lock(); refused += 1; lock.unlock() }
    var value: Int { lock.lock(); defer { lock.unlock() }; return refused }
}

// The real NativeOutputRouting with a speaker-owner fixture's injected fake devices (review r3,
// F2). The hardware closures are the test's own fakes; this box only carries them to the detached
// selection. Nothing here reads or writes real CoreAudio. — Claude Opus 5.5
final class SpeakerFixtureRouter: @unchecked Sendable {
    let router: NativeOutputRouting
    init(_ hardware: NativeOutputRouting.Hardware) { router = NativeOutputRouting(hardware: hardware) }
}

// REGRESSION-ISOLATION: the no-live-capture, no-live-effect boundary of one command regression
// model (Tests/AgentControlIntegration/CommandRegressionIntegrationTests.swift). It is armed on
// that instance only, after its dispatch sink and before any frame, enable or phrase change, so
// other fixtures sharing the private profile keep their listener behaviour. Every capture start
// (phrase-update, route, dock, wake, stall and recovery restarts, turnOn, an already queued task)
// and every effect edge is refused and counted here instead of reaching the real listener, a
// key, a script, a route or a browser. Found by GPT-6.2 Astra; implemented by Claude Opus 5.5.
// — Claude Opus 5.5
final class CommandFixtureIsolation { // Main-actor use only, through its GateModel.
    fileprivate(set) var refusedCaptureStarts = 0
    fileprivate(set) var refusedEffects: [String] = []
    fileprivate(set) var refusedReads: [String] = []
    // R10: observers, shortcut preparation, permission requests and presentation routes refused by
    // this model since construction (each a default denial, never a production fallback).
    fileprivate(set) var refusedObservers: [String] = []
    // True only when GateModel.init installed this boundary on its first line from a validated
    // CommandFixtureConstruction (never for the post-construction armCommandFixtureIsolation()).
    fileprivate(set) var armedAtConstruction = false
    // R11 (Astra r10p1 native disposition): NotificationReplyCoordinator.shutdown() always ends with
    // showPresentation(nil). A nil dismissal is expected and inert only while commandFixtureTeardown()
    // is inside that shutdown; it is counted here, exactly, per teardown call. A nil at any other
    // time ("replyDismissal") and every non-nil presentation ("replyPresentation") stay refused
    // observers, so neither is ever silenced. — Claude Opus 5.5
    fileprivate(set) var teardownDismissals = 0
    fileprivate var tearingDown = false
    // R12 G1 (Gemini 4 Neon, confirmed by GPT-6.2 Astra): two probes the earlier counters could not
    // see. voiceAudioTaskLaunches counts every creation of the shared Voice audio task; with the
    // isolated sink owning each first dispatch it must stay 0, because a batch is only started for
    // a reservation that hands back a real transferable step. refusedShortcutLookups counts every
    // shortcut-setup refresh (VoiceBridge.shortcutSetupMessage, which enumerates running Codex apps
    // and reads the shortcut receipt); on an armed model it is refused before any host read, from
    // every caller, including a future one. Both are separate from synthetic dispatch.
    // — Claude Opus 5.5
    fileprivate(set) var voiceAudioTaskLaunches = 0
    fileprivate(set) var refusedShortcutLookups = 0
    fileprivate(set) var schedulerAdmissions: [(action: String, id: UUID)] = []
    fileprivate(set) var expiredAdmissions: [(action: String, target: String, id: UUID)] = []
    // OI194/OI199: each spoken root's start and the isolated sink, in the order they happened
    // ("start" or "sink"), and the matched cue control each start requested (nil = no owner).
    // Starts are recorded whether or not sound effects are on. — Claude Opus 5.5
    fileprivate(set) var lifecycle: [(event: String, action: String, root: UUID)] = []
    fileprivate(set) var startCues: [(action: String, cue: String?, root: UUID)] = []
    fileprivate(set) var speakerOwnerInvocations = 0
    // Final edges finished by the injected real router instead of the selector (review r3, F2).
    fileprivate(set) var speakerOwnerNativeRoutes = 0
    // Read-only witnesses at the actual owner: not injected results or another dispatch path.
    // The frozen intent is observed before setChatAudio; the actual returned outcome follows it.
    // Proposal by GPT-6.1 Sol.
    fileprivate(set) var chatAudioInvocations: [(root: UUID, action: String, intent: VoiceChatAudioIntent)] = []
    // Directional spoken mic → Spotify lease reports (only on a confirmed read). The fixture runs
    // with Spotify control off, so this records what runChatAudio handed over. — Claude Opus 5.5
    fileprivate(set) var spotifyMicrophoneReports: [Bool] = []
    fileprivate(set) var chatAudioOutcomes: [(root: UUID, outcome: VoiceChatAudioOutcome)] = []
}
#endif

// REGRESSION-ISOLATION R10 (Astra next-native-isolation and r10 reviews): owners that GateModel
// formerly built in stored-property initializers, which run before any initializer line, plus the
// direct live reads GateModel makes itself. Production passes nothing: every nil builds or reads
// exactly what the former default did, so Release behaviour is unchanged. A command regression
// fixture supplies all of them, non-observing and synthetic, before construction.
// Found by GPT-6.2 Astra; implemented by Claude Opus 5.5. — Claude Opus 5.5
struct GateModelOwners {
    var voiceCalls: VoiceCallMonitor?
    var dock: DockMonitor?
    var desktopSession: DesktopSessionMonitor?
    var notificationReplies: NotificationReplyCoordinator?
    var notificationHUD: NotificationReplyHUD?
    var receipts: SpokenCommandJournal?
    var desktopState: (() -> DesktopSessionState)?
    var codexApplicationPID: (() -> pid_t?)?
    var frontmostPID: (() -> pid_t?)?
    var accessibilityTrusted: (() -> Bool)?
    // Show Chat's physical-input snapshot, taken before its reservation (Astra r10 pre-reservation
    // finding); default CodexChatSpeed.physicalInputCounters. — Claude Opus 5.5
    var physicalInputCounters: (() -> [UInt32])?
    // Lazy in GateModel, but updatePhrases() inside init evaluates it (installed-app catalogue).
    var desktopCommands: DesktopCommands?
    // OI-178/OI-186: Chrome tab zoom through Agent Flow Bridge.
    var chromeTabZoom: ChromeTabZoom?
#if DEBUG
    // Set only by GateModel.commandFixture(_:construction:), the fixture's single entry point.
    fileprivate(set) var commandFixture: CommandFixtureConstruction?
    // Every owner and read above is mandatory for a command regression fixture.
    var missingCommandFixtureOwners: [String] {
        let supplied: [(name: String, present: Bool)] = [
            ("voiceCalls", voiceCalls != nil), ("dock", dock != nil), ("desktopSession", desktopSession != nil),
            ("notificationReplies", notificationReplies != nil), ("notificationHUD", notificationHUD != nil),
            ("receipts", receipts != nil), ("desktopState", desktopState != nil),
            ("codexApplicationPID", codexApplicationPID != nil), ("frontmostPID", frontmostPID != nil),
            ("accessibilityTrusted", accessibilityTrusted != nil), ("physicalInputCounters", physicalInputCounters != nil),
            ("desktopCommands", desktopCommands != nil), ("chromeTabZoom", chromeTabZoom != nil)]
        return supplied.filter { !$0.present }.map { $0.name }
    }
#endif
    init() {}
}

#if DEBUG
// REGRESSION-ISOLATION R10 (Astra r10 default-denial finding): the complete, mandatory dependency set
// of one command regression model. Every field is non-optional, so a forgotten fake is a compile
// error; GateModel.commandFixture(_:construction:) is the only way to attach a construction token,
// re-validates the profile against the real process environment first, and GateModel.init checks
// completeness again before any fallback could be evaluated. — Claude Opus 5.5
struct CommandFixtureDependencies {
    var voice: NativeVoice
    var speechModels: SpeechModelLibrary
    var videoBridge: VideoBridge
    var listeningAccess: GateModel.ListeningAccess   // Nested in GateModel (Astra r10 02:06 note).
    var spotifyVolumeAccess: SpotifyVolumeSession.Access
    var spotifyAuthorization: @Sendable () throws -> Void
    var spotifyMusicAccess: SpotifyVideoMusicResume.Access
    var spotifyMusicBridgeValidator: (VideoMusicBridgeIdentity) -> Bool
    var feedback: FeedbackSounds
    var repetitions: RepeatedCommands
    var microphoneInputs: MicrophoneInputs
    var voiceCalls: VoiceCallMonitor
    var dock: DockMonitor
    var desktopSession: DesktopSessionMonitor
    var notificationReplies: NotificationReplyCoordinator
    var notificationHUD: NotificationReplyHUD
    var receipts: SpokenCommandJournal
    var desktopState: () -> DesktopSessionState
    var codexApplicationPID: () -> pid_t?
    var frontmostPID: () -> pid_t?
    var accessibilityTrusted: () -> Bool
    var physicalInputCounters: () -> [UInt32]
    var desktopCommands: DesktopCommands
    var chromeTabZoom: ChromeTabZoom
}

extension GateModel {
    // nil (nothing constructed) for an absent token or when the process environment no longer
    // validates as the profile the token was issued for. Optionality permits the negative witness;
    // it never supplies a default construction or execution mode. — Claude Opus 5.5; GPT-6.1 Sol
    static func commandFixture(_ dependencies: CommandFixtureDependencies,
                               construction: CommandFixtureConstruction?) -> GateModel? {
        guard let construction,
              let current = try? CommandFixtureProfile.validate(requireFreshReceipt: false),
              current == construction.profile, current.derivedPathsOutsideProfile().isEmpty else { return nil }
        var owners = GateModelOwners()
        owners.voiceCalls = dependencies.voiceCalls
        owners.dock = dependencies.dock
        owners.desktopSession = dependencies.desktopSession
        owners.notificationReplies = dependencies.notificationReplies
        owners.notificationHUD = dependencies.notificationHUD
        owners.receipts = dependencies.receipts
        owners.desktopState = dependencies.desktopState
        owners.codexApplicationPID = dependencies.codexApplicationPID
        owners.frontmostPID = dependencies.frontmostPID
        owners.accessibilityTrusted = dependencies.accessibilityTrusted
        owners.physicalInputCounters = dependencies.physicalInputCounters
        owners.desktopCommands = dependencies.desktopCommands
        owners.chromeTabZoom = dependencies.chromeTabZoom
        owners.commandFixture = construction
        return GateModel(enableSpotifyControl: false, voice: construction.execution.fixtureVoice ?? dependencies.voice, speechModels: dependencies.speechModels,
            videoBridge: dependencies.videoBridge, listeningAccess: dependencies.listeningAccess,
            spotifyVolumeAccess: construction.execution.fixtureSpotifyAccess ?? dependencies.spotifyVolumeAccess,
            spotifyAuthorization: dependencies.spotifyAuthorization,
            spotifyMusicAccess: dependencies.spotifyMusicAccess, spotifyMusicBridgeValidator: dependencies.spotifyMusicBridgeValidator,
            feedback: dependencies.feedback, repetitions: dependencies.repetitions,
            microphoneInputs: dependencies.microphoneInputs, owners: owners)
    }
}
#endif

private extension SpokenCommandJournal.Phase {
    var historyLabel: String {
        switch self {
        case .attempted: "Running"
        case .confirmed: "Confirmed"
        case .submitted: "Sent"
        case .failedBeforeDispatch: "Couldn’t run"
        case .superseded: "Superseded"
        case .unknown, .fallback: "Result unconfirmed"
        }
    }
}

@MainActor final class GateModel: ObservableObject {
    @Published private(set) var enabled = false {
        didSet { if oldValue != enabled { updateVideoSpeech() } }
    }
    @Published private(set) var busy = false {
        didSet { if !busy { scheduleObservedVoiceEnd() } }
    }
    @Published private(set) var status = "Off"
    @Published private(set) var customScriptStatus = ""
    @Published private(set) var runningCustomScript = false
    @Published private var customScriptPhrases: CustomScriptPhrases?
    private(set) var customLoadStatus: CommandInventory.Load = .notLoaded
    private(set) var customGeneration: UInt64 = 0
    var customCommands: [CustomScriptPhrases.Command]? { customScriptPhrases?.entries }
    var skydiveStopConfigured: Bool { customScriptPhrases?.skydiveStop != nil }
    @Published var stopSkydiveBeforeVoice = UserDefaults.standard.bool(forKey: "stopSkydiveBeforeVoice") {
        didSet { UserDefaults.standard.set(stopSkydiveBeforeVoice, forKey: "stopSkydiveBeforeVoice") }
    }
    private var customScript: Process?
    private var customCommandNames: [UUID: String] = [:]
    @Published private(set) var detail = "Turn on listening to use voice commands."
    @Published var soundEffects = UserDefaults.standard.object(forKey: "soundEffects") as? Bool ?? true {
        didSet { UserDefaults.standard.set(soundEffects, forKey: "soundEffects"); updateVoiceCallMonitoring() }
    }
    @Published var soundEffectsVolume = Double(FeedbackVolume.level(UserDefaults.standard.object(forKey: FeedbackVolume.defaultsKey))) {
        didSet { UserDefaults.standard.set(soundEffectsVolume, forKey: FeedbackVolume.defaultsKey) }
    }
    // Ethan's “Dark theme” is local to H Chat. Setting the application
    // appearance keeps native controls and open panels in step with SwiftUI.
    @Published var darkTheme = UserDefaults.standard.bool(forKey: "darkTheme") {
        didSet {
            guard oldValue != darkTheme else { return }
            UserDefaults.standard.set(darkTheme, forKey: "darkTheme")
            applyTheme()
        }
    }
    func applyTheme() {
        NSApplication.shared.appearance = NSAppearance(named: darkTheme ? .darkAqua : .aqua)
    }
    @Published var bringHomeForward = UserDefaults.standard.object(forKey: "bringHomeForward") as? Bool ?? true {
        didSet { UserDefaults.standard.set(bringHomeForward, forKey: "bringHomeForward") }
    }
    let phraseWindow = PhraseWindowPresentation()
    private var endFeedback = VoiceEndFeedback()
    private var voiceStatusRefresh = VoiceStatusRefresh()
    private var voiceStatusTask: Task<Void, Never>?
    private let voiceCalls: VoiceCallMonitor            // GateModelOwners; default VoiceCallMonitor()
    private let receipts: SpokenCommandJournal           // GateModelOwners; default SpokenCommandJournal.shared
    // Direct live reads, injectable through GateModelOwners; defaults are the former reads.
    private let readDesktopState: () -> DesktopSessionState
    private let readCodexApplicationPID: () -> pid_t?
    private let readFrontmostPID: () -> pid_t?
    private let readAccessibilityTrusted: () -> Bool
    private let readPhysicalInputCounters: () -> [UInt32]
    private let repetitions: RepeatedCommands
    // Update preparation is deliberately separate from busy/listening. It exists
    // only for an explicit local transaction; ordinary starts have no idle worker.
    // Ethan approved overlap only if normal operation stays efficient. — Codex
    private var localSpeechUpdate: WarmSpeechUpdate?
    private var localUpdateQuit: (transaction: UUID, deadline: Double)?
    var localUpdateSnapshot: WarmSpeechUpdate.Snapshot {
        localSpeechUpdate?.snapshot ?? .init(phase: .idle, transaction: nil, model: nil, version: nil, build: nil, reason: nil)
    }
    private func localUpdateIsCurrent(_ model: String) -> Bool {
        enabled && detectionRunning && !quitting && !checkingSpeech && !changingModel && inputTask == nil
            && !speechModels.isTransferring && speechModel == runningSpeechModel
            && runningSpeechModel != .appleLocal && runningSpeechModel.rawValue == model
    }
    var canHandoffLocalUpdate: Bool {
        guard localUpdateIsCurrent(runningSpeechModel.rawValue), !busy, !runningCustomScript,
              !capturingStartupSpeech, !notificationReplies.hasOpenAttempt, !switchingSpeakerOutput,
              !repetitions.hasPendingWork, listener.canHandoffCurrentCapture,
              SpeechHandoffBoundary.isQuiet(quietSeconds: standaloneWake.quietSeconds,
                  hasWords: standaloneWake.hasTranscriptWords, lastWordEnd: standaloneWake.latestWordAudioEnd,
                  inputTime: listener.resultInputAudioTime.map(commandContext.commandTime), pauseSeconds: SpeechOnset.pauseSeconds) else { return false }
        return !commandContext.protectsHandoff(at: Diagnostics.now, forms: continuationForms,
            pause: min(standaloneWake.quietSeconds, SpeechOnset.pauseSeconds))
    }
    private func localUpdateController() -> WarmSpeechUpdate {
        if let localSpeechUpdate { return localSpeechUpdate }
        let controller = WarmSpeechUpdate(store: WarmSpeechStart.store,
            isCurrent: { [weak self] in self?.localUpdateIsCurrent($0) == true },
            canHandoff: { [weak self] in self?.canHandoffLocalUpdate == true },
            changed: { state in
                Diagnostics.shared.record("speech.update.state", info: ["phase": state.phase.rawValue,
                    "transaction": state.transaction?.uuidString ?? "", "model": state.model ?? "",
                    "reason": state.reason ?? ""])
            }, failed: { Diagnostics.shared.failure("speech.update.failed", $0) })
        localSpeechUpdate = controller
        return controller
    }
    func prepareLocalUpdate(stagedApp: URL, transaction: UUID, permit: @escaping @Sendable () throws -> Void) -> Bool {
        guard let build = Int64(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") else { return false }
        return localUpdateController().begin(stagedApp: stagedApp, model: runningSpeechModel.rawValue,
            transaction: transaction, minimumBuild: build, permit: permit)
    }
    func waitForLocalUpdate(transaction: UUID) async -> WarmSpeechUpdate.Snapshot {
        guard let localSpeechUpdate else { return localUpdateSnapshot }
        return await localSpeechUpdate.waitForPreparation(transaction: transaction)
    }
    func armLocalUpdate(transaction: UUID, permit: () throws -> Void) async -> Bool {
        await localSpeechUpdate?.arm(transaction: transaction, permit: permit) == true
    }
    func cancelLocalUpdate(transaction: UUID) async -> Bool {
        await localUpdateController().cancel(transaction: transaction)
    }
    func canQuitLocalUpdate(transaction: UUID) -> Bool {
        localSpeechUpdate?.isReadyToQuit(transaction: transaction) == true
    }
    func speechWorkerResources() async -> ResourceUsage.Worker? {
        guard let owner = listener.adoptedSpeech else { return nil }
        let sample = await owner.resources()
        return listener.adoptedSpeech === owner ? sample : nil
    }
    private var repeatAppTargets: [UUID: AppCommandCandidate] = [:]
    private var repetitionDetails: [UUID: (String?, String?)] = [:]
    // OI194: the per-request cuePlayed flags are gone; a root's one start owns its cue, and a
    // same-root value correction returns to pending without another cue. — Claude Opus 5.5
    // One history command per occurrence. The suffix is part of the value,
    // never a global undo or a repeated shortcut. A partial correction may
    // retire a pending step but cannot apply a second change.
    private struct ZoomTrack: Equatable {
        let provider: UUID
        let window: Int
        let tab: Int
        @MainActor init(_ chain: TabZoomChain) {
            provider = chain.providerInstanceID
            window = chain.windowID
            tab = chain.tabID
        }
    }
    private var zoomHistory = AdjustmentHistory<ZoomTrack, Double>()
    private var speedHistory = AdjustmentHistory<VoicePeerCall, CodexSpeed>()
    private var stepReceipts: [UUID: (step: AdjustmentStep, root: UUID)] = [:]

    private func adjustmentValue<Value>(_ command: SpokenValuePhrase<SpokenAdjustment<Value>>.Command,
                                         _ slot: PhraseSlot, prior: UUID?) -> Value? {
        if let previous = stepReceipts[command.id] {
            if command.invalid || command.value != .step(previous.step) {
                repetitions.invalidateValue(previous.root)
            }
            return nil
        }
        if case .value(let value) = command.value { return value }
        if let prior { repetitions.invalidateValue(prior); return nil }
        guard !command.revised, !command.invalid, case .step(let direction) = command.value else { return nil }
        var run: ((UUID) -> Void)?
        let accepted: (UUID) -> Void = { [self] root in
            stepReceipts[command.id] = (direction, root)
            switch slot {
            case .spotifyVolumePhrase:
                let request = SpotifySpokenVolume(.relative(0))
                request.step = direction
                request.root = root
                run = { [weak self] in self?.requestSpotifyVolume(request, receipt: $0) }
            case .outputVolumePhrase:
                let request = SpokenOutputVolume(.relative(0), readDevice: readOutputVolumeDevice)
                request.step = direction
                request.root = root
                run = { [weak self] in self?.requestOutputVolume(request, receipt: $0) }
            case .youtubeVolumePhrase:
                run = { [weak self] id in self?.requestYouTubeStep(direction, receipt: id) }
            case .setSpeedPhrase:
                let call = receiptSession.flatMap { session in
                    readCodexApplicationPID().flatMap { VoicePeerCall(token: session + ":\($0)") }
                }
                run = { [weak self] id in self?.changeSpeed(step: direction, call: call, receipt: id) }
            case .setZoomPhrase:
                let pid = desktopCommands.zoomTarget
                run = { [weak self] id in self?.restoreZoom(direction, pid: pid, receipt: id) }
            default:
                assertionFailure("Unknown adjustment owner")
            }
        }
        if let id = reserveSpeech(slot.rawValue, target: direction.rawValue, range: command.range,
                                  measuredFinalizationWait: command.finalizationWait,
                                  serialGroup: slot == .setZoomPhrase ? "desktop.zoom" : nil, repeatCounts: false,
                                  startsAtOwner: slot == .setZoomPhrase, onAccepted: accepted,
                                  repeatAction: { run?($0) }) {
            run?(id)
        }
        return nil
    }

    private func restoreZoom(_ direction: AdjustmentStep, pid: pid_t?, receipt id: UUID) {
        guard let pid, let proof = chromeTabZoom.proof(for: pid), repetitions.shouldRun(id) else {
            finishCommand(id, .failedBeforeDispatch, detail: "Zoom history is available for Chrome tabs."); return
        }
        chromeTabZoom.inspect(proof) { [weak self] result in
            guard let self else { return }
            guard !self.quitting, self.repetitions.shouldRun(id), self.commandAvailability.isEnabled(.setZoomPhrase),
                  case .ready(let chain) = result else { self.finishCommand(id, .failedBeforeDispatch); return }
            let key = ZoomTrack(chain)
            guard let move = self.zoomHistory.transition(direction, on: key) else {
                self.finishCommand(id, .failedBeforeDispatch, detail: AdjustmentHistoryError.empty.message); return
            }
            guard ChromeZoomMath.equal(move.expected, chain.originalFactor) else {
                self.finishCommand(id, .failedBeforeDispatch, detail: AdjustmentHistoryError.changed.message); return
            }
            self.chromeTabZoom.set(chain, factor: move.target, willAttempt: { [weak self] in
                self?.transferSpeech(id) == true
            }) { [weak self] outcome in
                guard let self else { return }
                switch outcome {
                case .confirmed(let actual, true) where ChromeZoomMath.equal(actual, move.target):
                    self.zoomHistory.confirm(direction, on: key, from: move.expected, to: move.target)
                    self.finishCommand(id, .confirmed, detail: ChromeZoomWording.confirmed(actual, changed: true))
                case .refused: self.finishCommand(id, .failedBeforeDispatch, detail: ChromeZoomWording.refused)
                default: self.finishCommand(id, .unknown, detail: ChromeZoomWording.uncertain)
                }
            }
        }
    }

    private func requestYouTubeStep(_ direction: AdjustmentStep, receipt id: UUID) {
        videoBridge.stepYouTubeVolume(direction, shouldSend: { [weak self] in
            guard let self else { return false }
            return !self.quitting && self.commandAvailability.isEnabled(.youtubeVolumePhrase) && self.repetitions.shouldRun(id)
        }) { [weak self] outcome in
            guard let self else { return }
            let phase: SpokenCommandJournal.Phase
            switch outcome {
            case .volume: phase = .confirmed
            case .rejected, .unavailable, .unsupported, .unchanged: phase = .failedBeforeDispatch
            default: phase = .unknown
            }
            let message: String
            if case .unsupported = outcome {
                message = "This Agent Flow Bridge can’t undo or redo YouTube volume changes."
            } else {
                message = YouTubeVolumeReply.summary(outcome)
            }
            self.finishCommand(id, phase, message: message)
            self.videoCommandStatus = message
        }
    }

    private final class SpotifySpokenVolume {
        var step: AdjustmentStep?
        var value: SpotifyVolumeChoice
        var root: UUID?
        var valid = true
        init(_ value: SpotifyVolumeChoice) { self.value = value }
    }
    private var spotifyVolumeRequests: [UUID: SpotifySpokenVolume] = [:]
    private final class SpokenSpeed {
        var value: CodexSpeed
        let call: VoicePeerCall?
        var root: UUID?
        var valid = true
        init(_ value: CodexSpeed, call: VoicePeerCall?) { self.value = value; self.call = call }
    }
    private var speedRequests: [UUID: SpokenSpeed] = [:]
    private var speedTail: Task<Void, Never>?
    // OI-178/OI-186 (Set zoom): links one spoken “Set zoom N” occurrence (the value detector's id)
    // to the scheduler root its first value reserved, so later revisions of the same words
    // (“Set zoom 1…” → “Set zoom 150”) re-target that one root instead of starting a second zoom.
    // The zoom itself (route, request, Chrome chain) lives in `zoomOccurrences`; this holds no
    // value of its own. `valid` turns false when the words are withdrawn, and at every reset.
    // — Claude Opus 5.5
    private final class SpokenAbsoluteZoom {
        var root: UUID?
        var valid = true
    }
    private var setZoomRequests: [UUID: SpokenAbsoluteZoom] = [:]
    private final class SpokenOutputVolume {
        var step: AdjustmentStep?
        var value: VolumeAdjustment
        let device: Result<SystemOutputVolume.Device, Error>
        var root: UUID?
        var valid = true
        init(_ value: VolumeAdjustment, readDevice: () throws -> SystemOutputVolume.Device) {
            self.value = value
            device = Result { try readDevice() }
        }
    }
    // The output heard at admission. Only an armed regression fixture replaces this read.
    private var readOutputVolumeDevice: () throws -> SystemOutputVolume.Device = { try CurrentOutputVolume.control().read().device }
    private var outputVolumeRequests: [UUID: SpokenOutputVolume] = [:]
    private final class SpokenYouTubeVolume {
        var value: VolumeAdjustment
        var root: UUID?
        var valid = true
        init(_ value: VolumeAdjustment) { self.value = value }
    }
    private var youtubeVolumeRequests: [UUID: SpokenYouTubeVolume] = [:]
    // `private(set) var` only so a constructor-armed device-value fixture can install its
    // fake-hardware writer before any command runs. Production keeps the native writer.
    // — Claude Opus 5.5
    private(set) var outputVolumeCommands = SystemOutputVolumeCommands(control: CurrentOutputVolume.control())
    // The Mac-input selector's hardware. Native in the app; the same fixture injects fakes.
    // — Claude Opus 5.5
    private var inputSwitchHardware = SystemInputSwitch.Hardware.native

    private var finalValueFrame = false
    @Published private(set) var lastCommandMessage: String?
    @Published private(set) var lastCommandDetail: String?
    @Published private(set) var spotifyPermissionReceiptID: UUID?
    private var latestCommandID: UUID?

    // Ethan, 8 December 2026: every recognised spelling is green. Orange means H Chat
    // deliberately skipped this occurrence. “Tell me why it’s not running in the last command.”
    // A journal reservation alone proves neither a skip nor a send. The presentation record
    // never admits a command or changes a cue, first-effect deadline, receipt or retry.
    // First two reason clauses by Claude Sonnet 5.5. — Claude Opus 5.5, GPT-6.2 Astra
    private struct CommandOccurrence {
        let action: String
        let owner: String
        let ordinal: Int
        let displayName: String?
        let document: UUID
        let finalEnd: Bool
        var range: Range<Int>
        var audio: ClosedRange<Double>?
        var protectedResult = false
        var outcome: PhraseHighlights.Outcome?
        var skipReason: String?
        var skipped: Bool { outcome == .skipped }
        var mark: PhraseHighlights.Accepted?
    }
    enum CommandSkipReason: String {
        /// The freshness deadline for the measured spoken words had passed at admission.
        case admissionExpired
        /// RepeatedCommands.begin reported the supplied repeat count as invalid (outside 1–100).
        case invalidRepeatCount
        case rejectionWord
        case voiceUnknown, callChanged, tooNew, userInput, desktopUnavailable, controlsUnavailable
        case noTarget, searchBusy, chatUnresolved, commandBusy, unsupportedZoom, invalidZoom, zoomContextUnavailable, unsupportedVolume, outputChanged, previousVoiceMissing, targetChanged
        var clause: String {
            switch self {
            case .admissionExpired: return "it came too late"
            case .invalidRepeatCount: return "the repeat count wasn’t 1 to 100"
            case .rejectionWord: return "an adjacent rejection word is configured for this command"
            case .voiceUnknown: return "Hey Mac couldn’t identify the Voice call"
            case .callChanged: return "the Voice call changed"
            case .tooNew: return "the Voice call started after you spoke"
            case .userInput: return "you typed or clicked"
            case .desktopUnavailable: return "the Mac desktop wasn’t available"
            case .controlsUnavailable: return "Hey Mac couldn’t read the Voice controls"
            case .noTarget: return "Hey Mac couldn’t identify the active app"
            case .chatUnresolved: return "Hey Mac couldn’t identify one matching chat"
            case .searchBusy: return "a chat search was already running"
            case .commandBusy: return "another command was still running"
            case .unsupportedZoom: return "this app has no verified exact zoom control"
            case .invalidZoom: return "the resulting zoom was outside 25% to 500%"
            case .zoomContextUnavailable: return "Hey Mac couldn’t verify the Chrome tab"
            case .unsupportedVolume: return "this output has no software volume control"
            case .outputChanged: return "the audio output changed"
            case .previousVoiceMissing: return "Hey Mac couldn’t find a previous Voice chat"
            case .targetChanged: return "Hey Mac couldn’t verify the same Voice chat"
            }
        }
    }
    private var commandOccurrences: [UUID: CommandOccurrence] = [:]
    private var commandOccurrenceOrder: [UUID] = []
    /// Monotonic admission order. A skip may take Last Command only when it is newer than whatever
    /// Last Command currently shows, so an older refusal can never replace a newer start.
    private var presentationOrdinal = 0
    private var displayedOrdinal = 0
    /// The root whose skip Last Command shows. Its own (already terminal) finish/running callbacks
    /// must not overwrite the reason with a generic “Couldn’t run”.
    private var displayedSkipRoot: UUID?
    @Published private(set) var commandOutcomeHighlights: [PhraseHighlights.Accepted] = []
    // Ethan, 10 December: show a heard custom command immediately; orange means
    // this occurrence was refused by the existing timing decision, never “pending”.
    // These current-frame marks grant no admission, cue, receipt or replay.
    private var timingPresentationHighlights: [PhraseHighlights.Accepted] = []
    private var customOccurrenceCache: (text: String, generation: UInt64, spans: [SpeechOccurrenceTimings.Span], matches: [CustomScriptPhrases.Occurrence])?

    private func registerCommandOccurrence(_ root: UUID, action: String, logical: Range<Int>,
                                           cue: CommandStartCue? = nil, displayName: String? = nil, finalEnd: Bool = false) {
        // App candidates can still be ordinary prose. Never infer a skip from nonresolution.
        guard action != "app" else { return }
        let owner: String
        if case .slot(let slot) = cue { owner = slot.rawValue } else { owner = action }
        presentationOrdinal += 1
        commandOccurrences[root] = CommandOccurrence(action: action, owner: owner, ordinal: presentationOrdinal,
            displayName: displayName, document: transcriptBatchID, finalEnd: finalEnd, range: logical)
        commandOccurrenceOrder.append(root)
        if commandOccurrenceOrder.count > 256 { commandOccurrences[commandOccurrenceOrder.removeFirst()] = nil }
        bindCommandMark(root, to: logical, initial: true)
    }

    private func bindCommandMark(_ root: UUID, to logical: Range<Int>?, initial: Bool = false) {
        guard var record = commandOccurrences[root], record.document == transcriptBatchID,
              initial || record.mark != nil else { return }
        defer {
            commandOccurrences[root] = record
            if record.outcome != nil || record.finalEnd { publishCommandOutcomes() }
        }
        record.mark = nil
        let words = PhraseMatcher.words(commandContext.text)
        guard let logical, logical.lowerBound >= 0, logical.upperBound <= words.count, !logical.isEmpty else { return }
        let visible = commandContext.currentRange(logical)
        let clock = commandContext.occurrenceTimings
        let audio = clock.hasMeasuredWords(in: logical) ? clock.audioRange(in: logical) : nil
        if let old = record.audio {
            guard let audio, SpeechOccurrenceTimings.overlaps(old, audio) else { return }
        }
        record.audio = audio
        record.range = logical
        let phrase = Array(words[logical])
        record.mark = PhraseHighlights.Accepted(occurrence: phrase.suffix(visible.count).joined(separator: " "),
            range: visible, in: transcript, action: record.owner, leadingWords: Array(phrase.dropLast(visible.count)),
            finalEnd: record.finalEnd, commandPrefix: transcriptCommandPrefix)
    }
    // Prefix and punctuation checks also run inside the renderer. Retire a mark permanently
    // when ASR replaces its audio, even if the new words happen to have the same spelling.
    private func retireReplacedMarks(_ clock: SpeechOccurrenceTimings) {
        var changed = false
        for root in commandOccurrenceOrder {
            guard let entry = commandOccurrences[root], entry.mark != nil, let audio = entry.audio else { continue }
            if clock.hasMeasuredWords(in: entry.range), let fresh = clock.audioRange(in: entry.range),
               SpeechOccurrenceTimings.overlaps(audio, fresh) { continue }
            commandOccurrences[root]?.mark = nil
            changed = changed || entry.outcome != nil || entry.finalEnd
        }
        if changed { publishCommandOutcomes() }
    }
    private func publishCommandOutcomes() {
        let marks = commandOccurrenceOrder.compactMap { root -> PhraseHighlights.Accepted? in
            guard let record = commandOccurrences[root], record.outcome != nil || record.finalEnd else { return nil }
            return record.mark?.withOutcome(record.outcome, reason: record.skipReason)
        }
        let combined = timingPresentationHighlights + marks
        if combined != commandOutcomeHighlights {
            commandOutcomeHighlights = combined
            snapshotTranscriptResults()
        }
    }
    // Freeze only the exact, revision-checked ranges from the renderer. Run on
    // result changes, not on every audio callback or scroll. — GPT-6.3 Astra
    private var transcriptResults: [TranscriptResultRange] = []
    private func snapshotTranscriptResults() {
        guard pendingTranscriptBatchID == nil else { return }
        var results: [TranscriptResultRange] = []
        if !commandOutcomeHighlights.isEmpty {
            let runs = PhraseHighlights.runs(in: transcript, phrase: wakePhrase, endPhrase: sleepPhrase,
                similar: similarPhrases, patterns: phrasePatterns,
                accepted: customTranscriptHighlights + commandOutcomeHighlights, commandPrefix: transcriptCommandPrefix)
            var offset = 0
            for run in runs {
                let end = offset + run.text.utf16.count
                if let outcome = run.outcome {
                    results.append(.init(start: offset, end: end, role: outcome.rawValue))
                }
                offset = end
            }
        }
        guard results != transcriptResults else { return }
        transcriptResults = results
        if saveTranscripts { archive.updateResults(results, contextID: transcriptBatchID, text: transcript) }
    }
    private func clearCommandOutcomeMarks() {
        timingPresentationHighlights.removeAll()
        for root in commandOccurrenceOrder { commandOccurrences[root]?.mark = nil }
        publishCommandOutcomes()
    }
    private func heardCustomOccurrences(text: String, words: [String],
                                        spans: [SpeechOccurrenceTimings.Span]) -> [CustomScriptPhrases.Occurrence] {
        if customOccurrenceCache?.text != text || customOccurrenceCache?.generation != customGeneration
            || customOccurrenceCache?.spans.count != spans.count
            || zip(customOccurrenceCache?.spans ?? [], spans).contains(where: { $0 != $1 }) {
            customOccurrenceCache = (text, customGeneration, spans, customScriptPhrases?.occurrences(in: words,
                fits: { PhraseMatcher.closeInTime(start: $0.lowerBound, end: $0.upperBound, tokens: words, timings: spans) }) ?? [])
        }
        return customOccurrenceCache?.matches ?? []
    }
    private func updateTimingPresentation(_ candidates: [CommandTimingCandidate], ending: CommandEnding,
                                          patterns: [PhrasePattern], customs: [CustomScriptPhrases.Occurrence]) {
        let words = PhraseMatcher.words(commandContext.text), clock = commandContext.occurrenceTimings
        let spans = commandContext.spans
        var marks: [PhraseHighlights.Accepted] = []
        func mark(_ range: Range<Int>, action: String, skipped: Bool, custom: Bool = false) {
            guard range.lowerBound >= 0, !range.isEmpty, range.upperBound <= words.count else { return }
            let visible = commandContext.currentRange(range), phrase = Array(words[range])
            let leading = Array(phrase.dropLast(visible.count)), heard = phrase.suffix(visible.count).joined(separator: " ")
            if custom, let literal = PhraseHighlights.Accepted(phrase: heard, range: visible, in: transcript, leadingWords: leading) {
                marks.append(literal)
            }
            if skipped, let refusal = PhraseHighlights.Accepted(occurrence: heard, range: visible, in: transcript,
                action: action, leadingWords: leading, commandPrefix: transcriptCommandPrefix) {
                marks.append(refusal.withSkipped(true))
            }
        }
        let progress = commandContext.commandTime(latestAudioTime)
        // A held occurrence is past every admission once its last word is older than the live
        // frame horizon plus the largest finalization allowance; no later evidence can run it.
        // A streaming recognizer that never finalizes (Nemotron while the room is never
        // silent) can otherwise leave a refused command looking heard/pending indefinitely.
        // The exact leading gap of the live22:41 music occurrence was not retained.
        // Presentation only. — Claude Opus 5.5; GPT-6.1 Sol
        let horizon = listener.liveFrameDeadline.flatMap { deadline in listener.resultCapturedAt.map { deadline - $0 } }
        func lapsed(_ range: Range<Int>) -> Bool {
            guard let horizon, horizon.isFinite, progress.isFinite, range.upperBound >= 1, range.upperBound <= spans.count,
                  spans[range.upperBound - 1].end.isFinite else { return false }
            return progress - spans[range.upperBound - 1].end > horizon + SpeechOnset.pauseSeconds
        }
        func refused(_ key: String, range: Range<Int>) -> Bool {
            // A still-streaming hypothesis can reveal the next complete command or
            // complete a longer prefix. Only mark a timing refusal on a final, or once the
            // occurrence's original admission horizon has passed.
            let expired = lapsed(range)
            guard ending.finalized || expired, !commandContext.claimedByBuiltIn(in: range),
                  !commandContext.claimedByCustom(in: range) else { return false }
            let decision = ending.decision(key, range: range, valueCountWords: nil, clock: clock, logical: spans,
                progress: progress, quiet: standaloneWake.quietSeconds)
            return decision == .missingStart || decision == .continued || (expired && decision == .pending)
        }
        let titleStart = showChatDetector.protectedPrefix?.lowerBound
        for candidate in candidates where titleStart.map({ candidate.range.lowerBound < $0 || candidate.key == PhraseSlot.showChatPhrase.rawValue }) ?? true {
            guard !candidate.key.hasPrefix("custom:"), refused(candidate.key, range: candidate.range) else { continue }
            let owner = patterns.filter { $0.endKey == candidate.key }.compactMap { pattern -> (String, Int)? in
                guard let match = pattern.matches(in: words).filter({ $0.start == candidate.range.lowerBound && $0.end <= candidate.range.upperBound }).max(by: { $0.end < $1.end }) else { return nil }
                return (pattern.registeredSlot?.rawValue ?? candidate.key, match.end)
            }.max(by: { $0.1 < $1.1 })?.0 ?? candidate.key
            mark(candidate.range, action: owner, skipped: true)
        }
        for occurrence in customs {
            let utterance = CustomCommandUtterance(words[occurrence.range].joined(separator: " "), wordRange: occurrence.range)
            guard customScriptAdmissible(utterance, command: occurrence.command),
                  let key = customTimingKey(occurrence.command) else { continue }
            mark(occurrence.range, action: "customScript", skipped: refused(key, range: occurrence.range), custom: true)
        }
        if marks != timingPresentationHighlights {
            timingPresentationHighlights = marks
            publishCommandOutcomes()
        }
    }
    /// Any Last Command takeover that is not a skip (a spoken start, a Notification Reply control).
    private func noteLastCommandTakeover(_ root: UUID?) {
        if let root, let ordinal = commandOccurrences[root]?.ordinal {
            displayedOrdinal = max(displayedOrdinal, ordinal)
        } else {
            presentationOrdinal += 1
            displayedOrdinal = presentationOrdinal
        }
        displayedSkipRoot = nil
    }
    // A typed, certain refusal of a complete occurrence: orange mark plus, if this is the newest
    // displayed event, “Heard [command], but didn’t run because [reason].” in Last Command at once.
    // This does not create a cue, retry or receipt. Keep the owner’s existing history result.
    private func publishCommandSkip(_ root: UUID, reason: CommandSkipReason, clause: String? = nil) {
        guard let occurrence = commandOccurrences[root], !occurrence.protectedResult,
              !occurrence.skipped else { return }
        commandOccurrences[root]?.outcome = .skipped
        commandOccurrences[root]?.skipReason = clause ?? reason.clause
        publishCommandOutcomes()
        guard latestCommandID == root || occurrence.ordinal > displayedOrdinal else { return }
        displayedOrdinal = max(displayedOrdinal, occurrence.ordinal)
        latestCommandID = root
        displayedSkipRoot = root
        let title = occurrence.displayName ?? customCommandNames[root]
            ?? PhraseSlot(rawValue: occurrence.owner)?.settingsTitle ?? commandTitle(occurrence.action)
        lastCommandMessage = "Heard \(title), but didn’t run because \(clause ?? reason.clause)."
        lastCommandDetail = nil
        spotifyPermissionReceiptID = nil
    }
    var lastCommandNeedsSpotifyPermission: Bool {
        latestCommandID != nil && spotifyPermissionReceiptID == latestCommandID
    }
    private let notificationHUD: NotificationReplyHUD   // GateModelOwners; default NotificationReplyHUD()

    // A notification Reply does not need a positive inactive-Voice reading. Unknown
    // native controls are not a call conflict and must not discard its draft.
    // Starting or positively active Voice still takes priority; this policy does
    // not change the observer's unknown state into an inactive state.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    static func notificationReplyVoiceReadiness(presence: VoiceCallPresence,
                                               startPending: Bool) -> NotificationReplyCoordinator.Readiness {
        startPending || presence == .active ? .voiceActive : .ready
    }

    // Ethan's "docked in, and the mic is on" means the same dock as automatic Listening
    // plus actual command capture. Manual Listening alone does not imply a dock. — GPT-6.3 Astra
    static func replyListenerReadiness(dock: DockMonitor, listening: Bool, available: Bool,
                                       dismissalOnly: Bool = false) -> NotificationReplyCoordinator.Readiness {
        guard listening else { return .listeningOff }
        guard available else { return .listenerUnavailable }
        return dock.eligible || dismissalOnly ? .ready : .undocked
    }

    // Shared desktop/listener gates for both inputs. Only an already-admitted typed
    // reply can continue without microphone capture/finalization. — GPT-6.1 Sol
    private func notificationReplyReadiness(requiresListening: Bool, dismissalOnly: Bool = false) -> NotificationReplyCoordinator.Readiness {
        guard !quitting else { return .desktopUnavailable }
        if requiresListening {
            let listener = Self.replyListenerReadiness(dock: dock, listening: enabled,
                available: detectionRunning && !checkingSpeech && !changingModel, dismissalOnly: dismissalOnly)
            guard listener == .ready else { return listener }
        }
        guard readDesktopState() == .interactive else { return .desktopUnavailable }
        let voiceGate = Self.notificationReplyVoiceReadiness(presence: observedVoicePresence,
                                                             startPending: voiceStartContext != nil)
        // Dismiss only the notification while a call is active. A pending Start is
        // still protected, and all reply/send paths retain the ordinary gate. — GPT-6.1 Sol
        guard voiceGate == .ready || (dismissalOnly && voiceStartContext == nil && observedVoicePresence == .active) else { return voiceGate }
        guard readCodexApplicationPID() != nil else { return .codexUnavailable }
        return .ready
    }

    private func commandTitle(_ action: String) -> String {
        if let slot = PhraseSlot(rawValue: action) { return slot.settingsTitle }
        if let audio = VoiceAudioAction(rawValue: action), let slot = audio.slots.first { return slot.settingsTitle }
        if action == MicLightAction.key { return "Lights Action" }
        if action == "customScript" { return "Custom command" }
        return action == "speakerOutput" ? HomeCommand.speakerOutput.title : "Switch app"
    }

    // Presentation only. An earlier repeat, no-op confirmation or uncertain post prevents a
    // later refusal from misreporting the whole occurrence as skipped. It cannot extend the
    // scheduler’s first-effect deadline. — GPT-6.2 Astra
    private func recordCommandAttempt(_ step: UUID?) {
        guard let step, let root = repetitions.activeRoot(for: step) else { return }
        commandOccurrences[root]?.protectedResult = true
    }
    private func finishCommand(_ id: UUID?, _ phase: SpokenCommandJournal.Phase, message: String? = nil, detail: String? = nil,
                               repetition: RepeatedCommands.Progress? = nil, hasDispatched: Bool = true,
                               skip: CommandSkipReason? = nil) {
        if repetition == nil, let id, let root = repetitions.activeRoot(for: id) {
            if let skip, phase == .failedBeforeDispatch || phase == .superseded {
                publishCommandSkip(root, reason: skip)
                if root == displayedSkipRoot { lastCommandDetail = detail }
            } else if phase == .confirmed || phase == .submitted || phase == .unknown {
                recordCommandAttempt(id)
            }
        }
        if repetition == nil, let id, let root = repetitions.root(for: id), let outcome = RepeatedCommands.Outcome(rawValue: phase.rawValue) {
            if message != nil || detail != nil { repetitionDetails[root] = (message, detail) }
            if repetitions.finish(id, outcome, hasDispatched: hasDispatched) { return }
        }
        let entry: SpokenCommandJournal.Entry?
        if let repetition {
            entry = receipts.progress(repetition.id, requested: repetition.requested, completed: repetition.completed, phase: phase)
        } else {
            entry = receipts.finish(id, phase)
        }
        // A missing final write is not permission to retry an action or leave it Running. Only
        // a started scheduler root can supply missing display metadata. Duplicate teardown of an
        // ordinary receipt must not overwrite its terminal outcome. Found and fixed by GPT-6.2 Astra.
        guard let root = repetition?.id ?? entry?.id else { return }
        defer { customCommandNames[root] = nil }
        // The journal owns the result, including partial repeats and a failed write.
        finishCommandLight(root, phase: entry?.phase ?? .unknown)
        let attempt = repetitions.attempt(root: root)
        guard let action = entry?.action ?? attempt?.action, let spoken = entry?.at ?? attempt?.spokenAt else { return }
        // Use the same terminal receipt as Last Command. A dispatched shortcut
        // can finish at Sent. Uncertain results never become green. — GPT-6.3 Astra
        if let record = commandOccurrences[root], !record.skipped, let phase = entry?.phase {
            let outcome: PhraseHighlights.Outcome?
            switch phase {
            case .confirmed: outcome = .confirmed
            case .submitted: outcome = .sent
            case .failedBeforeDispatch: outcome = record.protectedResult ? nil : .failed
            case .attempted, .superseded, .unknown, .fallback: outcome = nil
            }
            if let outcome {
                commandOccurrences[root]?.outcome = outcome
                publishCommandOutcomes()
            }
        }
        let title = commandTitle(action)
        let displayTitle = customCommandNames[root] ?? title
        let result = (entry?.phase ?? .unknown).historyLabel
        let count = repetition.map { $0.requested > 1 ? " \($0.completed) of \($0.requested)" : "" } ?? ""
        // Keep built-in repeat totals visible; only custom scripts own the new Finished label.
        // Found and fixed by GPT-6.1 Sol during the affected read. — GPT-6.1 Sol
        let summary: String
        if entry == nil {
            summary = "\(displayTitle) · \(result)"
            Diagnostics.shared.record("command.result.persistence_failed", info: ["receipt": root.uuidString, "action": action])
        } else {
            summary = repetition == nil || action == "customScript"
                ? (message ?? "\(displayTitle) · \(result)") : "\(title) · \(result)\(count)"
        }
        // A displayed skip keeps its reason: its own late or repeated finalizer cannot replace it.
        if root == latestCommandID, root != displayedSkipRoot {
            lastCommandMessage = summary
            lastCommandDetail = entry == nil ? nil : detail
        }
        // Only command names, receipt state and stock results belong in the retained log. OI199: a
        // root that never started (count refusal, discard, cancellation before transfer) stays in
        // history but is never restored as Last Command after a restart.
        var times = ["spoken_at": spoken]
        times["start_order"] = attempt?.startedAt
#if DEBUG
        commandFixtureIsolation?.lifecycle.append(("terminal", action, root))
#endif
        Diagnostics.shared.record("command.history", numbers: times,
                                  info: ["receipt": root.uuidString, "command": title, "result": result, "summary": action == "customScript" ? "Custom command · \(result)" : summary,
                                         "display": String(attempt != nil)])
    }

    private func publishRunning(_ root: UUID, attempt: RepeatedCommands.Attempt) {
        let title = commandTitle(attempt.action)
        let summary = (customCommandNames[root] ?? title) + " · Running"
        if latestCommandID == root, root != displayedSkipRoot {
            lastCommandMessage = summary
            lastCommandDetail = nil
            spotifyPermissionReceiptID = nil
        }
        Diagnostics.shared.record("command.history", numbers: ["spoken_at": attempt.spokenAt, "start_order": attempt.startedAt],
            info: ["receipt": root.uuidString, "command": title, "result": "Running",
                   "summary": attempt.action == "customScript" ? "Custom command · Running" : summary, "display": "true"])
    }

    // OI194/OI199 (Ethan, 6–7 December 2026): one start per spoken receipt root, run by the
    // scheduler's claimStart immediately before H Chat tries the action (immediate or queued first
    // step, an owner's first guarded work edge, or the isolated sink). It takes Last Command,
    // clears the previous detail, publishes the pending “Running” state, logs the same sanitized
    // root and original spoken time, then requests the matched cue without waiting. The cue and
    // pending state mean an attempt started, never success; finishCommand publishes the actual
    // result, and only for the latest started root. Pending and result publication do not depend
    // on sound settings. Owning tests: CommandRepetitionTests (start claims),
    // CommandRegressionIntegrationTests (lifecycle and cue owner per root). UNRUN. — Claude Opus 5.5
    private func beginSpokenAttempt(_ root: UUID, cue: CommandStartCue?) {
        guard let attempt = repetitions.attempt(root: root) else { return }
        latestCommandID = root
        noteLastCommandTakeover(root)
        publishRunning(root, attempt: attempt)
        let action = attempt.action
        // Keep local feedback immediate. Only the room lights wait for the receipt.
        if case .custom(let identity) = cue {
            reserveCommandLight(root)
            // Large script arguments can make resolving a custom colour
            // expensive. Keep that work out of command dispatch.
            lastArtworkTask = Task(priority: .userInitiated) { [weak self] in
                let pulse = await Task.detached(priority: .userInitiated) { CommandPulse.custom(identity) }.value
                guard let self, !self.quitting else { return }
                self.showCommandColour(pulse, id: root)
            }
        } else if let pulse = CommandPulse.spoken(action, cue: cue) {
            lastArtworkTask = nil
            // Flash the artwork only. A room-wide confirmation pulse could
            // overwrite the light colour or brightness we just set.
            if PhraseSlot(rawValue: action)?.isHueControl == true { showCommandColour(pulse, id: root) }
            else { flashCommand(pulse, id: root) }
        }
        Diagnostics.shared.record("command.started", info: ["receipt": root.uuidString, "action": action,
                                                            "cue": cue?.diagnosticLabel ?? "none"])
#if DEBUG
        commandFixtureIsolation?.lifecycle.append(("start", action, root))
        commandFixtureIsolation?.startCues.append((action, cue?.control, root))
        commandFixtureIsolation?.lifecycle.append(("cue", action, root))
#endif
        if action == PhraseSlot.sleepPhrase.rawValue { endFeedback.detectedEnd() } // One End cue per call epoch.
        // For a rewind the existing sound belongs with the measured result. Never
        // play it here as well, or when the player is already at the start.
        if case .slot(let slot) = cue, slot.isRewind { return }
        if let cue { feedback.play(start: cue, valid: { [weak self] in self?.quitting == false }) }
    }

    func openCommandHistory() {
        if commandFixtureRefusesObserver("openCommandHistory") { return } // R10: no Finder/app open in a fixture.
        Task {
            do {
                let url = try await Task.detached { try Diagnostics.shared.exportCommandHistory() }.value
                guard NSWorkspace.shared.open(url) else { throw CocoaError(.fileReadUnknown) }
            } catch {
                let alert = NSAlert()
                alert.messageText = "Couldn’t open the command history."
                alert.informativeText = error.localizedDescription
                alert.runModal()
            }
        }
    }

    private var receiptSession: String?
    private var speechCallScope = SpeechCallScope()
    private var latestAudioTime: Double = 0
    private var receiptWordEnds: [Double] = []
    private var commandContext = CommandRecognitionContext()
    private var lightForms: [CommandRecognitionContext.Form] = []
    private var baseForms: [CommandRecognitionContext.Form] = []
    private var continuationForms: [CommandRecognitionContext.Form] {
        lightForms.isEmpty ? baseForms : baseForms + lightForms
    }
    private var windowSizeSuffixes: [(WindowPlacement, PhrasePattern)] {
        WindowPlacement.allCases.flatMap { placement in
            patterns(for: placement.slot).map { (placement, $0) }
        }
    }

    // A recognizer rollover after "Codex" must still allow "right half"
    // even when "Codex width half" is saved. Only expand a competing prefix
    // at a boundary. NamedWindowSnap resolves the whole request as usual.
    private func sharedWindowForms(_ tail: [String]) -> [CommandRecognitionContext.Form] {
        let suffixes = windowSizeSuffixes
        guard !suffixes.isEmpty, !tail.isEmpty else { return [] }
        let prefix = tail.joined()
        var result: [CommandRecognitionContext.Form] = []
        for app in desktopCommands.snapCandidates {
            for name in appNameSpellings.acceptedNames(for: app) {
                let words = PhraseMatcher.words(name)
                let key = words.joined()
                guard !key.isEmpty, key.hasPrefix(prefix) || prefix.hasPrefix(key) else { continue }
                for (_, pattern) in suffixes {
                    let spellings = PhraseMatcher.knownSpellings(for: pattern.text, similar: pattern.similar,
                        ending: pattern.ending, dictionaries: pattern.dictionaries)
                    for spelling in spellings {
                        let form = CommandRecognitionContext.Form(words: words + PhraseMatcher.words(spelling), takesArgument: false)
                        if form.relation(tail[...]) == .partial { result.append(form) }
                    }
                }
            }
        }
        return result
    }
    private var commandCaptureGeneration: UUID?
    // F2 reuses the just-polled occurrence's measured wait. These arrays clear on update/poll,
    // and frame starts drain synchronously before another recognizer update. No wall-clock
    // discount, cached wait or new deadline is introduced. — GPT-6.1 Sol
    private func acceptedFinalizationWait(_ action: String, range: Range<Int>) -> Double {
        if action == "speakerOutput" { return speakerOutputDetector.finalizationWait(over: range) }
        if action == "notificationOpenChat" { return notificationChatDetector.finalizationWait(over: range) }
        if let audio = VoiceAudioPhrase(rawValue: action) {
            return audioPhraseDetectors[audio]?.finalizationWait(over: range) ?? 0
        }
        guard let slot = PhraseSlot(rawValue: action) else { return 0 }
        if let audio = VoiceAudioPhrase.allCases.first(where: { $0.slots.contains(slot) }) {
            return audioPhraseDetectors[audio]?.finalizationWait(over: range) ?? 0
        }
        if let video = VideoCommand.allCases.first(where: { $0.slot == slot }) {
            return videoPhraseDetectors.finalizationWait(video, range: range)
        }
        switch slot {
        case .wakePhrase: return standaloneWake.finalizationWait(over: range)
        case .sleepPhrase: return endPhrase.finalizationWait(over: range)
        case .nextTrackPhrase: return nextTrackDetector.finalizationWait(over: range)
        case .playMusicPhrase, .pauseMusicPhrase: return musicPhraseDetector.finalizationWait(over: range)
        case .backPhrase: return historyDetectors.finalizationWait(.back, range: range)
        case .forwardPhrase: return historyDetectors.finalizationWait(.forward, range: range)
        case .showVoicePhrase: return showVoiceDetector.finalizationWait(over: range)
        case .leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase: return snapDetector.finalizationWait(over: range)
        case .showTranscriptionPhrase: return showTranscriptionDetector.finalizationWait(over: range)
        case .agentFlowPhrase: return agentFlowDetector.finalizationWait(over: range)
        case .stopAgentFlowPhrase: return stopAgentFlowDetector.finalizationWait(over: range)
        case .sendAgentFlowPhrase: return sendAgentFlowDetector.finalizationWait(over: range)
        case .switchInputPhrase: return max(switchInputDetector.finalizationWait(over: range), switchInputNamedDetector.finalizationWait(over: range))
        case .zoomInPhrase: return zoomPhraseDetectors.finalizationWait(.zoomIn, range: range)
        case .zoomOutPhrase: return zoomPhraseDetectors.finalizationWait(.zoomOut, range: range)
        default: return 0
        }
    }
    // Use the accepted words' audio time, even when an ASR revision arrives after Voice's handoff.
    // Every speech action supplies its normal replay route here. New actions cannot opt out
    // accidentally: the callback is required, while the user's per-command toggle defaults on. — GPT-6.1 Sol
    func reserveSpeech(_ action: String, target: String = "", range: Range<Int>?, discard: Bool = false,
                               discardReason: CommandSkipReason = .commandBusy, requiresMeasuredTime: Bool = false,
                               finalizedArgument: Bool = false, measuredFinalizationWait: Double = 0, revealHome: Bool = true, serialGroup: String? = nil, repeatCounts: Bool? = nil,
                               revisionCheck: ((Range<Int>) -> Bool)? = nil,
                               cue: CommandStartCue? = nil, startsAtOwner: Bool = false,
                               displayName: String? = nil, finalEnd: Bool = false, onReserved: (UUID) -> Void = { _ in },
                               onAccepted: (UUID) -> Void = { _ in },
                               onAcceptedAt: (UUID, Double) -> Void = { _, _ in },
                               repeatAction: @escaping (UUID) -> Void) -> UUID? {
        guard let range, commandContext.permitsNewOccurrence(in: range, allowsFreshCount: repeatCounts != false) else { return nil }
        // R9 value-owner claims also cover F2's fixed-to-fixed revisions: the same recorded
        // words cannot authorize another owner's effect. No receipt, cue or dispatch; a claim
        // is not a proven write. Found by Claude Fable 5.2. Fixed by GPT-6.1 Sol.
        // — Claude Opus 5.5; GPT-6.1 Sol
        guard !commandContext.claimedAcrossCommandOwner(range, action: action) else {
            Diagnostics.shared.record("command.admission.refused", info: ["action": action, "reason": "words_claimed_by_other_owner"])
            return nil
        }
        let measuredEnd = commandContext.hostEnd(of: range)
        let combinedChat = VoiceAudioPhrase(rawValue: action)?.direction != nil
        // A directional action (Chat or spoken mic, 8 December 2026) binds a specific call. Arrival-only fallback clocks
        // cannot prove that call existed when the words were spoken. Keep other receipts' policy.
        // Found by GPT-6.2 Astra. Fixed by GPT-6.1 Sol.
        guard !(combinedChat || requiresMeasuredTime) || measuredEnd != nil else {
            Diagnostics.shared.record("command.admission.refused", info: ["action": action, "reason": "missing_measured_audio_time"])
            return nil
        }
        let frozenEnd = combinedChat || requiresMeasuredTime || range.upperBound <= commandContext.prefixCount ? measuredEnd : nil
        let freshRange = commandContext.currentRange(range)
        guard frozenEnd != nil || !freshRange.isEmpty else { return nil }
        commandContext.claim(range, action: action)
        let command = repetitionKey(action)
        guard !commandAvailability.disabledIDs.contains(command) else { return nil }
        // Showing what was heard is independent of dispatch: failed or already-covered
        // commands still need visible feedback. Repeated runs reuse their receipt. — GPT-6.1 Sol
        if revealHome { showHomeForDetectedPhrase() }
        let now = Date().timeIntervalSince1970
        let index = freshRange.upperBound - 1
        let inputTime = listener.resultInputAudioTime ?? latestAudioTime
        let age: Double
        if let frozenEnd, let capturedAt = listener.resultCapturedAt {
            age = max(0, capturedAt - frozenEnd)
        } else { age = receiptWordEnds.indices.contains(index) ? max(0, inputTime - receiptWordEnds[index]) : 0 }
        guard age.isFinite else { return nil }
        let spokenAt = SpeechFrameFreshness.spokenAt(capturedAt: listener.resultCapturedAt,
            hostNow: Diagnostics.now, wallNow: now, modelAge: age)
        // A timed provider can finalize arguments on its model pause. Across a
        // rollover any pending owner can require the same measured quiet, even
        // a fixed Unmute waiting to see whether an argument follows. Subtract
        // only that deliberate wait from word age; the frame deadline still holds.
        let finalizedCustomUtterance = action == "customScript" && finalizedArgument
        let waitedForModel = finalizedArgument && (finalValueFrame || finalizedCustomUtterance)
            && runningSpeechModel.usesTimedCommandGrouping
        let waitedAfterRollover = frozenEnd != nil && commandContext.quietCompleted
            && (!finalizedCustomUtterance || runningSpeechModel.usesTimedCommandGrouping || commandContext.hasNativeQuietCompletion)
        let finalizationPause = waitedForModel || waitedAfterRollover ? SpeechOnset.pauseSeconds
            : min(max(0, max(measuredFinalizationWait, acceptedFinalizationWait(action, range: range))), SpeechOnset.pauseSeconds)
        var dispatchBefore = SpeechFrameFreshness.commandDeadline(frameDeadline: listener.liveFrameDeadline,
            modelAge: age, finalizationPause: finalizationPause)
        if let original = finalTimingDeadline(action, range: range), let current = dispatchBefore {
            dispatchBefore = min(current, original)
        }
        let expired = dispatchBefore.map({ Diagnostics.now <= $0 }) == false
        if expired {
            Diagnostics.shared.record("command.admission.expired", numbers: ["model_age_ms": age * 1000,
                "finalization_pause_ms": finalizationPause * 1000,
                "frame_age_ms": listener.resultCapturedAt.map { max(0, Diagnostics.now - $0) * 1000 } ?? -1,
                "input_age_ms": receiptWordEnds.indices.contains(index) ? (inputTime - receiptWordEnds[index]) * 1000 : -1],
                info: ["action": action])
        }
        do {
            switch try receipts.begin(action, target: target, session: receiptSession, at: spokenAt) {
            case .run(let id):
                // Command feedback: associate the exact occurrence with its root BEFORE the expiry
                // and count checks, which can finish synchronously. Presentation only.
                registerCommandOccurrence(id, action: action, logical: range, cue: cue, displayName: displayName, finalEnd: finalEnd)
                // An expired occurrence retains a failed receipt, never a cue. Found and fixed by
                // GPT-6.2 Astra. Command feedback (8 December 2026): it is a deliberate refusal of a
                // complete enabled occurrence with nothing sent, so it is shown as a skip with its
                // reason (orange words; Last Command only if it is the newest event).
                if expired {
#if DEBUG
                    commandFixtureIsolation?.expiredAdmissions.append((action, target, id))
#endif
                    finishCommand(id, .failedBeforeDispatch)
                    publishCommandSkip(id, reason: .admissionExpired)
                    return nil
                }
                onReserved(id)
                // Reservation alone never takes Last Command. Only a typed skip or a real start
                // can do so. Unattributed cancellation remains in history only.
                // Found by GPT-6.2 Astra; fixed by Claude Opus 5.5. — Claude Opus 5.5
                let startCue = cue ?? CommandStartCue.derived(action)
                var reserving = true
                var check = revisionCheck
                if let voice = VoiceAudioPhrase(rawValue: action) {
                    // Short Shush and longer Silence Voice have different rules.
                    // A newer refused alias must never change this receipt's policy.
                    let accepted = audioPhraseDetectors[voice]?.admitted
                    check = { [weak self] range in
                        guard let accepted else { return false }
                        return self?.audioPhraseDetectors[voice]?.permitsFixedRepeat(in: range, original: accepted) == true
                    }
                }
                let originalCheck = check
                check = { [weak self] range in
                    guard let self else { return false }
                    // Keep the accepted detector's original ownership check. Rejection words
                    // add a condition; they never replace the scheduler's fallback. Opus F1.
                    // — GPT-6.1 Sol
                    guard originalCheck?(range) ?? self.permitsCommandRevision(action, range) else { return false }
                    return self.rejectionAllows(command, range: range)
                }
                // Set only by the scheduler's own invalid-count guard, never inferred from a nil step.
                var invalidRepeatCount = false
                let execute: (UUID) -> Void = { [weak self] step in
                    guard let self else { return }
#if DEBUG
                    if let fixture = self.commandFixtureDispatch, self.commandFixtureUsesSink(for: action) {
                        guard self.transferSpeech(step) else { return }
                        self.commandFixtureIsolation?.lifecycle.append(("sink", action, id))
                        fixture(action, target, id)
                        self.finishCommand(step, .submitted)
                        return
                    }
#endif
                    if reserving { return }
                    Task { @MainActor [weak self] in
                        guard let self else { return }
                        guard !self.quitting, !self.commandAvailability.disabledIDs.contains(command), self.repetitions.shouldRun(step) else { self.finishCommand(step, .superseded); return }
                        if !startsAtOwner, !self.transferSpeech(step) { return }
                        repeatAction(step)
                    }
                }
                let step = repetitions.begin(id: id, range: range, repeats: repeatCounts ?? CommandRepetition.enabled(command), requiresTimes: PhraseSlot(rawValue: action)?.repeatCountRequiresTimes == true, bareNumberIsArgument: PhraseSlot(rawValue: action)?.bareNumberIsArgument == true, valueArgument: [PhraseSlot.spotifyVolumePhrase.rawValue, PhraseSlot.outputVolumePhrase.rawValue, PhraseSlot.youtubeVolumePhrase.rawValue, PhraseSlot.setSpeedPhrase.rawValue, PhraseSlot.setZoomPhrase.rawValue, PhraseSlot.lightBrightnessPhrase.rawValue, PhraseSlot.lightColourPhrase.rawValue].contains(action), discard: discard, command: command,
                    revisionOwner: action, revisionCheck: check, sealedArgument: finalizedArgument && (action == PhraseSlot.showChatPhrase.rawValue || action == PhraseSlot.switchInputPhrase.rawValue),
                    serialGroup: serialGroup, firstDispatchBefore: dispatchBefore, spokenAt: spokenAt,
                    onInvalidCount: { invalidRepeatCount = true },
                    onAccepted: { root in
#if DEBUG
                        commandFixtureIsolation?.schedulerAdmissions.append((action, root))
#endif
                        onAccepted(root)
                        onAcceptedAt(root, spokenAt)
                    }, onStart: { [weak self] root in
                        self?.beginSpokenAttempt(root, cue: startCue)
                    }) { step in
                    // Direct dispatch: matching and the existing occurrence/action guards own
                    // admission. No external intended-command classifier or network wait. — Codex
                    execute(step)
                }
                reserving = false
                if discard, repetitions.contains(id) { publishCommandSkip(id, reason: discardReason) }
                if step == nil, !repetitions.contains(id) {
                    finishCommand(id, .failedBeforeDispatch, detail: "Use a repeat count from 1 to 100.")
                    if invalidRepeatCount { publishCommandSkip(id, reason: .invalidRepeatCount) }
                }
#if DEBUG
                if commandFixtureUsesSink(for: action) { return nil } // The sink also owns its first dispatch.
#endif
                // The caller runs a returned step immediately, so it starts here, once. An owner with
                // its own queue or work edge (app, output, Voice audio, saved command) claims it there.
                if let step, !startsAtOwner, !transferSpeech(step) { return nil }
                return step
            case .covered: return nil
            }
        } catch {
            Diagnostics.shared.failure("voice.command.journal_failed", error)
            // A later lookup might recover. Without a durable claim it could repeat this action.
            return nil
        }
    }
    // All attempt owners use this same admission check, including the isolated test sink.
    // A denied transfer must settle its active step and never fall through to the sender.
    private func transferSpeech(_ step: UUID) -> Bool {
        var expired = false
        guard repetitions.transfer(step, onExpired: { expired = true }) else {
            finishCommand(step, expired ? .failedBeforeDispatch : .superseded,
                          skip: expired ? .admissionExpired : nil)
            return false
        }
        return true
    }

    private func showHomeForDetectedPhrase() {
        guard bringHomeForward, !quitting else { return }
        let requested = phraseWindow.show()
        Diagnostics.shared.record("window.phrase", info: ["result": requested ? "requested" : "window-unavailable"])
    }
    private func repetitionKey(_ action: String) -> String {
        HomeCommand.forAction(action)?.id ?? action
    }
    private func repeatWake(receipt: UUID) {
        Task { @MainActor in
            let previous = voiceTask
            await previous?.value
            guard !quitting, repetitions.shouldRun(receipt) else { finishCommand(receipt, .superseded); return }
            // Repeat the native Start action without replacing the first wake's opening capture.
            // Finding 8 (GPT-6.2 Astra): the repeat previously got a bare context, so it dropped the
            // original permission and effect hooks. It now arms the same ones as the first step,
            // and may act only on the first step's call: no launch, navigation, reuse or Start.
            // — Claude Opus 5.5
            let context = VoiceStartContext()
            context.mayCreateCall = false
            // It can't own a call it didn't create, so a cancelled/expired repeat must never fall
            // into recoverFromStartFailure's stop(), which ends a connected call. — Claude Opus 5.5
            context.preserveCallOnCancellation = true
            armSpokenOpening(context, receipt: receipt)
            voiceTask = Task { await openVoice(trigger: "Repeated wake", context: context, receipt: receipt) }
        }
    }
    private func repeatAudio(_ action: VoiceAudioPhrase, receipt: UUID, chatIntent: VoiceChatAudioIntent? = nil,
                             scope: SpokenAudioScope? = nil) {
        if let scope {
            guard scope == currentSpokenAudioScope, let slot = action.slots.first else {
                finishCommand(receipt, .superseded); return
            }
            var expired = false
            guard repetitions.shouldRun(receipt, onExpired: { expired = true }) else {
                finishCommand(receipt, expired ? .failedBeforeDispatch : .superseded,
                              skip: expired ? .admissionExpired : nil)
                return
            }
            if let activeSpokenAudio, joinableSpokenAudio() !== activeSpokenAudio {
                finishCommand(receipt, .superseded); return
            }
            let batch = activeSpokenAudio ?? VoiceAudioBatch()
            batch.reserved.append((action, slot, receipt, chatIntent))
            batch.scopedSteps.insert(receipt)
            if batch.task == nil { startVoiceAudio(batch) }
            return
        }
        Task { @MainActor in
            // The original handler may still be finishing another channel in the same transcript.
            // Await its real completion, without a timer or competing Voice operation. — GPT-6.1 Sol
            let previous = activeSpokenAudio?.task ?? voiceTask
            await previous?.value
            guard !quitting, !busy, activeSpokenAudio == nil, repetitions.shouldRun(receipt) else {
                finishCommand(receipt, .superseded); return
            }
            // OI-187: a queued or repeated Chat or spoken mic step stays in the Voice owner and
            // reads first. It never maps to the manual single-toggle shortcut, so “Mute mic three
            // times” is three reads and at most one key. — Claude Opus 5.5
            if action.direction != nil, let slot = action.slots.first {
                let batch = VoiceAudioBatch()
                batch.reserved = [(action, slot, receipt, chatIntent)]
                startVoiceAudio(batch)
                return
            }
            guard transferSpeech(receipt) else { return }
            let shortcut: HChatShortcutAction
            switch action {
            case .silenceSpeakers: shortcut = .silenceSpeakers
            case .unsilenceSpeakers: shortcut = .unsilenceSpeakers
            // Directional phrases returned above; refuse rather than toggle if that ever changes.
            case .muteMicrophone, .unmuteMicrophone, .muteChat, .unmuteChat: finishCommand(receipt, .failedBeforeDispatch); return
            }
            let permission = repetitions.dispatchPermission(for: receipt)
            do { _ = try await performShortcut(shortcut, playFeedback: false, beforeRemoteDispatch: {
                guard let permission else { throw CancellationError() }; try permission.check()
            }); finishCommand(receipt, .submitted) }
            // R7: refused before any key was posted; never Sent. — Claude Opus 5.5
            catch HControlFailure.unavailable(let detail) { finishCommand(receipt, .failedBeforeDispatch, detail: detail) }
            catch { finishCommand(receipt, .unknown, detail: error.localizedDescription) }
        }
    }

    // The former inline Show Voice handler; speech repetitions use the same navigation and status.
    // Moved without changing its current/previous-chat policy. — GPT-6.1 Sol
    private func repeatShowVoice(receipt id: UUID) {
        guard !quitting, showVoiceTask == nil else { finishCommand(id, .superseded); return }
        // R6: the root's own first-effect permission and call binding. A retired permission or an
        // unowned step never navigates. — Claude Opus 5.5
        guard let permission = repetitions.dispatchPermission(for: id), let binding = repetitions.callBinding(for: id) else {
            finishCommand(id, .superseded); return
        }
#if DEBUG
        let fixturePorts = commandFixtureIsolation != nil ? commandFixtureExecution.fixtureShowVoicePorts : nil
        if commandFixtureIsolation != nil, fixturePorts == nil { _ = commandFixtureRefuses("showVoice"); finishCommand(id, .failedBeforeDispatch); return }
#else
        let fixturePorts: ShowVoiceCommand.Ports? = nil
#endif
        guard transferSpeech(id) else { return }
        let ports = fixturePorts ?? .live
        showVoiceTask = Task { [weak self] in
            // `authorize` claims the permission at the true send edge (atomic expiry check plus first
            // effect); `valid` is this step's ownership and cancellation. — Claude Opus 5.5
            var expiredBeforeLink = false
            let result = await ShowVoiceCommand.perform(ports: ports, binding: binding,
                authorize: { (try? permission.claimDispatch()) != nil },
                valid: { [weak self] in
                    self?.quitting == false && self?.repetitions.shouldRun(id, onExpired: { expiredBeforeLink = true }) == true
                })
            guard let self else { return }
            // Completion can synchronously dispatch the next requested repetition. Clear the
            // finished task first so the next fresh action is not superseded by it.
            // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            self.showVoiceTask = nil
            // R6 receipt phases. Anything that may have sent the link stays unknown (stops later
            // counts, never fallback-eligible); accepted + frontmost is Sent; only a positive
            // selected-chat readback is Confirmed. A refusal before the send is failedBeforeDispatch,
            // or superseded when this step was cancelled rather than merely expired. — Claude Opus 5.5
            let phase: SpokenCommandJournal.Phase
            switch result.stage {
            case .confirmed: phase = .confirmed
            case .sent: phase = .submitted
            case .attempted: phase = .unknown
            case .refused: phase = result.refusal == .cancelled && (self.quitting || permission.isCancelled) ? .superseded : .failedBeforeDispatch
            }
            let inactiveDuringVoice = result.refusal == .inactive && self.observedVoicePresence == .active
            let refusal: CommandSkipReason?
            switch result.refusal {
            case .cancelled where expiredBeforeLink && !permission.isCancelled: refusal = .admissionExpired
            case .expired where !permission.isCancelled: refusal = .admissionExpired
            case .unknown: refusal = .voiceUnknown
            case .inactive: refusal = .previousVoiceMissing
            case .changed: refusal = .targetChanged
            default: refusal = nil
            }
            self.finishCommand(id, phase, detail: inactiveDuringVoice ? nil : result.message,
                               skip: result.mayHaveSent || inactiveDuringVoice ? nil : refusal)
            guard !self.quitting else { return }
            if !inactiveDuringVoice {
                self.desktopCommandStatus = result.message
                self.desktopStatusRequiresInactiveVoice = result.refusal == .inactive
            }
            // OI194/OI199: cued and shown as Running at its start, before resolution.
            Diagnostics.shared.record("voice.show", info: ["outcome": result.diagnostic, "previous": String(result.previous)])
        }
    }
    private func requestSpotifyVolume(_ request: SpotifySpokenVolume, receipt id: UUID) {
        guard !quitting, repetitions.shouldRun(id) else { finishCommand(id, .superseded); return }
        let choice = request.value
        Task { [weak self] in
            guard let self, !self.quitting, request.valid, self.repetitions.shouldRun(id) else {
                self?.finishCommand(id, .superseded); return
            }
            do {
                let actual: Int
                let permission = self.repetitions.dispatchPermission(for: id)
                let beforeWrite: () throws -> Void = {
                    guard let permission else { throw CancellationError() }
                    try permission.check()
                }
                // Finding 9 (GPT-6.2 Astra, root-qualified 8 December 2026). The check above still
                // guards the read and any policy save. The same locked permit is CLAIMED by the
                // player owner right before a real write, which records the first effect there,
                // and the occurrence's per-root target binding (the scheduler's existing record
                // binding, here holding the Spotify process) keeps every later count or correction
                // on the player the first step saw. A missing permit or binding refuses.
                // — Claude Opus 5.5
                let binding = self.repetitions.callBinding(for: id)
                let spoken = SpotifyVolumeSession.SpokenWrite(claim: {
                    guard let permission else { throw CancellationError() }
                    try permission.claimDispatch()
                }, admitPlayer: { binding?.admit($0) ?? false }, step: request.step, occurrence: request.root)
                switch choice {
                case .percent(let volume): actual = try await self.spotifyVolume.setVolume(to: volume, beforeWrite: beforeWrite, spoken: spoken)
                case .relative(let delta): actual = try await self.spotifyVolume.adjustVolume(by: delta, beforeWrite: beforeWrite, spoken: spoken)
                case .preset(let preset): actual = try await self.spotifyVolume.setPreset(preset, beforeWrite: beforeWrite, spoken: spoken)
                }
                // A real write already recorded itself at the writer. Completion alone (already at
                // this volume, or only a lease/override/preset save) is not a player write, so it
                // keeps the first-effect deadline for later counts and corrections. — Claude Opus 5.5
                self.finishCommand(id, .confirmed,
                                   detail: "Spotify volume · \(actual)%", hasDispatched: false)
                Diagnostics.shared.record("spotify.volume.command", numbers: ["actual": Double(actual)])
            } catch {
                let detail: String
                let failure = error as? SpotifyVolumeOperationFailure
                let phase: SpokenCommandJournal.Phase = failure?.beforeDispatch == true ? .failedBeforeDispatch : .unknown
                switch failure?.underlying ?? error {
                case let history as AdjustmentHistoryError: detail = history.message
                case SpotifyControlError.unavailable: detail = "Open Spotify, then try again."
                case SpotifyControlError.voiceUnavailable: detail = "Start Voice and turn on Set volume during Voice to use Normal or Lower."
                case SpotifyControlError.permissionRequired: detail = "Allow Spotify control to set its volume."
                default: detail = "Couldn’t set Spotify volume."
                }
                self.finishCommand(id, phase, detail: detail)
                // Bind the recovery button to this failed spoken command, never a later
                // command or a global permission warning. Consent does not replay it. — GPT-6.1 Sol
                if case SpotifyControlError.permissionRequired = failure?.underlying ?? error,
                   let root = request.root, self.latestCommandID == root {
                    self.spotifyPermissionReceiptID = root
                }
                Diagnostics.shared.failure("spotify.volume.command_failed", error)
            }
        }
    }
    // “Set speed” binds to the call heard at admission. Serial native work cannot retarget
    // a revised phrase to a replacement call, and one cue follows confirmed readback. — GPT-6.1 Sol
    private func requestChatSpeed(_ request: SpokenSpeed, receipt id: UUID) {
        changeSpeed(step: nil, call: request.call, receipt: id, request: request)
    }

    private func changeSpeed(step: AdjustmentStep?, call: VoicePeerCall?, receipt id: UUID, request: SpokenSpeed? = nil) {
        let previous = speedTail
        speedTail = Task { [weak self] in
            await previous?.value
            guard let self, !self.quitting, self.repetitions.shouldRun(id), request?.valid != false,
                  self.commandAvailability.isEnabled(.setSpeedPhrase) else {
                self?.finishCommand(id, .superseded); return
            }
            guard let call else {
                self.finishCommand(id, .failedBeforeDispatch, detail: "Open a Codex Voice chat, then try again.", skip: .voiceUnknown); return
            }
            let move = step.flatMap { self.speedHistory.transition($0, on: call) }
            guard let speed = move?.target ?? request?.value else {
                self.finishCommand(id, .failedBeforeDispatch, detail: AdjustmentHistoryError.empty.message); return
            }
            let result = await ModelBarVoiceSpeed.perform(call: call, speed: speed, expectedSpeed: move?.expected,
                didVerify: { before, after in
                    if let step {
                        self.speedHistory.confirm(step, on: call, from: before, to: after)
                    } else {
                        self.speedHistory.record(call, from: before, to: after, occurrence: request?.root)
                    }
                }, valid: {
                !self.quitting && self.enabled && request?.valid != false
                    && self.commandAvailability.isEnabled(.setSpeedPhrase) && self.repetitions.shouldRun(id)
            })
            if result.status == "speedChanged" {
                self.finishCommand(id, .failedBeforeDispatch, detail: AdjustmentHistoryError.changed.message)
            } else {
                self.finishCommand(id, result.succeeded ? .confirmed : .unknown, detail: result.message)
            }
            Diagnostics.shared.record("voice.speed.command", info: ["requested": speed.relayValue, "status": result.status])
        }
    }

    private func admitHue(_ command: HuePhrase.Command, slot: PhraseSlot) {
        // A revised amount must never add a second delta to a completed change.
        if let root = hueRoots[command.id] {
            if command.invalid || command.revised { repetitions.invalidateValue(root) }
            return
        }
        guard !command.invalid, !command.revised else { return }
        let run: (UUID) -> Void = { [weak self] id in self?.requestHue(command.value, slot: slot, receipt: id) }
        let repeats: Bool?
        if case .history = command.value { repeats = false } else { repeats = nil }
        if let id = reserveSpeech(slot.rawValue, target: command.value.receipt, range: command.range,
            measuredFinalizationWait: command.finalizationWait, serialGroup: "hue.lights", repeatCounts: repeats,
            onAccepted: { hueRoots[command.id] = $0 }, repeatAction: run) { run(id) }
    }

    private func requestHue(_ change: HueChange, slot: PhraseSlot, receipt id: UUID) {
        Task { [weak self] in
            guard let self else { return }
            guard !quitting, commandAvailability.isEnabled(slot), repetitions.shouldRun(id) else {
                finishCommand(id, .superseded); return
            }
            guard let permission = repetitions.dispatchPermission(for: id) else {
                finishCommand(id, .superseded); return
            }
            // The speech deadline governs sending to the controller. Its
            // subsequent Hue discovery and before-write check can take longer.
            let result = await hueLights.apply(change, slot: slot, expires: Date().timeIntervalSince1970 + 8,
                                               permission: permission)
            finishCommand(id, result.confirmed ? .confirmed : (result.attempted ? .unknown : .failedBeforeDispatch),
                          detail: result.message, hasDispatched: result.attempted)
        }
    }

    private func requestYouTubeVolume(_ request: SpokenYouTubeVolume, receipt id: UUID) {
        let adjustment = request.value
        videoBridge.setYouTubeVolume(adjustment, shouldSend: { [weak self] in
            guard let self else { return false }
            return !self.quitting && request.valid && request.value == adjustment && self.repetitions.shouldRun(id) && self.commandAvailability.isEnabled(.youtubeVolumePhrase)
        }) { [weak self] outcome in
            guard let self else { return }
            let phase: SpokenCommandJournal.Phase
            switch outcome {
            case .volume: phase = .confirmed
            case .rejected, .unavailable, .unsupported, .unchanged: phase = .failedBeforeDispatch
            default: phase = .unknown
            }
            let message = YouTubeVolumeReply.summary(outcome)
            self.finishCommand(id, phase, message: message)
            self.videoCommandStatus = message
            // Stage only: mode and stock outcome, never the spoken words.
            Diagnostics.shared.record("video.volume.result", info: ["mode": adjustment.isRelative ? "relative" : "absolute", "outcome": outcome.diagnostic])
        }
    }

    // Ethan's “Set volume thirty” binds to the output heard at admission. A route
    // change never redirects a queued/revised command to a different device. — GPT-6.1 Sol
    private func requestOutputVolume(_ request: SpokenOutputVolume, receipt id: UUID) {
        Task { [weak self] in
            guard let self, !self.quitting, request.valid, self.repetitions.shouldRun(id),
                  self.commandAvailability.isEnabled(.outputVolumePhrase) else {
                self?.finishCommand(id, .superseded); return
            }
            let volume = request.value
            do {
                let device = try request.device.get()
                // Visible findings 4 and 6: the step's existing locked permit goes into the
                // detached writer, which claims it right before the first needed property write,
                // recording the real write there. Captured here, on the main actor; the callback
                // holds only the permit, never self, the scheduler or the request. A missing
                // permit refuses the write. — Claude Opus 5.5
                let permission = self.repetitions.dispatchPermission(for: id)
                let claim: @Sendable () throws -> Void = {
                    guard let permission else { throw CancellationError() }
                    try permission.claimDispatch()
                }
                // CoreAudio's synchronous property calls run away from recognition/UI.
                let actual = try await self.outputVolumeCommands.set(volume, on: device, step: request.step, occurrence: request.root, beforeWrite: {
                    guard request.valid, self.repetitions.shouldRun(id) else { throw SystemOutputVolume.OperationFailure(underlying: CancellationError(), beforeDispatch: true) }
                }, beforeFirstWrite: claim)
                guard let percent = actual.percent else {
                    throw SystemOutputVolume.OperationFailure(underlying: SystemOutputVolume.Failure.unconfirmed, beforeDispatch: false)
                }
                // A readback-only confirmation (already at this volume) keeps the original
                // first-effect deadline for a later revision or count. Found by GPT-6.2 Astra.
                // Fixed by Claude Opus 5.5. — Claude Opus 5.5
                self.finishCommand(id, .confirmed, detail: "Output volume · \(percent)% · \(device.name)", hasDispatched: actual.wrote)
                Diagnostics.shared.record("output.volume.command", numbers: request.step == nil ? ["requested": Double(volume.amount)] : ["actual": Double(percent)], info: ["mode": request.step?.rawValue ?? (volume.isRelative ? "relative" : "absolute")])
            } catch {
                let failure = error as? SystemOutputVolume.OperationFailure
                let detail: String
                var skip: CommandSkipReason?
                switch failure?.underlying ?? error {
                case let history as AdjustmentHistoryError: detail = history.message
                case SystemOutputVolume.Failure.unsupported(let name): skip = .unsupportedVolume; detail = "\(name) has no adjustable software volume. Use its volume control."
                case SystemOutputVolume.Failure.outputChanged: skip = .outputChanged; detail = "Output changed. Volume wasn’t changed on the new output."
                default: detail = "Couldn’t confirm output volume."
                }
                self.finishCommand(id, failure?.beforeDispatch == false ? .unknown : .failedBeforeDispatch, detail: detail,
                                   skip: failure?.beforeDispatch == true ? skip : nil)
                Diagnostics.shared.failure("output.volume.command_failed", error)
            }
        }
    }
    private let voicePeerPriority = VoicePeerPriority()
    private let voicePeerMailbox = VoicePeerMailbox(handler: VoicePeerControl.respond)
    let spotifyVolume: SpotifyVoiceVolume
    // Owns its settings and status; started only with normal Voice ownership. — Claude Opus 5.5
    let voiceClarity = VoiceClarity()
    @Published var spotifyVolumeLimit = SpotifyVolumePolicy.limit() {
        didSet {
            UserDefaults.standard.set(spotifyVolumeLimit, forKey: SpotifyVolumePolicy.preferenceKey)
            spotifyVolume.volumeLimitChanged()
        }
    }
    @Published var lowerSpotifyDuringChat = UserDefaults.standard.bool(forKey: "lowerSpotifyDuringChat") {
        didSet {
            UserDefaults.standard.set(lowerSpotifyDuringChat, forKey: "lowerSpotifyDuringChat")
            spotifyVolume.setEnabled(lowerSpotifyDuringChat)
            updateVoiceCallMonitoring()
        }
    }
    @Published private(set) var voiceText = "Chat is off"
    @Published private(set) var microphone: MicrophoneState? = .muted
    let meter = AudioMeter()
    let artwork = HChatMotion()
    private(set) var lastArtworkTask: Task<Void, Never>?
    // Ethan’s Command flash means Sent or Confirmed. A matching phrase is
    // enough for artwork but never enough to flash the room. Resolve once per
    // receipt even if a custom colour finishes loading after the command.
    private enum PendingLight {
        case loading, colour(CommandPulse.Hue), accepted(Date)
    }
    private var pendingLights: [UUID: PendingLight] = [:]
    @Published var commandLightPulse = UserDefaults.standard.bool(forKey: "commandLightPulse") {
        didSet {
            if !commandLightPulse { pendingLights.removeAll() }
            UserDefaults.standard.set(commandLightPulse, forKey: "commandLightPulse")
        }
    }
    private func reserveCommandLight(_ id: UUID) {
        guard commandLightPulse, !quitting else { return }
        // Drop abandoned work rather than let a lost callback retain it indefinitely.
        if pendingLights.count >= 256 { pendingLights.removeAll() }
        pendingLights[id] = .loading
    }
    func flashCommand(_ pulse: CommandPulse, id: UUID) {
        reserveCommandLight(id)
        showCommandColour(pulse, id: id)
    }
    private func showCommandColour(_ pulse: CommandPulse, id: UUID) {
        let hue = pulse.selected()
        artwork.flashes.send(hue.color)
        guard commandLightPulse, !quitting, let pending = pendingLights[id] else { return }
        if case .accepted(let date) = pending {
            pendingLights[id] = nil
            lumaBeat.pulse(hue, id: id, started: date)
        } else {
            pendingLights[id] = .colour(hue)
        }
    }
    func finishCommandLight(_ id: UUID, phase: SpokenCommandJournal.Phase, at date: Date = Date()) {
        guard phase != .attempted, let pending = pendingLights.removeValue(forKey: id),
              commandLightPulse, !quitting, phase == .submitted || phase == .confirmed else { return }
        switch pending {
        case .colour(let hue): lumaBeat.pulse(hue, id: id, started: date)
        case .loading: pendingLights[id] = .accepted(date)
        case .accepted: pendingLights[id] = pending
        }
    }
    let micLight = MicLight()
    private(set) var lumaBeat = LumaBeatBridge()
    private var snapDetector = StandaloneWake()
    private var snapMatches: [NamedWindowSnap] = []
    private var lightDetector = StandaloneWake()
    private(set) var lightActions: [MicLightAction] = []
    // Match full disabled forms as blockers. A removed “Stop Lights Action
    // music” must never become the shorter whole-app Stop command.
    private var matchedLightActions: [MicLightAction] = []
    private var lightPatterns: [PhrasePattern] = []
    func connectMicLight() {
        micLight.onCommandsChanged = { [weak self] in self?.rebuildLightCommands() }
        micLight.connect(meter: meter)
        micLight.watchCompanion(lumaBeat)
    }
#if DEBUG
    // Inspect which phrase won in the real detector. The isolated dispatch
    // sink records one lighting owner for both whole-app and individual actions.
    var fixtureLightTargets: [MicLightAction.Target] {
        lightDetector.occurrences.compactMap { event in
            guard let i = event.patternIndex, matchedLightActions.indices.contains(i),
                  lightActions.contains(matchedLightActions[i]) else { return nil }
            return matchedLightActions[i].target
        }
    }
    func fixtureLightSwitches(_ bridge: LumaBeatBridge) {
        lumaBeat = bridge
        micLight.onCommandsChanged = { [weak self] in self?.rebuildLightCommands() }
        micLight.bind(bridge)
    }

    func fixtureMicLight(_ values: [MicLightRoom]) {
        precondition(hasCommandFixtureHome)
        micLight.preview(values)
        rebuildLightCommands()
    }
#endif
    private func rebuildLightCommands() {
        let reserved = Set((customLiteralPhrases + configuredPatterns.values.flatMap { $0.map(\.text) }
                + activeSpeakerCommands.map { $0.pattern.text } + activeSwitchInputCommands.map { $0.pattern.text })
                .map(PhraseList.key))
        // A saved phrase or spelling keeps its words on upgrade. All readers
        // (including timing and commands.list) use these same resolved actions. — GPT-6.3 Astra
        let claimed = reserved.union(phraseDictionaries.values.joined().map(PhraseList.key))
        let next = micLight.actions.compactMap { action -> MicLightAction? in
            guard !reserved.contains(PhraseList.key(action.words)) else { return nil }
            var resolved = action
            if similarPhrases {
                resolved.effectiveSpellings = action.stockSpellings.filter { !claimed.contains(PhraseList.key($0)) }
            }
            return resolved
        }
        let active = next.filter { !commandAvailability.disabledIDs.contains($0.builtInID) }
        guard next != matchedLightActions || active != lightActions else { return }
        matchedLightActions = next
        lightActions = active
        lightPatterns = next.map(\.pattern)
        lightForms = active.flatMap { action in
            ([action.words] + action.effectiveSpellings).map {
                CommandRecognitionContext.Form(words: PhraseMatcher.words($0), takesArgument: false, owner: MicLightAction.key)
            }
        }
        lightDetector.reset()
        objectWillChange.send()
    }
    @Published private(set) var transcript = ""
    // Accepted occurrence marks for this batch: custom-command words and (OI-196) app-name arguments.
    @Published private(set) var customTranscriptHighlights: [PhraseHighlights.Accepted] = []
    // The current document owns the visible suffix only. A reply never borrows ambient words.
    // Found and fixed by GPT-6.2 Astra. — GPT-6.2 Astra
    var transcriptCommandPrefix: String {
        guard pendingTranscriptBatchID == nil, !notificationReplies.interceptsSpeech,
              Array(PhraseMatcher.words(commandContext.text).dropFirst(commandContext.prefixCount)) == PhraseMatcher.words(transcript)
        else { return "" }
        return commandContext.transcriptCommandPrefix
    }
    @Published private(set) var transcriptBatchID = UUID()
    @Published private(set) var transcriptStartedAt: Date?
    private var pendingTranscriptBatchID: UUID? = UUID()
    let transcriptHistory = TranscriptHistoryReader(directory: TranscriptArchive.directory)
    var transcriptDocument: TranscriptHistoryDocument? {
        guard !transcript.isEmpty, let transcriptStartedAt else { return nil }
        return .init(id: transcriptBatchID, startedAt: transcriptStartedAt, text: transcript, results: transcriptResults)
    }
    @Published private(set) var archiveError: String?
    @Published var saveTranscripts = UserDefaults.standard.object(forKey: "saveTranscripts") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(saveTranscripts, forKey: "saveTranscripts")
            archive.boundary()
        }
    }
    @Published private(set) var detectionRunning = false {
        didSet { if oldValue != detectionRunning { updateVideoSpeech() } }
    }
    @Published private(set) var checkingSpeech = false {
        didSet { if oldValue != checkingSpeech { updateVideoSpeech() } }
    }
    @Published private(set) var speechCheckText = ""
    @Published private(set) var computeText = "Local speech · Neural Engine + CPU"
    @Published private(set) var computeDetail = "Checking local model…"
    // The app's command microphone with its CoreAudio listeners. A regression fixture injects the
    // non-observing MicrophoneInputs(defaults:hardware:) instead. — Claude Opus 5.5
    let inputs: MicrophoneInputs
    // Reuse the command microphone's device notifications and the same saved-choice model.
    // This destination has no second hardware listener and never reconfigures capture. — GPT-6.1 Sol
    lazy var switchInputMicrophones = MicrophoneInputs(defaults: .standard,
        hardware: .init(devices: { [weak self] in self?.inputs.devices ?? [] },
                        systemDefault: { [weak self] in self?.inputs.systemDefault ?? 0 }), storageKeys: .switchInput)
    @Published var switchInputUseCommandMicrophone = UserDefaults.standard.object(forKey: SystemInputSwitch.useCommandMicrophoneKey) as? Bool ?? true {
        didSet {
            guard switchInputUseCommandMicrophone != oldValue else { return }
            UserDefaults.standard.set(switchInputUseCommandMicrophone, forKey: SystemInputSwitch.useCommandMicrophoneKey)
            repetitions.cancelPending(command: PhraseSlot.switchInputPhrase.rawValue)
        }
    }
    let dock: DockMonitor                               // GateModelOwners; default DockMonitor()
    private let listeningPreferences = ListeningPreferences()
    @Published private(set) var manualListeningEnabled = ListeningPreferences().manualEnabled {
        didSet {
            listeningPreferences.manualEnabled = manualListeningEnabled
            if manualListeningEnabled {
                manualListeningOff = false
                invalidateConditionCheck()
            }
            if oldValue != manualListeningEnabled { updateListeningDelay = nil }
        }
    }
    // Manual On is remembered independently of docking.
    // An automatic dock start also appears On, without saving a manual override.
    var listeningToggleOn: Bool {
        manualListeningEnabled || enabled || (busy && status == "Starting")
    }
    @Published private(set) var manualListeningOff = ListeningPreferences().manualOff {
        didSet { listeningPreferences.manualOff = manualListeningOff }
    }
    var listeningRuleOverridden: Bool { automaticListening && (manualListeningEnabled || manualListeningOff) }
    @Published private(set) var listeningRule = ListeningPreferences().rule
    @Published private(set) var listeningCheck = ""
    private let conditionRunner = ListeningScriptCheck()
    private var conditionID = UUID()
    private var ruleMatches = false
    private func invalidateConditionCheck() {
        conditionID = UUID()
        conditionRunner.cancel()
        listeningCheck = ""
    }

    // A change to the condition does not grant permission to undo manual Off.
    // Returning control to the rule is a separate action. — GPT-6.3 Astra
    @discardableResult func setListeningRule(_ rule: ListeningRule) -> Bool {
        guard (0...600).contains(rule.delay), rule.condition != .script || rule.validScript else { return false }
        listeningPreferences.rule = rule
        listeningRule = rule
        updateListeningDelay = nil
        cancelAutomaticStart(reason: "rule_changed")
        applyAutomaticListening()
        return true
    }
    func followListeningRule() {
        guard automaticListening, !busy, !quitting else { return }
        manualListeningEnabled = false
        manualListeningOff = false
        policy.resume()
        applyAutomaticListening()
    }
    func recheckListeningRule() {
        let old = conditionID
        dock.refresh()
        if conditionID == old { applyAutomaticListening() }
    }
    @Published var automaticListening = ListeningPreferences().automatic {
        didSet {
            listeningPreferences.rule = listeningRule
            listeningPreferences.automatic = automaticListening
            if oldValue != automaticListening { updateListeningDelay = nil }
            if oldValue, !automaticListening {
                manualListeningEnabled = enabled || (busy && status == "Starting")
            }
            dockDelay.invalidateStartup(); policy.resume(); applyAutomaticListening()
        }
    }
    // The saved choice, a choice still downloading and the model recognition uses are
    // separate (SpeechModelSelection), so a download never interrupts working
    // recognition and a missing saved model keeps its preference. Only
    // requestSpeechModel and a verified, still-current download write the preference.
    // — Claude Opus 5.5
    let speechModels: SpeechModelLibrary
    @Published private(set) var speechSelection: SpeechModelSelection
    var speechModel: SpeechModel { speechSelection.saved }
    var runningSpeechModel: SpeechModel { speechSelection.running }
    var pendingSpeechModel: SpeechModel? { speechSelection.pending }
    // Keep the existing hint behaviour until Ethan unchecks “Use word hints”.
    // Changing the vocabulary alone must not restart capture or edit commands. — GPT-6.3 Astra
    @Published var wordHintsEnabled = UserDefaults.standard.object(forKey: "wordHintsEnabled") as? Bool ?? true {
        didSet {
            guard oldValue != wordHintsEnabled else { return }
            UserDefaults.standard.set(wordHintsEnabled, forKey: "wordHintsEnabled")
            updateRecognitionWordHints()
        }
    }
    @Published var nemotronEnglish = NemotronEnglish(rawValue: UserDefaults.standard.string(forKey: "nemotronEnglish") ?? "") ?? .defaultChoice {
        didSet {
            guard oldValue != nemotronEnglish else { return }
            UserDefaults.standard.set(nemotronEnglish.rawValue, forKey: "nemotronEnglish")
            listener.nemotronEnglish = nemotronEnglish
        }
    }
    @Published var includeOtherPhrases = UserDefaults.standard.bool(forKey: "includeOtherPhrases") {
        didSet {
            guard oldValue != includeOtherPhrases else { return }
            UserDefaults.standard.set(includeOtherPhrases, forKey: "includeOtherPhrases")
            updateRecognitionWordHints()
        }
    }
    var wordHintCount: Int { listener.recognitionWordHints.count }
    @Published private(set) var speechModelSwitchWaiting = false
    private var speechModelSwitchTask: Task<Void, Never>?
    private var speechModelSwitchObservations: [AnyCancellable] = []
    // Keep the optional microphone effect behind a reversible availability flag.
    // Legacy enabled values cannot run hidden processing while it is unavailable.
    // — GPT-6.1 Sol
    @Published var inputNoiseReductionEnabled = InputNoiseReductionAvailability.isAvailable && UserDefaults.standard.bool(forKey: "inputNoiseReductionEnabled") {
        didSet {
            guard InputNoiseReductionAvailability.isAvailable else {
                if inputNoiseReductionEnabled { inputNoiseReductionEnabled = false }
                return
            }
            guard oldValue != inputNoiseReductionEnabled else { return }
            UserDefaults.standard.set(inputNoiseReductionEnabled, forKey: "inputNoiseReductionEnabled")
            applyInputNoiseReduction()
        }
    }
    @Published private(set) var inputNoiseReductionState: InputNoiseReductionState = .off
    @Published private(set) var inputNoiseReductionWaiting = false
    private var inputNoiseReductionTask: Task<Void, Never>?
    @Published private(set) var changingModel = false
    @Published var wakePhrase = PhraseSlot.wakePhrase.savedValue() {
        didSet { UserDefaults.standard.set(wakePhrase, forKey: "wakePhrase"); updatePhrases() }
    }
    @Published var sleepPhrase = PhraseSlot.sleepPhrase.savedValue() {
        didSet { UserDefaults.standard.set(sleepPhrase, forKey: "sleepPhrase"); updatePhrases() }
    }
    @Published var mutePhrase = PhraseSlot.mutePhrase.savedValue() {
        didSet { UserDefaults.standard.set(mutePhrase, forKey: "mutePhrase"); updatePhrases() }
    }
    @Published var silentPhrase = PhraseSlot.silentPhrase.savedValue() {
        didSet { UserDefaults.standard.set(silentPhrase, forKey: "silentPhrase"); updatePhrases() }
    }
    @Published var silencePhrase = PhraseSlot.silencePhrase.savedValue() {
        didSet { UserDefaults.standard.set(silencePhrase, forKey: "silencePhrase"); updatePhrases() }
    }
    @Published var unmutePhrase = PhraseSlot.unmutePhrase.savedValue() {
        didSet { UserDefaults.standard.set(unmutePhrase, forKey: "unmutePhrase"); updatePhrases() }
    }
    @Published var unsilencePhrase = PhraseSlot.unsilencePhrase.savedValue() {
        didSet { UserDefaults.standard.set(unsilencePhrase, forKey: "unsilencePhrase"); updatePhrases() }
    }
    // OI-187 combined Chat commands. — Claude Opus 5.5
    @Published var muteChatPhrase = PhraseSlot.muteChatPhrase.savedValue() {
        didSet { UserDefaults.standard.set(muteChatPhrase, forKey: PhraseSlot.muteChatPhrase.rawValue); updatePhrases() }
    }
    @Published var unmuteChatPhrase = PhraseSlot.unmuteChatPhrase.savedValue() {
        didSet { UserDefaults.standard.set(unmuteChatPhrase, forKey: PhraseSlot.unmuteChatPhrase.rawValue); updatePhrases() }
    }
    @Published var pauseVideoPhrase = PhraseSlot.pauseVideoPhrase.savedValue() {
        didSet { UserDefaults.standard.set(pauseVideoPhrase, forKey: "pauseVideoPhrase"); updatePhrases() }
    }
    @Published var rewindVideoPhrase = PhraseSlot.rewindVideoPhrase.savedValue() {
        didSet { UserDefaults.standard.set(rewindVideoPhrase, forKey: PhraseSlot.rewindVideoPhrase.rawValue); updatePhrases() }
    }
    @Published var rewindVideoSeconds = VideoCommand.rewindSeconds() {
        didSet { UserDefaults.standard.set(rewindVideoSeconds, forKey: VideoCommand.rewindSecondsPreference) }
    }
    private let videoSpeech = PauseVideoDuringVoice()
    @Published private(set) var nearbyVoiceDetected = false
    // “Pause video while speaking” starts on and remembers an explicit opt-out. — GPT-6.3 Astra
    @Published var pauseVideoDuringVoice = UserDefaults.standard.object(forKey: PauseVideoDuringVoice.preference) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(pauseVideoDuringVoice, forKey: PauseVideoDuringVoice.preference)
            updateVideoSpeech()
        }
    }
    @Published var reduceMacAudioDuringVoice = UserDefaults.standard.object(forKey: PauseVideoDuringVoice.reductionPreference) as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(reduceMacAudioDuringVoice, forKey: PauseVideoDuringVoice.reductionPreference)
            updateVideoSpeech()
        }
    }
    private var videoReplyGate = VoiceClarityCallGate()
    private var videoCallUncertain = false
    @Published var pauseVideoDuringCodexReplies = UserDefaults.standard.bool(forKey: PauseVideoDuringVoice.repliesPreference) {
        didSet {
            UserDefaults.standard.set(pauseVideoDuringCodexReplies, forKey: PauseVideoDuringVoice.repliesPreference)
            updateVideoSpeech()
        }
    }
    @Published var videoResumeQuietMilliseconds: Int = {
        let saved = UserDefaults.standard.integer(forKey: PauseVideoDuringVoice.quietPreference)
        return VideoSpeechDetector.quietRange.contains(saved) ? saved : VideoSpeechDetector.defaultQuietMilliseconds
    }() {
        didSet {
            UserDefaults.standard.set(videoResumeQuietMilliseconds, forKey: PauseVideoDuringVoice.quietPreference)
            updateVideoSpeech()
        }
    }
    var videoMonitor: VideoSpeechMonitor { videoSpeech.monitor }
    var hasVideoCommand: Bool { HomeIntegration.video.commands.contains(where: commandAvailability.isEnabled) }
    private func updateVideoSpeech() {
        // Ethan's “voice” here means speaking into the command mic. The
        // Codex call and its mute switch don't own that microphone.
        // Recognition can restart mid-sentence while listening stays on. That
        // is not the end of Ethan's speech. Found and fixed by Claude Opus 5.6.
        let available = enabled && !checkingSpeech && !quitting
        videoSpeech.follow(listener, listening: available && detectionRunning, recovering: available && !detectionRunning,
                           enabled: pauseVideoDuringVoice, hasVideoCommand: hasVideoCommand,
                           reduce: reduceMacAudioDuringVoice,
                           replyCall: pauseVideoDuringCodexReplies && !quitting ? videoReplyGate.callIdentifier : nil,
                           uncertainCall: pauseVideoDuringCodexReplies && !quitting && videoCallUncertain,
                           quietMilliseconds: videoResumeQuietMilliseconds)
    }

    @Published var restoreVideoMusicState = VideoMusicResumeContext.enabled() {
        didSet {
            UserDefaults.standard.set(restoreVideoMusicState, forKey: VideoMusicResumeContext.preferenceKey)
            spotifyVolume.videoMusicGate.invalidate()
            spotifyVolume.setVideoMusicObservationEnabled(restoreVideoMusicState)
        }
    }
    @Published var rewindFivePhrase = PhraseSlot.rewindFivePhrase.savedValue() {
        didSet { UserDefaults.standard.set(rewindFivePhrase, forKey: "rewindFivePhrase"); updatePhrases() }
    }
    @Published var rewindTenPhrase = PhraseSlot.rewindTenPhrase.savedValue() {
        didSet { UserDefaults.standard.set(rewindTenPhrase, forKey: "rewindTenPhrase"); updatePhrases() }
    }
    @Published var playVideoPhrase = PhraseSlot.playVideoPhrase.savedValue() {
        didSet { UserDefaults.standard.set(playVideoPhrase, forKey: "playVideoPhrase"); updatePhrases() }
    }
    @Published var pauseMusicPhrase = PhraseSlot.pauseMusicPhrase.savedValue() {
        didSet { UserDefaults.standard.set(pauseMusicPhrase, forKey: "pauseMusicPhrase"); updatePhrases() }
    }
    @Published var playMusicPhrase = PhraseSlot.playMusicPhrase.savedValue() {
        didSet { UserDefaults.standard.set(playMusicPhrase, forKey: "playMusicPhrase"); updatePhrases() }
    }
    @Published var outputVolumePhrase = PhraseSlot.outputVolumePhrase.savedValue() {
        didSet { UserDefaults.standard.set(outputVolumePhrase, forKey: PhraseSlot.outputVolumePhrase.rawValue); updatePhrases() }
    }
    @Published var lightBrightnessPhrase = PhraseSlot.lightBrightnessPhrase.savedValue() {
        didSet { UserDefaults.standard.set(lightBrightnessPhrase, forKey: PhraseSlot.lightBrightnessPhrase.rawValue); updatePhrases() }
    }
    @Published var lightColourPhrase = PhraseSlot.lightColourPhrase.savedValue() {
        didSet { UserDefaults.standard.set(lightColourPhrase, forKey: PhraseSlot.lightColourPhrase.rawValue); updatePhrases() }
    }
    @Published var youtubeVolumePhrase = PhraseSlot.youtubeVolumePhrase.savedValue() {
        didSet { UserDefaults.standard.set(youtubeVolumePhrase, forKey: PhraseSlot.youtubeVolumePhrase.rawValue); updatePhrases() }
    }
    @Published var nextTrackPhrase = PhraseSlot.nextTrackPhrase.savedValue() {
        didSet { UserDefaults.standard.set(nextTrackPhrase, forKey: PhraseSlot.nextTrackPhrase.rawValue); updatePhrases() }
    }
    @Published var backPhrase = PhraseSlot.backPhrase.savedValue() {
        didSet { UserDefaults.standard.set(backPhrase, forKey: PhraseSlot.backPhrase.rawValue); updatePhrases() }
    }
    @Published var forwardPhrase = PhraseSlot.forwardPhrase.savedValue() {
        didSet { UserDefaults.standard.set(forwardPhrase, forKey: PhraseSlot.forwardPhrase.rawValue); updatePhrases() }
    }
    @Published var spotifyVolumePhrase = PhraseSlot.spotifyVolumePhrase.savedValue() {
        didSet { UserDefaults.standard.set(spotifyVolumePhrase, forKey: PhraseSlot.spotifyVolumePhrase.rawValue); updatePhrases() }
    }
    @Published var switchAppPhrase = PhraseSlot.switchAppPhrase.savedValue() {
        didSet { UserDefaults.standard.set(switchAppPhrase, forKey: "switchAppPhrase"); updatePhrases() }
    }
    @Published var openAppPhrase = PhraseSlot.openAppPhrase.savedValue() {
        didSet { UserDefaults.standard.set(openAppPhrase, forKey: "openAppPhrase"); updatePhrases() }
    }
    @Published var showVoicePhrase = PhraseSlot.showVoicePhrase.savedValue() {
        didSet { UserDefaults.standard.set(showVoicePhrase, forKey: "showVoicePhrase"); updatePhrases() }
    }
    @Published var leftHalfPhrase = PhraseSlot.leftHalfPhrase.savedValue() {
        didSet { UserDefaults.standard.set(leftHalfPhrase, forKey: PhraseSlot.leftHalfPhrase.rawValue); updatePhrases() }
    }
    @Published var rightHalfPhrase = PhraseSlot.rightHalfPhrase.savedValue() {
        didSet { UserDefaults.standard.set(rightHalfPhrase, forKey: PhraseSlot.rightHalfPhrase.rawValue); updatePhrases() }
    }
    @Published var topHalfPhrase = PhraseSlot.topHalfPhrase.savedValue() {
        didSet { UserDefaults.standard.set(topHalfPhrase, forKey: PhraseSlot.topHalfPhrase.rawValue); updatePhrases() }
    }
    @Published var bottomHalfPhrase = PhraseSlot.bottomHalfPhrase.savedValue() {
        didSet { UserDefaults.standard.set(bottomHalfPhrase, forKey: PhraseSlot.bottomHalfPhrase.rawValue); updatePhrases() }
    }
    @Published var fullWindowPhrase = PhraseSlot.fullWindowPhrase.savedValue() {
        didSet { UserDefaults.standard.set(fullWindowPhrase, forKey: PhraseSlot.fullWindowPhrase.rawValue); updatePhrases() }
    }
    @Published var zoomInPhrase = PhraseSlot.zoomInPhrase.savedValue() {
        didSet { UserDefaults.standard.set(zoomInPhrase, forKey: "zoomInPhrase"); updatePhrases() }
    }
    @Published var zoomOutPhrase = PhraseSlot.zoomOutPhrase.savedValue() {
        didSet { UserDefaults.standard.set(zoomOutPhrase, forKey: "zoomOutPhrase"); updatePhrases() }
    }
    // OI-178/OI-186: a new slot with no saved key reads its default (“Set zoom”) and is enabled by
    // default (CommandAvailability stores only disabled commands), so an upgrade adds it without
    // rewriting any other saved phrase, deletion or off choice. — Claude Opus 5.5
    @Published var setZoomPhrase = PhraseSlot.setZoomPhrase.savedValue() {
        didSet { UserDefaults.standard.set(setZoomPhrase, forKey: PhraseSlot.setZoomPhrase.rawValue); updatePhrases() }
    }
    // Extra explicit phrases listed below each section's main phrase (Ethan, 14 November 2026).
    // One store serves both the + rows and slash entry; each main phrase keeps its existing key.
    @Published private(set) var phraseAliases: [PhraseSlot: [PhraseRow]] =
        PhraseList.decode(UserDefaults.standard.object(forKey: PhraseList.defaultsKey)).mapValues { $0.map { PhraseRow($0) } } {
        didSet {
            let defaults = UserDefaults.standard
            defaults.set(PhraseList.encode(phraseAliases.mapValues { $0.map(\.text) }, preserving: defaults.object(forKey: PhraseList.defaultsKey)),
                         forKey: PhraseList.defaultsKey)
            updatePhrases()
        }
    }
    // Detection, highlighting, cancellation and startup capture all read this one configuration.
    @Published private(set) var phraseConfiguration = PhraseConfiguration(rows: [:])
    @Published private(set) var commandAvailability = CommandAvailability.load()
    @Published private(set) var commandEditor: CommandEditorRequest?
    var disabledCommands: [HomeCommand] {
        HomeCommand.all.filter { isCommandListed($0, on: .settings) }
    }
    func isCommandListed(_ command: HomeCommand, on origin: CommandEditorRequest.Origin) -> Bool {
        if commandEditor?.command == command { return commandEditor?.origin == origin }
        return commandAvailability.isEnabled(command) == (origin == .home)
    }
    func openCommandSettings(_ command: HomeCommand, from origin: CommandEditorRequest.Origin) {
        guard commandEditor == nil else { return }
        commandEditor = .init(command: command, origin: origin)
    }
    func closeCommandSettings(from origin: CommandEditorRequest.Origin) {
        if commandEditor?.origin == origin { commandEditor = nil }
    }
    func setBuiltIn(_ item: BuiltInCommand, enabled: Bool) {
        if let command = HomeCommand.all.first(where: { $0.id == item.id }) {
            if enabled { setCommandEnabled(true, command: command) }
            else { setCommands([command], enabled: false, remove: true) }
            return
        }
        let notification = CommandSection.notifications.builtIns.contains(item)
        guard notification || CommandSection.lighting.builtIns.contains(item),
              commandAvailability.disabledIDs.contains(item.id) == enabled else { return }
        var updated = commandAvailability
        updated.setEnabled(enabled, id: item.id, remove: !enabled)
        commandAvailability = updated
        updated.save()
        if notification {
            // Match the existing dictionary-edit boundary. Never let an old
            // frozen “send reply” survive a change of command ownership.
            notificationReplies.interrupted("settings-changed")
        }
        updatePhrases()
    }
    func setCommandEnabled(_ value: Bool, command: HomeCommand) {
        guard commandAvailability.isEnabled(command) != value else { return }
        for group in HomeIntegration.allCases where group.commands.contains(command) {
            UserDefaults.standard.removeObject(forKey: group.savedGroup)
        }
        setCommands([command], enabled: value)
    }
    func setIntegration(_ group: HomeIntegration, enabled: Bool, defaults: UserDefaults = .standard) {
        let commands = group.commands.filter { !commandAvailability.removedIDs.contains($0.id) }
        guard !commands.isEmpty else { return }
        let active = commands.filter(commandAvailability.isEnabled)
        guard enabled == active.isEmpty else { return }
        if enabled {
            let previous = defaults.stringArray(forKey: group.savedGroup)
            let selected = commands.filter { previous?.contains($0.id) ?? true }
            defaults.removeObject(forKey: group.savedGroup)
            setCommands(selected, enabled: true)
        } else {
            defaults.set(active.map(\.id), forKey: group.savedGroup)
            setCommands(active, enabled: false)
        }
    }
    private func setCommands(_ commands: [HomeCommand], enabled value: Bool, remove: Bool = false) {
        var next = commandAvailability
        for command in commands {
            next.setEnabled(value, id: command.id, remove: remove)
            if !value { repetitions.cancelPending(command: command.id) }
            Diagnostics.shared.record("command.availability", info: ["command": command.id, "enabled": String(value)])
        }
        commandAvailability = next
        updateVideoSpeech()
        next.save()
        updatePhrases(cancelPendingApps: commands.contains { $0.slots.contains(.switchAppPhrase) })
    }
    // Each command's default-on Plurals choice (Ethan, 4 December 2026). The derived spellings
    // are rebuilt through the same path as a phrase edit; nothing else is saved. — Claude Opus 5.5
    @Published private(set) var commandPlurals = CommandPlurals.load()
    @Published var commandTimingEnabled = UserDefaults.standard.object(forKey: CommandTimingSettings.enabledPreferenceKey) as? Bool ?? CommandTimingSettings.defaultEnabled {
        didSet {
            UserDefaults.standard.set(commandTimingEnabled, forKey: CommandTimingSettings.enabledPreferenceKey)
            updatePhrases()
        }
    }
    @Published private(set) var commandTiming = CommandTimingSettings(defaults: .standard)
    @Published private(set) var commandRejectionWords = CommandRejectionWords(defaults: .standard)
    @Published private(set) var sentenceTrials = SentenceTrialHistory()
    private var timingConfigurationGeneration: UInt64 = 0
    private var commandPlayback = CommandPlaybackEvidence()
    private struct PendingPause {
        let identity: CommandPlaybackEvidence.Identity
        let scope: CommandPlaybackEvidence.Scope
        let pause: CommandEnding.TailPause
        let task: Task<Void, Never>
    }
    private var pendingPause: PendingPause? {
        didSet { oldValue?.task.cancel() }
    }
    private struct PendingTimedCustom {
        let utterance: CustomCommandUtterance
        let proof: FinalEndingProof
    }
    private var pendingTimedCustoms: [PendingTimedCustom] = []
    private var titleEndingProof: FinalEndingProof?
    private var inputEndingProof: FinalEndingProof?
    private struct PendingTimedEnd {
        let utterance: CustomCommandUtterance
        let call: String
        let proof: FinalEndingProof
    }
    private var pendingTimedEnds: [PendingTimedEnd] = []
    // Settling a final keeps its first frame's deadline at the eventual reservation.
    // This is timing evidence only; it never stores an executable action. — GPT-6.1 Sol
    private var settledTimingFinals: [FinalEndingProof] = []
    private func retainSettledTimingFinal(_ proof: FinalEndingProof) {
        settledTimingFinals.removeAll { $0.deadline < Diagnostics.now || ($0.scope == proof.scope && $0.range == proof.range) }
        settledTimingFinals.append(proof)
        if settledTimingFinals.count > 64 { settledTimingFinals.removeFirst(settledTimingFinals.count - 64) }
    }
    private func finalTimingDeadline(_ action: String, range: Range<Int>) -> Double? {
        let clock = commandContext.occurrenceTimings
        return settledTimingFinals.filter { proof in
            guard proof.scope.capture == listener.commandCaptureGeneration,
                  proof.scope.document == commandContext.customGroup,
                  proof.scope.settings == timingConfigurationGeneration, proof.range == range,
                  let current = clock.audioRange(in: range), let original = proof.audioIdentity,
                  SpeechOccurrenceTimings.overlaps(original, current) else { return false }
            switch proof.scope.owner {
            case .custom(let generation): return action == "customScript" && generation == customGeneration
            case .title: return action == PhraseSlot.showChatPhrase.rawValue
            case .bareInput: return action == PhraseSlot.switchInputPhrase.rawValue
            case .finalEnd: return action == PhraseSlot.sleepPhrase.rawValue
            }
        }.map(\.deadline).min()
    }
    // Repeated timing checks on one speech frame used to rebuild the entire
    // list, including every custom sound identity. Reuse only while all four
    // inputs are equal. Playback and the per-utterance clock are still live.
    private struct TimingInputs: Equatable {
        let enabled: Bool
        let settings: CommandTimingSettings
        let hasLights: Bool
        let custom: [CustomScriptPhrases.Command]?
    }
    private static let builtInKeys = Set(HomeCommand.all.map(\.id))
    private var lastTiming: (inputs: TimingInputs, keys: Set<String>, both: Set<String>)?
    private var timedCommandKeys: Set<String> { timingOwnership.keys }
    private var timingOwnership: (keys: Set<String>, both: Set<String>) {
        let inputs = TimingInputs(enabled: commandTimingEnabled, settings: commandTiming,
                                  hasLights: !lightActions.isEmpty, custom: customCommands)
        if let lastTiming, lastTiming.inputs == inputs { return (lastTiming.keys, lastTiming.both) }
        var keys = Self.builtInKeys
        if inputs.hasLights { keys.insert(MicLightAction.key) }
        for command in inputs.custom ?? [] { if let key = customTimingKey(command) { keys.insert(key) } }
        keys = keys.filter { inputs.settings.usesTiming($0, enabled: inputs.enabled) }
        let both = keys.filter { inputs.settings.effectiveMode(for: $0, enabled: inputs.enabled) == .both }
        lastTiming = (inputs, keys, both)
        return (keys, both)
    }
    private func commandBoundaryAllows(_ key: String, range: Range<Int>) -> Bool {
        guard timedCommandKeys.contains(key) || !commandRejectionWords.entry(for: key).isEmpty else { return true }
        guard let ending = commandContext.sequence?.ending else { return false }
        guard rejectionAllows(key, range: range) else { return false }
        return ending.decision(key, range: range, valueCountWords: nil, clock: commandContext.occurrenceTimings,
            logical: commandContext.spans, progress: commandContext.commandTime(latestAudioTime), quiet: standaloneWake.quietSeconds).allows
    }
    private func finalTimingScope(_ owner: FinalEndingProof.Owner) -> FinalEndingProof.Scope {
        .init(capture: listener.commandCaptureGeneration, document: commandContext.customGroup,
              owner: owner, settings: timingConfigurationGeneration)
    }
    private func finalTimingAllows(_ key: String, range: Range<Int>, owner: FinalEndingProof.Owner,
                                   proof: inout FinalEndingProof?) -> Bool {
        guard timedCommandKeys.contains(key) || !commandRejectionWords.entry(for: key).isEmpty else { return true }
        guard let ending = commandContext.sequence?.ending else { return false }
        guard rejectionAllows(key, range: range) else { return false }
        let clock = commandContext.occurrenceTimings
        let scope = finalTimingScope(owner)
        if let previous = proof {
            if previous.scope != scope { proof = nil }
            else if commandContext.sentenceBeginnings.contains(range.lowerBound),
                    let current = clock.audioRange(in: range), let original = previous.audioIdentity,
                    !SpeechOccurrenceTimings.overlaps(original, current) { proof = nil }
        }
        let decision = ending.decision(key, range: range, valueCountWords: nil, clock: clock,
            logical: commandContext.spans, progress: commandContext.commandTime(latestAudioTime), quiet: standaloneWake.quietSeconds)
        if let saved = proof {
            var check: FinalEndingProof? = saved
            let ready = FinalEndingProof.consume(&check, scope: scope, clock: clock,
                now: Diagnostics.now, owns: saved.range == range, decision: decision) != nil
            if ready { retainSettledTimingFinal(saved) }
            return ready
        }
        if decision.allows { return true }
        if let deadline = listener.liveFrameDeadline {
            proof = FinalEndingProof(scope: scope, range: range, clock: clock,
                deadline: deadline, now: Diagnostics.now)
        }
        return false
    }
    func setCommandTimingMode(_ mode: CommandTimingSettings.Mode, key: String) {
        guard commandTiming.mode(for: key) != mode, commandTiming.set(mode, for: key) else { return }
        commandTiming.save(to: .standard)
        updatePhrases()
    }
    var commandTimingKeys: [String] {
        HomeCommand.all.map(\.id) + (customCommands ?? []).compactMap(customTimingKey) + [MicLightAction.key]
    }
    var commandRejectionKeys: [String] {
        commandTimingKeys + NotificationReplyControl.allCases.map(\.spellingKey)
    }
    func setCommandRejectionWords(_ entry: CommandRejectionWords.Entry, key: String) {
        guard commandRejectionKeys.contains(key), commandRejectionWords.entry(for: key) != entry,
              commandRejectionWords.set(entry, for: key) else { return }
        commandRejectionWords.save(to: .standard)
        // These lists change admission, not phrase matching. Do not cancel unrelated
        // navigation/recording or erase retained physical refusals. Opus F4. — GPT-6.1 Sol
        if var sequence = commandContext.sequence {
            var ending = sequence.ending
            ending.rejectionWords = commandRejectionWords
            sequence.setEnding(ending)
            commandContext.sequence = sequence
        }
    }
    private func rejectionAllows(_ key: String, range: Range<Int>) -> Bool {
        if commandContext.rejected(range, key: key) { return false }
        guard let ending = commandContext.sequence?.ending,
              let match = ending.rejectionMatch(key, range: range) else { return true }
        let claimed = commandContext.claimedByBuiltIn(in: range) || commandContext.claimedByCustom(in: range)
        if match.sentenceMode == .trial {
            sentenceTrials.observe(key, match: match, document: transcriptBatchID, range: range,
                                   audio: commandContext.occurrenceTimings.audioRange(in: range))
            return true
        }
        if commandContext.reject(range, key: key), !claimed {
            let id = UUID()
            let title = HomeCommand.all.first(where: { $0.id == key })?.title
                ?? customCommands?.first(where: { customTimingKey($0) == key })?.name
            registerCommandOccurrence(id, action: key, logical: range, displayName: title)
            let clause = match.sentenceMode == .on
                ? "“\(match.word)” came right \(match.side.rawValue) the command"
                : "“\(match.word)” is a rejection word \(match.side.rawValue) this command"
            publishCommandSkip(id, reason: .rejectionWord, clause: clause)
        }
        return false
    }
    func customTimingKey(_ command: CustomScriptPhrases.Command) -> String? {
        (try? command.soundIdentity.key()).map { "custom:" + $0 }
    }
    var commandPluralsEnabled: Bool {
        get { commandPlurals.defaultEnabled }
        set {
            guard commandPlurals.defaultEnabled != newValue else { return }
            commandPlurals.defaultEnabled = newValue
            commandPlurals.save()
            updatePhrases()
        }
    }
    func setCommandPlurals(_ value: Bool?, command: HomeCommand) {
        guard CommandPlurals.applies(to: command), commandPlurals.choice(for: command) != value else { return }
        commandPlurals.setEnabled(value, for: command)
        commandPlurals.save()
        updatePhrases(cancelPendingApps: command.slots.contains(.switchAppPhrase))
        Diagnostics.shared.record("command.plurals", info: ["command": command.id, "enabled": value.map(String.init) ?? "home"])
    }
    @Published var setSpeedPhrase = PhraseSlot.setSpeedPhrase.savedValue() {
        didSet { UserDefaults.standard.set(setSpeedPhrase, forKey: "setSpeedPhrase"); updatePhrases() }
    }
    // Mac app and zoom commands don't depend on a connected Voice call.
    @Published var appNameSpellings = AppNameSpellings.load(from: .standard) { // Applies new built-ins to saved lists once.
        didSet {
            UserDefaults.standard.set(appNameSpellings.overrides, forKey: AppNameSpellings.defaultsKey)
            UserDefaults.standard.set(appNameSpellings.exclusionOverrides, forKey: AppNameSpellings.exclusionsDefaultsKey)
        }
    }
    private let speakerHandoff = SpeakerRouteHandoff()
    @Published private(set) var speakerOutputSettings = SpeakerOutputSettings.load()
    @Published private(set) var speakerOutputStatus: String?
    private var showVoiceDetector = StandaloneWake()
    private var showTranscriptionDetector = StandaloneWake()
    private var agentFlowDetector = StandaloneWake()
    private var stopAgentFlowDetector = StandaloneWake()
    private var sendAgentFlowDetector = StandaloneWake()
    private var agentFlowRecording: AgentFlowRecording?
    private var agentFlowTasks: [UUID: Task<Void, Never>] = [:]
    @Published var agentFlowRecordingIntervalMilliseconds = AgentFlowRecording.savedInterval() {
        didSet {
            UserDefaults.standard.set(agentFlowRecordingIntervalMilliseconds, forKey: AgentFlowRecording.intervalKey)
            agentFlowRecording?.intervalMilliseconds = agentFlowRecordingIntervalMilliseconds
        }
    }
    private var agentFlowGeneration = UUID()
    private var notificationChatDetector = StandaloneWake()
    private var notificationChatPatterns: [PhrasePattern] {
        notificationReplies.presentedChatEvent == nil ? [] : configuredNotificationChatPatterns
    }
    private var configuredNotificationCommandForms = NotificationReplyCore.Commands()
    private var configuredNotificationChatPatterns: [PhrasePattern] = []
#if DEBUG
    private(set) var notificationCommandBuildCount = 0
#endif
    // Notification forms follow the same settings/custom-file rebuild as other commands.
    // Attempts still freeze their own value; speech frames only read the compiled snapshot.
    // Found by Claude Opus 5.5 and GPT-6.1 Sol. Fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    private func rebuildNotificationCommands(literalPhrases: [String]) {
        configuredNotificationCommandForms = .init(
            replySpellings: phraseDictionaries[NotificationReplyCore.Commands.replySpellingKey],
            endReplySpellings: phraseDictionaries[NotificationReplyCore.Commands.endReplySpellingKey],
            cancelReplySpellings: phraseDictionaries[NotificationReplyCore.Commands.cancelReplySpellingKey],
            stopSpeakingSpellings: phraseDictionaries[NotificationReplyCore.Commands.stopSpeakingSpellingKey],
            alternateSpellings: similarPhrases,
            openChatSpellings: phraseDictionaries[NotificationReplyCore.Commands.openChatSpellingKey],
            disabledIDs: commandAvailability.disabledIDs)
        let customWords = Set(literalPhrases.map(PhraseMatcher.words))
        configuredNotificationChatPatterns = notificationReplies.settings.enabled
            ? configuredNotificationCommandForms.openChatForms.filter { !customWords.contains($0) }.map {
            PhrasePattern(text: $0.joined(separator: " "), similar: false, targetOwner: "notificationOpenChat")
        } : []
#if DEBUG
        notificationCommandBuildCount += 1
#endif
    }
    private var switchInputDetector = StandaloneWake()
    @Published var switchInputPhrase = PhraseSlot.switchInputPhrase.savedValue() {
        didSet { UserDefaults.standard.set(switchInputPhrase, forKey: PhraseSlot.switchInputPhrase.rawValue); updatePhrases() }
    }
    // Named Switch input microphones (Ethan, 4 December 2026). Edits save at once, like phrase
    // rows, and cancel queued input repeats. Editing never selects a device.
    // Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
    @Published var switchInputNamedMicrophones = SwitchInputNamedMicrophones.load() {
        didSet {
            guard switchInputNamedMicrophones != oldValue else { return }
            switchInputNamedMicrophones.save()
            repetitions.cancelPending(command: PhraseSlot.switchInputPhrase.rawValue)
            updatePhrases()
        }
    }
    @Published private(set) var switchInputNamedIssue: String?
    private var switchInputNamedDetector = StandaloneWake(speakerRoute: true)
    private var configuredSwitchInputCommands: [(pattern: PhrasePattern, output: String)] = []
    private var activeSwitchInputCommands: [(pattern: PhrasePattern, output: String)] = []
    private var switchInputPrefixes: [PhrasePattern] {
        (configuredPatterns[.switchInputPhrase] ?? []).filter { !customOwnsNewStockPhrase($0, slot: .switchInputPhrase) }
    }
    // The editor's red ambiguity message for a proposed list, for Agent Control writes. — Claude Opus 5.5
    func switchInputNamedIssue(for named: SwitchInputNamedMicrophones) -> String? {
        named.issue(prefixes: switchInputPrefixes)
    }
    // Compiled when settings change, not on the audio-frame path, as Switch audio is.
    // Disabled commands keep reserving their words. — Claude Opus 5.5
    // Name plurals (“Switch input to Headsets”) follow Switch input's Plurals choice and the
    // alternate-spellings switch, like its prefix plurals. They yield to every other configured
    // phrase and Switch audio phrase, and to custom-script phrases. Runs after
    // rebuildSpeakerCommands in updatePhrases, so those speaker phrases are current.
    // Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
    private func rebuildSwitchInputCommands() {
        let prefixes = switchInputPrefixes
        let issue = switchInputNamedMicrophones.issue(prefixes: prefixes)
        if switchInputNamedIssue != issue { switchInputNamedIssue = issue }
        configuredSwitchInputCommands = switchInputNamedMicrophones.commands(prefixes: prefixes,
            plurals: similarPhrases && commandPlurals.isEnabled(.switchInputPhrase),
            owners: speakerOutputConflictingPhrases + configuredSpeakerCommands.map(\.pattern), literalPhrases: customLiteralPhrases)
        activeSwitchInputCommands = commandAvailability.isEnabled(.switchInputPhrase) ? configuredSwitchInputCommands : []
    }
    // R11 (disabled-slot ownership): only an enabled Show Chat owns its prefix and title, through
    // the same enabled-pattern convention as every other owner (patterns(for:) reads the enabled
    // compiled patterns and keeps the custom-owned stock-phrase exclusion). A disabled Show Chat
    // used to keep protecting “show chat …” from configured patterns, so it suppressed later
    // unrelated commands in that frame and never dispatched itself. Configuration validation
    // (reservesCustomPhrase's saved-phrase precedence) and every enabled title rule (over-limit,
    // continuous reset, genuine final) are unchanged. — Claude Opus 5.5
    private var showChatPrefixes: [PhrasePattern] { patterns(for: .showChatPhrase) }
    private var showChatDetector = ShowChatPhrase()
    private var showChatTask: Task<Void, Never>?
    private var showChatTargets: [UUID: ShowChatCommand.Target] = [:]
    private var showChatGeneration = UUID()
    @Published var showChatPhrase = PhraseSlot.showChatPhrase.savedValue() {
        didSet { UserDefaults.standard.set(showChatPhrase, forKey: PhraseSlot.showChatPhrase.rawValue); updatePhrases() }
    }
    @Published var showChatPinnedOnly = ShowChatSettings().pinnedOnly {
        didSet { UserDefaults.standard.set(showChatPinnedOnly, forKey: ShowChatSettings.pinnedOnlyKey) }
    }
    @Published var showTranscriptionPhrase = PhraseSlot.showTranscriptionPhrase.savedValue() {
        didSet { UserDefaults.standard.set(showTranscriptionPhrase, forKey: "showTranscriptionPhrase"); updatePhrases() }
    }
    @Published var agentFlowPhrase = PhraseSlot.agentFlowPhrase.savedValue() {
        didSet { UserDefaults.standard.set(agentFlowPhrase, forKey: PhraseSlot.agentFlowPhrase.rawValue); updatePhrases() }
    }
    @Published var stopAgentFlowPhrase = PhraseSlot.stopAgentFlowPhrase.savedValue() {
        didSet { UserDefaults.standard.set(stopAgentFlowPhrase, forKey: PhraseSlot.stopAgentFlowPhrase.rawValue); updatePhrases() }
    }
    @Published var sendAgentFlowPhrase = PhraseSlot.sendAgentFlowPhrase.savedValue() {
        didSet { UserDefaults.standard.set(sendAgentFlowPhrase, forKey: PhraseSlot.sendAgentFlowPhrase.rawValue); updatePhrases() }
    }
    private func requestAgentFlowRecording(_ slot: PhraseSlot, receipt: UUID, recipient: AgentFlowRecording.Recipient?) {
        guard let client = agentFlowClient() else { finishCommand(receipt, .failedBeforeDispatch); return }
        let deadline = repetitions.dispatchDeadline(for: receipt) ?? (Diagnostics.now + 5)
        let generation = agentFlowGeneration
        agentFlowTasks[receipt] = Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.agentFlowTasks[receipt] = nil }
            var sent = false
            let outcome = await client.control(stop: slot == .stopAgentFlowPhrase, recipient: recipient, before: deadline,
                valid: { !Task.isCancelled && self.agentFlowGeneration == generation && !self.quitting && self.enabled && self.detectionRunning
                    && self.commandAvailability.isEnabled(slot)
                    && self.readDesktopState() == .interactive && self.repetitions.shouldRun(receipt) },
                willAttempt: {
                    guard self.transferSpeech(receipt) else { return false }
                    sent = true; return true
                })
            guard self.agentFlowGeneration == generation else {
                self.finishCommand(receipt, sent ? .unknown : .superseded); return
            }
            if outcome == .superseded {
                self.finishCommand(receipt, .superseded, detail: outcome.message, hasDispatched: false)
                return
            }
            let phase: SpokenCommandJournal.Phase = [.recording, .idle, .stopped].contains(outcome) ? .confirmed
                : [.starting, .stopping].contains(outcome) ? .submitted : sent ? .unknown : .failedBeforeDispatch
            self.finishCommand(receipt, phase, detail: outcome.message)
        }
    }
    private func cancelAgentFlowRecording() {
        agentFlowGeneration = UUID()
        agentFlowTasks.values.forEach { $0.cancel() }
        agentFlowRecording?.cancel()
        agentFlowTasks.removeAll()
    }
    private func agentFlowClient() -> AgentFlowRecording? {
        defer { agentFlowRecording?.intervalMilliseconds = agentFlowRecordingIntervalMilliseconds }
#if DEBUG
        if case .agentFlowOwner(let injected) = commandFixtureExecution { agentFlowRecording = injected; return injected }
        guard !commandFixtureRefuses("agentFlow.recording") else { return nil }
#endif
        if agentFlowRecording == nil { agentFlowRecording = AgentFlowRecording() }
        return agentFlowRecording
    }
    // Explicit agent controls share the same directional owner, with no spoken cue or listening
    // requirement. Reads never cold-launch the provider; a stale action never obtains a new permit.
    func agentFlowStatus(before expires: Double) async -> HControlOutcome {
        guard let client = agentFlowClient() else { return .init(.unavailable) }
        let dependency = client.dependency
        let reply = await client.status(before: Diagnostics.now + max(0, expires - Date().timeIntervalSince1970),
            valid: { !self.quitting && Date().timeIntervalSince1970 < expires })
        return .init(reply?.phase == "ready" ? .confirmed : .unavailable,
            ["installed": dependency != .missing, "compatible": dependency == .available,
             "recording": reply.map { $0.recording as Any } ?? NSNull(),
             "starting": reply.map { $0.starting as Any } ?? NSNull(),
             "canStop": reply?.canStop == true, "stopping": reply.map { $0.stopping as Any } ?? NSNull()])
    }
    func controlAgentFlowRecording(stop: Bool, before expires: Double) async -> HControlOutcome {
        guard let client = agentFlowClient() else { return .init(.unavailable) }
        let result = await client.control(stop: stop, before: Diagnostics.now + min(5, max(0, expires - Date().timeIntervalSince1970)),
            valid: { !self.quitting && !Task.isCancelled && Date().timeIntervalSince1970 < expires
                && self.readDesktopState() == .interactive }, willAttempt: { true })
        let state: HControlOutcome.State
        switch result {
        case .recording, .idle, .stopped: state = .confirmed
        case .starting, .stopping: state = .accepted
        case .uncertain, .failed: state = .unknown
        case .unavailable, .stopUnavailable, .sendUnavailable, .busy, .expired, .superseded: state = .unavailable
        }
        return .init(state, message: result.message)
    }
    enum HomeSection: String { case liveTranscription, speechModel, commands }
    struct HomeRevealRequest: Equatable {
        let id: UUID
        let section: HomeSection
    }
    @Published private(set) var homeRevealRequest: HomeRevealRequest?
    var openHome: (() -> Void)?

    // Generalization of the existing retained Show live transcription request: Settings links
    // name their destination too, instead of reopening Home at its previous scroll position.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    @discardableResult func revealHome(_ section: HomeSection) -> Bool {
        guard !quitting, let openHome else { return false }
        homeRevealRequest = .init(id: UUID(), section: section)
        openHome()
        phraseWindow.show() // Also unminimize the existing Home, without moving it.
        return true
    }
    @discardableResult func revealLiveTranscription() -> Bool { revealHome(.liveTranscription) }
    func didRevealHome(_ request: HomeRevealRequest) {
        if homeRevealRequest == request { homeRevealRequest = nil }
    }
    private func requestLiveTranscription(receipt: UUID) {
        guard !quitting, repetitions.shouldRun(receipt) else { finishCommand(receipt, .superseded); return }
        let requested = revealLiveTranscription()
        finishCommand(receipt, requested ? .submitted : .failedBeforeDispatch,
                      detail: requested ? "Requested Hey Mac at Live transcription." : "Open Hey Mac from the menu bar, then try again.")
    }
    private func requestNotificationChat(event: UUID?, input: [UInt32]?, receipt: UUID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            let valid = { !self.quitting && self.enabled && self.notificationReplies.settings.enabled
                && self.repetitions.shouldRun(receipt) && self.notificationReplies.presentedChatEvent == event
                && input == self.readPhysicalInputCounters() }
            guard let event, valid() else { self.finishCommand(receipt, .failedBeforeDispatch); return }
            let opened = await self.notificationReplies.openPresentedOrigin(event: event, valid: valid,
                started: { self.transferSpeech(receipt) })
            self.finishCommand(receipt, opened ? .confirmed : .unknown,
                detail: opened ? "Opened the notification's original chat." : "Notification chat wasn't opened.")
        }
    }
    // A named request carries its entry's private ID. The bare phrase keeps the 3 December
    // destination. Both use the same guarded selector and readback. — Claude Opus 5.5
    private func requestInputSwitch(microphone: String? = nil, receipt: UUID) {
#if DEBUG
        // Only a constructor-armed device-value owner reaches the real selector, on its
        // injected fake devices. Every other fixture keeps this refused edge. — Claude Opus 5.5
        let deviceOwner = commandFixtureIsolation != nil && commandFixtureExecution.ownsDeviceValue(PhraseSlot.switchInputPhrase.rawValue)
#else
        let deviceOwner = false
#endif
        if !deviceOwner, commandFixtureRefuses("switchInput") { finishCommand(receipt, .failedBeforeDispatch); return } // R10 effect edge.
        let allowed = { !self.quitting && self.repetitions.shouldRun(receipt)
            && self.commandAvailability.isEnabled(.switchInputPhrase) && self.readDesktopState() == .interactive }
        guard allowed() else { finishCommand(receipt, .superseded); return }
        let selection = selectInput(microphone: microphone, valid: allowed)
        let outcome = selection.outcome
        let phase: SpokenCommandJournal.Phase = outcome == .confirmed ? .confirmed
            : outcome == .unconfirmed ? .unknown : .failedBeforeDispatch
        let entry = microphone.flatMap { switchInputNamedMicrophones.entry(for: $0) }
        let detail: String
        switch outcome {
        case .confirmed: detail = selection.target.map { "Mac microphone set to \($0.name)" } ?? outcome.message
        case .unavailable: detail = entry.map(Self.namedUnavailableMessage) ?? outcome.message
        default: detail = outcome.message
        }
        // Visible finding 5: an already-selected microphone still confirms, but only an
        // invoked guarded select retires the original first-effect deadline. A later count
        // can't override a newer input after expiry. Found by GPT-6.2 Astra. Fixed by
        // Claude Opus 5.5. — Claude Opus 5.5
        finishCommand(receipt, phase, detail: detail, hasDispatched: selection.wrote)
        // Whether a pairing's fallback was used, never which device. — Claude Opus 5.5
        Diagnostics.shared.record("input.command.result", info: ["outcome": String(describing: outcome),
            "source": microphone != nil ? "named" : switchInputUseCommandMicrophone ? "command_microphone" : "configured",
            "fallback": String(selection.fallback)])
    }
    // Agent Control's contract: the outcome only. — Claude Opus 5.5
    func selectConfiguredInput(microphone: String? = nil, valid: () -> Bool) -> SystemInputSwitch.Outcome {
        selectInput(microphone: microphone, valid: valid).outcome
    }
    // Shared by spoken and Agent Control refusals. — Claude Opus 5.5
    static func namedUnavailableMessage(_ entry: SwitchInputMicrophone) -> String {
        entry.fallbacks.isEmpty ? "\(entry.title) isn’t connected" : "No microphone for \(entry.title) is connected"
    }
    private func selectInput(microphone: String?, valid: () -> Bool) -> (outcome: SystemInputSwitch.Outcome, target: MicrophoneInput?, fallback: Bool, wrote: Bool) {
        switchInputMicrophones.refresh()
        let target: MicrophoneInput?
        var fallback = false
        if let microphone {
            // Exact UIDs or nothing: the chosen microphone, then that pairing's own fallbacks in
            // order. With none connected it is reported, never replaced by a guess. One decision
            // per request; the guarded write below still refuses a device that just left.
            let resolved = switchInputNamedMicrophones.resolution(for: microphone, commandMicrophone: inputs.selected,
                                                                  devices: switchInputMicrophones.devices)
            target = resolved?.input
            fallback = resolved?.fallback ?? false
        } else {
            target = switchInputUseCommandMicrophone ? inputs.selected : switchInputMicrophones.selected
        }
        let result = SystemInputSwitch(hardware: inputSwitchHardware).attempt(target, permitted: {
            !self.quitting && self.readDesktopState() == .interactive && valid()
        })
        return (result.outcome, target, fallback, result.wrote)
    }
    private func requestShowChat(_ request: ShowChatPhrase.Request) {
        guard !quitting else { return }
        guard showChatTask == nil else {
            if let id = reserveSpeech(PhraseSlot.showChatPhrase.rawValue, target: request.query, range: request.range, finalizedArgument: true, startsAtOwner: true,
                repeatAction: { [weak self] step in self?.finishCommand(step, .failedBeforeDispatch) }) {
                finishCommand(id, .failedBeforeDispatch, detail: "A chat search is already running. Try again when it finishes.", skip: .searchBusy)
            }
            return
        }
        let pinnedOnly = showChatPinnedOnly
        let token = showChatGeneration
        // G5: a refused/covered occurrence owns no input epoch. The accepted-record callback
        // captures it once after count validation, including when its first step must queue.
        // Found by Gemini 4 Neon. Fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        var input: [UInt32]?
        // Claim at the real accepted speech frame, before asynchronous catalogue work.
        // The existing app-command argument adjustment handles a later count resolution
        // even after recognition has reset its text. — GPT-6.1 Sol
        guard let id = reserveSpeech(PhraseSlot.showChatPhrase.rawValue, target: request.query, range: request.range, finalizedArgument: true, startsAtOwner: true,
            onAccepted: { _ in input = readPhysicalInputCounters() },
            repeatAction: { [weak self] step in
                guard let input else { return }
                self?.runShowChat(request, pinnedOnly: pinnedOnly, input: input, token: token, id: step)
            }), let input else { return }
        runShowChat(request, pinnedOnly: pinnedOnly, input: input, token: token, id: id)
    }

    // Behind an earlier multi-step command the first step also enters through
    // the scheduler callback. Prepare exactly once, retaining the input and
    // generation from the original request. — GPT-6.2 Astra
    private func runShowChat(_ request: ShowChatPhrase.Request, pinnedOnly: Bool, input: [UInt32], token: UUID, id: UUID) {
        guard !quitting, showChatTask == nil, showChatGeneration == token, repetitions.shouldRun(id) else {
            finishCommand(id, .superseded); return
        }
        if !repetitions.isFirst(id) {
            guard let root = repetitions.root(for: id), let target = showChatTargets[root] else {
                finishCommand(id, .superseded); return
            }
            guard transferSpeech(id) else { return }
            repeatShowChat(target, receipt: id)
            return
        }
#if DEBUG
        if hasCommandFixtureHome, let refuse = commandFixtureRefuseChat {
            refuse()
            guard let snapshot = commandFixtureChatSnapshot else {
                finishCommand(id, .failedBeforeDispatch)
                return
            }
            let preparation = ShowChatCommand.prepare(request, pinnedOnly: pinnedOnly,
                snapshot: snapshot, accessibilityTrusted: true)
            admitPreparedChat(preparation, request: request, id: id)
            return
        }
#endif
        let expires = repetitions.dispatchDeadline(for: id)
        showChatTask = Task { [weak self] in
            let preparation = await Task.detached {
                ShowChatCommand.prepare(request, pinnedOnly: pinnedOnly,
                    snapshot: ShowChatCommand.snapshot(pinnedOnly: pinnedOnly, expectedInput: input, expires: expires),
                    deadline: min(expires ?? .infinity, ProcessInfo.processInfo.systemUptime + 2))
            }.value
            guard let self else { return }
            guard self.showChatGeneration == token else { self.finishCommand(id, .superseded); return }
            self.showChatTask = nil
            guard !self.quitting, !Task.isCancelled, self.repetitions.shouldRun(id) else {
                self.finishCommand(id, .superseded); return
            }
            self.admitPreparedChat(preparation, request: request, id: id)
        }
    }
    private func admitPreparedChat(_ preparation: ShowChatCommand.Preparation, request: ShowChatPhrase.Request, id: UUID) {
        let target = preparation.target
        guard let target else {
            finishCommand(id, .failedBeforeDispatch, detail: preparation.message, skip: .chatUnresolved)
            desktopCommandStatus = preparation.message
            return
        }
        if preparation.range != request.range,
           !repetitions.setArgumentRange(preparation.range, for: id) {
            finishCommand(id, .failedBeforeDispatch); return
        }
        guard let root = repetitions.root(for: id),
              receipts.retarget(root, to: target.id.uuidString.lowercased()) else {
            finishCommand(id, .failedBeforeDispatch); return
        }
        showChatTargets[root] = target
        // The title, resolved count and receipt now agree. Start exactly once here; missing,
        // ambiguous or stale targets cannot play a cue just for a lookup. — GPT-6.2 Astra
        guard transferSpeech(id) else { return }
        repeatShowChat(target, receipt: id)
    }
    private func repeatShowChat(_ target: ShowChatCommand.Target, receipt: UUID) {
        guard !quitting, showChatTask == nil, repetitions.shouldRun(receipt) else {
            finishCommand(receipt, .superseded); return
        }
#if DEBUG
        if hasCommandFixtureHome, commandFixtureRefuseChat != nil {
            // No live title read or URL. Only an explicit, isolated target may reach this edge.
            commandFixtureChatAttempts.append(target.id)
            finishCommand(receipt, .submitted)
            return
        }
#endif
        let token = showChatGeneration
        let permission = repetitions.dispatchPermission(for: receipt)
        let expires = permission?.deadline
        showChatTask = Task { [weak self] in
            let result = await ShowChatCommand.perform(target,
                validate: { target in await Task.detached { ShowChatCommand.revalidate(target, expires: expires) }.value },
                open: { pid, link in
                    await VoiceBridge.openChat(pid, link, activate: true,
                        beforeOpen: { permission?.permits() == true }, didOpen: { permission?.didDispatch() })
                }, valid: { [weak self] in
                self?.quitting == false && self?.showChatGeneration == token && self?.repetitions.shouldRun(receipt) == true
            })
            guard let self else { return }
            guard self.showChatGeneration == token else { self.finishCommand(receipt, result.dispatched ? .unknown : .superseded); return }
            self.showChatTask = nil
            self.finishCommand(receipt, result.confirmed ? .confirmed : (result.dispatched ? .unknown : .failedBeforeDispatch), detail: result.message)
            self.desktopCommandStatus = result.message
            self.desktopStatusRequiresInactiveVoice = false
        }
    }
    private func cancelShowChat() {
        showChatGeneration = UUID()
        showChatTask?.cancel(); showChatTask = nil
        if let command = HomeCommand.containing(.showChatPhrase)?.id { repetitions.cancelPending(command: command) }
        showChatTargets.removeAll()
    }
    private var spotifyVolumeDetector = SpotifyCommandVolumePhrase().includingHistory()
    private var outputVolumeDetector = OutputCommandVolumePhrase().includingHistory()
    private var speedDetector = ChatSpeedPhrase().includingHistory()
    // OI-178/OI-186: absolute “Set zoom N”, the same shared value detector as Set speed. — Claude Opus 5.5
    private var setZoomDetector = SetZoomPhrase().includingHistory()
    let hueLights = HueLights()
    private var brightnessDetector = HuePhrase(hue: .lightBrightnessPhrase)
    private var colourDetector = HuePhrase(hue: .lightColourPhrase)
    private var hueRoots: [UUID: UUID] = [:]
    private var youtubeVolumeDetector = VolumeCommandPhrase().includingHistory()
    // Near misses stay in history only. An amount without a configured prefix never
    // replaces Ethan’s Last Command, which belongs to actual attempts. There is
    // no receipt, cue, repeat reservation or volume action, and the retained log keeps fixed
    // labels and a word count, never the heard words. Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
    private var reportedVolumeNearMiss: (context: UUID, words: [String])?
    private func reportUnclaimedVolumeAmount() {
        guard !quitting else { return }
        let slots = [PhraseSlot.outputVolumePhrase, .spotifyVolumePhrase, .youtubeVolumePhrase].filter { commandAvailability.isEnabled($0) }
        let mains = slots.compactMap { phraseConfiguration.phrases(for: $0).first }
        // A main phrase's final word is the keyword (“volume”); never a grammar word.
        let keywords = Set(mains.compactMap { PhraseMatcher.words($0).last })
            .subtracting(["to", "too", "two", "the", "by", "up", "down", "plus", "minus", "percent"])
        guard !keywords.isEmpty else { return }
        let text = commandContext.text, words = PhraseMatcher.words(text)
        guard words.contains(where: keywords.contains) else { return }
        let claimed = spotifyVolumeDetector.completeArgumentRanges(in: text, timings: nil, prefixes: patterns(for: .spotifyVolumePhrase))
            + outputVolumeDetector.completeArgumentRanges(in: text, timings: nil, prefixes: patterns(for: .outputVolumePhrase))
            + youtubeVolumeDetector.completeArgumentRanges(in: text, timings: nil, prefixes: patterns(for: .youtubeVolumePhrase))
        guard let miss = VolumeCommandGrammar.unclaimedAmount(text, words, keywords: keywords, claimed: claimed) else { return }
        // One note per occurrence in this recognition context; a new context reports again.
        let heard = Array(words.prefix(miss.upperBound))
        guard reportedVolumeNearMiss.map({ $0.context == transcriptBatchID && $0.words == heard }) != true else { return }
        reportedVolumeNearMiss = (transcriptBatchID, heard)
        let summary = "Volume · Not run"
        Diagnostics.shared.record("volume.phrase.near_miss", numbers: ["left_words": Double(miss.lowerBound)],
                                  info: ["decision": "prefix_not_heard"])
        // OI199: a near-miss note is retained in history but never restored as Last Command.
        Diagnostics.shared.record("command.history", info: ["command": "Volume", "result": "Not run", "summary": summary, "display": "false"])
    }
    private var showVoiceTask: Task<Void, Never>?
    @Published var newVoiceDefaults = NewVoiceDefaults.read() {
        didSet {
            guard oldValue != newVoiceDefaults else { return }
            newVoiceDefaults.save()
            // A settings change never retargets a launch already in flight.
            newVoiceHandoff = nil
            modelBarLaunch.cancel()
        }
    }
    @Published var voiceStartupActions = VoiceStartupActions.read() {
        didSet {
            guard oldValue != voiceStartupActions else { return }
            voiceStartupActions.save()
            startupCommand = nil
            startupCommandGeneration = nil
            if oldValue.applyDefaults != voiceStartupActions.applyDefaults {
                newVoiceHandoff = nil
                modelBarLaunch.cancel()
            }
        }
    }
    var startupChoices: [(id: String, name: String)] {
        let entries = (customCommands ?? []).compactMap { command -> (id: String, name: String)? in
            guard let key = try? command.soundIdentity.key() else { return nil }
            return (key, command.name + " · " + (command.phrases.first ?? ""))
        }
        let groups = Dictionary(grouping: entries, by: { $0.id })
        return entries.filter { groups[$0.id]?.count == 1 }
    }
    @Published private(set) var startupCommandStatus = ""
    private var startupCommand: VoiceStartupCommand?
    private var startupCommandGeneration: UInt64?
    private var newVoiceHandoff: VoiceDefaultsHandoff?
    func voiceStartup(for bound: HControlCall, claim: Bool) async throws -> [String: Any] {
        let call = bound.call
        var openingTurn: Date?
        if let handoff = newVoiceHandoff, handoff.call == call, !handoff.claimed,
           handoff.remaining == ["speed": handoff.target.speed] {
            openingTurn = await Task.detached { VoiceTimeline.firstVoiceHandoff(call) }.value
            try bound.check()
        }
        let input = CodexChatSpeed.physicalInputCounters()
        let now = Date()
        guard let handoff = newVoiceHandoff else {
            let pending = voiceChatCreation.pending
            let waiting = pending != nil && pending?.pid == call.pid && (pending?.call == nil || pending?.call == call)
            return ["state": waiting ? "pending" : "unavailable"]
        }
        let expires = handoff.grantDeadline(at: now, openingTurn: openingTurn)
        guard handoff.call == call, expires > now, handoff.input == input, handoff.preferences == newVoiceDefaults,
              !quitting, !handoff.claimed else { return ["state": "unavailable"] }
        if handoff.unconfirmed { return ["state": "unconfirmed"] }
        guard let remaining = handoff.remaining else { return ["state": "pending"] }
        var fields: [String: Any] = ["state": remaining.isEmpty ? "finished" : "ready",
                                   "firstResponse": "unverified", "target": handoff.target.fields,
                                   "expiresAtMs": Int64(expires.timeIntervalSince1970 * 1000)]
        if claim, let missing = newVoiceHandoff?.take(for: call, input: input, at: now, preferences: newVoiceDefaults, openingTurn: openingTurn) {
            fields["state"] = "claimed"
            fields["remaining"] = missing
        }
        return fields
    }
    private var modelBarLaunch = ModelBarVoiceLaunch()
    private var modelBarLaunchTask: Task<Void, Never>?
    private var modelBarLaunchExpiry: Task<Void, Never>?
    private var modelBarReadinessChanged = false
    private var voiceChatCreation = VoiceChatCreationTracker()
    private var voiceChatCreationInput: [UInt32]?
    private var reusedStartup: (id: UUID, thread: UUID, pid: Int32, sent: Date, input: [UInt32]?)?
    private var postLaunchID: UUID?
    private var speakerOutputDetector = StandaloneWake(speakerRoute: true)
    private var speakerQueue = SpeakerOutputQueue()
    private var speakerOutputTask: Task<Void, Never>?
    // The live permissions of the selection now in flight, so a matching in-flight join adds its
    // own permission (review r2). Nil between selections. — Claude Opus 5.5
    private var speakerAuthority: SpeakerDispatchAuthority?
    @Published private(set) var switchingSpeakerOutput = false
    // App prefixes are handled by the overlapping-prefix suppression below. All other
    // commands retain ownership even when they are contained inside a speaker phrase.
    var speakerOutputConflictingPhrases: [PhrasePattern] {
        PhraseSlot.allCases.filter { $0 != .switchAppPhrase && $0 != .openAppPhrase }.flatMap { configuredPatterns[$0] ?? [] }
    }
    @Published private(set) var speakerOutputConflict: String?
    private var activeSpeakerCommands: [(pattern: PhrasePattern, output: String)] = []
    private var configuredSpeakerCommands: [(pattern: PhrasePattern, output: String)] = []
    private var activeSpeakerPrefixes: [PhrasePattern] = []
    // Read the actual accepted prefix/name combinations. Recompiling from saved settings
    // here would miss exclusions and could multiply the destination list. — GPT-6.2 Astra
    func inventoryDestinations(speakers: Bool) -> [(pattern: PhrasePattern, output: String)] {
        speakers ? activeSpeakerCommands : activeSwitchInputCommands
    }
    // Recognition checks each audio frame. Compile speaker combinations only when settings
    // change, not on that hot path, and share the result with highlighting and cancellation.
    private func rebuildSpeakerCommands() {
        let otherPatterns = speakerOutputConflictingPhrases
        if let upgraded = speakerOutputSettings.addingHeadsetDefault(in: .standard, avoiding: otherPatterns) {
            speakerOutputSettings = upgraded
        }
        if let upgraded = speakerOutputSettings.upgradingDefaultPrefixes(in: .standard, avoiding: otherPatterns) {
            speakerOutputSettings = upgraded
        }
        if let upgraded = speakerOutputSettings.promotingAudioDefault(in: .standard, avoiding: otherPatterns) {
            speakerOutputSettings = upgraded
        }
        let effective = similarPhrases ? speakerOutputSettings.omittingConflictingBuiltIns(avoiding: otherPatterns,
            plurals: commandPlurals.isEnabled(.speakerOutput), literalPhrases: customLiteralPhrases) : speakerOutputSettings
        let conflict = effective.conflictingPhrase(with: otherPatterns, alternateSpellings: similarPhrases)
        let enabledConflict = commandAvailability.isEnabled(.speakerOutput) ? conflict : nil
        if speakerOutputConflict != enabledConflict { speakerOutputConflict = enabledConflict }
        configuredSpeakerCommands = conflict == nil ? effective.commands(alternateSpellings: similarPhrases) : []
        activeSpeakerCommands = commandAvailability.isEnabled(.speakerOutput) ? configuredSpeakerCommands : []
        let appPrefixes = patterns(for: .switchAppPhrase) + patterns(for: .openAppPhrase)
        // Preserve explicitly configured app prefixes even when the speaker editor uses the
        // same wording; only the complete speaker request owns that ambiguous phrase. — GPT-6.1 Sol
        activeSpeakerPrefixes = activeSpeakerCommands.isEmpty ? [] : effective.commandPrefixes(alternateSpellings: similarPhrases).filter { speaker in
            let words = PhraseMatcher.words(speaker.text)
            return !appPrefixes.contains { app in app.matches(in: words).contains { $0.start == 0 && $0.end == words.count } }
        }
    }
    func saveSpeakerOutputSettings(_ settings: SpeakerOutputSettings) -> Bool {
        let settings = settings.cleaned()
        let otherPatterns = speakerOutputConflictingPhrases
        let effective = settings.omittingConflictingBuiltIns(avoiding: otherPatterns)
        guard effective.issue == nil, effective.conflictingPhrase(with: otherPatterns) == nil else { return false }
        speakerOutputSettings = settings
        settings.save()
        updatePhrases()
        return true
    }
    lazy var desktopCommands: DesktopCommands = {
        var environment = DesktopCommands.Environment()
        environment.reveal = { [weak self] in self?.phraseWindow.yield(to: $0) ?? false }
        return DesktopCommands(environment: environment)
    }()
    func appSpellingChoices() async -> [AppCandidate] { await desktopCommands.spellingChoices() }
    @Published var codexWidthHalfPhrase = PhraseSlot.codexWidthHalfPhrase.savedValue() {
        didSet { UserDefaults.standard.set(codexWidthHalfPhrase, forKey: PhraseSlot.codexWidthHalfPhrase.rawValue); updatePhrases() }
    }
    @Published var codexWidePhrase = PhraseSlot.codexWidePhrase.savedValue() {
        didSet { UserDefaults.standard.set(codexWidePhrase, forKey: PhraseSlot.codexWidePhrase.rawValue); updatePhrases() }
    }
    @Published var codexWidthSettings = CodexWidthSettings.load() {
        didSet {
            codexWidthSettings.save()
        }
    }
    private var zoomPhraseDetectors = CommandPhraseDetectors<ZoomDirection>()
    // Both music phrases are one hardware action. Sharing the detector prevents a revised
    // "Play music" -> "Pause music" hypothesis from sending the same toggle twice.
    // Main's 72371b3 `StandaloneWake(matchPolicy: .literal)` seam is superseded here: every
    // owner is literal, so the policy switch no longer exists. — Claude Opus 5.5
    private var musicPhraseDetector = StandaloneWake()
    private var nextTrackDetector = StandaloneWake()
    private var historyDetectors = CommandPhraseDetectors<HistoryNavigation.Direction>()
    private var historyPatterns: [HistoryNavigation.Direction: [PhrasePattern]] {
        Dictionary(uniqueKeysWithValues: HistoryNavigation.Direction.allCases.map { ($0, patterns(for: $0.slot)) })
    }
    private var musicPatterns: [(slot: PhraseSlot, pattern: PhrasePattern)] {
        [PhraseSlot.pauseMusicPhrase, .playMusicPhrase].flatMap { slot in patterns(for: slot).map { (slot, $0) } }
    }
    private var appCommandDetector = AppCommandDetector()
    private var desktopTask: Task<Void, Never>?
    private var pendingAppCommands: [(AppCommandCandidate, UUID)] = []
    private var desktopCommandGeneration = UUID()
    @Published private(set) var desktopCommandStatus: String? {
        didSet { desktopStatusRequiresInactiveVoice = false }
    }
    private var desktopStatusRequiresInactiveVoice = false
    private var observedVoicePresence: VoiceCallPresence = .unknown
    // OI-178/OI-186 (Chrome Zoom): one spoken zoom occurrence per scheduler root. — Claude Opus 5.5
    @MainActor final class SpokenZoom {
        enum Route { case undecided, inspecting, chrome(TabZoomChain), native, refused }
        var request: ZoomRequest
        let pid: pid_t?
        let slot: PhraseSlot
        let repeats: Bool
        var trigger: Range<Int>?
        var route: Route = .undecided
        // Confirmed actual changes: after one, a later refusal is unknown, not “couldn't run”.
        var effects = 0
        var confirmedOnce = false
        init(request: ZoomRequest, pid: pid_t?, slot: PhraseSlot, trigger: Range<Int>?) {
            repeats = CommandRepetition.enabled(slot.rawValue)
            // N times obeys the saved Repeat count switch on both browser and native routes.
            // Percentage arguments remain values even when counts are off. — GPT-6.1 Sol
            if case .steps(let direction, let count) = request { self.request = .steps(direction, repeats ? count : 1) }
            else { self.request = request }
            self.pid = pid; self.slot = slot; self.trigger = trigger
        }
    }
    private var zoomOccurrences: [UUID: SpokenZoom] = [:]
    // Agent Flow Bridge's separate tab-zoom protocol (TAB_ZOOM.md); injected by tests.
    let chromeTabZoom: ChromeTabZoom
    private var zoomPatterns: [ZoomDirection: [PhrasePattern]] {
        Dictionary(uniqueKeysWithValues: ZoomDirection.allCases.map { ($0, patterns(for: $0.slot)) })
    }
    // Browser video control through Agent Flow Bridge. Independent of Codex Voice.
    let videoBridge: VideoBridge
    private let showRewind: (String) -> Void
    @Published private(set) var videoCommandStatus: String?
    private var videoCommandRevision = 0
    private var videoPhraseDetectors = VideoPhraseDetectors()
    private var videoPatterns: [VideoCommand: [PhrasePattern]] {
        Dictionary(uniqueKeysWithValues: VideoCommand.allCases.map { ($0, patterns(for: $0.slot)) })
    }
    @Published var phraseDictionaries = UserDefaults.standard.object(forKey: "phraseDictionaries") as? [String: [String]] ?? [:] {
        didSet {
            UserDefaults.standard.set(phraseDictionaries, forKey: "phraseDictionaries"); updatePhrases()
            let keys = [NotificationReplyCore.Commands.replySpellingKey, NotificationReplyCore.Commands.endReplySpellingKey, NotificationReplyCore.Commands.cancelReplySpellingKey, NotificationReplyCore.Commands.stopSpeakingSpellingKey]
            if keys.contains(where: { oldValue[$0] != phraseDictionaries[$0] }) { notificationReplies.interrupted("settings-changed") }
        }
    }
    private(set) var matchingDictionaries = PhraseDictionaries(savedByTrigger:
        UserDefaults.standard.dictionary(forKey: "phraseDictionaries") as? [String: [String]] ?? [:])
    func spellingConflict(_ entries: [String], for slot: PhraseSlot, phrase: String) -> String? {
        for other in PhraseSlot.allCases where other.action != slot.action {
            for text in phraseConfiguration.phrases(for: other) {
                let pattern = PhrasePattern(slot: other, text: text, similar: true, dictionaries: matchingDictionaries)
                if let conflict = entries.first(where: { pattern.kind(for: $0) != nil }) {
                    return "“" + conflict + "” already belongs to " + other.action.settingsTitle + "."
                }
            }
        }
        if let conflict = entries.first(where: { value in configuredSpeakerCommands.contains { $0.pattern.kind(for: value) != nil } }) {
            return "“" + conflict + "” already belongs to " + HomeCommand.speakerOutput.title + "."
        }
        return nil
    }
    // Move explicitly entered alternatives with a renamed custom trigger. Stock dictionaries
    // keep their historical slot key so restoring the default recovers its own entries.
    func renamePhrase(_ slot: PhraseSlot, id: UUID?, old: String, new: String) {
        let draftKey = slot.rawValue + ":draft:" + (id?.uuidString ?? "main")
        // Slash entry keeps its first component in the edited row on commit.
        let oldTrigger = PhraseList.pieces(old).first ?? "", newTrigger = PhraseList.pieces(new).first ?? ""
        let oldKey = PhraseList.key(oldTrigger).isEmpty ? draftKey : slot.spellingKey(for: oldTrigger)
        let newKey = PhraseList.key(newTrigger).isEmpty ? draftKey : slot.spellingKey(for: newTrigger)
        if !slot.isDefault(oldTrigger), !slot.isDefault(newTrigger), oldKey != newKey, let entries = phraseDictionaries[oldKey] {
            var updated = phraseDictionaries
            if !otherRowUses(slot, text: oldTrigger, excluding: id) { updated[oldKey] = nil }
            if let existing = updated[newKey] {
                var seen = Set(existing.map(PhraseList.key))
                updated[newKey] = existing + entries.filter { seen.insert(PhraseList.key($0)).inserted }
            } else { updated[newKey] = entries }
            phraseDictionaries = updated
        }
        if let id { setPhraseRow(slot, id: id, text: new) }
        else { self[keyPath: phraseKeyPath(for: slot)] = new }
    }
    private func otherRowUses(_ slot: PhraseSlot, text: String, excluding id: UUID?) -> Bool {
        let key = PhraseList.key(text)
        guard !key.isEmpty else { return false }
        if id != nil && PhraseList.key(self[keyPath: phraseKeyPath(for: slot)]) == key { return true }
        return phraseAliases[slot]?.contains { $0.id != id && PhraseList.key($0.text) == key } == true
    }
    private var compiledPatterns: [PhraseSlot: [PhrasePattern]] = [:]
    private var configuredPatterns: [PhraseSlot: [PhrasePattern]] = [:]
    private var configuredRewindPatterns: [PhrasePattern] = []
    private var configuredVideoVolumePatterns: [PhrasePattern] = []
    private var configuredOutputVolumePatterns: [PhrasePattern] = []
    private var configuredSetZoomPatterns: [PhrasePattern] = []
    func patterns(for slot: PhraseSlot) -> [PhrasePattern] {
        if slot == .rewindVideoPhrase { return commandAvailability.isEnabled(slot) ? configuredRewindPatterns : [] }
        if slot == .youtubeVolumePhrase { return commandAvailability.isEnabled(slot) ? configuredVideoVolumePatterns : [] }
        if slot == .outputVolumePhrase { return commandAvailability.isEnabled(slot) ? configuredOutputVolumePatterns : [] }
        if slot == .setZoomPhrase { return commandAvailability.isEnabled(slot) ? configuredSetZoomPatterns.filter { !customOwnsNewStockPhrase($0, slot: slot) } : [] }
        // OI-178/OI-186: Set zoom is new too, so an existing custom script with the same exact phrase
        // (“Set zoom”, “Zoom to”) keeps it. — Claude Opus 5.5
        guard [.showTranscriptionPhrase, .codexWidthHalfPhrase, .codexWidePhrase, .showChatPhrase, .switchInputPhrase, .setZoomPhrase, .agentFlowPhrase, .stopAgentFlowPhrase, .sendAgentFlowPhrase].contains(slot) else { return compiledPatterns[slot] ?? [] }
        return (compiledPatterns[slot] ?? []).filter { !customOwnsNewStockPhrase($0, slot: slot) }
    }
    private func customOwnsNewStockPhrase(_ pattern: PhrasePattern, slot: PhraseSlot) -> Bool {
        [PhraseSlot.showTranscriptionPhrase, .codexWidthHalfPhrase, .codexWidePhrase, .showChatPhrase, .switchInputPhrase, .setZoomPhrase, .agentFlowPhrase, .stopAgentFlowPhrase, .sendAgentFlowPhrase].contains(slot) && customScriptPhrases?.command(for: pattern.text) != nil
    }
    // Formerly rebuildRewindOwnership; both argument families preserve the same saved script owner. — GPT-6.1 Sol
    private func rebuildArgumentOwnership() {
        // Preserve exact saved scripts without overriding pre-existing fixed/built-in owners.
        // Rebuild on phrase/file edits, never scan every custom alias on each audio frame. — GPT-6.1 Sol
        let scripts = (customScriptPhrases?.entries ?? []).flatMap(\.phrases)
        let previousOwners = configuredPatterns.filter { $0.key != .rewindVideoPhrase }.values.flatMap { $0 }
            .map { $0.reservingCustomVolumePhrases(scripts).reservingCustomValuePhrases(scripts) }
        let owners = scripts.filter { text in
            let words = PhraseMatcher.words(text)
            return !previousOwners.contains {
                !$0.matches(in: words, forReservation: true).isEmpty
            }
        }
        configuredRewindPatterns = (configuredPatterns[.rewindVideoPhrase] ?? []).map { $0.reservingCustomRewinds(owners) }
        configuredVideoVolumePatterns = (configuredPatterns[.youtubeVolumePhrase] ?? []).map { $0.reservingCustomVolumePhrases(scripts) }
        configuredOutputVolumePatterns = (configuredPatterns[.outputVolumePhrase] ?? []).map { $0.reservingCustomVolumePhrases(scripts) }
        configuredSetZoomPatterns = (configuredPatterns[.setZoomPhrase] ?? []).map { $0.reservingCustomValuePhrases(scripts) }
    }
    var transcriptionPhraseConflict: Bool {
        (configuredPatterns[.showTranscriptionPhrase] ?? []).contains { customOwnsNewStockPhrase($0, slot: .showTranscriptionPhrase) }
    }
    var phrasePatterns: [PhrasePattern] {
        PhraseSlot.allCases.filter { !$0.isWindowSize }.flatMap { patterns(for: $0) } + snapMatches.map(\.pattern) + activeSwitchInputCommands.map(\.pattern) + activeSpeakerCommands.map(\.pattern) + notificationChatPatterns + lightActions.map(\.pattern)
    }
    // Every phrase for an audio action, with the section that owns it, so the cue follows the match.
    private func patterns(for action: VoiceAudioPhrase) -> [(slot: PhraseSlot, pattern: PhrasePattern)] {
        action.slots.flatMap { slot in patterns(for: slot).map { (slot, $0) } }
    }
    private var spokenWakePhrase: String { phraseConfiguration.phrases(for: .wakePhrase).first ?? wakePhrase }
    private var spokenEndPhrase: String { phraseConfiguration.phrases(for: .sleepPhrase).first ?? sleepPhrase }
    private func rebuildPhraseConfiguration() {
        let rows = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map { slot in
            (slot, [self[keyPath: phraseKeyPath(for: slot)]] + (phraseAliases[slot] ?? []).map(\.text))
        })
        let configuration = PhraseConfiguration(rows: rows)
        if configuration != phraseConfiguration { phraseConfiguration = configuration }
    }
    // Rows below a main phrase. Typing updates the row immediately; slash entry is split later.
    func setPhraseRow(_ slot: PhraseSlot, id: UUID, text: String) {
        guard let index = phraseAliases[slot]?.firstIndex(where: { $0.id == id }), phraseAliases[slot]?[index].text != text else { return }
        phraseAliases[slot]?[index].text = text
    }
    @discardableResult func addPhraseRow(_ slot: PhraseSlot) -> UUID {
        let row = PhraseRow("")
        phraseAliases[slot, default: []].append(row)
        return row.id
    }
    func removePhraseRow(_ slot: PhraseSlot, id: UUID) {
        guard let index = phraseAliases[slot]?.firstIndex(where: { $0.id == id }) else { return }
        if let old = phraseAliases[slot]?[index].text, !slot.isDefault(old), !otherRowUses(slot, text: old, excluding: id) {
            let key = PhraseList.key(old).isEmpty ? slot.rawValue + ":draft:" + id.uuidString : slot.spellingKey(for: old)
            if phraseDictionaries[key] != nil { phraseDictionaries[key] = nil }
        }
        phraseAliases[slot]?.remove(at: index)
        if phraseAliases[slot]?.isEmpty == true { phraseAliases[slot] = nil }
    }
    func phraseSlot(containing id: UUID) -> PhraseSlot? {
        PhraseSlot.allCases.first { phraseAliases[$0]?.contains { $0.id == id } == true }
    }
    // Submit or focus loss: "Open app / Switch app" keeps the first piece in this row and adds the
    // rest directly below it, skipping phrases this section already lists. `id` nil is the main row.
    func commitPhraseRow(_ slot: PhraseSlot, id: UUID?) {
        let aliases = phraseAliases[slot] ?? []
        let index = id.flatMap { id in aliases.firstIndex { $0.id == id } }
        if id != nil, index == nil { return }
        let mainText = self[keyPath: phraseKeyPath(for: slot)]
        let result = PhraseList.commit(main: mainText, rows: aliases, at: index)
        if result.main != mainText { self[keyPath: phraseKeyPath(for: slot)] = result.main }
        if result.rows != aliases { phraseAliases[slot] = result.rows.isEmpty ? nil : result.rows }
    }
    // Any row with letters or numbers, even one ignored as a repeat, so Settings doesn't ask for
    // a phrase already entered. Starting still needs a distinct active wake and End phrase.
    func hasPhrase(_ slot: PhraseSlot) -> Bool {
        phraseConfiguration.rows[slot]?.contains { !PhraseMatcher.words($0).isEmpty } == true
    }
    func phraseIssue(_ slot: PhraseSlot, id: UUID?) -> PhraseConfiguration.Issue? {
        guard let id else { return phraseConfiguration.issue(slot, row: 0) }
        return phraseAliases[slot]?.firstIndex { $0.id == id }.flatMap { phraseConfiguration.issue(slot, row: $0 + 1) }
    }
    func phraseKeyPath(for slot: PhraseSlot) -> ReferenceWritableKeyPath<GateModel, String> {
        switch slot {
        case .wakePhrase: return \.wakePhrase
        case .sleepPhrase: return \.sleepPhrase
        case .mutePhrase: return \.mutePhrase
        case .unmutePhrase: return \.unmutePhrase
        case .silentPhrase: return \.silentPhrase
        case .silencePhrase: return \.silencePhrase
        case .unsilencePhrase: return \.unsilencePhrase
        case .muteChatPhrase: return \.muteChatPhrase
        case .unmuteChatPhrase: return \.unmuteChatPhrase
        case .pauseVideoPhrase: return \.pauseVideoPhrase
        case .rewindVideoPhrase: return \.rewindVideoPhrase
        case .rewindFivePhrase: return \.rewindFivePhrase
        case .rewindTenPhrase: return \.rewindTenPhrase
        case .playVideoPhrase: return \.playVideoPhrase
        case .pauseMusicPhrase: return \.pauseMusicPhrase
        case .playMusicPhrase: return \.playMusicPhrase
        case .spotifyVolumePhrase: return \.spotifyVolumePhrase
        case .outputVolumePhrase: return \.outputVolumePhrase
        case .lightBrightnessPhrase: return \.lightBrightnessPhrase
        case .lightColourPhrase: return \.lightColourPhrase
        case .youtubeVolumePhrase: return \.youtubeVolumePhrase
        case .nextTrackPhrase: return \.nextTrackPhrase
        case .backPhrase: return \.backPhrase
        case .forwardPhrase: return \.forwardPhrase
        case .switchAppPhrase: return \.switchAppPhrase
        case .openAppPhrase: return \.openAppPhrase
        case .showVoicePhrase: return \.showVoicePhrase
        case .showChatPhrase: return \.showChatPhrase
        case .showTranscriptionPhrase: return \.showTranscriptionPhrase
        case .agentFlowPhrase: return \.agentFlowPhrase
        case .stopAgentFlowPhrase: return \.stopAgentFlowPhrase
        case .sendAgentFlowPhrase: return \.sendAgentFlowPhrase
        case .switchInputPhrase: return \.switchInputPhrase
        case .setSpeedPhrase: return \.setSpeedPhrase
        case .codexWidthHalfPhrase: return \.codexWidthHalfPhrase
        case .codexWidePhrase: return \.codexWidePhrase
        case .leftHalfPhrase: return \.leftHalfPhrase
        case .rightHalfPhrase: return \.rightHalfPhrase
        case .topHalfPhrase: return \.topHalfPhrase
        case .bottomHalfPhrase: return \.bottomHalfPhrase
        case .fullWindowPhrase: return \.fullWindowPhrase
        case .zoomInPhrase: return \.zoomInPhrase
        case .zoomOutPhrase: return \.zoomOutPhrase
        case .setZoomPhrase: return \.setZoomPhrase
        }
    }
    var controlPhrases: [String] { VoiceAudioPhrase.allCases.flatMap { $0.slots.flatMap { patterns(for: $0).map(\.text) } } }
    @Published var similarPhrases = UserDefaults.standard.object(forKey: "similarPhrases") as? Bool ?? true {
        didSet {
            UserDefaults.standard.set(similarPhrases, forKey: "similarPhrases"); updatePhrases()
            if oldValue != similarPhrases { notificationReplies.interrupted("settings-changed") }
        }
    }
    // Ethan’s “part of the last command” applies to every Voice result.
    // Only an app problem, such as a stopped recogniser, owns the Home warning.
    @Published private(set) var error: String?
    private var voiceRequestFailure: String?

    private func reportVoiceFailure(_ failure: Error, receipt: UUID? = nil,
                                    command: String, previous: UUID?) {
        let reason = (failure as? LocalizedError)?.errorDescription
            ?? "Couldn’t complete the Voice command. Check Codex."
        // Direct End turns an error after the posting guard into endUnconfirmed.
        // Only a known pre-send refusal can be called “Couldn’t run”.
        let notSent: Bool
        switch failure {
        case is ChatAudioRefusal, BridgeError.unidentifiedVoiceCall: notSent = true
        default: notSent = false
        }
        if let receipt {
            finishCommand(receipt, notSent ? .failedBeforeDispatch : .unknown,
                          detail: reason, hasDispatched: !notSent)
        } else {
            // A button or shortcut has no spoken receipt. Return the error to
            // its caller and only take the row if no newer command started.
            voiceRequestFailure = reason
            lastEvent = reason
            guard previous == latestCommandID else { return }
            latestCommandID = UUID()
            lastCommandMessage = command + (notSent ? " · Couldn’t run" : " · Result unconfirmed")
            lastCommandDetail = reason
        }
    }

    // Shortcut activation is independent of microphone/model preparation, which
    // clears ordinary errors. Keep the restart notice until an explicit refresh.
    @Published private(set) var shortcutNotice: String?
    @Published private(set) var lastEvent = ""
    // Set in init from listeningAccess and readAccessibilityTrusted (whose defaults are these same
    // reads), so no permission read happens before the initializer. — Claude Opus 5.5
    @Published private(set) var micAllowed = false
    @Published private(set) var micPermissionDenied = false
    @Published private(set) var accessibilityAllowed = false
    let voice: NativeVoice
    // Ethan calls this conversation "Chat" in the UI. It is still the same
    // native Codex Voice session; both menu and window use one action/state.
    var chatActionTitle: String {
        // Ethan wants the button to feel familiar: use the configured wake/end words. — GPT-6.1 Sol
        status == "Connecting" ? "Cancel" : (voice.connected ? spokenEndPhrase : spokenWakePhrase)
    }
    func toggleChat() {
        if voice.connected || status == "Connecting" { manualMute() } else { manualTalk() }
    }
    private let desktopSession: DesktopSessionMonitor   // GateModelOwners; default DesktopSessionMonitor()
    private let feedback: FeedbackSounds
    private let listener = SpeechListener()
    // Initial-listening dependencies stay injectable so permission transitions can be checked
    // without requesting TCC, opening a microphone or touching a real call. — GPT-6.1 Sol
    struct ListeningAccess {
        var permission: () -> AVAuthorizationStatus = { AVCaptureDevice.authorizationStatus(for: .audio) }
        var authorize: () async throws -> Void = { try await SpeechListener.authorize() }
        var start: (() async throws -> Void)?
    }
    private let listeningAccess: ListeningAccess
    private var permissionBlockedListening = false
    private var permissionRecoveryPending = false
    private var permissionRecoveryTask: Task<Void, Never>?
    let notificationReplies: NotificationReplyCoordinator // GateModelOwners; default NotificationReplyCoordinator()
    // End matches literally like every phrase (Ethan, 6 December 2026). Attribution such as
    // “Sent by ChatGPT”, quoted or negated End phrases and played-back speech can now end
    // the call; FinalizedEndSpelling remains a separate exact-final exception. — Claude Opus 5.5
    private var endPhrase = StandaloneWake()
    private var standaloneWake = StandaloneWake()
    private var audioPhraseDetectors = Dictionary(uniqueKeysWithValues: VoiceAudioPhrase.allCases.map { ($0, StandaloneWake()) }) // One occurrence counter per directional action; the two silence aliases share one. OI-187 adds the two Chat owners.
    private lazy var archive = TranscriptArchive(onError: { [weak self] error in
        Diagnostics.shared.failure("transcript.write.failed", error)
        Task { @MainActor [weak self] in self?.archiveError = "Could not save transcript: \(error.localizedDescription)" }
    })
    private var generation = UUID()
    private var voiceTask: Task<Void, Never>?
    private var endingVoice = false // Repeated End requests share the current teardown instead of queuing another one.
    private var voiceStartContext: VoiceStartContext?
    private var startupUsesCommandContext = false
    private var startupSpeech: StartupSpeechBuffer?
    var capturingStartupSpeech: Bool { startupSpeech != nil }
    private var lastStartupSpeechID: UUID?
    private let startupSpeechFile = StartupSpeechFile(onError: { Diagnostics.shared.failure("voice.startup_speech.file_failed", $0) },
        onEvent: { Diagnostics.shared.record($0.name, numbers: $0.numbers, info: $0.info) })
    // At most one later revision is logged per capture, never its words.
    private var finishedStartupObservation: (id: UUID, at: Double)?
    private var listeningTask: Task<Void, Never>?
    private(set) var quitting = false {
        didSet { if oldValue != quitting { updateVideoSpeech() } }
    }
    // "Last updated": set once a local warm update's Quit is admitted, so the exit can
    // leave a handover note for the next build. The target build, version and signed
    // code hash come from the prepared candidate, read before the update is
    // relinquished, so the next launch can reject any other code (review finding 2,
    // GPT-6.2 Astra). Cleared if the update is abandoned. — Claude Opus 5.5
    private(set) var quittingForLocalUpdate = false
    private(set) var localUpdateTargetBuild: String?
    private(set) var localUpdateTargetVersion: String?
    private(set) var localUpdateTargetCodeHash: Data?
    private var listeningInitialized = false
    private var policy = ListeningPolicy()
    private var dockDelay = DockListeningDelay()
    private var updateListeningDelay: DockListeningDelay?
    private var automaticStartTask: Task<Void, Never>?
    private var commandSummaryTask: Task<Void, Never>?
    private var inputTask: Task<Void, Never>?
    private var phraseUpdateTask: Task<Void, Never>?
    private var inputGeneration = UUID()
    private var captureRestartThrottle = CaptureRestartThrottle()
    private var speechRecovery = SpeechRecovery()

    // The meter diagnostic constructs this model before normal app ownership;
    // it must not start the optional Spotify side effect.
    init(enableSpotifyControl: Bool = true, voice: NativeVoice? = nil,
         speechModels suppliedSpeechModels: SpeechModelLibrary? = nil,
         videoBridge: VideoBridge? = nil, showRewind: ((String) -> Void)? = nil,
         listeningAccess: ListeningAccess = .init(),
         spotifyVolumeAccess: SpotifyVolumeSession.Access? = nil,
         spotifyAuthorization: @escaping @Sendable () throws -> Void = { try SpotifyVolumeControl.authorize(ask: true) },
         spotifyMusicAccess: SpotifyVideoMusicResume.Access? = nil,
         spotifyMusicBridgeValidator: ((VideoMusicBridgeIdentity) -> Bool)? = nil,
         feedback: FeedbackSounds? = nil, repetitions: RepeatedCommands? = nil,
         microphoneInputs: MicrophoneInputs? = nil, owners: GateModelOwners = .init()) {
#if DEBUG
        // REGRESSION-ISOLATION R10: a validated fixture construction installs its owned sink and
        // per-instance boundary before any other initializer line, callback, task or mutation, so
        // every capture start, observer, shortcut preparation and permission request below is
        // refused and counted on this instance. Other fixtures (no construction) are unchanged.
        // — Claude Opus 5.5
        if let fixture = owners.commandFixture {
            // R10 (Astra r10 default-denial finding): the only entry point,
            // GateModel.commandFixture(_:construction:), supplies every dependency; this is the last
            // check before any fallback below could build a live owner. A missing fake stops here,
            // before a single default is evaluated, never by touching the real owner.
            let supplied: [(name: String, present: Bool)] = [
                ("voice", voice != nil), ("speechModels", suppliedSpeechModels != nil), ("videoBridge", videoBridge != nil),
                ("spotifyVolumeAccess", spotifyVolumeAccess != nil), ("spotifyMusicAccess", spotifyMusicAccess != nil),
                ("spotifyMusicBridgeValidator", spotifyMusicBridgeValidator != nil), ("feedback", feedback != nil),
                ("repetitions", repetitions != nil), ("microphoneInputs", microphoneInputs != nil),
                ("enableSpotifyControl false", !enableSpotifyControl)]
            let missing = owners.missingCommandFixtureOwners + supplied.filter { !$0.present }.map { $0.name }
            precondition(missing.isEmpty, "Command regression fixture refused before construction; missing fakes: \(missing)")
            let isolation = fixture.isolation
            isolation.armedAtConstruction = true
            commandFixtureDispatch = fixture.sink
            commandFixtureExecution = fixture.execution
            commandFixtureIsolation = isolation
            // Astra r10 pre-reservation finding: the output-volume handler reads the device before
            // reserveSpeech, so the denied read is installed here, on the constructor path, not later.
            readOutputVolumeDevice = { [weak isolation] in
                isolation?.refusedReads.append("outputVolumeDevice")
                throw BridgeError.message("The regression fixture has no output device.")
            }
            // Visible findings 4–6: the device-value owner runs the REAL output writer and
            // Mac-input selector on the test's fake devices. Nothing here reads or writes
            // CoreAudio; every other execution keeps the refused read above. — Claude Opus 5.5
            if case .deviceValueOwner(let output, let input) = fixture.execution {
                // Answered by the fake instead of refused, and still counted in the same
                // per-admission ledger, so the one-read-per-root check keeps holding.
                readOutputVolumeDevice = { [weak isolation] in
                    isolation?.refusedReads.append("outputVolumeDevice")
                    return try SystemOutputVolume(hardware: output).read().device
                }
                outputVolumeCommands = SystemOutputVolumeCommands(control: SystemOutputVolume(hardware: output))
                inputSwitchHardware = input
            }
        }
#endif
        // R12 F6/G4: the transcript highlighter reads the same typed value arguments as admission.
        PhraseHighlights.valueArguments = { text, patterns in ValueArgumentEvidence.arguments(in: text, patterns: patterns) }
        // OI-196: typed values and Show Chat titles take the shared light-blue argument role.
        PhraseHighlights.argumentSpans = CommandArgumentPresentation.spans
        self.voiceCalls = owners.voiceCalls ?? VoiceCallMonitor()
        self.receipts = owners.receipts ?? SpokenCommandJournal.shared
        self.dock = owners.dock ?? DockMonitor()
        self.desktopSession = owners.desktopSession ?? DesktopSessionMonitor()
        self.notificationReplies = owners.notificationReplies ?? NotificationReplyCoordinator()
        self.notificationHUD = owners.notificationHUD ?? NotificationReplyHUD()
        self.readDesktopState = owners.desktopState ?? { DesktopSessionState.current }
        self.readCodexApplicationPID = owners.codexApplicationPID ?? { VoiceBridge.currentApplication()?.processIdentifier }
        self.readFrontmostPID = owners.frontmostPID ?? { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        let readAccessibility = owners.accessibilityTrusted ?? { AXIsProcessTrusted() }
        self.readAccessibilityTrusted = readAccessibility
        self.readPhysicalInputCounters = owners.physicalInputCounters ?? CodexChatSpeed.physicalInputCounters
        accessibilityAllowed = readAccessibility()
        self.inputs = microphoneInputs ?? MicrophoneInputs()
        self.repetitions = repetitions ?? RepeatedCommands()
        self.feedback = feedback ?? FeedbackSounds()
        self.videoBridge = videoBridge ?? VideoBridge()
        // Inert bridge fixtures never raise a window on the user's desktop.
        if let showRewind { self.showRewind = showRewind }
        else if videoBridge == nil { self.showRewind = RewindPulse().show }
        else { self.showRewind = { _ in } }
        self.chromeTabZoom = owners.chromeTabZoom ?? ChromeTabZoom(transport: DistributedTabZoomTransport(),
            now: { Int(Date().timeIntervalSince1970 * 1000) }, schedule: VideoBridge.mainScheduler)
        self.listeningAccess = listeningAccess
        let permission = listeningAccess.permission()
        micAllowed = permission == .authorized
        micPermissionDenied = [.denied, .restricted].contains(permission)
        let speechModels = suppliedSpeechModels ?? SpeechModelLibrary()
        self.speechModels = speechModels
        speechSelection = SpeechModelSelection(saved: .saved(), canRun: speechModels.canRun)
        self.voice = voice ?? NativeVoice(diagnostics: .shared)
        spotifyVolume = SpotifyVoiceVolume(monitor: voiceCalls, access: spotifyVolumeAccess,
            requestAuthorization: spotifyAuthorization, videoMusicAccess: spotifyMusicAccess,
            musicBridgeCurrent: spotifyMusicBridgeValidator ?? SpotifyVoiceVolume.musicBridgeIsCurrent)
        let videoMusicGate = spotifyVolume.videoMusicGate
        let spotifyMusicOwner = spotifyVolume
        voiceClarity.onSpotifyPlaybackChange = { [weak spotifyMusicOwner] in
            videoMusicGate.invalidate()
            Task { @MainActor in spotifyMusicOwner?.videoMusicProviderChanged() }
        }
        self.repetitions.onFeedbackRevision = { [weak self] root, range in self?.bindCommandMark(root, to: range) }
        self.repetitions.onProgress = { [weak self] progress in
            guard let self else { return }
            if let outcome = progress.outcome, let phase = SpokenCommandJournal.Phase(rawValue: outcome.rawValue) {
                self.finishCommand(progress.id, phase, message: self.repetitionDetails[progress.id]?.0, detail: self.repetitionDetails[progress.id]?.1, repetition: progress)
                self.showChatTargets[progress.id] = nil
            } else {
                _ = self.receipts.progress(progress.id, requested: progress.requested, completed: progress.completed, phase: .attempted)
                if progress.reopened, let attempt = self.repetitions.attempt(root: progress.id) {
                    self.repetitionDetails[progress.id] = nil
                    self.publishRunning(progress.id, attempt: attempt)
                }
            }
        }
        // OI-178/OI-186: Zoom in/out revisions (bare → number → times) go to their zoom owner.
        self.repetitions.argumentOwner = { [weak self] root, spoken in self?.reviseZoom(root, spoken) ?? .declined }
        // R10: an injected app/zoom/media owner replaces the lazy live default before
        // updatePhrases() below first reads it. Production passes none. — Claude Opus 5.5
        if let suppliedDesktopCommands = owners.desktopCommands { desktopCommands = suppliedDesktopCommands }
        else if enableSpotifyControl {
            musicPlaybackRead = { includeTrack in
                await Task.detached(priority: .userInitiated) {
                    SpotifyVolumeControl.observeMusic(includeTrack: includeTrack)
                }.value
            }
        }
        // Before the phrase batches, so a fresh install can't look like a 3 December upgrade.
        // Settings only; the live input route is never read or changed. — Claude Opus 5.5
        SwitchInputNamedMicrophones.upgradeStockHeadsetPhrase(in: .standard)
        // Read only the existing validated custom-command file on this constructor's established
        // profile path. A malformed/unreadable registry is unknown ownership, never empty.
        let migrationCustomPhrases = (try? CustomScriptPhrases.load())?.entries.flatMap(\.phrases)
        let refusedChatSplits = PhraseList.seedDefaults(in: .standard, customPhrases: migrationCustomPhrases, conflictsWithSpeaker: { [speakerOutputSettings] pattern in
            speakerOutputSettings.conflictingPhrase(with: [pattern]) != nil
        })
        // OI187 upgrade opt-outs apply in this process, before any patterns can be compiled.
        // Saving them on disk alone would temporarily enable a disabled command. — GPT-6.1 Sol
        commandAvailability = CommandAvailability.load()
        commandPlurals = CommandPlurals.load()
        // OI-187: a refused Chat split keeps the old microphone rows; report it, never words.
        for slot in refusedChatSplits {
            Diagnostics.shared.record("settings.chat_audio_split.refused", info: ["slot": slot, "reason": "existing_owner"])
        }
        // Publish the stock name upgrade in this launch as well as in persisted settings.
        agentFlowPhrase = PhraseSlot.agentFlowPhrase.savedValue()
        mutePhrase = PhraseSlot.mutePhrase.savedValue()
        unmutePhrase = PhraseSlot.unmutePhrase.savedValue()
        muteChatPhrase = PhraseSlot.muteChatPhrase.savedValue()
        unmuteChatPhrase = PhraseSlot.unmuteChatPhrase.savedValue()
        silentPhrase = PhraseSlot.silentPhrase.savedValue()
        unsilencePhrase = PhraseSlot.unsilencePhrase.savedValue()
        backPhrase = PhraseSlot.backPhrase.savedValue()
        forwardPhrase = PhraseSlot.forwardPhrase.savedValue()
        switchInputPhrase = PhraseSlot.switchInputPhrase.savedValue()
        outputVolumePhrase = PhraseSlot.outputVolumePhrase.savedValue()
        switchInputNamedMicrophones = SwitchInputNamedMicrophones.load()
        phraseDictionaries = UserDefaults.standard.dictionary(forKey: "phraseDictionaries") as? [String: [String]] ?? [:]
        phraseAliases = PhraseList.decode(UserDefaults.standard.object(forKey: PhraseList.defaultsKey)).mapValues { $0.map { PhraseRow($0) } }
        Diagnostics.shared.record("app.started", info: ["build": Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "unknown"])
        // Held (not fire-and-forget) only so a regression fixture's teardown can drain it. — Claude Opus 5.5
        commandSummaryTask = Task { [weak self] in
            let previous = await Task.detached(priority: .utility) { Diagnostics.shared.latestCommandSummary() }.value
            if let self, self.latestCommandID == nil { self.lastCommandMessage = previous }
        }
        desktopSession.onChange = { [weak self] state in
            guard let self else { return }
            // A lock or session switch cannot carry a queued wake into the
            // next desktop. Preserve any late call and require a fresh phrase.
            self.repetitions.cancelPending(); self.endPhrase.reset(); self.standaloneWake.reset(); self.resetAudioPhrases()
            self.cancelAppCommands()
            self.listener.discardPendingRecognition()
            self.finishStartupSpeech(preserveRequested: true)
            if let opening = self.voiceStartContext {
                opening.preserveCallOnCancellation = true
                self.voiceTask?.cancel(); self.voiceTask = nil
                self.voiceStartContext = nil; self.generation = UUID(); self.busy = false
                self.showListening()
            }
            if state == .interactive, [DesktopSessionState.locked.message, DesktopSessionState.inactive.message].contains(self.error ?? "") {
                self.error = nil
            }
            Diagnostics.shared.record("voice.session.changed", info: ["state": state.rawValue])
        }
        // R10: a fixture-armed model never restores a shortcut lease or writes Codex keybindings.
        if !commandFixtureRefusesObserver("shortcutLeaseRestore") {
            do { try ShortcutLease().restore() } catch { self.error = "Could not restore Voice shortcut: \(error.localizedDescription)" }
        }
        if !commandFixtureRefusesObserver("prepareShortcuts") {
            do {
                let added = try VoiceBridge.prepareShortcuts()
                if !added.isEmpty { Diagnostics.shared.record("voice.shortcuts.saved", info: ["commands": added.joined(separator: ",")]) }
                refreshShortcutNotice()
            } catch {
                self.error = error.localizedDescription
                Diagnostics.shared.failure("voice.shortcuts.failed", error)
            }
        }
        listener.onSession = { [weak self] in
            guard let self else { return }
            // A new recognizer segment: its own audio callback (which follows) measures it afresh.
            self.segmentSpeechLevel = 0
            // Archive and startup follow provider batches. All command owners share
            // a logical context across a measured re-prime or lossless rollover.
            self.pendingTranscriptBatchID = UUID()
            self.customTranscriptHighlights.removeAll()
            self.clearCommandOutcomeMarks()
            self.archive.boundary()
            var forms = self.continuationForms
            if FinalizedEndSpelling.enabled(presence: self.observedVoicePresence, hasCallIdentity: self.receiptSession != nil,
                eligible: !self.busy && !self.endingVoice, alternativesEnabled: self.similarPhrases, endPatterns: self.patterns(for: .sleepPhrase)) {
                forms.append(.init(words: PhraseMatcher.words(FinalizedEndSpelling.spelling), takesArgument: false))
            }
            let knownEndpoint = self.commandContext.beginsUtteranceAtEndpoint
            let softBoundary = self.listener.boundaryContinuousRollover || self.listener.boundaryPause != nil
            let capture = self.listener.commandCaptureGeneration
            let canContinue = self.enabled && self.detectionRunning && !self.quitting && !self.notificationReplies.interceptsSpeech
                && self.commandCaptureGeneration == capture
            let discarded = canContinue ? self.commandContext.discardedBoundaryContext(forms: forms,
                continuous: self.listener.boundaryContinuousRollover, quiet: self.listener.boundaryPause,
                protectedTitle: self.showChatDetector.protectedPrefix, pendingAppName: self.appCommandDetector.pendingNameRange) : CommandRecognitionContext()
            let continued = canContinue
                && self.commandContext.boundary(rollover: self.listener.boundaryContinuousRollover, quiet: self.listener.boundaryPause,
                    forms: forms, titlePrefix: self.showChatDetector.protectedPrefix, pendingAppName: self.appCommandDetector.pendingNameRange != nil,
                    sharedPrefixForms: self.sharedWindowForms)
            if continued {
                self.commandContext.retainBoundaryRefusals(from: discarded)
                self.updateCommandOwners()
            } else {
                self.endPhrase.resetContext(); self.standaloneWake.resetContext(); self.resetAudioPhrases()
                self.commandContext = discarded
                if self.listener.boundaryLostAudio || (softBoundary && !knownEndpoint) { self.commandContext.lostUtteranceStart() }
            }
            self.commandCaptureGeneration = capture
            self.detectionRunning = true
            // A context reset is not the end of the opening. Keep both the M5's
            // startup capture and the independent command detector resets.
            self.startupSpeech?.boundary(); self.startupUsesCommandContext = false
        }
        listener.onUtteranceEnd = { [weak self] in
            self?.commandContext.endUtterance()
            self?.repetitions.endUtterance()
            self?.finalValueFrame = true
            guard let self, var capture = self.startupSpeech else { return }
            let complete = capture.markUtteranceEnded()
            self.startupSpeech = capture
            if complete { self.finishStartupSpeech(preserveRequested: true, boundary: .utterance) }
        }
        listener.onWaiting = { [weak self] in self?.segmentSpeechLevel = 0; self?.localSpeechUpdate?.cancelForListeningStop(); self?.repetitions.cancelPending(); self?.archive.boundary(); self?.standaloneWake.reset(); self?.resetAudioPhrases(); self?.detectionRunning = false; self?.meter.reset() }
        listener.onInputNoiseReductionState = { [weak self] in self?.inputNoiseReductionState = $0 }
        listener.onAudioActivity = { [weak self] level, seconds, audioTime in
            self?.latestAudioTime = audioTime
            self?.commandContext.observeCapture(capturedAt: self?.listener.resultCapturedAt,
                inputTime: self?.listener.resultInputAudioTime, seconds: seconds)
            let audioTime = self?.commandContext.commandTime(audioTime) ?? audioTime
            self?.commandContext.observePendingAudio(level: level, seconds: seconds, capturedAt: self?.listener.resultCapturedAt)
            self?.latestCommandLevel = level
            // Measured evidence only; see segmentSpeechLevel. — Claude Opus 5.5
            if let self { self.segmentSpeechLevel = max(self.segmentSpeechLevel, level) }
            self?.updateCommandAudio(level: level, seconds: seconds, at: audioTime)
            // Raw speech can resume before its first text hypothesis arrives.
            if level >= 0.02 { self?.startupSpeech?.speechResumed() }
            self?.startupSpeech?.audioProcessed(seconds: seconds)
        }
        listener.onFrame = { [weak self] frame in
            let utteranceEnded = frame.utteranceEnded
            self?.speechRecovery.processed(at: Diagnostics.now)
            // Apple finals close repeat/value bookkeeping, without changing its separate startup-capture boundary. — GPT-6.1 Sol
            if utteranceEnded, self?.runningSpeechModel == .appleLocal {
                self?.commandContext.endUtterance()
                self?.repetitions.endUtterance()
                self?.finalValueFrame = true
            }
            // After this frame's text; before a new wake can replace the capture.
            if let boundary = self?.startupSpeech?.boundaryReached {
                self?.finishStartupSpeech(preserveRequested: true, boundary: boundary)
            }
            guard let self else { return }
            self.commandContext.observeStableNativeWords(frame.text, count: frame.finalizedWordCount, timings: frame.wordTimings)
            let segments = frame.genuineFinalCount.map { Array(frame.completedCommandUtterances.prefix(max(0, $0))) }
                ?? (utteranceEnded ? [CustomCommandUtterance(self.transcript)] : [])
            let finals = self.commandContext.genuineFinals(segments)
            if self.commandContext.quietCompleted { self.finalValueFrame = true }
            // R12 F3-ORDER: this frame's saved-phrase completions, after the bookkeeping above, join
            // the frame's one word-ordered start queue. — Claude Opus 5.5
            let customs = self.listener.takeFrameCustomCompletions()
            // The native final arrives after its text. Refresh the same owners so
            // optional After words and a shorter completed phrase see that final,
            // without inventing silence or extending the original deadline. — GPT-6.1 Sol
            if utteranceEnded { self.updateCommandOwners() }
            self.checkStandaloneWake(utteranceEnded: utteranceEnded || self.commandContext.quietCompleted,
                                     genuineFinals: finals, customs: customs, acceptsChainedCustoms: true)
        }
        loadCustomScriptPhrases()
        listener.commandRecognitionContext = { [weak self] in self?.commandContext }
        listener.customCommandPhrases = { [weak self] in self?.customScriptPhrases }
        listener.matchesCustomCommandPhrase = { [weak self] phrase in
            self?.customScriptPhrases?.command(for: phrase) != nil
        }
        listener.onCompletedCommandUtterance = { [weak self] utterance in
            self?.runCustomScript(for: utterance)
        }
        meter.artworkLevel = { [weak artwork] in artwork?.read($0) }
        listener.onLevel = { [weak self] in self?.meter.show($0) }
        listener.onStartingLevel = { [weak self] reading in
            guard let reading else { self?.meter.reset(); return }
            self?.meter.show(reading, duringStartup: true)
        }
        videoSpeech.onSpeech = { [weak self] in self?.nearbyVoiceDetected = $0 }
        listener.onError = { [weak self] error in
            guard let self else { return }
            if SpeechRecovery.isTransient(error) { self.recoverSpeech(error) }
            else { self.failListening(error.localizedDescription) }
        }
        listener.onDelay = { [weak self] in
            self?.detectionRunning = false
            self?.detail = "Recovering after an audio delay…"
        }
        listener.onRecovery = { [weak self] in
            guard let self else { return }
            self.transcript = ""
            self.lastEvent = "Listening resumed after an audio delay"
            self.detail = self.microphone == .listening ? "Say \(self.spokenEndPhrase) to end chat." : "Say \(self.spokenWakePhrase) to start chat."
        }
        listener.onText = { [weak self] text, timings in self?.heard(text, timings: timings) }
        notificationReplies.currentReadiness = { [weak self] in self?.notificationReplyReadiness(requiresListening: true) ?? .desktopUnavailable }
        notificationReplies.sentenceTrial = { [weak self] key, match, document, range, audio in
            self?.sentenceTrials.observe(key, match: match, document: document, range: range, audio: audio)
        }
        notificationReplies.commandRejectionWords = { [weak self] in self?.commandRejectionWords ?? .init() }
        notificationReplies.commandQuietSeconds = { [weak self] in self?.standaloneWake.quietSeconds ?? 0 }
        notificationReplies.refreshAdmissionReadiness = { [weak self] in
            await self?.voiceCalls.refreshForAdmission()
        }
        notificationReplies.currentTypedReadiness = { [weak self] in self?.notificationReplyReadiness(requiresListening: false) ?? .desktopUnavailable }
        notificationReplies.currentDismissalReadiness = { [weak self] in self?.notificationReplyReadiness(requiresListening: true, dismissalOnly: true) ?? .desktopUnavailable }
        // Notification controls share the existing spelling store without becoming
        // ambient commands. Each admitted attempt freezes these exact forms. — GPT-6.1 Sol
        notificationReplies.commandForms = { [weak self] in
            self?.configuredNotificationCommandForms ?? .init()
        }
        var notificationCommandsEnabled = notificationReplies.settings.enabled
        let notificationSettingsChanged = notificationReplies.settings.changed
        notificationReplies.settings.changed = { [weak self] in
            notificationSettingsChanged?()
            if let self, notificationCommandsEnabled != self.notificationReplies.settings.enabled {
                notificationCommandsEnabled = self.notificationReplies.settings.enabled
                self.updatePhrases()
            } else { self?.updateRecognitionWordHints() }
        }
        notificationReplies.resetRecognition = { [weak self] in
            guard let self else { return }
            self.repetitions.cancelPending(); self.endPhrase.reset(); self.standaloneWake.reset(); self.resetAudioPhrases()
            self.listener.discardPendingRecognition()
        }
        notificationReplies.matchesWake = { [weak self] text, match in
            guard let self, self.enabled, self.detectionRunning, !self.busy, !self.quitting,
                  self.commandAvailability.isEnabled(.wakePhrase),
                  match == .contains || self.customScriptPhrases?.command(for: text) == nil else { return false }
            let words = PhraseMatcher.words(text)
            guard !words.isEmpty else { return false }
            return self.patterns(for: .wakePhrase).contains { pattern in
                if match == .prefix {
                    return PhraseMatcher.knownSpellings(for: pattern.text, similar: pattern.similar,
                        ending: pattern.ending, dictionaries: pattern.dictionaries).contains {
                        PhraseMatcher.words($0).starts(with: words)
                    }
                }
                return pattern.matches(in: words).contains { match == .contains || ($0.start == 0 && $0.end == words.count) }
            }
        }
        notificationReplies.finalizeRecognition = { [weak self] time in self?.listener.finalizeReplyRecognition(through: time) }
        notificationReplies.showPresentation = { [weak self] in self?.notificationHUD.show($0) }
        notificationHUD.onDismiss = { [weak self] in self?.notificationReplies.dismiss(event: $0) }
        notificationHUD.onBeginTyping = { [weak self] in self?.notificationReplies.beginTyping(event: $0) }
        notificationHUD.onTypedTextChanged = { [weak self] in self?.notificationReplies.updateTypedText(event: $0, text: $1) }
        notificationHUD.onSubmitTyped = { [weak self] in self?.notificationReplies.submitTypedReply(event: $0) }
        notificationHUD.onOpenChat = { [weak self] event in
            Task { @MainActor [weak self] in _ = await self?.notificationReplies.openPresentedOrigin(event: event) }
        }
        // OI199 (Ethan, 7 December 2026): Last Command shows an action when it starts being
        // attempted. For Notification Reply that is a genuinely accepted Reply, End, Cancel or
        // Stop control (its own coordinator, outside the speech journal, typed controls included);
        // an offered notification no longer takes the row merely by being presented. The cue plays
        // once per accepted control; later phases of that event then update the row until a newer
        // command starts. Owning tests: NotificationReplyIntegrationTests. UNRUN. — Claude Opus 5.5
        notificationReplies.acceptedControl = { [weak self] control, event in
            guard let self, let attempt = self.notificationReplies.controlAttempt(event: event, control: control) else { return }
            if control != .reply, let reply = self.notificationReplies.controlAttempt(event: event, control: .reply) {
                // Reply's composition admission really happened, including Reply + End in one
                // recognition frame. Its result has its own receipt, never the transport event.
                // Never revive an old composition flash while sending or cancelling the reply.
                self.finishCommandLight(reply.id, phase: .confirmed, at: Date(timeIntervalSince1970: reply.startedAt))
                Diagnostics.shared.record("command.history", numbers: ["spoken_at": reply.startedAt, "start_order": reply.startedAt],
                    info: ["receipt": reply.id.uuidString, "notification_event": event.uuidString, "command": NotificationReplyControl.reply.title,
                           "result": "Confirmed", "summary": NotificationReplyControl.reply.title + " · Confirmed", "display": "true"])
            }
            self.latestCommandID = attempt.id
            // Command feedback: a newer accepted control also orders Last Command, so an older
            // spoken skip cannot replace it. (Notification controls carry no transcript mark.)
            self.noteLastCommandTakeover(nil)
            let summary = control.title + " · Running"
            self.lastCommandMessage = summary
            self.lastCommandDetail = nil
            Diagnostics.shared.record("command.history", numbers: ["spoken_at": attempt.startedAt, "start_order": attempt.startedAt],
                info: ["receipt": attempt.id.uuidString, "notification_event": event.uuidString, "command": control.title,
                       "result": "Running", "summary": summary, "display": "true"])
            self.feedback.play(command: control.feedbackCommand)
            self.flashCommand(.notification(control), id: attempt.id)
        }
        notificationReplies.commandOutcome = { [weak self] attempt, phase, reason, released in
            guard let self, self.notificationReplies.controlAttempt(event: attempt.event, control: attempt.control)?.id == attempt.id else { return }
            let outcome: SpokenCommandJournal.Phase
            let releaseControl = attempt.control == .stop || attempt.control == .cancel
            if attempt.control == .openChat {
                outcome = released == true ? .confirmed : .unknown
            } else if releaseControl {
                outcome = released.map { $0 ? .confirmed : .unknown } ?? .attempted
            } else {
                switch phase {
                case .preparing, .announcing, .waiting, .composing, .releasing: outcome = .attempted
                case .queued: outcome = .unknown
                case .delivered: outcome = .confirmed
                case .cancelled, .unavailable: outcome = NotificationReplyHUDContent.unconfirmedDelivery(reason) ? .unknown : .failedBeforeDispatch
                }
            }
            // A queued reply can still gain its own delivery confirmation.
            if phase != .queued || releaseControl || attempt.control == .openChat {
                self.finishCommandLight(attempt.id, phase: outcome)
            }
            let result = outcome.historyLabel
            let detail: String
            if attempt.control == .openChat || releaseControl {
                detail = outcome == .attempted ? NotificationReplyHUDContent.statusTitle(phase, reason: reason) : result
            } else {
                detail = [.waiting, .composing].contains(phase) && !self.notificationReplies.canUseSpokenReply(event: attempt.event)
                    ? "Type reply" : NotificationReplyHUDContent.statusTitle(phase, reason: reason, replyAccepted: true)
            }
            let summary = attempt.control.title + " · " + detail
            let shown = self.latestCommandID == attempt.id
            if shown {
                self.lastCommandMessage = summary
                self.lastCommandDetail = nil
            }
            Diagnostics.shared.record("command.history", numbers: ["spoken_at": attempt.startedAt, "start_order": attempt.startedAt],
                info: ["receipt": attempt.id.uuidString, "notification_event": attempt.event.uuidString, "command": attempt.control.title,
                       "result": result, "summary": summary, "display": "true"])
        }
#if DEBUG
        if commandFixtureIsolation != nil {
            // R10 (Astra r10-review): an armed model never reaches the dormant HUD's live display
            // path or a real Voice refresh. Both routes are refused and counted from construction; a
            // fixture may replace them with its own recording fakes before any prepare.
            // R11: the payload is no longer discarded. Only a nil dismissal inside the fixture's own
            // teardown shutdown is the expected, counted lifecycle call; anything else is refused.
            // — Claude Opus 5.5
            notificationReplies.showPresentation = { [weak self] presentation in
                guard let self else { return }
                if presentation == nil, let isolation = self.commandFixtureIsolation, isolation.tearingDown {
                    isolation.teardownDismissals += 1
                } else {
                    _ = self.commandFixtureRefusesObserver(presentation == nil ? "replyDismissal" : "replyPresentation")
                }
            }
            notificationReplies.refreshAdmissionReadiness = { [weak self] in
                _ = await self?.commandFixtureRefusesObserver("replyAdmissionRefresh")
            }
            notificationReplies.currentDismissalReadiness = { [weak self] in
                _ = self?.commandFixtureRefusesObserver("notificationDismissalReadiness")
                return .desktopUnavailable
            }
            notificationHUD.onOpenChat = { [weak self] _ in _ = self?.commandFixtureRefusesObserver("replyOpenChat") }
        }
#endif
        listener.needsReplyRecognition = { [weak self] in self?.notificationReplies.interceptsSpeech ?? false }
        listener.onReplyRecognition = { [weak self] in self?.notificationReplies.recognized($0) }
        listener.onReplyProgress = { [weak self] in self?.notificationReplies.processed(through: $0) }
        listener.onReplyInterruption = { [weak self] in self?.notificationReplies.interrupted($0) }
        listener.onComputePlan = { [weak self] share in
            guard let self else { return }
            guard self.runningSpeechModel.neuralPlacementKnown else {
                self.computeDetail = "Apple runs recognition locally and manages processor placement. Neural Engine use isn't verified. App CPU and memory exclude Apple's speech service."
                return
            }
            self.computeDetail = "Encoder: \(Int((share * 100).rounded()))% estimated work assigned to Neural Engine; CPU also used. GPU excluded. This is a compiler estimate, not measured usage."
        }
        listener.refreshInput = { [weak self] in
            guard let self, !self.enabled else { return }
            self.inputs.refresh()
        }
        listener.inputDevice = { [weak self] in
            guard let input = self?.inputs.selected else { throw BridgeError.message("Selected microphone is unavailable. Choose a microphone on Home.") }
            return input.id
        }
        inputs.onRouteChange = { [weak self] in
            guard let self else { return }
            // Logs which rule chose the new command microphone, never its name or UID. — Claude Opus 5.5
            Diagnostics.shared.record("speech.input.route_changed", info: ["rule": self.inputs.routeRule.rawValue,
                "available": String(self.inputs.selected != nil)])
            self.listener.invalidateStartingInput()
            self.restartMicrophone(settle: true)
        }
        inputs.onInventoryChange = { [weak self] in self?.switchInputMicrophones.refresh() }
        // A settings edit or device replacement cannot redirect an already queued input command.
        // Cancel only this command; unrelated queued actions keep their order. Found and fixed by GPT-6.1 Sol.
        switchInputMicrophones.onRouteChange = { [weak self] in
            self?.repetitions.cancelPending(command: PhraseSlot.switchInputPhrase.rawValue)
        }
        listener.onConfigurationChange = { [weak self] in self?.restartMicrophone(settle: true) }
        listener.onStall = { [weak self] observed in self?.restartMicrophone(settle: true, stalledAt: observed) }
        dock.onChange = { [weak self] in
            guard let self else { return }
            self.updateListeningDelay = nil
            self.objectWillChange.send()
            if !self.dock.eligible { self.notificationReplies.didUndock() }
            if self.automaticListening {
                self.dockDelay.invalidateStartup()
                self.applyAutomaticListening()
            }
            self.retrySpeechAfterEnvironmentChange()
        }
        dock.onWake = { [weak self] in
            guard let self else { return }
            if self.automaticListening && self.listeningRule.condition == .script { self.applyAutomaticListening() }
            self.retrySpeechAfterEnvironmentChange()
        }
        speechModels.onEvent = { name, numbers, info in Diagnostics.shared.record(name, numbers: numbers, info: info) }
        speechModels.onAvailabilityChanged = { [weak self] model in
            guard let self, self.speechModel == model else { return }
            self.applyRunningSpeechModel(immediately: false)
        }
        speechModels.onInstalled = { [weak self] in self?.speechModelInstalled($0) }
        speechModelSwitchObservations = [
            objectWillChange.sink { [weak self] _ in
                self?.schedulePendingSpeechModelSwitch(); self?.schedulePermissionRecovery(); self?.scheduleInputNoiseReduction()
            },
            notificationReplies.objectWillChange.sink { [weak self] _ in
                self?.schedulePendingSpeechModelSwitch(); self?.schedulePermissionRecovery(); self?.scheduleInputNoiseReduction()
            }
        ]
        if speechModel != runningSpeechModel {
            // Typically an older full bundle replaced by a default-only update. Nothing is downloaded.
            Diagnostics.shared.record("speech.model.saved_unavailable", info: ["saved": speechModel.rawValue, "running": runningSpeechModel.rawValue])
        }
        listener.model = runningSpeechModel
        listener.inputNoiseReductionEnabled = inputNoiseReductionEnabled
        updateComputeLabel()
        appCommandDetector.usesEditableShortForms = UserDefaults.standard.bool(forKey: PhraseList.editableShortFormsKey)
        updatePhrases()
        if enableSpotifyControl {
            self.voice.onNewCall = { [weak self] context in
                guard let self, !self.quitting, let pid = context.requestedPID, let sent = context.sentAt else { return }
                self.postLaunchID = context.id
                self.startupCommand = nil
                self.startupCommandGeneration = context.reusedThread == nil ? self.customGeneration : nil
                self.startupCommandStatus = ""
                self.lastStartupCommandRun = nil
                self.newVoiceHandoff = nil
                self.voiceChatCreation.cancel()
                if let thread = context.reusedThread {
                    self.reusedStartup = (context.id, thread, pid, sent, context.dispatchInput)
                } else {
                    self.reusedStartup = nil
                    self.voiceChatCreation.arm(sent: sent, pid: pid)
                    self.voiceChatCreationInput = context.dispatchInput
                }
                self.modelBarLaunch.cancel()
                // Leave reused conversations alone. The new thread must also pass
                // VoiceChatCreationTracker before it can receive configured defaults.
                if context.reusedThread == nil,
                   self.voiceStartupActions.applyDefaults || !self.voiceStartupActions.commandID.isEmpty,
                   let input = context.dispatchInput {
                    self.modelBarLaunch.arm(sent: sent, pid: pid, input: input)
                    Diagnostics.shared.record(self.voiceStartupActions.applyDefaults ? "voice.model_bar.armed" : "voice.startup_command.armed", numbers: ["sent_wall": sent.timeIntervalSince1970],
                                              info: ["pid": String(pid)])
                }
                self.modelBarLaunchExpiry?.cancel()
                self.modelBarLaunchExpiry = Task { [weak self] in
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    guard let self, !self.quitting, self.postLaunchID == context.id else { return }
                    self.voiceChatCreation.cancel(); self.voiceChatCreationInput = nil
                    self.startupCommand = nil
                    if let pending = self.reusedStartup {
                        self.startupSpeechFile.cancel(id: pending.id); self.reusedStartup = nil
                    }
                    if self.modelBarLaunch.pending != nil {
                        let gate = self.modelBarLaunch.readiness.rawValue
                        self.modelBarLaunch.cancel()
                        self.lastEvent = CodexChatSpeed.Result(status: "unconfirmed", thread: nil, speed: nil, model: nil).message
                        Diagnostics.shared.record("voice.model_bar.after_launch", info: ["outcome": "identity-unconfirmed", "gate": gate])
                    }
                    self.postLaunchID = nil
                }
                if self.modelBarLaunch.pending != nil {
                    self.lastEvent = CodexChatSpeed.Result(status: "unconfirmed", thread: nil, speed: nil, model: nil).message
                }
                self.applyPendingModelBarSpeed()
            }
            Task { await CodexVoiceSpeed.shared.recoverOnLaunch() }
            voiceCalls.onSessionStarted = { [weak self] date in
                Task {
                    do { try await CodexVoiceSpeed.shared.observedSessionStart(date, executable: CodexVoiceSpeed.executable()) }
                    catch { Diagnostics.shared.failure("voice.defaults.restore_failed", error) }
                    self?.applyPendingModelBarSpeed()
                }
            }
            voiceCalls.onChange = { [weak self] state in
                guard let self, !self.quitting else { return }
                if state.presence == .active, self.desktopStatusRequiresInactiveVoice {
                    self.desktopCommandStatus = nil
                }
                self.observeReceiptCall(state.presence, call: state.callIdentifier)
                self.spotifyVolume.observe(state)
                self.voiceClarity.observe(state)
                let previousCall = self.videoReplyGate.callIdentifier
                self.videoReplyGate.observe(state)
                let uncertain = state.presence != .inactive && self.videoReplyGate.callIdentifier == nil
                if previousCall != self.videoReplyGate.callIdentifier || uncertain != self.videoCallUncertain {
                    self.videoCallUncertain = uncertain
                    self.updateVideoSpeech()
                }
                self.voicePeerPriority.observe(state)
                self.voiceStatusRefresh.observe(state.presence, at: state.observedAt)
                self.scheduleObservedVoiceEnd()
                self.applyPendingModelBarSpeed()
                if self.endFeedback.observe(state.presence, callIdentifier: state.callIdentifier) {
                    self.feedback.play(PhraseSlot.sleepPhrase.cue)
                }
            }
            voiceCalls.onMetadataChanged = { [weak self] in self?.applyPendingModelBarSpeed() }
            spotifyVolume.setEnabled(lowerSpotifyDuringChat)
            spotifyVolume.startVideoMusicObservation(enabled: restoreVideoMusicState) { [weak self] completion in
                self?.videoBridge.probeMusicBridge(completion)
            }
            voiceClarity.start()
            if voicePeerPriority.enabled { voicePeerMailbox.start() }
            updateVoiceCallMonitoring()
        }
    }

    private func updateVoiceCallMonitoring() {
        // R10: soundEffects and lowerSpotifyDuringChat edits reach here through didSet; a
        // fixture-armed model never starts the workspace/AX/file observers. — Claude Opus 5.5
        if commandFixtureRefusesObserver("voiceCallMonitoring") { return }
        // Receipt ownership needs the same native call identity even with feedback and ducking off.
        if !quitting { voiceCalls.start() }
    }
    // Spoken or button video control. Sent once; Agent Flow Bridge picks the browser video and
    // answers with the outcome. Nothing here changes Voice, the microphone or the busy state.
    func requestVideo(_ requested: VideoCommand, seconds spokenSeconds: Int? = nil, receipt: UUID? = nil,
                      shouldSend: @escaping @MainActor () -> Bool = { true },
                      completion: (@MainActor (VideoCommandOutcome) -> Void)? = nil) {
        guard !quitting else { completion?(.rejected); return }
        videoCommandRevision += 1
        let revision = videoCommandRevision
        spotifyVolume.videoMusicGate.invalidate()
        let musicTicket = spotifyVolume.videoMusicGate.ticket()
        let seconds = spokenSeconds ?? rewindVideoSeconds
        let command = requested.resolved(rewindSeconds: seconds)
        let firstStep = receipt.map { repetitions.isFirst($0) } ?? true
        Diagnostics.shared.record("video.command.requested", info: ["action": command.rawValue,
            "bridge": videoBridge.availability.isAvailable ? "available" : "unavailable"])
        videoBridge.sendIfAvailable(command, seconds: seconds, shouldSend: { [weak self] in
            guard let self, !self.quitting, shouldSend() else { return false }
            guard let receipt, self.repetitions.root(for: receipt) != nil else { return true }
            return self.repetitions.shouldRun(receipt)
        }, preserveMusicState: { [weak self] in self?.restoreVideoMusicState == true }, musicContext: { [weak self] context, issuedAt, bridge in
            guard let self, !self.quitting, self.restoreVideoMusicState, requested == .play else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.quitting, self.restoreVideoMusicState else { return }
                let outcome = await self.spotifyVolume.restoreVideoMusic(context, issuedAt: issuedAt, ticket: musicTicket, bridge: bridge)
                Diagnostics.shared.record("video.music_resume.result", info: ["outcome": outcome.rawValue])
                guard !self.quitting, self.restoreVideoMusicState, revision == self.videoCommandRevision,
                      context.policy == .pauseCurrentMusic else { return }
                let detail: String
                switch outcome {
                case .paused: detail = "Spotify paused"
                case .unconfirmed: detail = "Spotify pause unconfirmed"
                case .unchanged, .stale: detail = "Spotify unchanged"
                }
                self.videoCommandStatus = VideoCommand.play.successMessage + " · " + detail
                if let receipt, self.latestCommandID == (self.repetitions.root(for: receipt) ?? receipt) {
                    self.lastCommandDetail = detail
                }
            }
        }) { [weak self] outcome in
            defer { completion?(outcome) }
            let phase: SpokenCommandJournal.Phase
            switch outcome {
            case _ where outcome.confirms(command): phase = .confirmed
            case .rejected, .unavailable: phase = .failedBeforeDispatch
            default: phase = .unknown
            }
            self?.finishCommand(receipt, phase, message: outcome.summary(for: command))
            Diagnostics.shared.record("video.command.result", info: ["action": command.rawValue, "outcome": outcome.diagnostic])
            guard let self, !self.quitting else { return }
            self.lastEvent = outcome.summary(for: command)
            self.videoCommandStatus = outcome.summary(for: command)
            if (command == .play || command == .pause) && outcome.confirms(command) {
                self.videoSpeech.manualControl()
            }
            if requested.slot.isRewind {
                guard case .rewound(let moved) = outcome else { return }
                self.showRewind(RewindPulse.message(for: moved))
                // Preserve the sound selected for the phrase, even when the generic
                // command resolved to the five- or ten-second bridge action.
                if firstStep { self.feedback.play(requested.slot.cue) }
            } else if receipt == nil, outcome.confirms(command) {
                self.feedback.play(requested.slot.cue)
            }
        }
    }
    func refreshVideoBridge() { if !quitting { videoBridge.refresh() } }
    // OI-178/OI-186 (Chrome Zoom, Ethan's contract of 8 December 2026). One spoken zoom
    // occurrence: unnumbered, “N times”, “Zoom in/out N [percent]”, or (startZoom's other
    // caller) absolute “Set zoom N”. The root covers the trigger words only; the amount after them
    // is this owner's argument (the scheduler's count rule leaves a valid amount alone), read here
    // and again at every revision, so a corrected amount re-targets the same root. — Claude Opus 5.5
    private func requestZoom(_ direction: ZoomDirection, range: Range<Int>, pid: pid_t?) {
        guard !quitting else { return }
        let words = range
        let request: ZoomRequest
        switch repetitions.zoomSpoken(after: range.upperBound) {
        case .percent(let value):
            request = .percent(direction, value)
        case .times(let count): request = .steps(direction, count)
        // .invalid: the scheduler's own count check refuses this root at admission.
        case .bare, .invalid: request = .steps(direction, 1)
        }
        startZoom(request, slot: direction.slot, range: words, pid: pid)
    }

    private func startZoom(_ request: ZoomRequest, slot: PhraseSlot, range: Range<Int>, pid: pid_t?,
                           measuredFinalizationWait: Double = 0, trigger: Range<Int>? = nil, onReserved: @escaping (UUID) -> Void = { _ in }) {
        let zoom = SpokenZoom(request: request, pid: pid, slot: slot, trigger: trigger)
        guard let step = reserveSpeech(slot.rawValue, target: request.receiptTarget, range: range,
            measuredFinalizationWait: measuredFinalizationWait, serialGroup: "desktop.zoom", repeatCounts: zoom.repeats, startsAtOwner: true,
            // A chained percentage must inspect AFTER its predecessor settles. Independent
            // one-shot roots otherwise read the same old factor and race each other. Reuse the
            // scheduler's existing owner group; do not delay unrelated commands or extend expiry.
            // Found and fixed by GPT-6.1 Sol.
            onReserved: { [weak self] root in self?.rememberZoom(zoom, root: root); onReserved(root) },
            repeatAction: { [weak self] id in self?.runZoom(zoom, step: id) }) else { return }
        runZoom(zoom, step: step)
    }

    private func rememberZoom(_ zoom: SpokenZoom, root: UUID) {
#if DEBUG
        // A constructor-selected sink settles its own count steps without entering this real
        // browser/native owner. Do not attach an undecided route that would consume its revisions.
        // Real Zoom-owner fixtures below keep their real route. Found and fixed by GPT-6.1 Sol.
        if commandFixtureDispatch != nil && commandFixtureUsesSink(for: zoom.slot.rawValue) { return }
#endif
        // Bounded by the scheduler's own record lifetime: a retired root can't revise.
        zoomOccurrences = zoomOccurrences.filter { repetitions.contains($0.key) }
        zoomOccurrences[root] = zoom
    }

    // One run (step) of a zoom root. The route is chosen once, at the first run, and every
    // later step or revision of the same occurrence keeps it:
    //   Chrome front app → inspect through Agent Flow Bridge → `chrome(chain)`: exact factor
    //     arithmetic and a bound API set, never key presses. If the Bridge is unavailable before
    //     any write, an unnumbered step or count falls back to `native`; an exact amount refuses.
    //   Any other app → `native` shortcut steps, or `refused` for an exact amount (no supported
    //     readback; see the target matrix in DesktopCommands.zoomExactUnsupported).
    // Like history navigation, every step belongs to the app that heard the original command:
    // never refocus it or redirect later steps. — GPT-6.2 Astra; Claude Opus 5.5
    private func runZoom(_ zoom: SpokenZoom, step: UUID) {
        guard !quitting else { finishCommand(step, .superseded); return }
        guard let pid = zoom.pid, pid > 0 else { finishCommand(step, .superseded); return }
        switch zoom.route {
        case .undecided:
            if let proof = chromeTabZoom.proof(for: pid) {
                zoom.route = .inspecting
                chromeTabZoom.inspect(proof) { [weak self] result in self?.inspectedZoom(zoom, step: step, result) }
            } else if zoom.request.needsExactZoom {
                zoom.route = .refused
                let result = desktopCommands.zoomExactUnsupported(zoom.request, pid: pid)
                endZoom(zoom, step: step, message: result.message, diagnostic: result.diagnostic)
            } else {
                zoom.route = .native
                nativeZoom(zoom, step: step)
            }
        case .inspecting:
            // Unreachable: the scheduler runs one step of a root at a time.
            finishCommand(step, .superseded)
        case .chrome(let chain):
            setChromeZoom(zoom, chain: chain, step: step)
        case .native:
            nativeZoom(zoom, step: step)
        case .refused:
            finishCommand(step, .failedBeforeDispatch)
        }
    }

    private func inspectedZoom(_ zoom: SpokenZoom, step: UUID, _ result: ChromeTabZoom.InspectResult) {
        // A stop, End or capture-age expiry while asking stays the scheduler's decision.
        guard !quitting, repetitions.shouldRun(step) else { zoom.route = .refused; finishCommand(step, .superseded); return }
        switch result {
        case .ready(let chain):
            zoom.route = .chrome(chain)
            Diagnostics.shared.record("desktop.zoom.chrome.inspected", numbers: ["percent": chain.originalFactor * 100],
                                      info: ["scope": chain.scope])
            setChromeZoom(zoom, chain: chain, step: step)
        case .unavailable(let reason):
            Diagnostics.shared.record("desktop.zoom.chrome.unavailable", info: ["reason": reason])
            if zoom.request.needsExactZoom {
                zoom.route = .refused
                endZoom(zoom, step: step, message: ChromeZoomWording.unavailable(zoom.request), diagnostic: "chrome-unavailable")
            } else {
                // Nothing was written: the normal shortcut still works without the Bridge. A count
                // heard while asking is applied with the existing native rules first.
                zoom.route = .native
                if let root = repetitions.root(for: step) { repetitions.recountNative(root) }
                nativeZoom(zoom, step: step)
            }
        }
    }

    // One shortcut pair to the frontmost app. Reports dispatch, not whether the app zoomed.
    private func nativeZoom(_ zoom: SpokenZoom, step: UUID) {
        guard transferSpeech(step) else { return }
        guard case .steps(let direction, _) = zoom.request else { finishCommand(step, .failedBeforeDispatch); return }
        let result = desktopCommands.zoom(direction, expectedPID: zoom.pid)
        finishCommand(step, result.diagnostic == "sent" ? .submitted : .failedBeforeDispatch, detail: result.message)
        Diagnostics.shared.record("desktop.zoom", info: ["direction": direction.rawValue, "outcome": result.diagnostic])
        if let message = result.message { desktopCommandStatus = message }
    }

    // Sets the occurrence's current request, computed from the factor it first inspected, with the
    // chain's one-use binding (the original or a confirmed successor). Never a retry: a missing or
    // uncertain reply ends the chain, and later revisions report rather than guess. — Claude Opus 5.5
    private func setChromeZoom(_ zoom: SpokenZoom, chain: TabZoomChain, step: UUID) {
        switch ChromeZoomMath.target(zoom.request, original: chain.originalFactor, default: chain.defaultFactor) {
        case .defaultUnavailable:
            // Inspection wrote nothing. Chrome itself can still perform its normal step without
            // H Chat inventing a default factor; a later percentage cannot replay that native step.
            zoom.route = .native
            if let root = repetitions.root(for: step) { repetitions.recountNative(root) }
            nativeZoom(zoom, step: step)
        case .atLimit(let direction):
            guard transferSpeech(step) else { return }
            let message = ChromeZoomWording.atLimit(direction)
            finishCommand(step, .confirmed, detail: message, hasDispatched: false)
            desktopCommandStatus = message
        case .outOfRange(let percent):
            endZoom(zoom, step: step, message: ChromeZoomWording.outOfRange(percent), diagnostic: "chrome-out-of-range")
        case .factor(let factor):
            // A later step of “N times”, or a revision that lands on the factor already confirmed:
            // the result is already true, so nothing is sent.
            if zoom.confirmedOnce, ChromeZoomMath.equal(factor, chain.lastConfirmedFactor) {
                guard transferSpeech(step) else { return }
                finishCommand(step, .confirmed, detail: ChromeZoomWording.confirmed(chain.lastConfirmedFactor, changed: zoom.effects > 0),
                              hasDispatched: false)
                return
            }
            guard repetitions.shouldRun(step), commandAvailability.isEnabled(zoom.slot) else { finishCommand(step, .superseded); return }
            let prior = chain.lastConfirmedFactor, key = ZoomTrack(chain), occurrence = repetitions.root(for: step)
            chromeTabZoom.set(chain, factor: factor, willAttempt: { [weak self] in self?.transferSpeech(step) == true }) { [weak self] result in
                guard let self else { return }
                let phase: SpokenCommandJournal.Phase
                let message: String
                let outcome: String
                switch result {
                case .confirmed(let actual, let changed):
                    zoom.confirmedOnce = true
                    if changed {
                        zoom.effects += 1
                        self.zoomHistory.record(key, from: prior, to: actual, occurrence: occurrence)
                    }
                    phase = .confirmed; message = ChromeZoomWording.confirmed(actual, changed: changed); outcome = changed ? "confirmed" : "unchanged"
                    self.finishCommand(step, phase, detail: message, hasDispatched: changed)
                case .refused(let reason):
                    // Nothing was attempted by this request. After an earlier confirmed change the
                    // occurrence's overall result is not what was finally asked: unknown.
                    phase = zoom.effects > 0 ? .unknown : .failedBeforeDispatch
                    message = zoom.effects > 0 ? ChromeZoomWording.revisionRefused : ChromeZoomWording.refused
                    outcome = "refused-" + reason
                    self.finishCommand(step, phase, detail: message)
                case .uncertain(let reason):
                    phase = .unknown; message = ChromeZoomWording.uncertain; outcome = "uncertain-" + reason
                    self.finishCommand(step, phase, detail: message)
                }
                self.desktopCommandStatus = message
                Diagnostics.shared.record("desktop.zoom.chrome", numbers: ["percent": factor * 100],
                                          info: ["outcome": outcome, "form": zoom.request.diagnostic])
            }
        }
    }

    private func endZoom(_ zoom: SpokenZoom, step: UUID, message: String?, diagnostic: String) {
        let root = repetitions.root(for: step)
        finishCommand(step, zoom.effects > 0 ? .unknown : .failedBeforeDispatch, detail: message)
        if zoom.effects == 0, let root {
            // The parser supplied the exact trigger. A refused absolute value stays neutral;
            // only its command words turn orange. Receipt/claim ranges are unchanged. — GPT-6.1 Sol
            if let trigger = zoom.trigger { bindCommandMark(root, to: trigger) }
            let reason: CommandSkipReason = diagnostic == "chrome-out-of-range" ? .invalidZoom
                : diagnostic == "chrome-unavailable" ? .zoomContextUnavailable : .unsupportedZoom
            publishCommandSkip(root, reason: reason)
        }
        Diagnostics.shared.record("desktop.zoom.refused", info: ["outcome": diagnostic, "form": zoom.request.diagnostic])
        if let message { desktopCommandStatus = message }
    }

    // Absolute “Set zoom N” (setZoomPhrase): its value detector supplies the first value through
    // startZoom(.absolute(N), slot: .setZoomPhrase, …) and every revision through this. An
    // absolute value is idempotent, so the existing value-revision path (reviseValue) re-runs the
    // same root with the new percentage, set through the confirmed successor. A route without
    // exact zoom (native, refused) never turns a revised value into another effect. Returns false
    // when the revision was refused (the receipt is then invalidated, as other value owners do).
    // — Claude Opus 5.5
    @discardableResult func reviseAbsoluteZoom(root: UUID, value: Int?, range: Range<Int>, trigger: Range<Int>?, finishingUtterance: Bool) -> Bool {
        guard let zoom = zoomOccurrences[root], case .absolute(let current) = zoom.request else { return false }
        guard let value, value > 0 else { repetitions.invalidateValue(root); return false }
        zoom.trigger = trigger
        switch zoom.route {
        case .native, .refused:
            repetitions.invalidateValue(root); return false
        case .undecided, .inspecting, .chrome:
            let request = ZoomRequest.absolute(value)
            return repetitions.reviseValue(root, range: range, reapply: value != current, finishingUtterance: finishingUtterance) {
                guard receipts.retarget(root, to: request.receiptTarget, revisingValue: true) else { return false }
                zoom.request = request
                repetitionDetails[root] = nil
                return true
            }
        }
    }
    // Starts one absolute “Set zoom N” occurrence (called by the setZoomPhrase value detector).
    func requestAbsoluteZoom(_ value: Int, range: Range<Int>, trigger: Range<Int>?, measuredFinalizationWait: Double, onReserved: @escaping (UUID) -> Void) {
        guard !quitting else { return }
        startZoom(.absolute(value), slot: .setZoomPhrase, range: range, pid: desktopCommands.zoomTarget,
                  measuredFinalizationWait: measuredFinalizationWait, trigger: trigger, onReserved: onReserved)
    }

    // RepeatedCommands.argumentOwner: a streaming revision of a Zoom in/out root's words.
    private func reviseZoom(_ root: UUID, _ spoken: ZoomSpoken) -> RepeatedCommands.ArgumentRevision {
        guard let zoom = zoomOccurrences[root] else { return .declined }
        let direction: ZoomDirection
        switch zoom.request {
        case .steps(let value, _), .percent(let value, _): direction = value
        case .absolute: return .declined
        }
        let request: ZoomRequest?
        switch spoken {
        case .bare: request = .steps(direction, 1)
        case .times(let count): request = .steps(direction, zoom.repeats ? count : 1)
        case .percent(let value): request = .percent(direction, value)
        case .invalid: request = nil
        }
        switch zoom.route {
        case .native, .refused:
            if let request, !request.needsExactZoom { return .declined } // Existing native counts.
            if case .native = zoom.route, let request {
                // Formerly the status kept “Sent zoom out to …” although the heard amount was never
                // sent. Say what was and wasn't done. — Claude Opus 5.5
                let message = desktopCommands.zoomExactUnsupported(request, pid: zoom.pid, afterStep: true).message
                repetitionDetails[root] = (nil, message)
                if let message { desktopCommandStatus = message }
            }
            return .stop
        case .undecided, .inspecting:
            // The first run reads the latest request when the Bridge answers; nothing to re-run.
            guard let request else { return .stop }
            zoom.request = request
            return .unchanged
        case .chrome:
            guard let request else { return .stop }
            guard request != zoom.request else { return .unchanged }
            zoom.request = request
            _ = receipts.retarget(root, to: request.receiptTarget, revisingValue: true)
            repetitionDetails[root] = nil
            return .retarget
        }
    }
    private func requestSpeakerOutput(_ output: String, range: Range<Int>, receipt: UUID? = nil) {
        guard !quitting else { finishCommand(receipt, .superseded); return }
        guard let id = receipt ?? reserveSpeech("speakerOutput", target: output.lowercased(), range: range, startsAtOwner: true,
            repeatAction: { [weak self] id in self?.requestSpeakerOutput(output, range: range, receipt: id) }) else { return }
#if DEBUG
        let speakerOwner = commandFixtureIsolation != nil && commandFixtureExecution.ownsSpeakerOutput(HomeCommand.speakerOutput.id)
#else
        let speakerOwner = false
#endif
        if !speakerOwner, commandFixtureRefuses("speakerOutput") { finishCommand(id, .failedBeforeDispatch); return } // R10 effect edge.
        guard !switchingSpeakerOutput || speakerOutputTask != nil else {
            finishCommand(id, .failedBeforeDispatch, detail: "Another output command is still running.")
            return
        }
        // Freeze the saved action at admission; a later settings edit cannot turn
        // queued speech into a different script. — GPT-6.1 Sol
        let command = speakerOutputSettings.destinations.first { $0.output.trimmingCharacters(in: .whitespacesAndNewlines) == output }?.command
        // Review r3 (F4): an enabled command naming a relay this build can't use would be left out
        // of the plan below, so refuse before any status, Stop or route (same as output.switch).
        guard !speakerOutputSettings.hasUnresolvedModeProvider else {
            finishCommand(id, .failedBeforeDispatch, detail: SpeakerSwitchText.unsupportedRelay)
            return
        }
        // Headset mode departure (8 December 2026): the configured relay modes to leave are frozen
        // here too. See SpeakerModeDeparture. — Claude Opus 5.5
        let modes = speakerOutputSettings.modeEndpoints
        // An in-flight join is an attempt now. A waiting join starts only if it survives to
        // selection. A refused late join must not replace a different waiting destination.
        // The whole frozen plan (output, command, modes) must match to join (review r1).
        let joinsInFlight = speakerQueue.joinsSelection(output, command: command, modes: modes)
        if joinsInFlight, !transferSpeech(id) { return }
        for superseded in speakerQueue.enqueue(output, command: command, modes: modes, receipt: id) { finishCommand(superseded, .superseded) }
        // Its own live permission keeps counting for the steps still to come (review r2).
        if joinsInFlight, let permission = repetitions.dispatchPermission(for: id) { speakerAuthority?.join(id, permission) }
        guard speakerOutputTask == nil else { return }
        speakerOutputStatus = "Switching speakers…"
        switchingSpeakerOutput = true
        speakerOutputTask = Task {
            while let request = speakerQueue.active {
                // Exclude each expired or cancelled receipt from the common outcome. A matching
                // occurrence arriving during the await joins once above, without another select.
                // Found and fixed by GPT-6.2 Astra.
                let admitted = request.receipts.filter { id in
                    guard !quitting, !commandAvailability.disabledIDs.contains(HomeCommand.speakerOutput.id) else {
                        finishCommand(id, .superseded)
                        return false
                    }
                    return transferSpeech(id)
                }
                speakerQueue.beginSelection(participants: admitted)
                guard let participant = admitted.first else {
                    _ = speakerQueue.finished()
                    continue
                }
                let started = Diagnostics.now
                let first = participant.uuidString
                // Device names can be personal. The saved destination UUID identifies the output
                // across the request and completion without copying its name into diagnostics.
                let destination = speakerOutputSettings.destinations.first { $0.output.trimmingCharacters(in: .whitespacesAndNewlines) == request.output }?.id.uuidString ?? "unknown"
                Diagnostics.shared.record("speaker.output.requested", info: ["receipt": first, "destination": destination])
                // Review r2: hand the participants' EXISTING locked permissions to every launch,
                // not just their largest numeric deadline, so End or turning the command off during
                // the relay status read stops everything after it. See SpeakerDispatchAuthority.
                let authority = SpeakerDispatchAuthority(admitted.compactMap { id in repetitions.dispatchPermission(for: id).map { (id, $0) } })
                speakerAuthority = authority
                let outcome = await selectSpeakerOutputForOwner(request.output, command: request.command, modes: request.modes, authority: authority)
                speakerAuthority = nil
                // A participant that had expired or been cancelled before the first real effect
                // never carried it: report its own expiry/cancellation, never that later result.
                for receipt in speakerQueue.finished() {
                    let permission = repetitions.dispatchPermission(for: receipt)
                    let expired = permission.map { !$0.isCancelled && !$0.permits() } == true
                    // Only the authority's actual launch retires capture age; an already-selected
                    // success still confirms its live receipt. Found by GPT-6.2 Astra. Fixed by GPT-6.1 Sol.
                    if authority.owns(receipt) {
                        finishCommand(receipt, outcome.phase, detail: outcome.message,
                                      hasDispatched: authority.hasLaunched, skip: expired ? .admissionExpired : nil)
                    }
                    else {
                        // A contributor ageing out is not a newer destination replacing it.
                        // Preserve cancellation/supersession while reporting real expiry honestly.
                        finishCommand(receipt, expired ? .failedBeforeDispatch : .superseded,
                                      skip: expired ? .admissionExpired : nil)
                    }
                }
                Diagnostics.shared.record("speaker.output.completed", numbers: ["elapsed_ms": (Diagnostics.now - started) * 1000],
                                          info: ["verified": String(outcome.verified), "receipt": first, "destination": destination])
                if !quitting { speakerOutputStatus = outcome.message; lastEvent = outcome.message }
            }
            speakerOutputTask = nil
            switchingSpeakerOutput = false
        }
    }
    // The same queue reaches this final effect edge in production and owner fixtures. A fixture
    // must hold its validated typed capability; a missing mode/boundary is a counted refusal, never
    // native routing, a helper process or a configured script. The ordinary Release edge is unchanged.
    // — GPT-6.1 Sol
    private func selectSpeakerOutputForOwner(_ output: String, command: SpeakerDestinationCommand?, modes: [SpeakerModeEndpoint],
                                             authority: SpeakerDispatchAuthority, requireKnownOutput: Bool = false) async -> SpeakerSwitchOutcome {
#if DEBUG
        if commandFixtureDispatch != nil || commandFixtureIsolation != nil {
            guard let isolation = commandFixtureIsolation,
                  case .speakerOutputOwner(let select, let injected, let nativeRoute) = commandFixtureExecution else {
                if let isolation = commandFixtureIsolation { isolation.refusedEffects.append("speakerOutput.selector") }
                else { commandFixtureUnarmedEdges += 1 }
                return .failure("Fixture speaker selector refused.", beforeDispatch: true)
            }
            // The real Headset departure runs here with the injected relay port (review r2), so
            // fixtures exercise status/Stop, cancellation and the plan they carry. A missing port
            // is counted, never replaced by a real relayctl.
            let refused = SpeakerFixtureRefusals()
            let transport = injected ?? SpeakerModeTransport { _, _, _, _ in refused.count(); return .notExecutable }
            let departure = await Task.detached { SpeakerOutput.depart(output, command: command, leaving: modes, authority: authority, transport: transport) }.value
            if refused.value > 0 { isolation.refusedEffects.append("speakerOutput.modeTransport") }
            switch departure {
            case .done(let outcome): return outcome
            case .arrive(let arrival):
                if let nativeRoute {
                    // Review r3 (F2): production's own `arrive` and router, with fake devices. A
                    // saved destination command would run a real process, so it is refused here.
                    guard arrival.command?.isEnabled != true else {
                        isolation.refusedEffects.append("speakerOutput.command")
                        return .failure("Fixture speaker command refused.", beforeDispatch: true)
                    }
                    isolation.speakerOwnerNativeRoutes += 1
                    let routed = await Task.detached {
                        SpeakerOutput.arrive(output, command: nil, authority: authority) { nativeRoute.router.switchTo($0, gate: $1) }
                    }.value
                    guard let routed else { return arrival.ended(expired: authority.expired) }
                    return arrival.finish(routed)
                }
                // The injected selector stands in for the final write, so its gate is admitted
                // immediately before it and records the participants as it starts, exactly like
                // the production runner and router (review r2 follow-up). — Claude Opus 5.5
                guard let gate = authority.gate(effect: true), gate.admit() else { return arrival.ended(expired: authority.expired) }
                gate.started()
                isolation.speakerOwnerInvocations += 1
                let outcome = await select(output, arrival.command, gate.deadline)
                return arrival.finish(outcome)
            }
        }
#endif
        let handoff = speakerHandoff
        return await Task.detached {
            if requireKnownOutput, command?.isEnabled != true, !SpeakerOutput.available().contains(output) {
                return .failure("Unknown speaker output.", beforeDispatch: true)
            }
            return handoff.select(output, command: command, leaving: modes, authority: authority)
        }.value
    }
    // Agent actions and speech share the existing output transaction indicator;
    // a control script cannot race a spoken route change. — GPT-6.1 Sol
    // It also shares the speaker owner edge (and its DEBUG fixture port) with speech, so the
    // Headset departure and its launch checks are identical. Its permission is its own request
    // deadline. — Claude Opus 5.5
    func selectSpeakerOutputFromControl(_ output: String, dispatchBefore: Double) async -> SpeakerSwitchOutcome {
        guard !quitting, !switchingSpeakerOutput else { return .failure("Another output command is still running.", beforeDispatch: true) }
        // Review r3 (F4): only this narrow provider check, not the whole settings issue, so an
        // unrelated spelling conflict still leaves typed selection working. — Claude Opus 5.5
        guard !speakerOutputSettings.hasUnresolvedModeProvider else { return .failure(SpeakerSwitchText.unsupportedRelay, beforeDispatch: true) }
        let command = speakerOutputSettings.destinations.first { $0.output.trimmingCharacters(in: .whitespacesAndNewlines) == output }?.command
        let modes = speakerOutputSettings.modeEndpoints // Same Headset departure as speech. — Claude Opus 5.5
        switchingSpeakerOutput = true
        defer { switchingSpeakerOutput = false }
        return await selectSpeakerOutputForOwner(output, command: command, modes: modes,
                                                 authority: SpeakerDispatchAuthority(deadline: dispatchBefore), requireKnownOutput: true)
    }
    // Speech, repeats and the ordinary control API share the same pointer-event owner.
    // Yield our own Home after phrase feedback and before the unchanged Mouse HID pair.
    // A submitted pair still does not prove receiving-app history changed. — GPT-6.1 Sol
    lazy var historyNavigation: HistoryNavigation = {
        HistoryNavigation(prepareTarget: { [weak self] pid in
            self?.desktopCommands.revealActiveApp(expectedPID: pid) ?? false
        }, codexShortcut: { direction, pid, valid in
            guard let app = VoiceBridge.currentApplication(), app.processIdentifier == pid else { return nil }
            let launched = app.launchDate
            return withoutActuallyEscaping(valid) { currentPermission in
                do {
                    try VoiceBridge.post(command: direction == .back ? "previousThread" : "nextThread", pid: pid, beforePost: {
                        guard currentPermission(), let current = VoiceBridge.currentApplication(), current.processIdentifier == pid,
                              current.launchDate == launched, NSWorkspace.shared.frontmostApplication?.processIdentifier == pid else { throw CancellationError() }
                    })
                    return true
                } catch { return false }
            }
        })
    }()
    func sendHistory(_ direction: HistoryNavigation.Direction, expectedPID: pid_t, valid: () -> Bool = { true }) -> Bool {
        guard !quitting else { return false }
        return historyNavigation.perform(direction, expectedPID: expectedPID, valid: { !self.quitting && valid() })
    }
    private func requestHistory(_ direction: HistoryNavigation.Direction, range: Range<Int>, pid: pid_t?, receipt: UUID? = nil) {
        guard !quitting else { finishCommand(receipt, .superseded); return }
        guard let id = receipt ?? reserveSpeech(direction.slot.rawValue, range: range, startsAtOwner: true,
            repeatAction: { [weak self] id in self?.requestHistory(direction, range: range, pid: pid, receipt: id) }) else { return }
        guard let pid, pid > 0 else { finishCommand(id, .failedBeforeDispatch, skip: .noTarget); return }
        guard transferSpeech(id) else { return }
        let sent = sendHistory(direction, expectedPID: pid, valid: {
            self.repetitions.dispatchDeadline(for: id).map { Diagnostics.now <= $0 } != false
        })
        finishCommand(id, sent ? .submitted : .failedBeforeDispatch,
            detail: sent ? direction.slot.settingsTitle + " sent to the active app." : "Couldn’t send navigation to the same active app.")
    }
    // Nil for injected desktops unless a test supplies simulated playback.
    var musicPlaybackRead: (@MainActor (_ includeTrack: Bool) async -> MusicPlayback?)?
    func sendNextTrack() -> HControlOutcome {
        musicObservation?.cancel()
        spotifyVolume.videoMusicGate.invalidate()
        let result = desktopCommands.toggleCurrentMedia(nextTrack: true)
        return .init(result.diagnostic == "sent" ? .sent : .unavailable, message: result.message)
    }
    private func requestMusic(_ slot: PhraseSlot, range: Range<Int>? = nil, receipt: UUID? = nil) {
        guard !quitting else { finishCommand(receipt, .superseded); return }
        guard let id = receipt ?? reserveSpeech(slot.rawValue, range: range ?? (slot == .nextTrackPhrase ? nextTrackDetector.acceptedRange : musicPhraseDetector.acceptedRange),
            repeatAction: { [weak self] id in self?.requestMusic(slot, receipt: id) }) else { return }
        dispatchMusic(slot, id: id)
    }
    // The short pre-send reads must not reverse a spoken chain. Post-send checks
    // are independent: a skip in progress never holds up a later command.
    private var musicDispatch: Task<Void, Never>?
    private var musicGeneration: UInt64 = 0
    private var musicObservation: Task<Void, Never>?

    private func dispatchMusic(_ slot: PhraseSlot, id: UUID) {
        if let read = musicPlaybackRead, slot != .pauseMusicPhrase || musicDispatch != nil {
            let previous = musicDispatch
            musicGeneration &+= 1
            let generation = musicGeneration
            musicDispatch = Task { @MainActor [weak self] in
                await previous?.value
                guard let self else { return }
                defer { if generation == self.musicGeneration { self.musicDispatch = nil } }
                guard self.musicCanRun(id) else { return }
                let before = slot == .pauseMusicPhrase ? nil : await read(slot == .nextTrackPhrase)
                guard self.musicCanRun(id) else { return }
                self.sendMusic(slot, id: id, before: before)
            }
        } else {
            sendMusic(slot, id: id, before: nil)
        }
    }

    private func musicCanRun(_ id: UUID) -> Bool {
        var expired = false
        guard !quitting, repetitions.shouldRun(id, onExpired: { expired = true }) else {
            finishCommand(id, expired ? .failedBeforeDispatch : .superseded, skip: expired ? .admissionExpired : nil)
            return false
        }
        return true
    }

    private func sendMusic(_ slot: PhraseSlot, id: UUID, before: MusicPlayback?) {
        musicObservation?.cancel()
        spotifyVolume.videoMusicGate.invalidate()
        // Ethan's "Play music" while already playing must not stop the track.
        if slot == .playMusicPhrase, before?.playing == true {
            finishCommand(id, .confirmed, detail: "Music is already playing.")
            Diagnostics.shared.record("media.play_pause", info: ["phrase_slot": slot.rawValue, "outcome": "already-playing"])
            return
        }
        let result = desktopCommands.toggleCurrentMedia(nextTrack: slot == .nextTrackPhrase)
        Diagnostics.shared.record("media.play_pause", info: ["phrase_slot": slot.rawValue, "outcome": result.diagnostic])
        if let message = result.message { lastEvent = message; desktopCommandStatus = message }
        guard result.diagnostic == "sent" else {
            finishCommand(id, .failedBeforeDispatch, detail: result.message)
            return
        }
        guard slot == .nextTrackPhrase, let before, before.playing, before.track != nil, let read = musicPlaybackRead else {
            finishCommand(id, .submitted, detail: result.message)
            return
        }
        musicObservation = Task { @MainActor [weak self] in
            let outcome = await before.verifyNext(read: read)
            guard let self else { return }
            Diagnostics.shared.record("media.next_track", info: ["outcome": outcome.rawValue])
            self.finishCommand(id, outcome == .advanced ? .confirmed : (outcome == .unverified ? .submitted : .unknown), detail: outcome.detail)
        }
    }
    // App commands run one after another in spoken order; each heard occurrence acts once.
    private func pollAppCommands(_ detector: inout AppCommandDetector,
                                 applyTiming: Bool = false,
                                 onDecision: ((AppCommandKind, String, AppCommandDetector.Evidence) -> Void)? = nil) -> [AppCommandCandidate] {
        detector.poll(switchPrefixes: patterns(for: .switchAppPhrase), openPrefixes: patterns(for: .openAppPhrase),
            reserved: patterns(for: .showVoicePhrase) + patterns(for: .showTranscriptionPhrase) + patterns(for: .switchInputPhrase)
                + activeSwitchInputCommands.map(\.pattern) + activeSpeakerCommands.map(\.pattern),
            reservedAppPrefixes: showChatPrefixes, reservedSwitchPrefixes: activeSpeakerPrefixes,
            nextCommandStart: { [self] in commandContext.sequence?.after($0) },
            immediateSwitchNames: desktopCommands.commandNames(spellings: appNameSpellings) { [weak self] in
                guard let self, !self.quitting, self.enabled, !self.notificationReplies.interceptsSpeech else { return }
                let hadChatPrefix = self.showChatDetector.protectsCommands
                self.appCommandDetector.recheckNames()
                self.updateCommandOwners()
                let releasedChat = !hadChatPrefix && self.showChatDetector.protectsCommands
                self.checkStandaloneWake(utteranceEnded: releasedChat && self.commandContext.finalized)
            },
            nameLookupPending: desktopCommands.nameLookupPending, onDecision: onDecision,
            timingControlsSettling: patterns(for: .openAppPhrase).contains(where: { timedCommandKeys.contains($0.endKey) }),
            allows: { [self] kind, range in !applyTiming || commandBoundaryAllows(HomeCommand.containing(kind.slot)?.id ?? kind.slot.rawValue, range: range) })
    }
    // Formerly checkAppCommands, which also started them. R9: the frame queue starts each candidate
    // at its own word position (checkStandaloneWake); the quitting check moved there. — Claude Opus 5.5
    private func pollAppCommandCandidates() -> [AppCommandCandidate] {
        return pollAppCommands(&appCommandDetector, applyTiming: true) { command, decision, evidence in
            // Counts and timing only, never words: separates a missed pause from discussion.
            var numbers = ["left_words": Double(evidence.leftWords), "name_words": Double(evidence.nameWords)]
            if let gap = evidence.gapBefore { numbers["gap_before_s"] = gap }
            if let elapsed = evidence.elapsed { numbers["pause_after_s"] = elapsed }
            Diagnostics.shared.record("desktop.app.evaluated", numbers: numbers,
                info: ["command": command.rawValue, "decision": decision, "timing": evidence.timing])
        }
    }
    private func performWindowSnap(_ match: NamedWindowSnap, id: UUID) {
        Task { @MainActor [weak self] in
            guard let self else { return }
            guard !quitting, commandAvailability.isEnabled(match.placement.slot), repetitions.shouldRun(id),
                  case .match(let current, _) = AppResolver.resolve(match.name, among: desktopCommands.snapCandidates,
                    allowFuzzy: false, spellings: appNameSpellings), current == match.app else {
                finishCommand(id, .failedBeforeDispatch, detail: "The named window is no longer available.", hasDispatched: false)
                return
            }
            guard transferSpeech(id) else { return }
            let result = await desktopCommands.snap(current, to: match.placement)
            Diagnostics.shared.record("desktop.snap", info: ["placement": match.placement.rawValue, "outcome": result.rawValue])
            let refused = result == .blocked || result == .unavailable || result == .noWindow || result == .invalid
            finishCommand(id, result == .ok ? .confirmed : (refused ? .failedBeforeDispatch : .unknown),
                detail: result.message, hasDispatched: !refused)
        }
    }
    private func performAppCommands(_ candidates: [AppCommandCandidate], receipt: UUID? = nil) {
        for candidate in candidates {
            let target = appNameSpellings.commandTarget(candidate.name)
            // Colour means heard: a completed app-name parse survives an unavailable action owner.
            // Found and fixed by GPT-6.1 Sol; CommandRegressionIntegrationTests checks the real glue.
            if receipt == nil { highlightAppName(candidate) }
            guard let id = receipt ?? reserveSpeech("app", target: target, range: candidate.wordRange,
                measuredFinalizationWait: candidate.measuredNameWait,
                revisionCheck: { [weak self] range in self?.appCommandDetector.permitsRepeat(in: range, original: candidate) == true },
                cue: .slot(candidate.kind.slot), startsAtOwner: true,
                repeatAction: { [weak self] id in
                    guard let self else { return }
                    let root = self.repetitions.root(for: id) ?? id
                    self.performAppCommands([self.repeatAppTargets[root] ?? candidate], receipt: id)
                }) else { continue }
            guard pendingAppCommands.count < 8 else { finishCommand(id, .superseded); continue }
            pendingAppCommands.append((candidate, id))
        }
        guard desktopTask == nil else { return }
        let token = desktopCommandGeneration
        desktopTask = Task { [weak self] in
            while !Task.isCancelled, let self, self.desktopCommandGeneration == token,
                  let (candidate, id) = self.pendingAppCommands.first {
                self.pendingAppCommands.removeFirst()
                // Keep name admission and the async lookup on one settings value. A new
                // exclusion revokes this old request before any native attempt. — GPT-6.1 Sol
                let spellings = self.appNameSpellings
                let prepared = await self.desktopCommands.repetitionCandidate(candidate, spellings: spellings)
                if prepared.name != candidate.name, let range = prepared.wordRange, self.repetitions.isFirst(id) {
                    guard self.repetitions.setArgumentRange(range, for: id),
                          let root = self.repetitions.root(for: id),
                          self.receipts.retarget(root, to: spellings.commandTarget(prepared.name)) else {
                        self.finishCommand(id, .failedBeforeDispatch); continue
                    }
                }
                if let root = self.repetitions.root(for: id) { self.repeatAppTargets[root] = prepared }
                let candidate = prepared
                guard self.repetitions.root(for: id) == nil || self.repetitions.shouldRun(id) else {
                    self.finishCommand(id, .superseded); continue
                }
                let dispatchedAt = Diagnostics.now
                // “Open” in conversation can reach resolution without identifying an app. The
                // cue and Running belong to a real resolved target only. An actual attempt counts
                // even if macOS refuses the launch. Never substitute an accepted-dispatch callback.
                // Found by Ethan. Fixed by GPT-6.2 Astra and GPT-6.1 Sol. — GPT-6.2 Astra
                var transferRefused = false
                let result = await self.desktopCommands.perform(candidate, spellings: spellings, valid: {
                    !self.quitting && self.desktopCommandGeneration == token && self.repetitions.shouldRun(id) &&
                        self.appNameSpellings == spellings
                }, willAttempt: { _ in
                    let allowed = self.transferSpeech(id)
                    transferRefused = !allowed
                    return allowed
                })
                if transferRefused { continue } // transferSpeech already closed this step.
                guard !Task.isCancelled, self.desktopCommandGeneration == token else { self.finishCommand(id, .unknown); return }
                let phase: SpokenCommandJournal.Phase
                switch result.diagnostic {
                case "frontmost": phase = .confirmed
                case "dispatched": phase = .submitted
                case "expired": phase = .superseded
                case "ignored", "not-resolved", "verify-failed": phase = .failedBeforeDispatch
                default: phase = .unknown
                }
                self.finishCommand(id, phase, detail: result.message)
                Diagnostics.shared.record("desktop.app", numbers: ["duration_ms": (Diagnostics.now - dispatchedAt) * 1000],
                    info: ["kind": candidate.kind.rawValue, "bare": String(candidate.bare), "outcome": result.diagnostic])
                if let message = result.message { self.desktopCommandStatus = message }
            }
            if self?.desktopCommandGeneration == token { self?.desktopTask = nil }
        }
    }
    private func cancelAppCommands() {
        for (_, id) in pendingAppCommands { finishCommand(id, .failedBeforeDispatch) }
        pendingAppCommands.removeAll()
        desktopCommandGeneration = UUID()
        desktopTask?.cancel()
        desktopTask = nil
    }
    func initializeListening() {
        refreshVideoBridge()
        guard !listeningInitialized else { return }
        // Screen enumeration can settle after model construction. Read it at
        // window startup before choosing the already-docked behavior.
        dock.refresh()
        dockDelay = DockListeningDelay(alreadyDockedAtStartup: automaticListening)
        listeningInitialized = true
        applyAutomaticListening()
    }
    private func applyAutomaticListening() {
        guard listeningInitialized else { return }
        invalidateConditionCheck()
        guard !quitting else { cancelAutomaticStart(reason: "quitting"); return }
        guard automaticListening, !manualListeningEnabled, !manualListeningOff else {
            ruleMatches = false
            let shouldListen = manualListeningEnabled
            cancelAutomaticStart(reason: "manual_listening")
            if shouldListen, !enabled, !busy, listeningTask == nil {
                listeningTask = Task { await turnOn() }
            } else if status == "Waiting to listen" || status == "Waiting for dock" { showListening() }
            return
        }
        if let matches = listeningRule.matches(displays: dock.activeDisplays, docked: dock.eligible) {
            applyListeningResult(matches)
            return
        }
        let token = conditionID
        listeningCheck = "Checking script…"
        // Preserve the original start deadline across rechecks. A timer may
        // never authorize capture on a stale result.
        conditionRunner.check(listeningRule, displays: dock.activeDisplays, external: dock.externalDisplays,
                              power: dock.onPower) { [weak self] result in
            Task { @MainActor [weak self] in
                guard let self, self.conditionID == token, !self.quitting, self.automaticListening,
                      !self.manualListeningEnabled, !self.manualListeningOff else { return }
                switch result {
                case .matching: self.listeningCheck = "The script says to listen."
                case .unmatched: self.listeningCheck = "The script says to stop."
                case .timeout: self.listeningCheck = "The script took longer than 3 seconds. Listening is off."
                case .failed: self.listeningCheck = "Check the script path, permissions and exit code. Listening is off."
                }
                self.applyListeningResult(result == .matching)
            }
        }
    }
    private func applyListeningResult(_ eligible: Bool) {
        ruleMatches = eligible
        let shouldListen = policy.shouldListen(automatic: automaticListening, eligible: eligible,
                                               manualEnabled: manualListeningEnabled, manualOff: manualListeningOff)
        if !eligible {
            // Dock policy owns local capture only; it does not hang up a native conversation.
            Diagnostics.shared.record("dock.listening.stopped", info: ["onPower": String(dock.onPower), "externalDisplays": String(dock.externalDisplays)])
            if enabled || listeningTask != nil || status == "Starting" {
                stopLocal(preservingCall: true); busy = false
            } else { cancelAutomaticStart(reason: "condition") }
            guard !busy else { return }
            status = "Waiting to listen"
            switch listeningRule.condition {
            case .docked: detail = "Connect power and an external display, or turn listening on now."
            case .displays: detail = "Use two or more active displays, or turn listening on now."
            case .script: detail = listeningCheck
            }
        } else if shouldListen, !enabled, !busy {
            guard let remaining = dockDelay.remaining(shouldListen: true, now: Diagnostics.now, delay: TimeInterval(listeningRule.delay)) else { return }
            guard remaining > 0 else {
                guard listeningTask == nil else { return }
                Diagnostics.shared.record("dock.listening.starting")
                listeningTask = Task { await turnOn() }
                return
            }
            guard automaticStartTask == nil else { return }
            status = "Waiting to listen"
            detail = "Listening starts in \(Int(ceil(remaining))) seconds. Turn listening on to start now."
            Diagnostics.shared.record("dock.listening.scheduled", numbers: ["delay_seconds": remaining])
            automaticStartTask = Task { [weak self] in
                do { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
                catch { return }
                guard !Task.isCancelled, let self else { return }
                self.automaticStartTask = nil
                self.recheckListeningRule()
            }
        } else if !shouldListen {
            cancelAutomaticStart(reason: "paused")
        }
    }
    private func cancelAutomaticStart(reason: String) {
        if automaticStartTask != nil {
            Diagnostics.shared.record("dock.listening.cancelled", info: ["reason": reason])
        }
        automaticStartTask?.cancel(); automaticStartTask = nil
        dockDelay.cancel()
    }
    private func updateComputeLabel() {
        computeText = runningSpeechModel.neuralPlacementKnown ? "Local speech · Neural Engine + CPU" : "Apple local speech"
        computeDetail = runningSpeechModel.neuralPlacementKnown ? "Checking local model…" : "Apple manages processor placement. Neural Engine use isn't verified. App CPU and memory exclude Apple's speech service."
    }
    // Home's picker and agent control. A usable model commits and restarts listening
    // at once, as before. A missing one returns needsDownload; the caller asks the user
    // first, and the preference changes only once that download is verified.
    @discardableResult
    func requestSpeechModel(_ model: SpeechModel) -> SpeechModelSelection.Request {
        guard speechModels.status(model).unavailableReason == nil else { return .unchanged }
        var selection = speechSelection
        let outcome = selection.request(model, canRun: speechModels.canRun)
        guard outcome == .committed else { return outcome }
        localSpeechUpdate?.cancelForListeningStop()
        speechSelection = selection
        UserDefaults.standard.set(speechModel.rawValue, forKey: "speechModel")
        applyRunningSpeechModel(immediately: true)
        return outcome
    }
    // After an explicit Download. `select` records it as the requested model.
    func downloadSpeechModel(_ model: SpeechModel, select: Bool) {
        guard speechModels.needsDownload(model) else { return }
        localSpeechUpdate?.cancelForListeningStop()
        if select {
            var selection = speechSelection
            selection.awaitDownload(model)
            speechSelection = selection
        }
        speechModels.download(model)
    }
    func cancelSpeechModelDownload(_ model: SpeechModel) {
        speechModels.cancel(model)
        speechModels.dismissFailure(model)
        if pendingSpeechModel == model {
            var selection = speechSelection
            selection.cancelPending()
            speechSelection = selection
        }
    }
    // Downloaded models only; never the saved, requested or running one, or the bundled default.
    func removeSpeechModel(_ model: SpeechModel) throws {
        try speechModels.remove(model, protected: speechSelection.protects(model))
    }
    private func speechModelInstalled(_ model: SpeechModel) {
        var selection = speechSelection
        if selection.installed(model) {
            speechSelection = selection
            UserDefaults.standard.set(speechModel.rawValue, forKey: "speechModel")
            Diagnostics.shared.record("speech.model.selected_after_download", info: ["model": model.rawValue])
        }
        applyRunningSpeechModel(immediately: false)
    }
    // A finished download can arrive during a Voice start, the opening capture, a reply
    // or a speech check. Recognition keeps its current model until that finishes.
    private var speechModelSwitchAllowed: Bool {
        !busy && !checkingSpeech && !changingModel && !capturingStartupSpeech && !notificationReplies.hasOpenAttempt && !quitting
    }
    private func applyInputNoiseReduction() {
        guard InputNoiseReductionAvailability.isAvailable else { return }
        guard listener.inputNoiseReductionEnabled != inputNoiseReductionEnabled else {
            if inputNoiseReductionWaiting { inputNoiseReductionWaiting = false }
            return
        }
        guard speechModelSwitchAllowed, !runningCustomScript, !switchingSpeakerOutput,
              !repetitions.hasPendingWork, inputTask == nil, desktopTask == nil else {
            if !inputNoiseReductionWaiting { inputNoiseReductionWaiting = true }
            return
        }
        inputNoiseReductionWaiting = false
        listener.inputNoiseReductionEnabled = inputNoiseReductionEnabled
        // No capture/model restart. The existing context boundary discards any
        // in-flight result before differently processed samples are consumed.
        // — GPT-6.1 Sol
        Diagnostics.shared.record("speech.input_noise_reduction.requested", info: ["enabled": String(inputNoiseReductionEnabled)])
    }
    private func scheduleInputNoiseReduction() {
        guard inputNoiseReductionWaiting, inputNoiseReductionTask == nil else { return }
        inputNoiseReductionTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            self.inputNoiseReductionTask = nil
            self.applyInputNoiseReduction()
        }
    }
    private func applyRunningSpeechModel(immediately: Bool) {
        guard SpeechModelSelection.runnable(speechModel, speechModels.canRun) != runningSpeechModel else {
            speechModelSwitchTask?.cancel(); speechModelSwitchTask = nil; speechModelSwitchWaiting = false
            return
        }
        guard immediately || speechModelSwitchAllowed else {
            if !speechModelSwitchWaiting { speechModelSwitchWaiting = true }
            return
        }
        speechModelSwitchTask?.cancel(); speechModelSwitchTask = nil; speechModelSwitchWaiting = false
        var selection = speechSelection
        guard selection.resolveRunning(canRun: speechModels.canRun) else { return }
        speechSelection = selection
        Diagnostics.shared.record("speech.model.running", info: ["model": runningSpeechModel.rawValue])
        selectSpeechModel()
    }
    // A published completion wakes the pending switch. Yield only past the
    // publisher's will-change callback, so it reads the committed state;
    // there is no periodic check or added timed pause. Found and fixed by
    // GPT-6.1 Sol. — GPT-6.1 Sol
    private func schedulePendingSpeechModelSwitch() {
        guard speechModelSwitchWaiting, speechModelSwitchTask == nil else { return }
        speechModelSwitchTask = Task { @MainActor [weak self] in
            await Task.yield()
            guard !Task.isCancelled, let self else { return }
            self.speechModelSwitchTask = nil
            guard self.speechModelSwitchWaiting, self.speechModelSwitchAllowed else { return }
            self.applyRunningSpeechModel(immediately: true)
        }
    }
    private func selectSpeechModel() {
        phraseUpdateTask?.cancel()
        listener.model = runningSpeechModel
        updateComputeLabel()
        transcript = ""; endPhrase.reset(); error = nil
        if enabled, !checkingSpeech {
            speechRecovery = SpeechRecovery()
            changingModel = true
            detail = "Preparing local speech recognition."
            restartMicrophone()
        }
    }
    private func restartMicrophone(settle: Bool = false, stalledAt: Double? = nil) {
        guard enabled, !checkingSpeech, !quitting else { return }
        if commandFixtureRefusesCapture() { return }
        localSpeechUpdate?.cancelForListeningStop()
        inputTask?.cancel()
        let token = UUID(); inputGeneration = token
        inputTask = Task {
            defer { if inputGeneration == token { changingModel = false; inputTask = nil } }
            var settling = settle
            while !Task.isCancelled {
                do {
                    if settling { try await Task.sleep(nanoseconds: 350_000_000) }
                    try Task.checkCancellation()
                    guard inputGeneration == token, enabled, !quitting else { return }
                    if let stalledAt, listener.recovered(since: stalledAt) {
                        Diagnostics.shared.record("speech.restart.already_recovered")
                        return
                    }
                    if settling {
                        let delay = captureRestartThrottle.delay(at: Diagnostics.now)
                        if delay > 0 {
                            detectionRunning = false
                            detail = "Recovering after an audio delay…"
                            Diagnostics.shared.record("speech.capture.route_backoff", numbers: ["seconds": delay])
                            try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                            try Task.checkCancellation()
                            guard inputGeneration == token, enabled, !quitting else { return }
                        }
                        captureRestartThrottle.started(at: Diagnostics.now)
                    }
                    if let stalledAt, listener.recovered(since: stalledAt) {
                        Diagnostics.shared.record("speech.restart.already_recovered")
                        return
                    }
                    listener.stop(); detectionRunning = false; error = nil
                    try await startCapture()
                    guard inputGeneration == token, enabled else { return }
                    transcript = ""; endPhrase.reset()
                    detectionRunning = true
                    status = "Listening"
                    detail = voice.connected ? (microphone == nil ? "Chat is open. Check the microphone in Codex." : "Say \(spokenEndPhrase) to end chat.") : "Say \(spokenWakePhrase) to start chat."
                    Diagnostics.shared.record("speech.restart.ready")
                    return
                } catch {
                    guard inputGeneration == token, enabled, !(error is CancellationError) else { return }
                    Diagnostics.shared.failure("speech.restart.failed", error)
                    self.error = error.localizedDescription; detectionRunning = false
                    status = "Needs attention"
                    guard SpeechRecovery.isTransient(error), speechRecovery.retry() else {
                        listener.stop()
                        // No more frames will arrive to end the opening; keep its words.
                        finishStartupSpeech(preserveRequested: true)
                        Diagnostics.shared.record("speech.recovery.exhausted", numbers: ["attempts": Double(speechRecovery.attempts)])
                        return
                    }
                    Diagnostics.shared.record("speech.recovery.retry", numbers: ["attempt": Double(speechRecovery.attempts)])
                    settling = true // Reuse the existing route-restart throttle.
                }
            }
        }
    }
    // The only two live capture start edges (turnOn and restartMicrophone) both pass through here.
    // A task queued before a regression fixture armed its boundary is refused at this edge.
    private func startCapture(_ injected: (() async throws -> Void)? = nil) async throws {
        if commandFixtureRefusesCapture() { throw CancellationError() }
#if DEBUG
        // Recovery formerly passed nil even for injected permission tests. Use only
        // the fixture's saved fake on both edges, never fall through to listener.start.
        // Found by GPT-6.1 Sol. Fixed by GPT-6.2 Astra. — GPT-6.2 Astra
        if Diagnostics.hasControlFixtureEnvironment {
            guard let start = listeningAccess.start else { throw CancellationError() }
            try await start()
            return
        }
#endif
        if let injected { try await injected(); return }
#if DEBUG
        commandFixtureListenerStarts += 1
#endif
        // Re-read the selected/default device after permission or a dock
        // reconnect, even if the USB inventory notification was coalesced.
        if !enabled { inputs.refresh() }
        try await listener.start()
    }
    // An armed fixture refuses every start. Other disposable control fixtures may use
    // only an injected start (permission recovery tests), never the real listener.
    // Found by GPT-6.1 Sol. Fixed by GPT-6.2 Astra. — Claude Opus 5.5; GPT-6.2 Astra
    private func commandFixtureRefusesCapture() -> Bool {
#if DEBUG
        if let isolation = commandFixtureIsolation { isolation.refusedCaptureStarts += 1; return true }
        if commandFixtureDispatch != nil { commandFixtureUnarmedEdges += 1 }
        if Diagnostics.hasControlFixtureEnvironment && listeningAccess.start == nil { return true }
#endif
        return false
    }
    private func commandFixtureRefuses(_ effect: String) -> Bool {
#if DEBUG
        if let isolation = commandFixtureIsolation { isolation.refusedEffects.append(effect); return true }
        if commandFixtureDispatch != nil { commandFixtureUnarmedEdges += 1 }
#endif
        return false
    }
    // R10: OS observers, shortcut/keybinding preparation, permission requests, file opening and the
    // Reply presentation and Voice-refresh routes. — Claude Opus 5.5
    private func commandFixtureRefusesObserver(_ name: String) -> Bool {
#if DEBUG
        if let isolation = commandFixtureIsolation { isolation.refusedObservers.append(name); return true }
        if commandFixtureDispatch != nil { commandFixtureUnarmedEdges += 1 }
#endif
        return false
    }
    // REGRESSION G1 (R12): the single route for refreshing the shortcut-setup notice. The live read
    // (VoiceBridge.shortcutSetupMessage) enumerates running Codex apps, may inspect process identity
    // and reads the shortcut receipt, so an armed regression model refuses it here, before any host
    // read, and counts it; a sink-holding model without the boundary counts an unarmed edge and also
    // skips it. Production is unchanged. Every former call site uses this. — Claude Opus 5.5
    private func refreshShortcutNotice() {
#if DEBUG
        if let isolation = commandFixtureIsolation { isolation.refusedShortcutLookups += 1; return }
        if commandFixtureDispatch != nil { commandFixtureUnarmedEdges += 1; return }
#endif
        shortcutNotice = VoiceBridge.shortcutSetupMessage()
    }
    private func recoverSpeech(_ error: Error) {
        guard enabled, !quitting, !checkingSpeech else { return }
        self.error = error.localizedDescription
        detectionRunning = false
        listener.stop()
        guard speechRecovery.retry() else {
            finishStartupSpeech(preserveRequested: true)
            status = "Needs attention"
            detail = "Wake detection stopped."
            Diagnostics.shared.record("speech.recovery.exhausted", numbers: ["attempts": Double(speechRecovery.attempts)])
            return
        }
        Diagnostics.shared.record("speech.recovery.retry", numbers: ["attempt": Double(speechRecovery.attempts)])
        // Local model recovery must not cancel or hang up native Codex Voice.
        restartMicrophone(settle: true)
    }
    private func retrySpeechAfterEnvironmentChange() {
        guard enabled, !detectionRunning, inputTask == nil, !busy,
              !quitting, !checkingSpeech else { return }
        speechRecovery = SpeechRecovery()
        Diagnostics.shared.record("speech.recovery.environment_changed")
        restartMicrophone(settle: true)
    }
    // Home's Custom Commands owns CustomPhrases.json. The status is empty while the file loads;
    // otherwise it explains a load or open failure beside that section's file controls.
    func loadCustomScriptPhrases() {
        let previous = customCommands, previousStatus = customLoadStatus
        defer {
            // Includes hidden action-only changes, without exposing a digest of executable data.
            if previous != customCommands || previousStatus != customLoadStatus { customGeneration &+= 1 }
        }
        do {
            let loaded = try CustomScriptPhrases.readIfPresent()
            customScriptPhrases = try loaded ?? .init()
            customLoadStatus = loaded == nil ? .absent : .loaded
            customScriptStatus = ""
        } catch {
            customScriptPhrases = nil
            customLoadStatus = error is DecodingError || error is CustomScriptPhrases.ConfigError ? .invalid : .unreadable
            customScriptStatus = "Couldn't load custom commands. " + error.localizedDescription
        }
        // Generated plurals yield to script phrases, so a changed script list rebuilds them
        // through the same phrase update. The first launch builds them once in init. — Claude Opus 5.5
        if let derived = pluralLiteralPhrases, derived != customLiteralPhrases { updatePhrases(); return }
        rebuildArgumentOwnership()
        updateRecognitionWordHints()
    }
    private var customLiteralPhrases: [String] { (customScriptPhrases?.entries ?? []).flatMap(\.phrases) }
    private var pluralLiteralPhrases: [String]?

    func openCustomScriptPhrases() {
        if commandFixtureRefusesObserver("openCustomScriptPhrases") { return } // R10: no editor open in a fixture.
        do {
            let file = try CustomScriptPhrases.openableFile()
            if !NSWorkspace.shared.open(file) { customScriptStatus = "Couldn't open CustomPhrases.json." }
        } catch {
            customScriptStatus = "Couldn't open CustomPhrases.json."
        }
    }

    func saveCustomCommand(_ command: CustomScriptPhrases.Command, at index: Int?,
                           replacing expected: [CustomScriptPhrases.Command],
                           sound: FeedbackSounds.CustomSoundEdit? = nil) throws {
        guard sound == nil || sound?.identity == command.soundIdentity else { throw CustomScriptPhrases.ConfigError.changed }
        guard customCommands == expected else { throw CustomScriptPhrases.ConfigError.changed }
        var updated = expected
        if let index {
            guard updated.indices.contains(index) else { throw CustomScriptPhrases.ConfigError.changed }
            updated[index] = command
        } else {
            updated.append(command)
        }
        // The editor shows the same checks; this rejects a launch that can't work. — Claude Opus 5.5
        if let problem = CustomScriptCheck.script(command.executable).problem { throw BridgeError.message(problem) }
        if let problem = CustomScriptCheck.folder(command.workingDirectory ?? "") { throw BridgeError.message(problem) }
        let validated = try CustomScriptPhrases(entries: updated)
        if let conflict = command.phrases.first(where: { reservesCustomPhrase($0, includeDisabledSpeakers: true, includingGeneratedPlurals: false) }) {
            throw BridgeError.message("Another command already uses “\(conflict)”.")
        }
        do { try validated.save(replacing: expected) }
        catch {
            loadCustomScriptPhrases()
            throw error
        }
        loadCustomScriptPhrases()
        // Commit only the explicit, identity-bound sound draft after the existing validated
        // command-file transaction succeeds. Cancel and every throwing path leave it untouched.
        sound?.commit()
    }

    // Removes one saved command after the same stale-editor check. Its script file is untouched.
    func removeCustomCommand(at index: Int, replacing expected: [CustomScriptPhrases.Command]) throws {
        guard customCommands == expected, expected.indices.contains(index) else { throw CustomScriptPhrases.ConfigError.changed }
        var updated = expected
        updated.remove(at: index)
        do { try CustomScriptPhrases(entries: updated).save(replacing: expected) }
        catch {
            loadCustomScriptPhrases()
            throw error
        }
        loadCustomScriptPhrases()
    }

    func isFinalEndReserved(_ text: String) -> Bool {
        customScriptPhrases?.command(for: text) != nil ||
            reservesCustomPhrase(text, includeDisabledSpeakers: true, excluding: .sleepPhrase)
    }

    // Saved built-in phrases keep precedence even when their command is disabled.
    func reservesCustomPhrase(_ utterance: String, includeDisabledSpeakers: Bool = false, excluding slot: PhraseSlot? = nil,
                              includingGeneratedPlurals: Bool = true) -> Bool {
        let words = PhraseMatcher.words(utterance)
        let speakers = includeDisabledSpeakers ? configuredSpeakerCommands : activeSpeakerCommands
        // A new saved custom phrase must have the same priority as an existing one: only
        // generated plurals yield, never an explicit phrase, spelling or device name. Reuse
        // the current reservation first, retaining its argument/custom-owner exceptions;
        // the save-only comparison removes matches absent from the saved forms. No extra
        // dictionaries or device combinations are built on the recognition path.
        // Found by Claude Opus 5.5. Fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        let savedDictionaries: PhraseDictionaries? = includingGeneratedPlurals ? nil
            : PhraseDictionaries(savedByTrigger: phraseDictionaries, active: phraseConfiguration)
        let savedSpeakerKeys: Set<String>? = savedDictionaries.map { _ in
            let settings = similarPhrases ? speakerOutputSettings.omittingConflictingBuiltIns(avoiding: speakerOutputConflictingPhrases)
                : speakerOutputSettings
            return Set(settings.commands(alternateSpellings: similarPhrases).map { PhraseList.key($0.pattern.text) })
        }
        let savedInputKeys: Set<String>? = savedDictionaries.map { dictionaries in
            let prefixes = switchInputPrefixes.map {
                PhrasePattern(slot: .switchInputPhrase, text: $0.text, similar: similarPhrases, dictionaries: dictionaries)
            }
            return Set(switchInputNamedMicrophones.commands(prefixes: prefixes).map { PhraseList.key($0.pattern.text) })
        }
        return configuredPatterns.filter { $0.key != slot }.contains { entry in
            if entry.key.isWindowSize {
                // A suffix by itself has no action and cannot reserve an unrelated script.
                guard entry.key == .rightHalfPhrase, commandAvailability.isEnabled(entry.key),
                      let command = customScriptPhrases?.command(for: utterance),
                      NamedWindowSnap.replacesWidthAlias(utterance, command: command) else { return false }
            }
            if entry.key == .showChatPhrase, customScriptPhrases?.command(for: utterance) != nil { return false }
            return (entry.key == .rewindVideoPhrase ? configuredRewindPatterns : entry.key == .youtubeVolumePhrase ? configuredVideoVolumePatterns : entry.key == .outputVolumePhrase ? configuredOutputVolumePatterns : entry.key == .setZoomPhrase ? configuredSetZoomPatterns : entry.value).contains { pattern in
                guard !customOwnsNewStockPhrase(pattern, slot: entry.key), !pattern.matches(in: words, forReservation: true).isEmpty else { return false }
                guard let dictionaries = savedDictionaries else { return true }
                return !PhrasePattern(slot: entry.key, text: pattern.text, similar: similarPhrases, dictionaries: dictionaries)
                    .matches(in: words, forReservation: true).isEmpty
            }
        }
            || speakers.contains { (savedSpeakerKeys?.contains(PhraseList.key($0.pattern.text)) ?? true) && !$0.pattern.matches(in: words).isEmpty }
            || (slot != .switchInputPhrase && (includeDisabledSpeakers ? configuredSwitchInputCommands : activeSwitchInputCommands)
                .contains { (savedInputKeys?.contains(PhraseList.key($0.pattern.text)) ?? true) && !$0.pattern.matches(in: words).isEmpty })
    }

    private func customScriptAdmissible(_ utterance: CustomCommandUtterance,
                                        command: CustomScriptPhrases.Command) -> Bool {
        // A built-in claim keeps ownership of its original audio after a transcript revision.
        // R11 CUST-N1: an owned Show Chat title protects its own words, from its trigger to the
        // end of the context (where the title runs, over-limit titles included); a saved phrase
        // wholly before that trigger is not part of the title. A whole context that is exactly
        // this saved phrase keeps its existing precedence. — Claude Opus 5.5
        enabled && detectionRunning && !quitting && !checkingSpeech
            && !notificationReplies.interceptsSpeech && !reservesCustomPhrase(utterance.text)
            && !commandContext.claimedByBuiltIn(in: utterance.wordRange)
            && (!showChatDetector.protectsCommands || customScriptPhrases?.command(for: commandContext.text) == command
                || showChatDetector.protectedPrefix.map { utterance.wordRange.upperBound <= $0.lowerBound } == true)
            && customScriptPhrases?.command(for: utterance.text) == command
    }
    // R11 CUST-N1 (Astra r10p1 native disposition): an injected or recognized whole completion
    // containing “I said codex width half” used to reach no reservation, because only a completion
    // that was itself one saved phrase was looked up. Every completion is now read as the complete
    // saved phrases inside it, each with its exact context range (identity for a completion that
    // already is one), and each goes through the one existing admission, claim, receipt and
    // scheduler path below, in word order. — Claude Opus 5.5
    private func runCustomScript(for delivered: CustomCommandUtterance, finalizedArgument: Bool = true) {
        guard let registry = customScriptPhrases else { return }
        for utterance in commandContext.customOccurrences(in: delivered, registry: registry) {
            runCustomOccurrence(utterance, finalizedArgument: finalizedArgument)
        }
    }
    private func runCustomOccurrence(_ utterance: CustomCommandUtterance, finalizedArgument: Bool) {
        // R11: the same recorded occurrence, delivered again by any route, is admitted once.
        guard let command = customScriptPhrases?.command(for: utterance.text),
              !commandContext.claimedByCustom(in: utterance.wordRange),
              customScriptAdmissible(utterance, command: command),
              let target = try? command.soundIdentity.key() else { return }
        if let key = customTimingKey(command), !commandBoundaryAllows(key, range: utterance.wordRange) {
            if finalizedArgument, !pendingTimedCustoms.contains(where: { $0.utterance.wordRange == utterance.wordRange && $0.utterance.text == utterance.text }),
               pendingTimedCustoms.count < 64, let deadline = listener.liveFrameDeadline,
               let proof = FinalEndingProof(scope: finalTimingScope(.custom(customGeneration)), range: utterance.wordRange,
                    clock: commandContext.occurrenceTimings, deadline: deadline, now: Diagnostics.now) {
                pendingTimedCustoms.append(.init(utterance: utterance, proof: proof))
                updateCommandOwners()
            }
            return
        }
        highlightCustomCommand(utterance)
        // Ethan's rapid Full→Tall request must not disappear behind the first script. Use
        // the existing receipt/scheduler, with one custom-process group and action-time
        // configuration/freshness checks. The complete saved phrase remains literal; no
        // script arguments or repeat counts are inferred from its words.
        // Found and fixed by GPT-6.1 Sol; detector repair by Claude Opus 5.5. — GPT-6.1 Sol
        let step = reserveSpeech("customScript", target: target, range: utterance.wordRange,
            finalizedArgument: finalizedArgument, revealHome: false, serialGroup: "customScripts", repeatCounts: false,
            revisionCheck: { [weak self] range in
                guard let self, let key = self.customTimingKey(command) else { return false }
                return self.rejectionAllows(key, range: range)
            }, cue: .custom(command.soundIdentity), startsAtOwner: true, displayName: command.name,
            onReserved: { [weak self] id in self?.customCommandNames[id] = command.name },
            repeatAction: { [weak self] step in self?.executeCustomScript(command, utterance: utterance, receipt: step) })
        if let step { executeCustomScript(command, utterance: utterance, receipt: step) }
    }
    private func executeCustomScript(_ command: CustomScriptPhrases.Command,
                                     utterance: CustomCommandUtterance, receipt: UUID) {
        guard customScriptAdmissible(utterance, command: command),
              repetitions.shouldRun(receipt), !runningCustomScript else {
            finishCommand(receipt, .failedBeforeDispatch)
            return
        }
        if commandFixtureRefuses("customScript") { finishCommand(receipt, .failedBeforeDispatch); return }
        let root = repetitions.root(for: receipt) ?? receipt
        // OI194/OI199: the saved command's work edge, after its admission, freshness and
        // one-process checks. Its start shows “<name> · Running” and requests its own cue (custom
        // identity, aliases shared) before the launch; a launch failure is its visible result.
        guard transferSpeech(receipt) else { return }
        do {
            customScript = try command.launch { [weak self] status in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.customScript = nil
                    self.runningCustomScript = false
                    self.lastEvent = status == 0 ? "Finished: \(command.name)" : "\(command.name) exited with status \(status)."
                    Diagnostics.shared.record("custom_script.finished", numbers: ["status": Double(status)],
                                              info: ["receipt": root.uuidString])
                    // Exit zero confirms the script finished, not its external effect. A
                    // nonzero exit after launch cannot authorize a blind fallback replay.
                    self.finishCommand(receipt, status == 0 ? .submitted : .unknown,
                        message: "\(command.name) · " + (status == 0 ? "Finished" : "Failed"),
                        detail: status == 0 ? nil : (command.mcp == nil ? "The program exited with status \(status)." : "The MCP tool failed or didn’t reply in time."))
                }
            }
            repetitions.didDispatch(receipt)
            runningCustomScript = true
            lastEvent = "Running: \(command.name)"
            Diagnostics.shared.record("custom_script.started", info: ["receipt": root.uuidString])
        } catch {
            lastEvent = "Couldn't run \(command.name). Check the action in this command’s settings."
            finishCommand(receipt, .failedBeforeDispatch, detail: "Check the action in this command’s settings.")
            Diagnostics.shared.failure("custom_script.launch_failed", error)
        }
    }
    private func highlightCustomCommand(_ utterance: CustomCommandUtterance) {
        let words = PhraseMatcher.words(commandContext.text), phrase = PhraseMatcher.words(utterance.text)
        let logical = utterance.wordRange
        guard !phrase.isEmpty, logical.lowerBound >= 0, logical.upperBound <= words.count,
              words[logical].elementsEqual(phrase) else { return }
        let range = commandContext.currentRange(logical)
        if let mark = PhraseHighlights.Accepted(phrase: phrase.suffix(range.count).joined(separator: " "),
            range: range, in: transcript, leadingWords: Array(phrase.dropLast(range.count))),
           !customTranscriptHighlights.contains(mark) { customTranscriptHighlights.append(mark) }
    }
    // OI-196: the app detector's own accepted name is the Switch/Open app argument. Its boundary
    // depends on the app catalogue and the name-settling clock, so the transcript shows it from
    // this accepted occurrence (the heard name's last place within the accepted request), never
    // from text guessing. A prefix spelling may itself contain the app's name. The mark checks
    // the visible words, so a revision cannot recolour another occurrence. Presentation only.
    // Prefix/name overlap found and fixed by GPT-6.1 Sol. — Claude Opus 5.5; GPT-6.1 Sol
    private func highlightAppName(_ candidate: AppCommandCandidate) {
        let name = PhraseMatcher.words(candidate.name)
        // Find the complete name before mapping its visible suffix. After “Open app Fixture” |
        // “Editor” there is neither a prefix nor a complete name in the new document.
        // Found and fixed by GPT-6.2 Astra. — GPT-6.2 Astra
        guard let request = candidate.wordRange, !name.isEmpty else { return }
        let words = PhraseMatcher.words(commandContext.text)
        guard request.lowerBound >= 0, request.upperBound <= words.count, request.count > name.count,
              let start = ((request.lowerBound + 1)...(request.upperBound - name.count)).last(where: {
                  words[$0..<($0 + name.count)].elementsEqual(name) }) else { return }
        highlightAppName(name, at: start, action: "app")
    }

    private func highlightAppName(_ name: [String], at start: Int, action: String) {
        let visible = commandContext.currentRange(start..<(start + name.count))
        guard !visible.isEmpty, let mark = PhraseHighlights.Accepted(
            argument: name.suffix(visible.count).joined(separator: " "), range: visible, in: transcript, action: action,
            leadingWords: Array(name.dropLast(visible.count)))
        else { return }
        if !customTranscriptHighlights.contains(mark) { customTranscriptHighlights.append(mark) }
    }

    private func resetAudioPhrases() {
        pendingPause = nil
        commandContext = CommandRecognitionContext()
        repetitions.boundary()
        spotifyVolumeRequests.removeAll()
        speedRequests.values.forEach { $0.valid = false }; speedRequests.removeAll()
        setZoomRequests.values.forEach { $0.valid = false }; setZoomRequests.removeAll()
        outputVolumeRequests.values.forEach { $0.valid = false }; outputVolumeRequests.removeAll()
        youtubeVolumeRequests.values.forEach { $0.valid = false }; youtubeVolumeRequests.removeAll()
        finalValueFrame = false
        for action in VoiceAudioPhrase.allCases { audioPhraseDetectors[action] = StandaloneWake() }
        videoPhraseDetectors.reset()
        zoomPhraseDetectors.reset()
        musicPhraseDetector.reset()
        nextTrackDetector.reset(); historyDetectors.reset()
        showVoiceDetector.reset()
        snapDetector.reset()
        snapMatches.removeAll()
        showTranscriptionDetector.reset()
        agentFlowDetector.reset()
        stopAgentFlowDetector.reset()
        sendAgentFlowDetector.reset()
        lightDetector.reset()
        notificationChatDetector.reset()
        switchInputDetector.reset()
        switchInputNamedDetector.reset()
        showChatDetector.reset()
        spotifyVolumeDetector.reset()
        speedDetector.reset()
        setZoomDetector.reset()
        outputVolumeDetector.reset()
        hueRoots.removeAll()
        brightnessDetector.reset()
        colourDetector.reset()
        youtubeVolumeDetector.reset()
        stepReceipts.removeAll()
        speakerOutputDetector.reset()
        appCommandDetector.reset()
    }
    private func updatePhrases(cancelPendingApps: Bool = true) {
        timingConfigurationGeneration &+= 1
        commandPlayback = CommandPlaybackEvidence()
        pendingTimedCustoms.removeAll()
        titleEndingProof = nil; inputEndingProof = nil
        pendingTimedEnds.removeAll()
        settledTimingFinals.removeAll()
        cancelShowChat()
        cancelAgentFlowRecording()
        rebuildPhraseConfiguration()
        let literals = customLiteralPhrases
        pluralLiteralPhrases = literals
        rebuildNotificationCommands(literalPhrases: literals)
        // Generated plurals also stay clear of every saved Switch audio phrase, so a plural can
        // never put an existing speaker command into conflict. — Claude Opus 5.5
        let speakerPhrases = speakerOutputSettings.commands(alternateSpellings: true).map(\.pattern.text)
        matchingDictionaries = PhraseDictionaries(savedByTrigger: phraseDictionaries, active: phraseConfiguration,
                                                  plurals: commandPlurals, literalPhrases: literals + speakerPhrases)
        // Disabled commands keep ownership of their saved phrases; only the derived recognition/highlight patterns disappear. — GPT-6.1 Sol
        configuredPatterns = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.filter { !$0.isRetiredWindowPreset }.map { slot in
            (slot, phraseConfiguration.phrases(for: slot).map {
                PhrasePattern(slot: slot, text: $0, similar: similarPhrases, dictionaries: matchingDictionaries)
            })
        })
        let send = PhraseSlot.sendAgentFlowPhrase
        configuredPatterns[send] = PhrasePattern.withRecordingDestinations(configuredPatterns[send] ?? []) {
            customScriptPhrases?.command(for: $0) != nil
        }
        let savedScripts = (customScriptPhrases?.entries ?? []).flatMap(\.phrases)
        for slot in PhraseSlot.allCases where slot.isHueControl {
            configuredPatterns[slot] = configuredPatterns[slot]?.compactMap { pattern in
                guard customScriptPhrases?.command(for: pattern.text) == nil else { return nil }
                return pattern.reservingCustomValuePhrases(savedScripts)
            }
        }
        compiledPatterns = configuredPatterns.filter { commandAvailability.isEnabled($0.key) }
        rebuildArgumentOwnership()
        rebuildSpeakerCommands()
        rebuildSwitchInputCommands()
        rebuildLightCommands()
        // R9 (Astra finding 1): value owners carry their own argument grammar into the continuation
        // search, so a malformed older value prefix is passed over for a later real owner. Titles,
        // app names and rewind durations keep accepting any words (nil). — Claude Opus 5.5
        let commands = PhraseSlot.allCases.filter { !$0.isWindowSize }.flatMap { slot in
            patterns(for: slot).map { ($0, slot.takesSpokenArgument, false, [.switchAppPhrase, .openAppPhrase, .showChatPhrase].contains(slot),
                                      ValueArgumentContinuation.predicate(for: slot)) }
        } + (activeSpeakerCommands + activeSwitchInputCommands).map { ($0.pattern, false, true, false, nil as ((ArraySlice<String>) -> Bool)?) }
        baseForms = configuredNotificationChatPatterns.map { .init(words: PhraseMatcher.words($0.text), takesArgument: false, owner: $0.ownerKey) } + commands.flatMap { pattern, takesArgument, preservesDevicePause, ownsArgument, argument in
            let spellings = PhraseMatcher.knownSpellings(for: pattern.text, similar: pattern.similar, ending: pattern.ending,
                dictionaries: pattern.dictionaries)
            let saved = pattern.similar ? pattern.dictionaries[PhraseList.key(pattern.text)] ?? [] : []
            return Set(spellings + saved).map {
                    CommandRecognitionContext.Form(words: PhraseMatcher.words($0), takesArgument: takesArgument, preservesDevicePause: preservesDevicePause, acceptsCommandWordsAsArgument: ownsArgument,
                        matchSpan: PhraseMatcher.maximumMatchSpan(expected: PhraseMatcher.words(pattern.text), similar: pattern.similar,
                            ending: pattern.ending, dictionaries: pattern.dictionaries), argument: argument,
                        slot: pattern.registeredSlot, owner: pattern.ownerKey)
                }
        } + customLiteralPhrases.map { .init(words: PhraseMatcher.words($0), takesArgument: false) }
        if cancelPendingApps { cancelAppCommands() }
        listener.contextualPhrases = PhraseSlot.allCases.flatMap { patterns(for: $0).map(\.text) } + activeSpeakerCommands.map { $0.pattern.text }
            + activeSwitchInputCommands.map { $0.pattern.text }
            + activeNotificationPhrases
        updateRecognitionWordHints()
        endPhrase.reset()
        standaloneWake.reset()
        resetAudioPhrases()
        if enabled { listener.discardPendingRecognition() } // Apply edited phrases to fresh audio; resetting counters must not replay a keyword from the old transcript.
        if status == "Listening" || status == "Off" { showListening() }
        phraseUpdateTask?.cancel()
        if runningSpeechModel == .appleLocal, enabled {
            phraseUpdateTask = Task { [weak self] in
                try? await Task.sleep(nanoseconds: 300_000_000)
                guard !Task.isCancelled, let self, self.enabled,
                      self.runningSpeechModel == .appleLocal else { return }
                self.restartMicrophone()
            }
        }
    }
    private var activeNotificationPhrases: [String] {
        NotificationReplyControl.allCases.compactMap {
            let missingEnd = $0 == .reply && commandAvailability.disabledIDs.contains(NotificationReplyControl.end.spellingKey)
            return missingEnd || commandAvailability.disabledIDs.contains($0.spellingKey) ? nil : $0.phrase
        }
    }
    private func updateRecognitionWordHints() {
        listener.nemotronEnglish = nemotronEnglish
        guard wordHintsEnabled else {
            // An empty vocabulary clears existing hints on the next recognition frame.
            listener.recognitionWordHints = []
            return
        }
        let notificationPhrases = notificationReplies.settings.enabled
            ? activeNotificationPhrases : []
        listener.recognitionWordHints = RecognitionWordHints.phrases(configuration: phraseConfiguration,
            enabledSlots: Set(PhraseSlot.allCases.filter { commandAvailability.isEnabled($0) }),
            speakerPrefixes: activeSpeakerCommands.isEmpty ? [] : SpeakerOutputSettings.lines(speakerOutputSettings.prefixes),
            customPhrases: (customScriptPhrases?.entries ?? []).map(\.phrases), notificationPhrases: notificationPhrases,
            includeOtherPhrases: includeOtherPhrases, reserved: { reservesCustomPhrase($0) })
    }
    func refreshPermissions() {
        refreshShortcutNotice() // A Codex restart can apply the saved keys while H Chat stays running.
        let wasDenied = micPermissionDenied, permission = listeningAccess.permission()
        micAllowed = permission == .authorized
        micPermissionDenied = [.denied, .restricted].contains(permission)
        accessibilityAllowed = readAccessibilityTrusted()
        // A denied start retains the user's On intent. An observed grant consumes one local
        // recovery, after existing work releases ownership; ordinary refreshes never retry it.
        // Found by Claude Opus 5.5; fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        if wasDenied, micAllowed, permissionBlockedListening { permissionRecoveryPending = true }
        schedulePermissionRecovery()
    }
    private func schedulePermissionRecovery() {
        guard permissionRecoveryPending, permissionRecoveryTask == nil else { return }
        permissionRecoveryTask = Task { @MainActor [weak self] in
            await Task.yield() // Observe completed @Published assignments, not their will-change values.
            guard let self else { return }
            self.permissionRecoveryTask = nil
            guard !Task.isCancelled, !self.quitting, self.permissionRecoveryPending else { return }
            let wanted = self.policy.shouldListen(automatic: self.automaticListening,
                eligible: self.ruleMatches, manualEnabled: self.manualListeningEnabled, manualOff: self.manualListeningOff)
            guard wanted, !self.enabled else {
                self.permissionRecoveryPending = false; self.permissionBlockedListening = false
                return
            }
            guard self.micAllowed, self.speechModelSwitchAllowed else { return }
            self.permissionRecoveryPending = false; self.permissionBlockedListening = false
            self.listeningTask = Task { await self.turnOn(preservingCallOnFailure: true) }
        }
    }
    func requestAudioPermissions() {
        if commandFixtureRefusesObserver("requestAudioPermissions") { return } // R10: never a TCC request in a fixture.
        Task {
            do { try await listeningAccess.authorize(); refreshPermissions() }
            catch { self.error = error.localizedDescription; refreshPermissions() }
        }
    }
    func requestAccessibilityPermission() {
        // Only a user's button press requests the native prompt; never grant or
        // reset access automatically. Returning to the app rechecks the grant.
        if commandFixtureRefusesObserver("requestAccessibilityPermission") { return } // R10: no prompt or Settings open.
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
            NSWorkspace.shared.open(url)
        }
        refreshPermissions()
    }
    func previewSound(_ choice: FeedbackSounds.Preview) { feedback.preview(choice) }
    func previewSound(_ cue: FeedbackSounds.Cue) { feedback.sample(cue) }
    func previewCustomSound(_ identity: CustomCommandSound.Identity) -> Task<Void, Never> {
        feedback.sample(custom: identity)
    }
    var speechCheckUnavailableReason: String? {
        if checkingSpeech { return "Checking recorded speech locally…" }
        if busy || quitting { return "Available when the current action finishes." }
        if capturingStartupSpeech { return "Available after the opening message is captured." }
        return nil
    }
    func checkSpeech() {
        guard speechCheckUnavailableReason == nil else { return }
        let requestedGeneration = generation
        let noiseReduction = listener.inputNoiseReductionEnabled
        busy = true; checkingSpeech = true; speechCheckText = "Checking Voice status…"
        Task {
            _ = await voice.refresh() // An ended call must not leave this diagnostic disabled by a stale cached state.
            guard generation == requestedGeneration, !quitting else { checkingSpeech = false; speechCheckText = ""; return }
            confirmedVoiceStatusRead()
            guard !voice.connected else {
                speechCheckText = "End the Voice chat before checking speech recognition."
                checkingSpeech = false; busy = false; return
            }
            let resumeListening = enabled
            stopLocal()
            let checkGeneration = generation
            speechCheckText = "Checking recorded speech locally…"
            // A recorded test must never send End, even if cached Voice status is stale.
            await listener.waitUntilStopped()
            do {
                guard let url = Bundle.main.url(forResource: "SpeechCheck", withExtension: "wav"),
                      let negativeURL = Bundle.main.url(forResource: "SpeechNegative", withExtension: "wav") else {
                    throw BridgeError.message("The speech sample is missing. Reinstall Hey Mac.")
                }
                let normalized = await SpeechCheck().run(url: url, channels: 20, similar: similarPhrases, model: runningSpeechModel, inputNoiseReductionEnabled: noiseReduction)
                let negative = await SpeechCheck().run(url: negativeURL, channels: 20, similar: similarPhrases, model: runningSpeechModel, inputNoiseReductionEnabled: noiseReduction)
                let wake = normalized.commands.contains(.wake), mute = normalized.commands.contains(.sleep)
                let ignored = negative.commands.isEmpty && PhraseMatcher.words(negative.text).contains("weather")
                let placement = runningSpeechModel.neuralPlacementKnown ? "Encoder plan: \(Int((normalized.neuralShare * 100).rounded()))% Neural Engine; CPU also used" : "Apple manages processor placement; Neural Engine use isn't verified."
                speechCheckText = "Sample: \(normalized.text)\nRecorded wake phrase: \(wake ? "detected" : "not detected")\nRecorded end phrase: \(mute ? "detected" : "not detected")\nOther speech: \(negative.text)\nFalse activation: \(ignored ? "none" : "check failed")\n\(placement)"
                if noiseReduction {
                    let applied: Bool
                    if case .active = normalized.inputNoiseReductionState, case .active = negative.inputNoiseReductionState { applied = true }
                    else { applied = false }
                    speechCheckText += applied ? "\nVoice isolation: applied to both samples." : "\nVoice isolation: couldn't finish both samples."
                }
            } catch { speechCheckText = error.localizedDescription }
            checkingSpeech = false
            guard generation == checkGeneration, !quitting else { return }
            busy = false
            if resumeListening { await turnOn(preservingTranscript: true) }
            else { applyAutomaticListening() }
        }
    }
    func toggle(preservingCall: Bool = false) {
        if listeningToggleOn {
            invalidateConditionCheck()
            manualListeningOff = automaticListening
            manualListeningEnabled = false
            policy.pause(); turnOff(preservingCall: preservingCall)
        } else if !busy {
            manualListeningEnabled = true
            policy.resume(); listeningTask = Task { await turnOn() }
        }
    }

    // Starting wake detection is local only. Do not open a remote Voice call
    // until the user explicitly wakes it or presses its Voice control.
    func turnOn(preservingTranscript: Bool = false, preservingCallOnFailure: Bool = false) async {
        // Off/Quit can cancel this task before its first execution. Reject it before the
        // permission request or UI changes, as capture already does at its own boundary.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        guard !enabled, !busy, !quitting, !Task.isCancelled else { return }
        if commandFixtureRefusesCapture() { return } // Before any permission request too.
        permissionRecoveryPending = false; permissionBlockedListening = false
        cancelAutomaticStart(reason: "starting")
        busy = true; error = nil; status = "Starting"; detail = "Preparing local speech recognition."
        let token = UUID(); generation = token
        defer {
            if generation == token { busy = false; refreshShortcutNotice() }
        }
        do {
            // A phrase listed for both is ignored for End, as before; at least one distinct phrase each.
            guard (!commandAvailability.isEnabled(.wakePhrase) || !phraseConfiguration.phrases(for: .wakePhrase).isEmpty),
                  (!commandAvailability.isEnabled(.sleepPhrase) || !phraseConfiguration.phrases(for: .sleepPhrase).isEmpty) else {
                throw BridgeError.message("Use different wake and end phrases.")
            }
            try await listeningAccess.authorize()
            guard generation == token, !quitting else { return }
            refreshPermissions(); updatePhrases(); endPhrase.reset()
            if !preservingTranscript { transcript = "" } // A diagnostic can keep the current batch visible until fresh recognition replaces it, without accumulating older batches.
            pendingTranscriptBatchID = UUID()
            lastEvent = ""
            try await startCapture(listeningAccess.start)
            guard generation == token, !quitting else { listener.stop(); return }
            enabled = true; detectionRunning = true
            showListening()
        } catch { if generation == token {
            refreshPermissions()
            permissionBlockedListening = micPermissionDenied
            Diagnostics.shared.failure("speech.start.failed", error)
            if SpeechRecovery.isTransient(error), !(error is CancellationError), !quitting {
                enabled = true
                recoverSpeech(error)
            } else { failListening(error.localizedDescription, preservingCall: preservingCallOnFailure || micPermissionDenied) }
        } }
    }
    private func showListening() {
        status = enabled ? "Listening" : "Off"
        detail = enabled ? "Say \(spokenWakePhrase) to start chat." : "Start listening for \(spokenWakePhrase)."
        if enabled, voice.connected {
            detail = microphone == nil ? "Chat is open. Check the microphone in Codex." : "Say \(spokenEndPhrase) to end chat."
        }
        voiceText = voice.connected ? "Check chat" : "Chat is off"
        if !voice.connected { microphone = .muted }
    }
    private func stopLocal(preservingCall: Bool = false) {
        cancelAppCommands()
        finishStartupSpeech(preserveRequested: preservingCall || quitting)
        if !preservingCall, !quitting { cancelStartupSpeech() }
        // Undocking stops local capture while preserving the conversation.
        // Mark this exact opening before cancellation; do not permanently detach
        // NativeVoice, since a later wake must still work after capture resumes.
        if preservingCall { voiceStartContext?.preserveCallOnCancellation = true }
        cancelAutomaticStart(reason: "stopping")
        inputGeneration = UUID(); inputTask?.cancel(); inputTask = nil
        captureRestartThrottle = CaptureRestartThrottle()
        speechRecovery = SpeechRecovery()
        phraseUpdateTask?.cancel(); phraseUpdateTask = nil
        generation = UUID(); listeningTask?.cancel(); listeningTask = nil
        cancelSpokenAudio()
        voiceTask?.cancel()
        listener.stop(); enabled = false; detectionRunning = false; changingModel = false; meter.reset()
    }
    func turnOff(preservingCall: Bool = false) {
        permissionRecoveryPending = false; permissionBlockedListening = false
        permissionRecoveryTask?.cancel(); permissionRecoveryTask = nil
        let previous = voiceTask
        stopLocal(preservingCall: preservingCall); busy = true; error = nil
        status = "Off"; detail = "Start listening for \(spokenWakePhrase)."; lastEvent = "Listening stopped"
        let token = generation
        Task {
            if !preservingCall { await voice.stop() }
            await previous?.value
            guard generation == token else { return }
            if !voice.connected { microphone = .muted }
            voiceText = voice.connected ? "Check chat" : "Chat is off"
            if let text = voice.lastError { error = text }
            busy = false; voiceTask = nil
        }
    }
    private func failListening(_ text: String, preservingCall: Bool = false) {
        let previous = voiceTask
        stopLocal(preservingCall: preservingCall); busy = true
        status = "Needs attention"; detail = "Wake detection stopped."; error = text
        let token = generation
        Task {
            if !preservingCall { await voice.stop() }
            await previous?.value
            guard generation == token else { return }
            if !voice.connected { microphone = .muted }
            voiceText = voice.connected ? "Check chat" : "Chat is off"
            if let text = voice.lastError { error = text }
            busy = false; voiceTask = nil
        }
    }
    func manualTalk() {
        if enabled { beginVoice(trigger: "Voice turned on with button") }
        else if !busy {
            manualListeningEnabled = true
            listeningTask = Task {
                await turnOn()
                beginVoice(trigger: "Voice turned on with button")
            }
        }
    }
    // Siri and personally trained Vocal Shortcuts use the same native actions
    // and task ownership as the window/phrases. A native shortcut can start a
    // call while local transcription is off, without turning that listener on.
    func cancelRemoteStart(request: UUID) throws {
        guard !quitting, busy, let context = voiceStartContext, let task = voiceTask,
              context.matches(request: request, generation: generation),
              !context.remoteCancelled, !task.isCancelled else {
            throw HControlFailure.conflict("This Start request is no longer opening.")
        }
        // The native shortcut returns no session identity. After dispatch begins, only an explicitly
        // selected current call may receive End. A reused call belongs to its existing owner.
        guard context.sentAt == nil, !context.resolvedCall else {
            throw HControlFailure.unavailable("Native Voice has taken over this opening. After Start finishes, read voice.identity to select a call for End.")
        }
        context.withdrawBeforeNativeStart()
        task.cancel()
    }

    func performShortcut(_ action: HChatShortcutAction, playFeedback: Bool = true, remoteGuard: HControlCall? = nil, remoteStartRequest: UUID? = nil, beforeRemoteDispatch: (() throws -> Void)? = nil) async throws -> String {
        if action == .status {
            let snapshot = await voice.readStatus()
            guard snapshot.accessibilityAllowed else {
                throw BridgeError.message("Allow Accessibility for Hey Mac in System Settings.")
            }
            if let microphone = snapshot.microphone {
                return microphone == .muted ? "Chat microphone is muted." : "Chat is listening."
            }
            if snapshot.voiceConnectionEvidence != nil { return "Chat is on. Microphone status is unknown." }
            if snapshot.endControlAvailable { return "Chat status is unknown." }
            if snapshot.applicationAbsent || (snapshot.controlsComplete && !snapshot.inputRunning) { return "Chat is off." }
            return "Chat status is unknown."
        }
        guard !quitting, !busy || action == .end else {
            throw BridgeError.message("Hey Mac is busy. Try again when the current action finishes.")
        }
        let token = generation
        let previousCommand = latestCommandID
        var shortcutOpening: VoiceStartContext?
        var audioDispatch: ShortcutDispatchRecord?
        error = nil
        voiceRequestFailure = nil
        Diagnostics.shared.record("shortcut.requested", info: ["action": action.rawValue])
        switch action {
        case .start:
            let context = VoiceStartContext(remoteOwner: remoteStartRequest.map { ($0, token) })
            context.beforeRemoteDispatch = beforeRemoteDispatch
            shortcutOpening = context
            if enabled && detectionRunning {
                beginVoice(trigger: "Voice started with shortcut", opening: context)
            } else {
                busy = true
                if playFeedback { feedback.play(PhraseSlot.wakePhrase.cue) }
                voiceStartContext = context
                voiceTask = Task {
                    await openVoice(trigger: "Voice started with shortcut", context: context, requiresListening: false)
                }
            }
        case .end:
            manualMute(force: true)
        case .ultrafast:
            busy = true
            voiceTask = Task {
                defer { if generation == token { busy = false; voiceTask = nil } }
                let result: CodexChatSpeed.Result
                if let target = remoteGuard {
                    do { try target.check() } catch { self.error = error.localizedDescription; return }
                    result = await CodexChatSpeed.currentVoice(resolve: {
                        do { try target.check(); return .init(status: .active, call: target.call) }
                        catch { return .init(status: .changed) }
                    }, apply: { call in
                        // Delegation keeps the original control expiry, like the native End
                        // guard; an admitted read cannot grant another 30 seconds for a write.
                        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
                        await ModelBarVoiceSpeed.perform(call: call, modelPolicy: .preserve,
                            expiresAt: Date(timeIntervalSince1970: target.expires), valid: {
                                guard !self.quitting, self.generation == token else { return false }
                                do { try target.check(); return true } catch { return false }
                            })
                    })
                } else { result = await CodexChatSpeed.currentVoice() }
                Diagnostics.shared.record("voice.chat_speed.result", info: ["status": result.status, "thread": result.thread?.uuidString.lowercased() ?? ""])
                guard generation == token, !quitting else { return }
                if result.succeeded { lastEvent = result.message }
                else { error = result.message }
            }
        case .muteMicrophone, .unmuteMicrophone, .silenceSpeakers, .unsilenceSpeakers:
            let audio: VoiceAudioAction
            switch action {
            case .muteMicrophone: audio = .muteMicrophone
            case .unmuteMicrophone: audio = .unmuteMicrophone
            case .silenceSpeakers: audio = .silenceSpeakers
            case .unsilenceSpeakers: audio = .unsilenceSpeakers
            case .start, .end, .ultrafast, .status: preconditionFailure("Handled above")
            }
            busy = true
            let record = ShortcutDispatchRecord()
            audioDispatch = record
            voiceTask = Task {
                defer { if generation == token { busy = false; voiceTask = nil; refreshShortcutNotice() } }
                do {
                    let call = spotifyVolume.callEpoch
                    let sent = try await voice.setAudio(audio, beforeShortcut: {
                        try beforeRemoteDispatch?(); try remoteGuard?.check(); record.passGuard()
                    }, onRecognized: { if playFeedback { self.feedback.play(.microphoneDetected) } })
                    guard generation == token else { return }
                    guard sent else { throw BridgeError.message("Open Codex, then try again.") }
                    if audio.controlsSpeakers { spotifyVolume.outputPhraseSent(audio.targetMuted, in: call) }
                    else { spotifyVolume.microphonePhraseSent(audio.targetMuted, in: call) }
                    if playFeedback, let slot = audio.slots.first { feedback.play(slot.cue) }
                    showListening()
                    lastEvent = audio.shortcutSentMessage
                } catch {
                    guard generation == token else { return }
                    // The operation's own cancellation is kept, not turned into success below. — Claude Opus 5.5
                    if error is CancellationError { record.cancel(); return }
                    reportVoiceFailure(error, command: commandTitle(audio.rawValue), previous: previousCommand)
                }
            }
        case .status: break // Read-only status returned before reserving any control work.
        }
        let completionGeneration = generation // End may supersede an opening/audio operation.
        let operation = voiceTask
        await operation?.value
        try Task.checkCancellation()
        if shortcutOpening?.remoteCancelled == true {
            throw HControlFailure.unavailable("This Start was cancelled before Hey Mac sent a native Voice shortcut.")
        }
        // REGRESSION R7: a permission or guard cancellation inside the audio task was swallowed,
        // so the caller (a scheduled repeat included) reported Sent with no key posted. Before
        // the last guard passed, nothing was posted; after it, delivery is uncertain. Neither is
        // success. Found by Gemini 4 Neon; fixed by Claude Opus 5.5. — Claude Opus 5.5
        if let audioDispatch, audioDispatch.cancelled {
            if audioDispatch.guardPassed { throw HControlFailure.unknown("The shortcut may have been sent before it was cancelled.") }
            throw HControlFailure.unavailable("This shortcut was cancelled before Hey Mac sent it.")
        }
        guard generation == completionGeneration, !quitting else { throw CancellationError() }
        if let reason = voiceRequestFailure ?? error { throw BridgeError.message(reason) }
        if action == .start, !voice.connected { throw BridgeError.message("Couldn't confirm Codex Voice. Check Voice in Codex.") }
        Diagnostics.shared.record("shortcut.completed", info: ["action": action.rawValue])
        // Keep actual configured wake/end phrases out of Siri's spoken result.
        switch action {
        case .start: return "Chat is on."
        case .end: return voice.endSentUnverified ? "End shortcut sent. Its effect is unverified." : "Chat is off."
        case .muteMicrophone, .unmuteMicrophone: return VoiceAudioAction.muteMicrophone.shortcutSentMessage
        case .silenceSpeakers, .unsilenceSpeakers: return VoiceAudioAction.silenceSpeakers.shortcutSentMessage
        case .ultrafast: return "Ultrafast selected for the next turn."
        case .status: return "Chat status is unknown."
        }
    }
    func manualMute(feedbackAlreadyPlayed: Bool = false, force: Bool = false, receipt: UUID? = nil) {
        let previousCommand = latestCommandID
        guard enabled || voice.connected || voiceStartContext != nil || force, !quitting, !endingVoice else { finishCommand(receipt, .unknown); return }
        cancelStartupSpeech()
        if activeSpokenAudio?.independent == true { cancelSpokenAudio() }
        if busy, voiceStartContext != nil {
            // Finding 7: a later count of a spoken End can't own an opening that began after its
            // first step (that opening is a different call), so it cancels nothing. The first
            // step keeps its existing cancel-the-opening behaviour and binds its occurrence as
            // “unidentified”, so no later count acts either. — Claude Opus 5.5
            if !voice.usesDirectShortcutDispatch, let receipt, let binding = repetitions.callBinding(for: receipt), !binding.admit(nil) {
                finishCommand(receipt, .failedBeforeDispatch, hasDispatched: false); return
            }
            let previous = voiceTask
            voice.retainOpeningForExplicitEnd()
            previous?.cancel()
            let token = UUID(); generation = token
            busy = true; endingVoice = true
            voiceTask = Task {
                defer { finishCommand(receipt, .unknown); endingVoice = false; if generation == token { busy = false; voiceTask = nil } }
                do {
                    let ended = try await voice.endIfPresent(request: voice.usesDirectShortcutDispatch ? receipt.flatMap(repetitions.spokenEndRequest(for:)) : nil)
                    if voice.usesDirectShortcutDispatch {
                        finishCommand(receipt, voice.endSentUnverified ? .submitted : .confirmed, hasDispatched: ended)
                    }
                }
                catch { if generation == token { reportVoiceFailure(error, receipt: receipt, command: PhraseSlot.sleepPhrase.settingsTitle, previous: previousCommand) } }
                await previous?.value
                guard generation == token, enabled || force else { return }
                showListening()
                lastEvent = voice.endSentUnverified ? "End shortcut sent. Its effect is unverified." : "Voice connection cancelled"
            }
        } else if busy {
            let previous = voiceTask
            let token = UUID(); generation = token // The cancelled audio task must not clear the End request's busy state or show a cancellation error.
            previous?.cancel()
            voiceTask = Task {
                await previous?.value
                guard generation == token, !quitting else { finishCommand(receipt, .failedBeforeDispatch); return }
                await muteVoice(event: "Codex Voice ended", feedbackAlreadyPlayed: feedbackAlreadyPlayed, reserved: true, force: force, receipt: receipt)
            }
        } else {
            busy = true; endingVoice = true
            voiceTask = Task { await muteVoice(event: "Codex Voice ended", feedbackAlreadyPlayed: feedbackAlreadyPlayed, reserved: true, force: force, receipt: receipt) }
        }
    }
    // Ethan's 2 Nov "have like a refresh button ... so I can toggle it on and
    // off": re-read Codex on request after Voice was opened or closed there.
    // It also clears a stale error. HelloChat still never scans in the background.
    func refreshVoice() {
        guard !busy, !quitting else { return }
        refreshShortcutNotice()
        busy = true; error = nil
        let token = generation
        voiceTask = Task {
            defer { if generation == token { busy = false; voiceTask = nil } }
            let found = await voice.refresh()
            guard generation == token else { return }
            confirmedVoiceStatusRead()
            microphone = found
            showListening()
            if voice.connected { voiceText = "Chat is on" }
            lastEvent = voice.connected ? "Chat is on" : "Chat is off"
        }
    }
    private func confirmedVoiceStatusRead() {
        // A fresh positive command/status result outranks an older queued observer read.
        guard voice.connected else { return }
        voiceStatusRefresh.confirmedLocalState(active: true, at: ProcessInfo.processInfo.systemUptime)
    }
    private func scheduleObservedVoiceEnd() {
        guard voiceStatusRefresh.pending, voiceStatusTask == nil, !quitting else { return }
        voiceStatusTask = Task { @MainActor [weak self] in
            // One observer read can emit End(old) then Active(new). Coalesce that
            // actor job before changing the cache, without a timer or busy window.
            await Task.yield()
            guard let self else { return }
            self.voiceStatusTask = nil
            guard !Task.isCancelled,
                  self.voiceStatusRefresh.takeIfIdle(!self.busy && !self.endingVoice
                    && self.voiceStartContext == nil && !self.quitting),
                  self.voice.acceptObservedEnd() else { return }
            self.voiceText = "Chat is off"
            self.microphone = .muted
            // A call ending must not replace an unrelated capture error or dock wait.
            if ["Chat on", "Listening", "Off"].contains(self.status) { self.showListening() }
            self.lastEvent = "Chat is off"
            Diagnostics.shared.record("voice.status.observed_end")
        }
    }
    private func beginVoice(trigger: String, wakeRange: Range<Int>? = nil, receipt: UUID? = nil, opening: VoiceStartContext? = nil) {
        guard enabled, detectionRunning, !busy, !quitting else { finishCommand(receipt, .failedBeforeDispatch); return }
        // Reserve synchronously so an end phrase arriving before this Task's
        // first turn cancels the queued opening instead of starting a second action.
        busy = true
        // Acknowledge the request before scheduling Voice work. The sound does
        // not mean Codex connected, and the busy reservation prevents reentry.
        // OI194: a spoken Wake (receipt) already played this cue at its start.
        if receipt == nil { feedback.play(PhraseSlot.wakePhrase.cue) }
        // A repeated wake may reuse the current call. Finish its previous
        // opening first; an unpublished reuse buffer must not strand that file.
        finishStartupSpeech(preserveRequested: true)
        finishedStartupObservation = nil
        let context = opening ?? VoiceStartContext()
        if let receipt {
            armSpokenOpening(context, receipt: receipt)
            armSkydiveStop(context, receipt: receipt)
        }
        voiceStartContext = context
        startupUsesCommandContext = commandContext.hasPrefix && wakeRange != nil
        startupSpeech = StartupSpeechBuffer(id: context.id, text: startupUsesCommandContext ? commandContext.startupText(with: transcript) : transcript, wakeRange: wakeRange, patterns: patterns(for: .wakePhrase), repeatCounts: CommandRepetition.enabled("wakePhrase"))
        context.prepareNewCall = { [weak self, weak context] in
            guard let self, let context, self.voiceStartContext === context,
                  var capture = self.startupSpeech, capture.id == context.id else { return }
            capture.markPublished(); self.startupSpeech = capture
            self.lastStartupSpeechID = context.id
            let saved = await self.startupSpeechFile.begin(id: context.id, text: capture.text, truncated: capture.truncated,
                                                         reusedThread: context.reusedThread)
            if !saved, self.startupSpeech?.id == context.id { self.startupSpeech = nil }
            if saved { Diagnostics.shared.record("voice.startup_speech.started", info: ["request": context.id.uuidString]) }
        }
        voiceTask = Task { await openVoice(trigger: trigger, context: context, receipt: receipt) }
    }
    // Ethan wants Skydive stopped just before a spoken Wake starts a new call.
    // A button, shortcut, repeat, or returning to an existing call never owns this action. — GPT-6.3 Astra
    private func armSkydiveStop(_ context: VoiceStartContext, receipt: UUID) {
        guard stopSkydiveBeforeVoice, let command = customScriptPhrases?.skydiveStop else { return }
#if DEBUG
        guard !Diagnostics.hasControlFixtureEnvironment else { return }
#endif
        context.beforeSpokenStart = { [weak self, weak context] in
            guard let self, let context, self.voiceStartContext === context,
                  self.enabled, self.detectionRunning, !self.quitting, !Task.isCancelled else { throw CancellationError() }
            guard self.stopSkydiveBeforeVoice, self.customScriptPhrases?.skydiveStop == command,
                  !self.commandFixtureRefuses("customScript") else { return }
            guard !self.runningCustomScript else {
                Diagnostics.shared.record("voice.skydive.stop", info: ["result": "busy"])
                return
            }
            let start = Diagnostics.now
            // Leave at least half of any remaining first-dispatch budget for Voice. — GPT-6.3 Astra
            let timeout = min(0.6, self.repetitions.dispatchDeadline(for: receipt).map { ($0 - start) / 2 } ?? 0.6)
            self.runningCustomScript = true
            defer { self.runningCustomScript = false }
            let result = await SkydiveStopAttempt().run(command, timeout: timeout)
            Diagnostics.shared.record("voice.skydive.stop", numbers: ["ms": (Diagnostics.now - start) * 1000],
                                      info: ["result": result])
        }
    }
    // A spoken Wake step's permission and effect hooks, shared by its first step (beginVoice) and
    // each repeat (repeatWake). Moved from beginVoice; finding 8 adds the repeat use and marks the
    // context's effect evidence at the launch/navigation hook. — Claude Opus 5.5
    private func armSpokenOpening(_ context: VoiceStartContext, receipt: UUID) {
        let previousCheck = context.beforeRemoteDispatch
        let permission = repetitions.dispatchPermission(for: receipt)
        context.beforeRemoteDispatch = {
            try previousCheck?()
            guard let permission else { throw CancellationError() }
            try permission.check()
        }
        context.didLaunchApplication = { [weak self, weak context] in
            context?.didDispatchEffect()
            self?.repetitions.didDispatch(receipt)
        }
    }
    private func openVoice(trigger: String, context: VoiceStartContext, requiresListening: Bool = true, receipt: UUID? = nil) async {
        let previousCommand = latestCommandID
        defer { finishCommand(receipt, .unknown) }
        guard enabled || !requiresListening, !quitting, !Task.isCancelled else {
            if voiceStartContext === context {
                if startupSpeech?.id == context.id { finishStartupSpeech(preserveRequested: false) }
                voiceStartContext = nil
                if !endingVoice { busy = false }
            }
            return
        }
        refreshShortcutNotice()
        let token = generation
        busy = true; error = nil; status = "Connecting"; detail = "Opening chat…"; lastEvent = trigger
        defer {
            // The native window appeared, but ASR may only have produced the
            // beginning of the request. Keep capturing through its utterance
            // boundary. Ordinary confirmation errors can also leave a call alive.
            if var capture = startupSpeech, capture.id == context.id {
                if context.requestedNewCall && (!Task.isCancelled || context.preserveCallOnCancellation) {
                    let complete = capture.markVoiceOpened()
                    startupSpeech = capture
                    recordStartupSnapshot(capture, event: "opened", inputCharacters: transcript.count)
                    if complete { finishStartupSpeech(preserveRequested: true, boundary: .utterance) }
                } else { finishStartupSpeech(preserveRequested: false) }
            }
            if voiceStartContext === context { voiceStartContext = nil }
            if generation == token { busy = false; refreshShortcutNotice() }
        }
        do {
            // Refresh native state on each explicit wake, including after a
            // call was closed in Codex, rather than trusting our cached state.
            let spotifyCall = spotifyVolume.callEpoch
            let openedMicrophone = try await voice.start(context: context)
            try Task.checkCancellation()
            guard enabled || !requiresListening, generation == token else { return }
            // Finding 8: a spoken step binds/checks its occurrence's call and claims its permission
            // right before the unmute key (the real effect). Its first step binds the call it found;
            // a later count must find that same call. Manual wakes (no scheduler receipt) pass nil.
            // — Claude Opus 5.5
            let spoken = receipt.flatMap(repetitions.spokenEndRequest(for:))
            let beforeUnmute: (() async throws -> Void)? = spoken.map { spoken in { [weak self] in
                // A refused unmute leaves the call exactly as it is. Without this, the
                // CancellationError path of recoverFromStartFailure would stop() — i.e. END — the
                // confirmed call this step only meant to unmute.
                func refuse(_ error: Error) -> Error { context.keepCall(refusing: error) }
                guard let self else { throw refuse(CancellationError()) }
                guard spoken.binding.admit(await self.voice.currentCallIdentity()) else { throw refuse(SpokenCallReplaced()) }
                // A step that already launched/navigated/started owns its follow-up unmute (as for
                // launch readiness); otherwise the unmute is the first effect and claims here.
                guard !context.hasDispatched else { return }
                guard let permission = spoken.permission else { throw refuse(CancellationError()) }
                do { try permission.claimDispatch() } catch { throw refuse(error) }
            } }
            var unmuted = false
            if let openedMicrophone, openedMicrophone != .listening {
                unmuted = try await voice.setMicrophone(.listening, beforeUnmute: beforeUnmute)
            }
            // A step that needed no unmute still binds the call it found (first step only; a bound
            // later count is unaffected by this read because it made no effect). — Claude Opus 5.5
            if let spoken, spoken.binding.state == .unbound { _ = spoken.binding.admit(await voice.currentCallIdentity()) }
            try Task.checkCancellation()
            guard enabled || !requiresListening, generation == token else { return }
            if openedMicrophone != nil, !context.requestedNewCall {
                spotifyVolume.confirmMicrophoneMute(false, in: spotifyCall)
            }
            voiceStatusRefresh.confirmedLocalState(active: true, at: ProcessInfo.processInfo.systemUptime)
            // Finding 8: only a real launch/navigation/Start/unmute retires the repeat deadline;
            // observing an already-listening call confirms without dispatch. — Claude Opus 5.5
            finishCommand(receipt, .confirmed, hasDispatched: context.hasDispatched || unmuted)
            microphone = openedMicrophone == nil ? nil : .listening; voiceText = "Chat is on"; status = "Chat on"
            detail = openedMicrophone == nil ? "Chat is open. Check the microphone in Codex." : "Say \(spokenEndPhrase) to end chat."; lastEvent = trigger
            if modelBarLaunch.pending != nil {
                lastEvent = CodexChatSpeed.Result(status: "unconfirmed", thread: nil, speed: nil, model: nil).message
            }
        } catch {
            Diagnostics.shared.failure("voice.open.failed", error)
            await voice.recoverFromStartFailure(error, context: context)
            guard generation == token, enabled || !requiresListening else { return }
            showListening()
            // A refused repeat (finding 8) sent nothing and left the call alone; its receipt reports
            // it, without an error banner. — Claude Opus 5.5
            if !(error is CancellationError), !(error is SpokenCallReplaced) { reportVoiceFailure(error, receipt: receipt, command: PhraseSlot.wakePhrase.settingsTitle, previous: previousCommand) }
        }
    }
    // Ethan's AFTER-launch model/speed setup is separate from starting Voice. Reuse the
    // existing identity observer, never infer the target from whichever chat is in front.
    // The previous shortcut-only launch omitted this step. Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    private func applyPendingModelBarSpeed() {
        guard !quitting, let launchID = postLaunchID,
              modelBarLaunch.pending != nil || voiceChatCreation.pending != nil || reusedStartup != nil else { return }
        guard modelBarLaunchTask == nil else { modelBarReadinessChanged = true; return }
        modelBarReadinessChanged = false
        modelBarLaunchTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.postLaunchID == launchID, self.modelBarLaunch.pending == nil,
                   self.voiceChatCreation.pending == nil, self.reusedStartup == nil { self.postLaunchID = nil }
                self.modelBarLaunchTask = nil
                if self.modelBarReadinessChanged { self.applyPendingModelBarSpeed() }
            }
            guard self.postLaunchID == launchID, !Task.isCancelled, !self.quitting else { return }
            var state = await Task.detached { VoicePeerControl.localStatus() }.value
            guard self.postLaunchID == launchID, !Task.isCancelled, !self.quitting else { return }
            // Both consumers must see the same input baseline. Previously the creation
            // tracker was irreversibly cancelled before input settled. — GPT-6.3 Astra
            let currentInput = CodexChatSpeed.physicalInputCounters()
            if let started = self.modelBarLaunch.pending, started.input != currentInput {
                // `changed` names which counters moved (key / mouse kinds only), so a
                // future cancellation shows whether it was a keypress or a click.
                // The baseline already includes H Chat's own Start keypress
                // (NativeVoice.settleOwnShortcutInput), so this is genuine input.
                let changed = started.input.map { CodexChatSpeed.changedInputs(from: $0, to: currentInput) } ?? "no_baseline"
                // BUG FIX (4 Dec 2026): a click during a slow Codex start used to
                // cancel here at once (18:11 call: Codex took 15.6 s to open,
                // one left click, no Ultrafast). Now wait for input to go quiet and
                // continue only if Codex is still in front; otherwise cancel as
                // before. See ModelBarStartupInputSettle. — Claude Opus 5.5
                let settle = await ModelBarStartupInputSettle.wait(codexPID: started.pid,
                    deadline: started.sent.addingTimeInterval(30), still: { [weak self] in
                        guard let self else { return false }
                        return self.postLaunchID == launchID && !self.quitting && !Task.isCancelled
                            && self.modelBarLaunch.pending != nil
                    })
                guard self.postLaunchID == launchID, !Task.isCancelled, !self.quitting else { return }
                guard case .settled(let quietInput) = settle, self.modelBarLaunch.pending != nil else {
                    self.modelBarLaunch.cancel()
                    self.voiceChatCreation.cancel()
                    self.newVoiceHandoff = nil
                    self.startupCommand = nil
                    Diagnostics.shared.record("voice.model_bar.after_launch", info: ["outcome": "physical-input-changed",
                        "changed": changed, "settle": settle.label])
                    self.finishPostLaunchIfIdle()
                    return
                }
                // The settled reading is the new "no further input" baseline for
                // navigation and for every Model Bar phase below.
                guard let baseline = started.input, self.voiceChatCreationInput == baseline,
                      self.voiceChatCreation.acceptSettledInput(from: baseline, to: quietInput, at: Date()) else {
                    self.modelBarLaunch.cancel()
                    self.voiceChatCreation.cancel()
                    self.newVoiceHandoff = nil
                    self.startupCommand = nil
                    self.finishPostLaunchIfIdle()
                    Diagnostics.shared.record("voice.defaults.interrupted", info: ["stage": "input"])
                    return
                }
                self.voiceChatCreationInput = quietInput
                self.modelBarLaunch.rebaseline(quietInput)
                Diagnostics.shared.record("voice.model_bar.input_settled", info: ["changed": changed])
                // The settle wait can take seconds; never act on the call state
                // read before it.
                state = await Task.detached { VoicePeerControl.localStatus() }.value
                guard self.postLaunchID == launchID, !Task.isCancelled, !self.quitting else { return }
            }
            await self.observeLaunchedVoiceChat(state, launchID: launchID)
            guard self.postLaunchID == launchID, !Task.isCancelled, !self.quitting else { return }
            guard self.modelBarLaunch.pending != nil else {
                await self.performStartupCommand(launchID)
                self.finishPostLaunchIfIdle()
                return
            }
            if self.voiceChatCreation.pending == nil, self.newVoiceHandoff == nil {
                self.modelBarLaunch.cancel()
                self.finishPostLaunchIfIdle()
                Diagnostics.shared.record("voice.defaults.creation_unconfirmed")
                return
            }
            // Show the genuinely identified new chat before requiring its rendered
            // title/composer. The previous gate could wait on an unopened chat.
            // Ethan's requested startup ordering. — GPT-6.1 Sol
            guard let bound = self.newVoiceHandoff, state.status == .active, let live = state.call else { return }
            guard bound.call == live, bound.input == CodexChatSpeed.physicalInputCounters() else {
                self.modelBarLaunch.cancel()
                self.newVoiceHandoff = nil
                self.startupCommand = nil
                return
            }
            if let call = self.modelBarLaunch.takeNavigation(state, at: Date()) {
                let opened = await ModelBarVoiceSpeed.Environment().open(call)
                guard self.postLaunchID == launchID, !Task.isCancelled, !self.quitting else { return }
                guard opened else {
                    self.modelBarLaunch.cancel()
                    Diagnostics.shared.record("voice.model_bar.after_launch", info: ["outcome": "navigation-unconfirmed"])
                    self.newVoiceHandoff?.delegateUnattempted()
                    await self.performStartupCommand(launchID)
                    return
                }
                state = await Task.detached { VoicePeerControl.localStatus() }.value
                guard self.postLaunchID == launchID, !Task.isCancelled, !self.quitting else { return }
            }
            let titleReady = await Task.detached {
                state.call.flatMap { try? CodexChatSpeed.uniqueTitle(thread: $0.thread, database: VoiceTimeline.databaseURL()) } != nil
            }.value
            guard self.postLaunchID == launchID, !Task.isCancelled, !self.quitting else { return }
            guard let opening = self.modelBarLaunch.pending else { return }
            let previousGate = self.modelBarLaunch.readiness
            // A catalogue update can trail the call identity. Wait for the same
            // creation event rather than consuming its one setup attempt early.
            guard self.voiceChatCreation.pending == nil else { return }
            let selected = self.modelBarLaunch.take(state, at: Date(), composerReady: titleReady)
            // Retain the actual gate, once per transition, without logging titles or body text
            // or adding another read/poller. Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            if self.modelBarLaunch.readiness != previousGate {
                Diagnostics.shared.record("voice.model_bar.readiness", info: ["gate": self.modelBarLaunch.readiness.rawValue,
                    "identity": state.status.rawValue, "title_ready": String(titleReady)])
            }
            self.finishPostLaunchIfIdle()
            guard let call = selected else {
                // A confirmed start can have a late title. An optional command
                // uses the exact call independently of Model Bar readiness.
                if state.call == bound.call && state.status == .active { await self.performStartupCommand(launchID) }
                return
            }
            guard self.postLaunchID == launchID, !Task.isCancelled, !self.quitting else { return }
            guard let handoff = self.newVoiceHandoff, handoff.call == call,
                  handoff.input == CodexChatSpeed.physicalInputCounters() else {
                self.newVoiceHandoff = nil
                self.startupCommand = nil
                Diagnostics.shared.record("voice.defaults.interrupted", info: ["stage": "call-or-input"])
                return
            }
            let result = await ModelBarVoiceSpeed.perform(call: call, speed: nil, modelPolicy: .configured,
                target: handoff.target, expiresAt: handoff.deadline, expectedInput: opening.input, alreadyOpened: true,
                valid: { [weak self] in self?.postLaunchID == launchID && self?.quitting == false && self?.newVoiceHandoff?.call == call })
            guard self.postLaunchID == launchID, !Task.isCancelled, !self.quitting, self.newVoiceHandoff?.call == call else { return }
            self.newVoiceHandoff?.finish(result)
            self.lastEvent = result.succeeded
                ? (self.newVoiceHandoff?.remaining?.isEmpty == true ? "Voice settings confirmed for the next turn." : "Voice model and reasoning set. The startup skill can set the speed.")
                : result.message
            Diagnostics.shared.record("voice.model_bar.after_launch", info: ["outcome": result.status,
                "selected": result.speed?.rawValue ?? "unverified", "effective_first_turn": "unverified"])
            await self.performStartupCommand(launchID)
        }
    }

    private func observeLaunchedVoiceChat(_ state: VoicePeerReceipt, launchID: UUID) async {
        guard postLaunchID == launchID else { return }
        let now = Date()
        if voiceChatCreation.pending != nil {
            let uninterrupted = voiceChatCreationInput == CodexChatSpeed.physicalInputCounters()
            // Bind the first new identity before the metadata read suspends.
            _ = voiceChatCreation.observe(state, metadata: nil, uninterrupted: uninterrupted, at: now)
            if let pending = voiceChatCreation.pending, let call = pending.call {
                let metadata = await Task.detached { VoiceChatReuseMetadata.live(thread: call.thread) }.value
                guard postLaunchID == launchID, !Task.isCancelled, !quitting else { return }
                if let thread = voiceChatCreation.observe(state, metadata: metadata,
                    uninterrupted: voiceChatCreationInput == CodexChatSpeed.physicalInputCounters(), at: Date()) {
                    if let input = voiceChatCreationInput, let generation = startupCommandGeneration,
                       !voiceStartupActions.commandID.isEmpty {
                        startupCommand = VoiceStartupCommand(launch: launchID, call: call, generation: generation,
                            input: input, deadline: pending.sent.addingTimeInterval(30), commandID: voiceStartupActions.commandID)
                    }
                    if !voiceStartupActions.applyDefaults {
                        modelBarLaunch.cancel()
                    } else if let opening = modelBarLaunch.pending, let input = opening.input,
                       let target = newVoiceDefaults.resolved(in: NewVoiceDefaults.catalog()) {
                        newVoiceHandoff = .init(call: call, input: input, deadline: opening.sent.addingTimeInterval(30),
                                                preferences: newVoiceDefaults, target: target)
                        if !ModelBarVoiceSpeed.configuredAvailable {
                            newVoiceHandoff?.delegateUnattempted()
                            modelBarLaunch.cancel()
                            lastEvent = "Voice setup needs the startup skill or an updated Model Bar."
                        }
                    } else if voiceStartupActions.applyDefaults {
                        modelBarLaunch.cancel()
                        lastEvent = "Couldn’t confirm the model and reasoning for this Voice chat."
                    }
                    UserDefaults.standard.set(thread.uuidString.lowercased(), forKey: VoiceChatReuseSettings.rememberedKey)
                    Diagnostics.shared.record("voice.reuse.remembered", info: ["thread": thread.uuidString.lowercased()])
                }
            }
            if voiceChatCreation.pending == nil { voiceChatCreationInput = nil }
        }
        if let pending = reusedStartup, state.status == .active, let call = state.call {
            guard pending.input == CodexChatSpeed.physicalInputCounters(), call.thread == pending.thread, call.pid == pending.pid,
                  let started = state.startedAtMilliseconds,
                  Double(started) >= pending.sent.timeIntervalSince1970 * 1000 else {
                startupSpeechFile.cancel(id: pending.id); reusedStartup = nil
                modelBarLaunch.cancel()
                Diagnostics.shared.record("voice.reuse.identity_unconfirmed")
                return
            }
            let binding = StartupSpeechFile.ReusedCall(thread: call.thread, session: call.session, pid: call.pid, startedAtMilliseconds: started)
            if await startupSpeechFile.bindReusedCall(id: pending.id, call: binding), postLaunchID == launchID, reusedStartup?.id == pending.id {
                reusedStartup = nil
            }
        }
    }

    // No second speech occurrence, no parallel script runner, no default action
    // when the chosen custom command disappeared or was edited. — GPT-6.3 Astra
    private func performStartupCommand(_ launchID: UUID) async {
        guard postLaunchID == launchID, var grant = startupCommand else { return }
        startupCommand = nil
        let saved = await Task.detached { try? CustomScriptPhrases.readIfPresent()?.entries }.value
        let state = await Task.detached { VoicePeerControl.localStatus() }.value
        guard postLaunchID == launchID, !quitting, !Task.isCancelled else { return }
        guard let id = grant.take(launch: launchID, call: state, generation: customGeneration,
                                  selection: voiceStartupActions.commandID, input: CodexChatSpeed.physicalInputCounters(), now: Date()),
              !runningCustomScript, let commands = customCommands,
              saved == commands,
              startupChoices.contains(where: { $0.id == id }),
              let command = commands.first(where: { (try? $0.soundIdentity.key()) == id }),
              !commandFixtureRefuses("customScript") else {
            startupCommandStatus = "Startup command skipped. The call, command or settings changed, or another command was running."
            Diagnostics.shared.record("voice.startup_command.skipped")
            return
        }
        do {
            customScript = try command.launch { [weak self] code in
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.customScript = nil
                    self.runningCustomScript = false
                    if self.lastStartupCommandRun == launchID {
                        self.startupCommandStatus = code == 0 ? "Startup command finished." : "Startup command exited with status \(code)."
                    }
                    Diagnostics.shared.record("voice.startup_command.finished", numbers: ["status": Double(code)])
                }
            }
            lastStartupCommandRun = launchID
            runningCustomScript = true
            startupCommandStatus = "Running startup command…"
            Diagnostics.shared.record("voice.startup_command.started")
        } catch {
            startupCommandStatus = "Couldn’t start the command. Check its settings under Commands."
            Diagnostics.shared.record("voice.startup_command.failed")
        }
    }
    private var lastStartupCommandRun: UUID?

    private func finishPostLaunchIfIdle() {
        guard modelBarLaunch.pending == nil, voiceChatCreation.pending == nil, reusedStartup == nil else { return }
        modelBarLaunchExpiry?.cancel(); modelBarLaunchExpiry = nil
    }
    private func muteVoice(event: String, feedbackAlreadyPlayed: Bool = false, reserved: Bool = false, force: Bool = false, receipt: UUID? = nil) async {
        let previousCommand = latestCommandID
        defer { finishCommand(receipt, .unknown) }
        guard enabled || voice.connected || force, !busy || reserved else { return }
        cancelStartupSpeech()
        let token = generation
        let feedbackEpoch = endFeedback.activeEpoch
        busy = true; endingVoice = true
        defer {
            endingVoice = false
            if generation == token { busy = false; voiceTask = nil; refreshShortcutNotice() }
        }
        do {
            // Finding 7: a spoken step carries its occurrence's permission and call binding to the
            // native End; a manual End (no scheduler receipt) passes nil and is unchanged. Only a
            // real End send retires the repeat deadline: an already-off observation confirms
            // without dispatch, so a late count of the same phrase can't end a newer call.
            // — Claude Opus 5.5
            let ended = try await voice.endIfPresent(request: receipt.flatMap(repetitions.spokenEndRequest(for:)))
            finishCommand(receipt, voice.endSentUnverified ? .submitted : .confirmed, hasDispatched: ended)
            guard generation == token else { return }
            if voice.endSentUnverified { showListening(); lastEvent = "End shortcut sent. Its effect is unverified."; return }
            voiceStatusRefresh.confirmedLocalState(active: false, at: ProcessInfo.processInfo.systemUptime)
            showListening(); lastEvent = ended ? event : "Heard \(spokenEndPhrase) · Codex Voice is already off"
            if ended, !feedbackAlreadyPlayed, endFeedback.claimConfirmedEnd(for: feedbackEpoch) { feedback.play(PhraseSlot.sleepPhrase.cue) }
        } catch is SpokenCallReplaced {
            // Finding 7: this count found a different call than its first step, so it sent nothing
            // and leaves that call running. Not an error banner: the receipt reports it. — Claude Opus 5.5
            Diagnostics.shared.record("voice.end.spoken_refused", info: ["reason": "different_call"])
            finishCommand(receipt, .failedBeforeDispatch, hasDispatched: false)
            guard generation == token else { return }
            showListening()
        } catch is CancellationError where receipt.flatMap(repetitions.spokenEndRequest(for:)) != nil {
            // A spoken step cancelled or expired inside the native read/activation, before the End
            // send. A manual End's cancellation keeps the generic path below.
            Diagnostics.shared.record("voice.end.spoken_refused", info: ["reason": "permission"])
            finishCommand(receipt, .failedBeforeDispatch, hasDispatched: false)
            guard generation == token else { return }
            showListening()
        } catch {
            Diagnostics.shared.failure("voice.end.failed", error)
            // NativeVoice already retried its exact End control. Starting a
            // second whole stop cycle delays the error and doubles the wait.
            guard generation == token else { return }
            showListening(); reportVoiceFailure(error, receipt: receipt, command: PhraseSlot.sleepPhrase.settingsTitle, previous: previousCommand)
            if case BridgeError.endUnconfirmed = error {
                microphone = nil
                voiceText = "Codex Voice status unknown"
            }
        }
    }
    private var latestCommandLevel = 0.0
    // The loudest MEASURED input level since the recognizer's current segment began (0 when it
    // was all quiet). Cleared at every provider boundary (onSession) and listening stop; set only
    // from real audio frames in onAudioActivity, and kept across revisions inside the segment.
    // A refused join resets the command detectors mid-segment; this lets them keep speech that
    // was genuinely heard in this segment, never speech inferred from words. The listener runs
    // onSession BEFORE the boundary frame's own audio callback, so a re-prime at a loud onset
    // still records that onset here. — Claude Opus 5.5
    private var segmentSpeechLevel = 0.0
    private func updateCommandAudio(level: Double, seconds: Double, at audioTime: Double) {
        standaloneWake.audio(level: level, seconds: seconds, at: audioTime)
        for action in VoiceAudioPhrase.allCases { audioPhraseDetectors[action, default: StandaloneWake()].audio(level: level, seconds: seconds, at: audioTime) }
        videoPhraseDetectors.audio(level: level, seconds: seconds, at: audioTime)
        zoomPhraseDetectors.audio(level: level, seconds: seconds, at: audioTime)
        musicPhraseDetector.audio(level: level, seconds: seconds, at: audioTime)
        nextTrackDetector.audio(level: level, seconds: seconds, at: audioTime)
        historyDetectors.audio(level: level, seconds: seconds, at: audioTime)
        showVoiceDetector.audio(level: level, seconds: seconds, at: audioTime)
        snapDetector.audio(level: level, seconds: seconds, at: audioTime)
        showTranscriptionDetector.audio(level: level, seconds: seconds, at: audioTime)
        agentFlowDetector.audio(level: level, seconds: seconds, at: audioTime)
        stopAgentFlowDetector.audio(level: level, seconds: seconds, at: audioTime)
        sendAgentFlowDetector.audio(level: level, seconds: seconds, at: audioTime)
        if !lightPatterns.isEmpty { lightDetector.audio(level: level, seconds: seconds, at: audioTime) }
        notificationChatDetector.audio(level: level, seconds: seconds, at: audioTime)
        switchInputDetector.audio(level: level, seconds: seconds, at: audioTime)
        switchInputNamedDetector.audio(level: level, seconds: seconds, at: audioTime)
        showChatDetector.audio(level: level, seconds: seconds, at: audioTime)
        spotifyVolumeDetector.audio(level: level, seconds: seconds, at: audioTime)
        speedDetector.audio(level: level, seconds: seconds, at: audioTime)
        setZoomDetector.audio(level: level, seconds: seconds, at: audioTime)
        outputVolumeDetector.audio(level: level, seconds: seconds, at: audioTime)
        brightnessDetector.audio(level: level, seconds: seconds, at: audioTime)
        colourDetector.audio(level: level, seconds: seconds, at: audioTime)
        youtubeVolumeDetector.audio(level: level, seconds: seconds, at: audioTime)
        speakerOutputDetector.audio(level: level, seconds: seconds, at: audioTime)
        appCommandDetector.audio(level: level, seconds: seconds, at: audioTime)
        endPhrase.audio(level: level, seconds: seconds, at: audioTime)
    }
    private func heard(_ text: String, timings: [(word: String, start: Double, end: Double)]) {
        guard enabled else { return }
        let changed = transcript != text, previousPrefix = transcriptCommandPrefix
        // Timing-only revisions can grant or revoke a measured join. Publish either change;
        // unchanged words must not leave an old parameter style visible. — GPT-6.1 Sol
        defer { if !changed && previousPrefix != transcriptCommandPrefix { objectWillChange.send() } }
        // A rewritten transcript can have a different token layout from its timing hypothesis.
        // Never attribute its command to an unrelated word in the previous timing batch.
        let alignedReceipt = timings.map(\.word) == PhraseMatcher.words(text)
        receiptWordEnds = alignedReceipt ? timings.map(\.end) : []
        let transcriptDate = Date()
        if let next = pendingTranscriptBatchID, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            transcriptResults.removeAll()
            transcriptBatchID = next; transcriptStartedAt = transcriptDate; pendingTranscriptBatchID = nil
        }
        if saveTranscripts {
            archive.update(text, model: runningSpeechModel.rawValue, microphone: inputs.selectedName,
                           at: transcriptDate, contextID: transcriptBatchID, startedAt: transcriptStartedAt)
        }
        if changed {
            let revised = !transcriptResults.isEmpty && !text.hasPrefix(transcript)
            transcript = text
            if revised { snapshotTranscriptResults() }
        }
        // The same words remain visible/archived under the existing preference, but reply content cannot execute ambient commands. — GPT-6.1 Sol
        guard !notificationReplies.interceptsSpeech else { return }
        let rawText = text, wasWaiting = commandContext.needsFreshWords
        if wasWaiting, let first = timings.first, timings.map(\.word) == PhraseMatcher.words(text),
           commandContext.permitSettlement(before: first, capturedAt: listener.resultCapturedAt, inputTime: listener.resultInputAudioTime,
                                           minimumGap: AppCommandDetector.finalizationSeconds, nativePoints: listener.hasAlignedNativeWordTimes) {
            // Give the retained owners the actual pre-word acoustic gap. Existing
            // completion rules, unclaimed ranges and original deadlines still apply.
            updateCommandAudio(level: 0, seconds: 0, at: commandContext.commandTime(first.start))
            checkStandaloneWake()
        }
        if !commandContext.update(text, timings: timings, capturedAt: listener.resultCapturedAt,
                                  inputTime: listener.resultInputAudioTime, nativePoints: listener.hasAlignedNativeWordTimes,
                                  forms: continuationForms, nativeTimings: listener.nativeCommandWordTimes) {
            // Missing clocks, elapsed speech, or contradictory new words end a possible join.
            let fresh = commandContext
            clearCommandOutcomeMarks()
            endPhrase.resetContext(); standaloneWake.resetContext(); resetAudioPhrases()
            commandContext = fresh
            // REGRESSION: a refused join resets the speech-heard flag after the new onset.
            // Words decoded on a quiet frame then waited for later speech and expired. The
            // controlled reproduction matches the 7 Dec 23:33:16 Show Voice miss; per-frame
            // loudness from that live event was not retained. Before d6b9cdb this reset ran at the
            // recognizer boundary, before the onset audio re-armed the detectors.
            // Restore only the speech actually MEASURED in this recognizer segment (see
            // segmentSpeechLevel). A segment with no loud frame restores nothing, so words alone
            // never count as heard speech: a malformed, expired or contradictory revision cannot
            // fabricate it. No audio duration, clock, deadline or ownership change.
            // Tests: PauseContinuationIntegrationTests
            // testShortCommandAfterRefusedJoinRunsWhenItsTextArrivesOnAQuietFrame,
            // testRefusedJoinWithoutMeasuredSpeechInTheSegmentDoesNotRun and
            // testContradictoryRevisionAfterJoinKeepsTheSegmentsMeasuredOnset.
            // Found/fixed by Claude Opus 5.5; historical qualification by GPT-6.1 Sol;
            // measured-only correction from GPT-6.2 Astra's delta review.
            if segmentSpeechLevel >= 0.02 {
                updateCommandAudio(level: segmentSpeechLevel, seconds: 0, at: commandContext.commandTime(latestAudioTime))
            }
        }
        if wasWaiting && !commandContext.needsFreshWords {
            updateCommandAudio(level: latestCommandLevel, seconds: 0, at: commandContext.commandTime(latestAudioTime))
        }
        updateCommandOwners()
        // Keep collecting while a keyword waits for its audio pause. An accepted
        // End below cancels the startup file before dispatching the native command.
        if var capture = startupSpeech {
            let previous = capture.text
            capture.observe(startupUsesCommandContext ? commandContext.startupText(with: rawText) : rawText); startupSpeech = capture
            if changed { recordStartupSnapshot(capture, event: "recognition", inputCharacters: text.count) }
            // Only the opening's own revisions; other transcript edits don't touch the file.
            if capture.published, capture.text != previous {
                startupSpeechFile.update(id: capture.id, text: capture.text, truncated: capture.truncated)
            }
        } else if changed, let finished = finishedStartupObservation {
            finishedStartupObservation = nil
            let elapsed = Diagnostics.now - finished.at
            if elapsed <= StartupSpeechBuffer.openLimitSeconds {
                Diagnostics.shared.record("voice.startup_speech.recognition_after_finish",
                    numbers: ["seconds_after_finish": elapsed, "input_characters": Double(text.count)],
                    info: ["request": finished.id.uuidString])
            }
        }
    }
    // A recognizer can stop delivering events after its last word. Reconsider only
    // that measured tail once. A revision, new word, call, configuration or capture
    // invalidates the check. The detector still owns all matching and dispatch.
    private func trailingPause(_ ending: CommandEnding, scope: CommandPlaybackEvidence.Scope,
                               clock: SpeechOccurrenceTimings) -> CommandEnding.TailPause? {
        guard let candidate = ending.measuredTail(clock: clock),
              let identity = CommandPlaybackEvidence.identity(candidate, words: ending.words, clock: clock) else {
            pendingPause = nil
            return nil
        }
        if let pendingPause, pendingPause.scope == scope, pendingPause.identity == identity { return pendingPause.pause }
        pendingPause = nil
        guard let deadline = listener.liveFrameDeadline, deadline.isFinite, deadline > Diagnostics.now,
              let capturedAt = listener.resultCapturedAt, capturedAt.isFinite else { return nil }
        let call = receiptSession, input = listener.resultInputAudioTime, decoded = ending.hasDecodedProgress
        let pause = CommandEnding.TailPause(candidate)
        let delay = ending.destinationDelay(candidate)
        let task = Task { @MainActor [weak self] in
            do {
                let start = Diagnostics.now
                try await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                // A playing reply may arrive after the one-shot check was armed.
                // Wait only the remainder on this same task, with the original
                // owner and deadline. Browser replies never send commands.
                if candidate.key == PhraseSlot.backPhrase.rawValue,
                   let current = self?.commandContext.sequence?.ending, current.tailPause === pause {
                    let remaining = current.tailDelay(candidate, clock: clock) - (Diagnostics.now - start)
                    if remaining > 0 { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
                }
            } catch { return }
            guard let self, !Task.isCancelled, self.pendingPause?.pause === pause,
                  self.commandContext.sequence?.ending.tailPause === pause,
                  !self.quitting, self.enabled, self.detectionRunning, !self.notificationReplies.interceptsSpeech,
                  !self.commandContext.needsFreshWords, self.receiptSession == call,
                  self.listener.commandCaptureGeneration == scope.capture,
                  self.commandContext.customGroup == scope.group, self.timingConfigurationGeneration == scope.settings,
                  Diagnostics.now <= deadline,
                  !self.commandContext.claimedByBuiltIn(in: candidate.range),
                  !self.commandContext.claimedByCustom(in: candidate.range) else { return }
            @MainActor func checkEnding() {
                pause.elapsed = true
                defer { pause.elapsed = false }
                self.checkStandaloneWake(acceptsChainedCustoms: true)
            }
            #if DEBUG
            if self.hasCommandFixtureHome {
                self.listener.commandFixtureClock(capturedAt: capturedAt, deadline: deadline,
                    inputAudioTime: input, perform: checkEnding)
                return
            }
            #endif
            // Don't run ahead of audio waiting to be transcribed.
            guard self.listener.canHandoffCurrentCapture else { return }
            // If fresh audio has arrived since this timer started, a decoder may
            // still be holding the next word. Only decoded progress can close it.
            if decoded && self.listener.resultCapturedAt != capturedAt { return }
            checkEnding()
        }
        pendingPause = PendingPause(identity: identity, scope: scope, pause: pause, task: task)
        return pause
    }

    private func updateCommandOwners() {
        let text = commandContext.text, timings = commandContext.spans
        let words = PhraseMatcher.words(text)
        let currentTiming = timingOwnership
        var timing = currentTiming.keys
        timing.insert(PhraseSlot.sendAgentFlowPhrase.rawValue)
        // The requested title can contain End/mute/video phrases. Preserve real
        // transcription/startup capture while ambient detectors receive no title
        // words to execute during this direct named-chat request. — GPT-6.1 Sol
        // R9 (Astra finding 2): each parsed value carries its real owner, trigger and match kind
        // from its own parser, so the resolver never assigns it to another same-start trigger.
        // R12 F6/G4: through the one shared source the transcript highlighter also reads.
        snapMatches = NamedWindowSnap.matches(words: words, suffixes: windowSizeSuffixes,
            spellings: appNameSpellings, running: { desktopCommands.snapCandidates }, custom: customScriptPhrases)
        let registered = phrasePatterns
        let completeArguments = ValueArgumentEvidence.arguments(in: text, timings: timings, patterns: registered)
        // LITERAL POLICY: one shared sequence from the actual enabled registry, including full
        // dynamic microphone and speaker names, resolves which owner each span belongs to for
        // every detector below. Saved custom scripts keep their own exact-literal owner and
        // configuration-time conflict checks in this slice. — Claude Opus 5.5
        var commandSequence = DirectCommandSequence(text: text, timings: timings,
            patterns: registered, arguments: completeArguments, refusing: commandContext.contestedVolumeArguments(completeArguments),
            timing: timing, counts: Set(commandTimingKeys.filter { $0 != PhraseSlot.sendAgentFlowPhrase.rawValue && CommandRepetition.enabled($0) }),
            utteranceStart: commandContext.sentenceBeginning, rejectionWords: commandRejectionWords,
            utteranceEnded: commandContext.finalized)
        commandContext.sequence = commandSequence
        let fullClock = commandContext.occurrenceTimings
        let sentenceBreaks = CommandEnding.sentenceBreaks(in: fullClock, words: words)
        showChatDetector.update(text, at: Diagnostics.now, patterns: showChatPrefixes, timings: timings) { range in
            // A pause in “Open app Show Chat” may make the name sound like a new command.
            // Ask the app parser about that occurrence without consuming or dispatching it.
            if commandContext.claimedByApp(in: range) { return true }
            var preview = appCommandDetector
            preview.update(text, at: Diagnostics.now, timings: timings, occurrenceTimings: fullClock)
            let candidates = pollAppCommands(&preview)
            return candidates.contains { candidate in
                guard let app = candidate.wordRange else { return false }
                return app.lowerBound < range.lowerBound && app.overlaps(range)
            } || preview.holdsPendingAppName(containing: range)
        }
        // Names/titles/customs supply their own complete ranges. A bare verb or an incomplete
        // value never becomes the next-command boundary for another owner. — GPT-6.1 Sol
        var appPreview = appCommandDetector
        appPreview.update(text, at: Diagnostics.now, timings: timings, occurrenceTimings: fullClock)
        let knownApps = pollAppCommands(&appPreview).filter { desktopCommands.hasKnownTarget($0, spellings: appNameSpellings) }
        let appRanges = knownApps.compactMap { candidate -> CommandTimingCandidate? in
            guard candidate.admittedImmediately, let range = candidate.wordRange else { return nil }
            return .init(key: HomeCommand.containing(candidate.kind.slot)?.id ?? candidate.kind.slot.rawValue, range: range)
        }
        let titleRanges = showChatDetector.pendingRequest.map { [CommandTimingCandidate(key: HomeCommand.containing(.showChatPhrase)?.id ?? PhraseSlot.showChatPhrase.rawValue, range: $0.range)] } ?? []
        let customMatches = heardCustomOccurrences(text: text, words: words, spans: timings)
        let appWords = knownApps.compactMap(\.wordRange)
        func protectedAppWords(_ range: Range<Int>) -> Bool {
            appWords.contains { $0.overlaps(range) } || appPreview.holdsPendingAppName(containing: range)
        }
        // Reuse the same exact saved-phrase scan as transcription. The old callbacks
        // still own standalone finalization and both paths share runCustomOccurrence.
        var customRanges: [CommandTimingCandidate] = customMatches.compactMap { occurrence in
            let range = occurrence.range
            let utterance = CustomCommandUtterance(words[range].joined(separator: " "), wordRange: range)
            guard let key = customTimingKey(occurrence.command), timing.contains(key),
                  fullClock.hasMeasuredWords(in: range), customScriptAdmissible(utterance, command: occurrence.command),
                  !protectedAppWords(range), !commandSequence.timingCandidates.contains(where: { $0.range.overlaps(range) })
            else { return nil }
            if !commandContext.finalized {
                if commandRejectionWords.needsFollowingContext(key, words: words, end: range.upperBound,
                    starts: commandContext.sentenceBeginnings, breaks: sentenceBreaks) { return nil }
                if customScriptPhrases?.awaitsLongerOccurrence(occurrence, in: words, fits: {
                    PhraseMatcher.closeInTime(start: $0.lowerBound, end: $0.upperBound, tokens: words, timings: timings)
                }) == true { return nil }
            }
            return .init(key: key, range: range)
        }
        for item in pendingTimedCustoms {
            let prefix = item.utterance.wordRange
            guard prefix.lowerBound >= 0, prefix.upperBound <= words.count, !protectedAppWords(prefix),
                  words[prefix].elementsEqual(PhraseMatcher.words(item.utterance.text)),
                  let command = customScriptPhrases?.command(for: item.utterance.text),
                  let key = customTimingKey(command) else { continue }
            let candidate = CommandTimingCandidate(key: key, range: prefix)
            if !customRanges.contains(candidate) { customRanges.append(candidate) }
        }
        let endRanges = pendingTimedEnds.map { CommandTimingCandidate(key: PhraseSlot.sleepPhrase.rawValue, range: $0.utterance.wordRange) }
        let bareInputRanges: [CommandTimingCandidate] = commandContext.finalized ? registered.filter { $0.registeredSlot == .switchInputPhrase }.flatMap { pattern in
            pattern.matches(in: PhraseMatcher.words(text), timings: timings).filter { $0.end == timings.count }.map {
                CommandTimingCandidate(key: PhraseSlot.switchInputPhrase.rawValue, range: $0.start..<$0.end)
            }
        } : []
        var candidates: [CommandTimingCandidate] = commandSequence.timingCandidates
        candidates.append(contentsOf: appRanges)
        candidates.append(contentsOf: titleRanges)
        candidates.append(contentsOf: customRanges)
        candidates.append(contentsOf: endRanges)
        candidates.append(contentsOf: bareInputRanges)
        var ending = commandSequence.ending
        ending.bothGaps = currentTiming.both
        ending.protectSpeak = commandTiming.protectsSpeak(enabled: commandTimingEnabled)
        ending.utteranceStarts = commandContext.sentenceBeginnings
        ending.sentenceBreaks = sentenceBreaks
        ending.finalized = commandContext.finalized
        // The running recognizer's own decoded progress can measure a final command's
        // trailing speech gap; room noise no longer holds it past its deadline. — Claude Opus 5.5
        ending.hasDecodedProgress = runningSpeechModel.hasDecodedSpeechProgress
        // Ambient detectors see only words before the protected title. Boundary proof can
        // still see a finalized whole title, but none of its data can become a command in
        // the chain. The actual title detector keeps its existing final requirement. — GPT-6.2 Sol
        let protectedTitleStart = showChatDetector.protectedPrefix?.lowerBound
        let chainCandidates = candidates.filter { candidate in
            guard let protectedTitleStart else { return true }
            if candidate.range.upperBound <= protectedTitleStart { return true }
            return commandContext.finalized && titleRanges.contains(candidate)
        }
        ending.fullClock = protectedTitleStart == nil ? nil : fullClock
        ending.completed = chainCandidates
        ending.starts = Set(chainCandidates.map { $0.range.lowerBound })
        let playbackScope = CommandPlaybackEvidence.Scope(capture: listener.commandCaptureGeneration,
            group: commandContext.customGroup, settings: timingConfigurationGeneration)
        ending.playback = commandPlayback
        commandSequence.setEnding(ending)
        commandContext.sequence = commandSequence
        // Judge only completed owners, never a title/body mention or an unknown app.
        // Save the refusal on the same physical occurrence before detectors consume it.
        for candidate in candidates where protectedTitleStart.map({ candidate.range.lowerBound < $0 || candidate.key == PhraseSlot.showChatPhrase.rawValue }) ?? true {
            if !rejectionAllows(candidate.key, range: candidate.range) {
                ending.rejected[candidate.key, default: []].append(candidate.range)
            }
        }
        ending.completed = chainCandidates.filter { ending.rejected[$0.key]?.contains($0.range) != true }
        ending.starts = Set(ending.completed.map { $0.range.lowerBound })
        commandSequence.setEnding(ending)
        commandContext.sequence = commandSequence
        // Complete neighbors can close a saved-distance rewind. A bare tail
        // remains open for a duration until the recognizer finalizes it.
        // Another rewind without the existing explicit "now" still revises it.
        let measuredRewinds = fullClock.spans.map(\.word) == ending.words ? commandSequence.savedRewindCandidates : []
        for rewind in measuredRewinds.sorted(by: { $0.range.lowerBound > $1.range.lowerBound }) {
            let end = rewind.range.upperBound
            let hasNow = end < ending.words.count && ending.words[end] == "now"
            let nextClosesRewind = ending.completed.contains { next in
                (next.key != rewind.key || hasNow) && ending.connected(rewind, to: next, clock: fullClock)
            }
            let finalTail = ending.finalized && (end == words.count || (hasNow && end + 1 == words.count))
                && ending.completed.contains { ending.connected($0, to: rewind, clock: fullClock) }
            guard nextClosesRewind || finalTail,
                  !protectedAppWords(rewind.range), !customRanges.contains(where: { $0.range.overlaps(rewind.range) }),
                  protectedTitleStart.map({ end <= $0 }) ?? true,
                  rejectionAllows(rewind.key, range: rewind.range) else { continue }
            candidates.append(rewind)
            ending.completed.append(rewind)
            ending.starts.insert(rewind.range.lowerBound)
        }
        ending.tailPause = trailingPause(ending, scope: playbackScope, clock: fullClock)
        // Playback cannot resolve a dictation recipient. Never ask the browser
        // to bypass the destination window, even when sentence timing is off.
        let reads = commandPlayback.observe(candidates.filter {
            $0.key != PhraseSlot.sendAgentFlowPhrase.rawValue && timing.contains($0.key)
        }, scope: playbackScope,
            words: words, clock: fullClock, now: Int(Date().timeIntervalSince1970 * 1000))
        ending.playback = commandPlayback
        commandSequence.setEnding(ending)
        commandContext.sequence = commandSequence
        updateTimingPresentation(candidates, ending: ending, patterns: registered, customs: customMatches)
        for read in reads {
            videoBridge.readPlayback { [weak self] playing in
                guard let self, !self.quitting, self.enabled, self.detectionRunning,
                      self.listener.commandCaptureGeneration == read.scope.capture,
                      self.commandContext.customGroup == read.scope.group,
                      self.timingConfigurationGeneration == read.scope.settings,
                      !self.notificationReplies.interceptsSpeech,
                      self.commandPlayback.complete(read, playing: playing, now: Int(Date().timeIntervalSince1970 * 1000)) else { return }
                self.updateCommandOwners()
                // The next real listener frame reconsiders these same pending words using its
                // normal original-word deadline. A browser reply itself is never a speech frame.
            }
        }
        // Keep only words before Show Chat for the previous command's repeat
        // check. An empty context cancelled it, and skipping rechecks would
        // ignore a revised “I said”. The title itself stays protected.
        // Found by Claude Opus 5.5. Fixed by GPT-6.2 Astra.
        let protectedStart = showChatDetector.protectedPrefix?.lowerBound
        let ambientText = protectedStart.map { CommandRecognitionContext.prefix(text, wordCount: $0) } ?? text
        let ambientTimings = protectedStart.map { Array(timings.prefix($0)) } ?? timings
        let occurrenceTimings = protectedStart.map { end in SpeechOccurrenceTimings(spans: Array(fullClock.spans.prefix(end)), nativePoints: fullClock.nativePoints.filter { $0 < end }) } ?? fullClock
        // Use the same literal phrase and ownership rules while Agent Flow records. Its
        // microphone ownership must not pause H Chat's existing recognizer.
        let ambientSequence = commandSequence
        standaloneWake.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        for action in VoiceAudioPhrase.allCases { audioPhraseDetectors[action, default: StandaloneWake()].update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings) }
        videoPhraseDetectors.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        zoomPhraseDetectors.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        musicPhraseDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        nextTrackDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        historyDetectors.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        showVoiceDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        snapDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        showTranscriptionDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        agentFlowDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        if !lightPatterns.isEmpty { lightDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings) }
        stopAgentFlowDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        sendAgentFlowDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        notificationChatDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        switchInputDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        switchInputNamedDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        spotifyVolumeDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        speedDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        setZoomDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        outputVolumeDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        brightnessDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        colourDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        youtubeVolumeDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        speakerOutputDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        appCommandDetector.update(ambientText, at: Diagnostics.now, timings: ambientTimings, occurrenceTimings: occurrenceTimings)
        endPhrase.update(ambientText, at: Diagnostics.now, timings: ambientTimings, commandSequence: ambientSequence, occurrenceTimings: occurrenceTimings)
        repetitions.update(ending.words, timings: fullClock.spans, boundaries: ending.repeatBoundaries,
                           nativePoints: commandContext.nativePointWords, invalidCounts: ending.invalidCounts) { key, range in
            self.permitsCommandRevision(key, range)
        }
        retireReplacedMarks(fullClock)
    }
    // MOVED FROM updateCommandOwners' scheduler callback. The reservation wrapper and
    // scheduler share the SAME existing detector ownership rule. Opus F1. — GPT-6.1 Sol
    private func permitsCommandRevision(_ key: String, _ range: Range<Int>) -> Bool {
        // The same detector owns the original direct command and any revised
        // count. Words owned by another command cannot add extra repeats.
        if key == HomeCommand.speakerOutput.id { return speakerOutputDetector.permitsFixedRepeat(in: range) }
        guard let slot = PhraseSlot(rawValue: key) else { return false }
        switch slot {
        case .wakePhrase: return standaloneWake.permitsFixedRepeat(in: range)
        case .sleepPhrase: return endPhrase.permitsFixedRepeat(in: range)
        case .zoomInPhrase: return zoomPhraseDetectors.permitsRepeat(.zoomIn, in: range)
        case .zoomOutPhrase: return zoomPhraseDetectors.permitsRepeat(.zoomOut, in: range)
        case .backPhrase: return historyDetectors.permitsRepeat(.back, in: range)
        case .forwardPhrase: return historyDetectors.permitsRepeat(.forward, in: range)
        case .nextTrackPhrase: return nextTrackDetector.permitsFixedRepeat(in: range)
        case .playMusicPhrase, .pauseMusicPhrase: return musicPhraseDetector.permitsFixedRepeat(in: range)
        case .playVideoPhrase, .pauseVideoPhrase, .rewindVideoPhrase, .rewindFivePhrase, .rewindTenPhrase:
            guard let video = VideoCommand.allCases.first(where: { $0.slot == slot }) else { return false }
            return videoPhraseDetectors.permitsRepeat(video, in: range)
        case .showVoicePhrase: return showVoiceDetector.permitsFixedRepeat(in: range)
        case .leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase: return snapDetector.permitsFixedRepeat(in: range)
        case .showTranscriptionPhrase: return showTranscriptionDetector.permitsFixedRepeat(in: range)
        case .agentFlowPhrase: return agentFlowDetector.permitsFixedRepeat(in: range)
        case .stopAgentFlowPhrase: return stopAgentFlowDetector.permitsFixedRepeat(in: range)
        case .sendAgentFlowPhrase: return sendAgentFlowDetector.permitsFixedRepeat(in: range)
        case .switchInputPhrase: return switchInputNamedDetector.permitsFixedRepeat(in: range)
        // Voice audio and app requests carry their own admission checks.
        // Values have a separate revision owner. Bare input and chat titles
        // are sealed when finalized. Retired commands have no live owner.
        case .mutePhrase, .unmutePhrase, .silentPhrase, .silencePhrase, .unsilencePhrase,
             .muteChatPhrase, .unmuteChatPhrase,
             .switchAppPhrase, .openAppPhrase, .showChatPhrase, .spotifyVolumePhrase,
             .outputVolumePhrase, .youtubeVolumePhrase, .lightBrightnessPhrase, .lightColourPhrase, .setSpeedPhrase, .setZoomPhrase, .codexWidePhrase,
             .codexWidthHalfPhrase: return false
        }
    }
    private func checkStandaloneWake(utteranceEnded: Bool = false, genuineFinals: [CustomCommandUtterance] = [],
                                     customs: [CustomCommandUtterance] = [], acceptsChainedCustoms: Bool = false) {
        var genuineFinals = genuineFinals
        var retainedEnds: [PendingTimedEnd] = []
        for item in pendingTimedEnds {
            guard let ending = commandContext.sequence?.ending else { continue }
            var proof: FinalEndingProof? = item.proof
            let decision = ending.decision(PhraseSlot.sleepPhrase.rawValue, range: item.utterance.wordRange,
                valueCountWords: nil, clock: commandContext.occurrenceTimings, logical: commandContext.spans,
                progress: commandContext.commandTime(latestAudioTime), quiet: standaloneWake.quietSeconds)
            if FinalEndingProof.consume(&proof, scope: item.proof.scope, clock: commandContext.occurrenceTimings,
                now: Diagnostics.now, owns: receiptSession == item.call && item.proof.scope.capture == listener.commandCaptureGeneration
                    && item.proof.scope.document == commandContext.customGroup && item.proof.scope.settings == timingConfigurationGeneration,
                decision: decision) != nil {
                retainSettledTimingFinal(item.proof)
                genuineFinals.append(item.utterance)
            }
            else if proof != nil { retainedEnds.append(item) }
        }
        pendingTimedEnds = retainedEnds
        var customDeliveries = customs.map { (utterance: $0, finalizedArgument: true) }
        var remaining: [PendingTimedCustom] = []
        for item in pendingTimedCustoms {
            guard let command = customScriptPhrases?.command(for: item.utterance.text), let key = customTimingKey(command),
                  let ending = commandContext.sequence?.ending else { continue }
            let clock = commandContext.occurrenceTimings
            let scope = finalTimingScope(.custom(customGeneration)), now = Diagnostics.now
            // The first real final owns its original deadline. Retire only the same capture,
            // settings and measured audio occurrence before dropping an expired proof; otherwise
            // an early scan could reconsider those words against a newer frame's deadline.
            // This is the existing occurrence claim, never a script effect. — GPT-6.1 Sol
            if now > item.proof.deadline, item.proof.scope == scope,
               let original = item.proof.audioIdentity, let current = clock.audioRange(in: item.utterance.wordRange),
               SpeechOccurrenceTimings.overlaps(original, current),
               customScriptAdmissible(item.utterance, command: command) {
                commandContext.claim(item.utterance.wordRange, action: "customScript")
                continue
            }
            var proof: FinalEndingProof? = item.proof
            let decision = ending.decision(key, range: item.utterance.wordRange, valueCountWords: nil,
                clock: commandContext.occurrenceTimings, logical: commandContext.spans,
                progress: commandContext.commandTime(latestAudioTime), quiet: standaloneWake.quietSeconds)
            if FinalEndingProof.consume(&proof, scope: scope, clock: clock,
                now: now, owns: customScriptAdmissible(item.utterance, command: command), decision: decision) != nil {
                retainSettledTimingFinal(item.proof)
                customDeliveries.append((item.utterance, true))
            } else if proof != nil { remaining.append(item) }
        }
        pendingTimedCustoms = remaining
        // A real frame can close a complete chain or a qualified decoder-measured ending
        // without manufacturing a recognizer final. The normal boundary still checks the
        // actual gap and owner; origin stays partial, so no final allowance is borrowed.
        // Nothing is retained beyond existing occurrence claims. — GPT-6.1 Sol
        if acceptsChainedCustoms, listener.resultCapturedAt != nil, listener.liveFrameDeadline != nil,
           let ending = commandContext.sequence?.ending {
            let clock = commandContext.occurrenceTimings
            let words = PhraseMatcher.words(commandContext.text)
            for candidate in ending.completed where candidate.key.hasPrefix("custom:") && ending.enabled.contains(candidate.key) {
                let range = candidate.range
                guard range.lowerBound >= 0, range.upperBound <= words.count,
                      ending.chainBoundary(candidate, clock: clock) != nil || ending.hasDecodedProgress || ending.tailPause?.elapsed == true,
                      commandBoundaryAllows(candidate.key, range: range) else { continue }
                let utterance = CustomCommandUtterance(words[range].joined(separator: " "), wordRange: range)
                if !customDeliveries.contains(where: { $0.utterance == utterance }) {
                    customDeliveries.append((utterance, false))
                }
            }
        }
        // R12 F3-ORDER: a frame refused here, or ended by End below, delivers its saved-phrase
        // completions after its own handling, exactly as the listener did before; their own
        // admission still decides. — Claude Opus 5.5
        guard enabled, detectionRunning, !notificationReplies.interceptsSpeech, !commandContext.needsFreshWords || (commandContext.canCompleteFrozen && listener.resultCapturedAt != nil) else {
            for delivery in customDeliveries {
                runCustomScript(for: delivery.utterance, finalizedArgument: delivery.finalizedArgument)
            }
            return
        }
        let transcript = commandContext.text
        defer {
            if finalValueFrame { spotifyVolumeDetector.endUtterance(); outputVolumeDetector.endUtterance(); speedDetector.endUtterance(); setZoomDetector.endUtterance(); youtubeVolumeDetector.endUtterance(); brightnessDetector.endUtterance(); colourDetector.endUtterance(); finalValueFrame = false }
        }
        // REGRESSION ORDER-R9 (Astra finding 4): every family used to reserve and start inside its
        // own poll, in a fixed family order. Next track was polled before Music, so “Pause music
        // next track” skipped before pausing (the reverse words were already in order), and a
        // request spoken before a Show Chat title started after it. Detectors are still polled
        // here in the same order (detector state only), but each accepted occurrence's
        // reservation and handler entry is added to one frame queue and run in shared word order
        // (SpokenStartQueue). This orders reservation and handler entry only: asynchronous
        // handlers (the Voice audio task, Show Chat, apps, speaker output) still finish on
        // their own executors, so a later synchronous media key can reach the system before an
        // earlier audio shortcut. End and the wake keep their own lifecycle priority outside the
        // queue; busy/lifecycle, expiry, targets and senders are unchanged and no wait is added.
        // Found by GPT-6.2 Astra; fixed by Claude Opus 5.5. — Claude Opus 5.5
        var starts = SpokenStartQueue()
        var showChatRequest: ShowChatPhrase.Request?
        if showChatDetector.protectsCommands {
            if customScriptPhrases?.command(for: transcript) == nil, commandAvailability.isEnabled(.showChatPhrase),
               let request = showChatDetector.poll(finalized: utteranceEnded || commandContext.finalized, at: Diagnostics.now, words: PhraseMatcher.words(transcript),
                    allows: { [self] in finalTimingAllows(HomeCommand.containing(.showChatPhrase)?.id ?? PhraseSlot.showChatPhrase.rawValue,
                        range: $0.range, owner: .title, proof: &titleEndingProof) }) {
                showChatRequest = request
            }
            // The title stays owned: updateCommandOwners gives every ambient owner only the
            // words before the protected prefix. A distinct complete request spoken before
            // Show Chat is no longer dropped for the whole frame. — Claude Opus 5.5
        }
        // Every listed phrase for a command shares its detector, occurrence count and sound.
        // A phrase listed for different commands keeps its first owner in PhraseConfiguration.
        let wakePatterns = patterns(for: .wakePhrase)
        var endPatterns = patterns(for: .sleepPhrase)
        for final in genuineFinals {
            if var spelling = FinalizedEndSpelling.pattern(in: final.text, finalized: true,
                presence: observedVoicePresence, hasCallIdentity: receiptSession != nil,
                eligible: !busy && !endingVoice, alternativesEnabled: similarPhrases,
                endPatterns: endPatterns,
                ownedElsewhere: isFinalEndReserved(final.text)) {
                if !commandBoundaryAllows(PhraseSlot.sleepPhrase.rawValue, range: final.wordRange) {
                    if pendingTimedEnds.count < 8, let call = receiptSession, let deadline = listener.liveFrameDeadline,
                       !pendingTimedEnds.contains(where: { $0.utterance.wordRange == final.wordRange }),
                       let proof = FinalEndingProof(scope: finalTimingScope(.finalEnd(UUID())), range: final.wordRange,
                            clock: commandContext.occurrenceTimings, deadline: deadline, now: Diagnostics.now) {
                        pendingTimedEnds.append(.init(utterance: final, call: call, proof: proof))
                        updateCommandOwners()
                    }
                    continue
                }
                spelling.finalizedOccurrence = final.wordRange
                endPatterns.append(spelling)
            }
        }
        if let endPattern = endPatterns.first, endPhrase.poll(at: Diagnostics.now, phrase: endPattern.text, similar: endPattern.similar, rejectNegated: true, ending: true, patterns: endPatterns, utteranceEnded: utteranceEnded,
            onDecision: { decision, quiet, stable in
                Diagnostics.shared.record("phrase.end.evaluated", numbers: ["quiet_s": quiet, "stable_s": stable], info: ["decision": decision])
            }),
           let endRange = endPhrase.acceptedRange, commandContext.permitsNewOccurrence(in: endRange) {
            defer {
                for delivery in customDeliveries {
                    runCustomScript(for: delivery.utterance, finalizedArgument: delivery.finalizedArgument)
                }
            }
            // Unchanged End priority: a Show Chat request heard in this frame is still requested
            // before End cancels pending work, exactly as when it ran at the top. — Claude Opus 5.5
            if let showChatRequest { requestShowChat(showChatRequest) }
            for action in VoiceAudioPhrase.allCases {
                let entries = patterns(for: action).map(\.pattern)
                if !entries.isEmpty { audioPhraseDetectors[action, default: StandaloneWake()].cancelPending(patterns: entries, endPatterns: endPatterns) }
            } // An explicit End wins over audio commands in the same transcript.
            videoPhraseDetectors.cancelPending(aliases: videoPatterns, endPatterns: endPatterns) // ...and over video commands.
            zoomPhraseDetectors.cancelPending(aliases: zoomPatterns, endPatterns: endPatterns) // ...and desktop commands.
            musicPhraseDetector.cancelPending(patterns: musicPatterns.map(\.pattern), endPatterns: endPatterns)
            nextTrackDetector.cancelPending(patterns: patterns(for: .nextTrackPhrase), endPatterns: endPatterns)
            historyDetectors.cancelPending(aliases: historyPatterns, endPatterns: endPatterns)
            showVoiceDetector.cancelPending(patterns: patterns(for: .showVoicePhrase), endPatterns: endPatterns)
            snapDetector.cancelPending(patterns: snapMatches.map(\.pattern), endPatterns: endPatterns)
            showTranscriptionDetector.cancelPending(patterns: patterns(for: .showTranscriptionPhrase), endPatterns: endPatterns)
            agentFlowDetector.cancelPending(patterns: patterns(for: .agentFlowPhrase), endPatterns: endPatterns)
            lightDetector.cancelPending(patterns: lightPatterns, endPatterns: endPatterns)
            stopAgentFlowDetector.cancelPending(patterns: patterns(for: .stopAgentFlowPhrase), endPatterns: endPatterns)
            sendAgentFlowDetector.cancelPending(patterns: patterns(for: .sendAgentFlowPhrase), endPatterns: endPatterns)
            notificationChatDetector.cancelPending(patterns: notificationChatPatterns, endPatterns: endPatterns)
            switchInputDetector.cancelPending(patterns: patterns(for: .switchInputPhrase), endPatterns: endPatterns)
            switchInputNamedDetector.cancelPending(patterns: activeSwitchInputCommands.map(\.pattern), endPatterns: endPatterns)
            spotifyVolumeDetector.cancelPending(prefixes: patterns(for: .spotifyVolumePhrase), endPatterns: endPatterns)
            speedDetector.cancelPending(prefixes: patterns(for: .setSpeedPhrase), endPatterns: endPatterns)
            setZoomDetector.cancelPending(prefixes: patterns(for: .setZoomPhrase), endPatterns: endPatterns)
            outputVolumeDetector.cancelPending(prefixes: patterns(for: .outputVolumePhrase), endPatterns: endPatterns)
            brightnessDetector.cancelPending(prefixes: patterns(for: .lightBrightnessPhrase), endPatterns: endPatterns)
            colourDetector.cancelPending(prefixes: patterns(for: .lightColourPhrase), endPatterns: endPatterns)
            youtubeVolumeDetector.cancelPending(prefixes: patterns(for: .youtubeVolumePhrase), endPatterns: endPatterns)
            speakerOutputDetector.cancelPending(patterns: activeSpeakerCommands.map(\.pattern), endPatterns: endPatterns)
            appCommandDetector.consumeAll(switchPrefixes: patterns(for: .switchAppPhrase), openPrefixes: patterns(for: .openAppPhrase))
            cancelStartupSpeech()
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: endPatterns)
            Diagnostics.shared.record("phrase.end.detected", info: ["busy": String(busy), "voice": microphone?.rawValue ?? "unknown"])
            // Ethan's "buy chat" / Bye Chat gets its cue when recognized, even
            // while cancelling an opening or when Voice is already off. Native
            // status and errors still report the actual ending outcome separately.
            repetitions.cancelPending()
            let finalOnly = endPhrase.acceptedPatternIndex.flatMap { endPatterns.indices.contains($0) ? endPatterns[$0].finalizedOccurrence : nil }
            guard let id = reserveSpeech("sleepPhrase", range: endPhrase.acceptedRange, finalEnd: finalOnly == endRange,
                repeatAction: { [weak self] id in self?.manualMute(feedbackAlreadyPlayed: true, force: true, receipt: id) }) else { return }
            // OI194: its start (inside reserveSpeech) already played the End cue at recognition and
            // marked this call epoch, so the native End observer does not repeat it.
            if busy { manualMute(feedbackAlreadyPlayed: true, receipt: id) }
            else {
                cancelSpokenAudio()
                voiceTask = Task { await muteVoice(event: "Heard \(spokenEndPhrase)", feedbackAlreadyPlayed: true, receipt: id) }
            }
            return
        }
        repetitions.poll()
        if let request = showChatRequest { starts.add(at: request.range.lowerBound) { [self] in requestShowChat(request) } }
        // Browser video commands: consumed whether or not the bridge is available, never busy-gated,
        // and never routed to beginVoice. Earlier wakes in the same transcript are consumed too.
        let videoCommands = videoPhraseDetectors.poll(at: Diagnostics.now, aliases: videoPatterns, directOnly: true,
            embeddedCommands: [.pause, .play], utteranceEnded: utteranceEnded, onDecision: { command, decision in
                Diagnostics.shared.record("video.phrase.evaluated", info: ["action": command.rawValue, "decision": decision])
            })
        for accepted in videoCommands {
            // Freeze this occurrence's duration for every admitted repeat. A spoken
            // amount does not edit the saved bare-phrase default. — GPT-6.1 Sol
            let seconds = accepted.command == .rewind ? patterns(for: .rewindVideoPhrase).compactMap { pattern -> Int? in
                if case .seconds(let value, _, _) = pattern.rewindArgument(in: PhraseMatcher.words(transcript), range: accepted.range) { return value }
                return nil
            }.first ?? rewindVideoSeconds : nil
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: patterns(for: accepted.command.slot))
            // REGRESSION RW-04: credit only the decoded-progress wait during which the rewind
            // detector held this unresolved amount. Pause, Play and the fixed seeks never wait
            // for an argument, and the captured frame's horizon is unchanged. — Claude Opus 5.5
            let wait = accepted.command == .rewind ? videoPhraseDetectors.finalizationWait(.rewind, range: accepted.range) : 0
            starts.add(covering: accepted.range) { [self] in
                guard let id = reserveSpeech(accepted.command.slot.rawValue, target: seconds.map(String.init) ?? "", range: accepted.range,
                    finalizedArgument: utteranceEnded && accepted.command == .rewind,
                    measuredFinalizationWait: wait,
                    repeatAction: { [weak self] id in self?.requestVideo(accepted.command, seconds: seconds, receipt: id) }) else { return }
                requestVideo(accepted.command, seconds: seconds, receipt: id)
            }
        }
        let nextPatterns = patterns(for: .nextTrackPhrase)
        if let first = nextPatterns.first, nextTrackDetector.poll(at: Diagnostics.now, phrase: first.text,
            similar: first.similar, rejectNegated: true, patterns: nextPatterns, directOnly: true, collectOccurrences: true, utteranceEnded: utteranceEnded,
            onDecision: { decision, _, _ in Diagnostics.shared.record("music.phrase.evaluated", info: ["slot": PhraseSlot.nextTrackPhrase.rawValue, "decision": decision]) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: nextPatterns)
            for occurrence in nextTrackDetector.occurrences {
                let words = occurrence.words
                starts.add(covering: words) { [self] in requestMusic(.nextTrackPhrase, range: words) }
            }
        }
        for accepted in historyDetectors.poll(at: Diagnostics.now, aliases: historyPatterns, directOnly: true, utteranceEnded: utteranceEnded,
            onDecision: { command, decision in Diagnostics.shared.record("history.phrase.evaluated", info: ["slot": command.slot.rawValue, "decision": decision]) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: patterns(for: accepted.command.slot))
            // The target is still the app frontmost when this request itself starts.
            starts.add(covering: accepted.range) { [self] in
                requestHistory(accepted.command, range: accepted.range, pid: readFrontmostPID())
            }
        }
        let music = musicPatterns
        if let first = music.first,
           musicPhraseDetector.poll(at: Diagnostics.now, phrase: first.pattern.text, similar: first.pattern.similar,
                patterns: music.map(\.pattern), collectOccurrences: true, utteranceEnded: utteranceEnded,
                onDecision: { decision, _, _ in Diagnostics.shared.record("music.phrase.evaluated", info: ["decision": decision]) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: music.map(\.pattern))
            for occurrence in musicPhraseDetector.occurrences {
                if let index = occurrence.patternIndex, music.indices.contains(index) {
                    let slot = music[index].slot, words = occurrence.words
                    starts.add(covering: words) { [self] in requestMusic(slot, range: words) }
                }
            }
        }
        let showPatterns = patterns(for: .showVoicePhrase)
        for command in spotifyVolumeDetector.poll(at: Diagnostics.now, prefixes: patterns(for: .spotifyVolumePhrase), freshWordsFrom: commandContext.prefixCount, utteranceEnded: utteranceEnded,
            onDecision: { Diagnostics.shared.record("volume.phrase.evaluated", info: ["slot": PhraseSlot.spotifyVolumePhrase.rawValue, "decision": $0]) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: [command.pattern])
            starts.add(covering: command.range) { [self] in
            guard let value = adjustmentValue(command, .spotifyVolumePhrase, prior: spotifyVolumeRequests[command.id]?.root) else { return }
            if command.revised {
                guard let request = spotifyVolumeRequests[command.id], let root = request.root else { return }
                if command.invalid {
                    request.valid = false; repetitionDetails[root] = nil
                    repetitions.invalidateValue(root)
                    return
                }
                if VolumeAdjustment.revisionRetires(previousRelative: request.value.isRelative, nextRelative: value.isRelative, changed: request.value != value) {
                    // A revised relative amount must never add another delta to a prior effect.
                    // Retire the same receipt; absolute-to-absolute correction stays idempotent.
                    request.valid = false; repetitionDetails[root] = nil
                    repetitions.invalidateValue(root)
                    return
                }
                _ = repetitions.reviseValue(root, range: command.range, reapply: request.value != value, finishingUtterance: finalValueFrame) {
                    guard receipts.retarget(root, to: value.receiptTarget, revisingValue: true) else { return false }
                    request.value = value
                    repetitionDetails[root] = nil
                    return true
                }
            } else {
                let request = SpotifySpokenVolume(value)
                spotifyVolumeRequests[command.id] = request
                if let id = reserveSpeech(PhraseSlot.spotifyVolumePhrase.rawValue, target: value.receiptTarget, range: command.range, measuredFinalizationWait: command.finalizationWait,
                    onReserved: { request.root = $0 },
                    repeatAction: { [weak self] id in self?.requestSpotifyVolume(request, receipt: id) }) {
                    requestSpotifyVolume(request, receipt: id)
                }
            }
            }
        }
        for command in outputVolumeDetector.poll(at: Diagnostics.now, prefixes: patterns(for: .outputVolumePhrase), freshWordsFrom: commandContext.prefixCount, utteranceEnded: utteranceEnded,
            onDecision: { Diagnostics.shared.record("volume.phrase.evaluated", info: ["slot": PhraseSlot.outputVolumePhrase.rawValue, "decision": $0]) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: [command.pattern])
            starts.add(covering: command.range) { [self] in
            guard let value = adjustmentValue(command, .outputVolumePhrase, prior: outputVolumeRequests[command.id]?.root) else { return }
            if command.revised {
                guard let request = outputVolumeRequests[command.id], let root = request.root else { return }
                if command.invalid {
                    request.valid = false; repetitionDetails[root] = nil
                    repetitions.invalidateValue(root)
                    return
                }
                if VolumeAdjustment.revisionRetires(request.value, value) {
                    // A revised relative amount must never add another delta to a prior effect.
                    // Retire the same receipt; absolute-to-absolute correction stays idempotent.
                    request.valid = false; repetitionDetails[root] = nil
                    repetitions.invalidateValue(root)
                    return
                }
                _ = repetitions.reviseValue(root, range: command.range, reapply: request.value != value, finishingUtterance: finalValueFrame) {
                    guard receipts.retarget(root, to: value.receiptTarget, revisingValue: true) else { return false }
                    request.value = value
                    repetitionDetails[root] = nil
                    return true
                }
            } else {
                // G5: bind the speech-edge device only to a newly accepted record. A refused or
                // covered occurrence must not read CoreAudio or retain a request with no root.
                // A queued first step retains this same baseline rather than reading it later.
                // Found by Gemini 4 Neon. Fixed by GPT-6.1 Sol. — GPT-6.1 Sol
                var request: SpokenOutputVolume?
                if let id = reserveSpeech(PhraseSlot.outputVolumePhrase.rawValue, target: value.receiptTarget, range: command.range, measuredFinalizationWait: command.finalizationWait,
                    onAccepted: { root in
                        let accepted = SpokenOutputVolume(value, readDevice: readOutputVolumeDevice)
                        accepted.root = root
                        outputVolumeRequests[command.id] = accepted
                        request = accepted
                    },
                    repeatAction: { [weak self] id in
                        guard let request else { return }
                        self?.requestOutputVolume(request, receipt: id)
                    }), let request {
                    requestOutputVolume(request, receipt: id)
                }
            }
            }
        }
        for command in speedDetector.poll(at: Diagnostics.now, prefixes: patterns(for: .setSpeedPhrase), freshWordsFrom: commandContext.prefixCount, utteranceEnded: utteranceEnded,
            onDecision: { Diagnostics.shared.record("speed.phrase.evaluated", info: ["decision": $0]) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: [command.pattern])
            starts.add(covering: command.range) { [self] in
            guard let value = adjustmentValue(command, .setSpeedPhrase, prior: speedRequests[command.id]?.root) else { return }
            if command.revised {
                guard let request = speedRequests[command.id], let root = request.root else { return }
                if command.invalid {
                    request.valid = false; repetitionDetails[root] = nil; repetitions.invalidateValue(root); return
                }
                _ = repetitions.reviseValue(root, range: command.range, reapply: request.value != value, finishingUtterance: finalValueFrame) {
                    guard receipts.retarget(root, to: value.relayValue, revisingValue: true) else { return false }
                    request.value = value; repetitionDetails[root] = nil; return true
                }
            } else {
                // The call identity is read when this request itself starts.
                let call = receiptSession.flatMap { session in
                    readCodexApplicationPID().flatMap { VoicePeerCall(token: session + ":\($0)") }
                }
                let request = SpokenSpeed(value, call: call)
                speedRequests[command.id] = request
                if let id = reserveSpeech(PhraseSlot.setSpeedPhrase.rawValue, target: value.relayValue, range: command.range, measuredFinalizationWait: command.finalizationWait,
                    onReserved: { request.root = $0 },
                    repeatAction: { [weak self] id in self?.requestChatSpeed(request, receipt: id) }) {
                    requestChatSpeed(request, receipt: id)
                }
            }
            }
        }
        // OI-178/OI-186 (Set zoom): the same lifecycle as Set speed above. A new occurrence starts one
        // zoom root through the zoom owner, which reserves it (one receipt, one cue at its start),
        // reads the front app once and refuses apps or amounts it can't set exactly. A revision of
        // the same words (a streaming “Set zoom one…” becoming “Set zoom one hundred fifty”) goes to
        // that same root: a new amount re-targets it, withdrawn or broken words invalidate it (nil),
        // and nothing ever starts a second zoom for one occurrence. Every start runs in spoken word
        // order through `starts`, like the other value commands. — Claude Opus 5.5
        for command in setZoomDetector.poll(at: Diagnostics.now, prefixes: patterns(for: .setZoomPhrase), freshWordsFrom: commandContext.prefixCount, utteranceEnded: utteranceEnded,
            onDecision: { Diagnostics.shared.record("desktop.zoom.set.evaluated", info: ["decision": $0]) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: [command.pattern])
            starts.add(covering: command.range) { [self] in
            guard let value = adjustmentValue(command, .setZoomPhrase, prior: setZoomRequests[command.id]?.root) else { return }
            if command.revised {
                // No root yet means the first value never reserved (refused or covered): nothing to revise.
                guard let request = setZoomRequests[command.id], request.valid, let root = request.root else { return }
                if command.invalid { request.valid = false; repetitionDetails[root] = nil }
                reviseAbsoluteZoom(root: root, value: command.invalid ? nil : value.percent, range: command.range, trigger: command.trigger,
                                   finishingUtterance: finalValueFrame)
            } else {
                let request = SpokenAbsoluteZoom()
                setZoomRequests[command.id] = request
                requestAbsoluteZoom(value.percent, range: command.range, trigger: command.trigger, measuredFinalizationWait: command.finalizationWait,
                                    onReserved: { request.root = $0 })
            }
            }
        }
        for command in youtubeVolumeDetector.poll(at: Diagnostics.now, prefixes: patterns(for: .youtubeVolumePhrase), freshWordsFrom: commandContext.prefixCount, utteranceEnded: utteranceEnded,
            onDecision: { Diagnostics.shared.record("volume.phrase.evaluated", info: ["slot": PhraseSlot.youtubeVolumePhrase.rawValue, "decision": $0]) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: [command.pattern])
            starts.add(covering: command.range) { [self] in
            guard let value = adjustmentValue(command, .youtubeVolumePhrase, prior: youtubeVolumeRequests[command.id]?.root) else { return }
            if command.revised {
                guard let request = youtubeVolumeRequests[command.id], let root = request.root else { return }
                if command.invalid {
                    request.valid = false; repetitionDetails[root] = nil
                    repetitions.invalidateValue(root)
                    return
                }
                if VolumeAdjustment.revisionRetires(request.value, value) {
                    // Same shared rule as Spotify and Output volume: a revised relative amount never adds
                    // a second delta to a prior effect. Retire the receipt; absolute-to-absolute stays idempotent.
                    request.valid = false; repetitionDetails[root] = nil
                    repetitions.invalidateValue(root)
                    return
                }
                _ = repetitions.reviseValue(root, range: command.range, reapply: request.value != value, finishingUtterance: finalValueFrame) {
                    guard receipts.retarget(root, to: value.receiptTarget, revisingValue: true) else { return false }
                    request.value = value
                    repetitionDetails[root] = nil
                    return true
                }
            } else {
                let request = SpokenYouTubeVolume(value)
                youtubeVolumeRequests[command.id] = request
                if let id = reserveSpeech(PhraseSlot.youtubeVolumePhrase.rawValue, target: value.receiptTarget, range: command.range, measuredFinalizationWait: command.finalizationWait,
                    onReserved: { request.root = $0 },
                    repeatAction: { [weak self] id in self?.requestYouTubeVolume(request, receipt: id) }) {
                    requestYouTubeVolume(request, receipt: id)
                }
            }
            }
        }
        let brightness = brightnessDetector.poll(at: Diagnostics.now, prefixes: patterns(for: .lightBrightnessPhrase),
            freshWordsFrom: commandContext.prefixCount, utteranceEnded: utteranceEnded)
        let colours = colourDetector.poll(at: Diagnostics.now, prefixes: patterns(for: .lightColourPhrase),
            freshWordsFrom: commandContext.prefixCount, utteranceEnded: utteranceEnded)
        for (slot, commands) in [(PhraseSlot.lightBrightnessPhrase, brightness), (.lightColourPhrase, colours)] {
            for command in commands {
                standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: [command.pattern])
                starts.add(covering: command.range) { [self] in admitHue(command, slot: slot) }
            }
        }
        if finalValueFrame { reportUnclaimedVolumeAmount() }
        if let first = showPatterns.first,
           showVoiceDetector.poll(at: Diagnostics.now, phrase: first.text, similar: first.similar,
                                  rejectNegated: true, patterns: showPatterns, directOnly: true, collectOccurrences: true, utteranceEnded: utteranceEnded,
                                  onDecision: { decision, _, _ in Diagnostics.shared.record("show_voice.phrase.evaluated", info: ["decision": decision]) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: showPatterns)
            for occurrence in showVoiceDetector.occurrences {
              let words = occurrence.words
              starts.add(covering: words) { [self] in
                if !quitting, let id = reserveSpeech("showVoicePhrase", range: words, startsAtOwner: true,
                  repeatAction: { [weak self] id in self?.repeatShowVoice(receipt: id) }) {
                  repeatShowVoice(receipt: id)
                }
              }
            }
        }
        let transcriptionPatterns = patterns(for: .showTranscriptionPhrase)
        if let first = transcriptionPatterns.first,
           showTranscriptionDetector.poll(at: Diagnostics.now, phrase: first.text, similar: first.similar,
                                          rejectNegated: true, patterns: transcriptionPatterns, directOnly: true, collectOccurrences: true, utteranceEnded: utteranceEnded,
                                          onDecision: { decision, _, _ in Diagnostics.shared.record("transcription.phrase.evaluated", info: ["decision": decision]) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: transcriptionPatterns)
            for occurrence in showTranscriptionDetector.occurrences {
              let words = occurrence.words
              starts.add(covering: words) { [self] in
                if let id = reserveSpeech(PhraseSlot.showTranscriptionPhrase.rawValue, range: words,
                  repeatAction: { [weak self] id in self?.requestLiveTranscription(receipt: id) }) {
                  requestLiveTranscription(receipt: id)
                }
              }
            }
        }
        func recordingOccurrences(_ slot: PhraseSlot, detector: inout StandaloneWake) -> [Range<Int>] {
            let recordingPatterns = patterns(for: slot)
            if let first = recordingPatterns.first,
               detector.poll(at: Diagnostics.now, phrase: first.text, similar: first.similar,
                patterns: recordingPatterns, directOnly: true, collectOccurrences: true, utteranceEnded: utteranceEnded) {
                return detector.occurrences.map { $0.words }
            }
            return []
        }
        let placements = snapMatches.map(\.pattern)
        if let first = placements.first,
           snapDetector.poll(at: Diagnostics.now, phrase: first.text, similar: false, rejectNegated: true,
                patterns: placements, directOnly: true, collectOccurrences: true, utteranceEnded: utteranceEnded) {
            for occurrence in snapDetector.occurrences {
                guard let i = occurrence.patternIndex, snapMatches.indices.contains(i),
                      !commandContext.claimedByApp(in: occurrence.words) else { continue }
                let match = snapMatches[i]
                starts.add(covering: occurrence.words) { [self] in
                    guard !quitting, commandAvailability.isEnabled(match.placement.slot) else { return }
                    let key = match.placement.slot.rawValue
                    if let id = reserveSpeech(key, target: match.app.id, range: occurrence.words,
                        measuredFinalizationWait: occurrence.finalizationWait, revealHome: false,
                        serialGroup: "desktop.snap", startsAtOwner: true,
                        onAccepted: { [self] _ in
                            highlightAppName(PhraseMatcher.words(match.name), at: occurrence.words.lowerBound, action: key)
                        },
                        repeatAction: { [weak self] in self?.performWindowSnap(match, id: $0) }) {
                        performWindowSnap(match, id: id)
                    }
                }
            }
        }
        // Room names are data from the same Hue catalogue as the picker. Route
        // them through ordinary phrase timing, title protection and once-only claims.
        if let first = lightPatterns.first,
           lightDetector.poll(at: Diagnostics.now, phrase: first.text, similar: false,
                              patterns: lightPatterns, directOnly: true, collectOccurrences: true,
                              utteranceEnded: utteranceEnded,
                              onDecision: { decision, quiet, stable in
                                  Diagnostics.shared.record("lights.phrase.evaluated",
                                      numbers: ["quiet_s": quiet, "stable_s": stable], info: ["decision": decision])
                              }) {
            for occurrence in lightDetector.occurrences {
                guard let index = occurrence.patternIndex, matchedLightActions.indices.contains(index),
                      !commandContext.claimedByApp(in: occurrence.words) else { continue }
                let choice = matchedLightActions[index]
                guard lightActions.contains(choice) else { continue }
                let original = micLight.owner(for: choice.target)
                starts.add(covering: occurrence.words) { [self] in
                    guard let original, micLight.owner(for: choice.target) == original, lightActions.contains(choice),
                          let step = reserveSpeech(MicLightAction.key, range: occurrence.words,
                            measuredFinalizationWait: occurrence.finalizationWait, repeatCounts: false,
                            startsAtOwner: true, repeatAction: { [weak self] in self?.finishCommand($0, .superseded) })
                    else { return }
                    guard micLight.canUse(choice.target) else {
                        finishCommand(step, .failedBeforeDispatch, detail: "The selected light isn’t available.", hasDispatched: false)
                        return
                    }
                    guard transferSpeech(step) else { return }
                    micLight.enqueueSpeech(choice.target, owner: original, current: { [weak self] in
                        guard let self else { return false }
                        return !self.quitting && self.lightActions.contains(choice)
                    }) { [weak self] result in
                        guard let self else { return }
                        if case .source(let source, let desired) = choice.target {
                            let stage: String
                            switch result {
                            case .confirmed: stage = "verified"
                            case .unconfirmed: stage = "unconfirmed"
                            case .notSent: stage = "not-sent"
                            case .superseded: stage = "superseded"
                            }
                            Diagnostics.shared.record("lights.command", info: [
                                "source": source.rawValue, "enabled": String(desired), "result": stage
                            ])
                        }
                        switch result {
                        case .superseded: self.finishCommand(step, .superseded, hasDispatched: false); return
                        case .notSent(let reason):
                            self.finishCommand(step, .failedBeforeDispatch, detail: reason, hasDispatched: false)
                            return
                        case .confirmed, .unconfirmed: break
                        }
                        let detail: String
                        if case .source(let source, _) = choice.target {
                            detail = self.lumaBeat.explanation(source.rawValue)
                        } else if choice.target.needsCompanion {
                            detail = self.lumaBeat.detail
                        } else { detail = self.micLight.status }
                        self.finishCommand(step, result == .confirmed ? .confirmed : .unknown, detail: detail)
                    }
                }
            }
        }
        let flowStarts = recordingOccurrences(.agentFlowPhrase, detector: &agentFlowDetector)
        let flowStops = recordingOccurrences(.stopAgentFlowPhrase, detector: &stopAgentFlowDetector)
        let flowSends = recordingOccurrences(.sendAgentFlowPhrase, detector: &sendAgentFlowDetector)
        for (slot, matches) in [(PhraseSlot.agentFlowPhrase, flowStarts), (.stopAgentFlowPhrase, flowStops), (.sendAgentFlowPhrase, flowSends)] where !matches.isEmpty {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: patterns(for: slot))
            for words in matches {
                // “Open Agent Flow” names an app, not a recording request. Reuse the app
                // detector's existing title protection, including its still-pending name.
                // Never invent a second prefix list or act on the preview. — Codex
                if commandContext.claimedByApp(in: words) { continue }
                var appPreview = appCommandDetector
                let apps = pollAppCommands(&appPreview)
                if apps.contains(where: { candidate in
                    guard let app = candidate.wordRange else { return false }
                    return app.lowerBound < words.lowerBound && app.overlaps(words)
                }) || appPreview.holdsPendingAppName(containing: words) { continue }
                let recipient: AgentFlowRecording.Recipient?
                if slot == .sendAgentFlowPhrase {
                    guard let sequence = commandContext.sequence, words.upperBound <= sequence.ending.words.count else { continue }
                    recipient = sequence.ending.words[words].suffix(2).elementsEqual(["new", "chat"]) ? .new : .current
                } else { recipient = nil }
                starts.add(covering: words) { [self] in
                    if let id = reserveSpeech(slot.rawValue, range: words,
                        repeatCounts: recipient == nil ? nil : false, startsAtOwner: true,
                        repeatAction: { [weak self] id in self?.requestAgentFlowRecording(slot, receipt: id, recipient: recipient) }) {
                        requestAgentFlowRecording(slot, receipt: id, recipient: recipient)
                    }
                }
            }
        }
        let notificationPatterns = notificationChatPatterns
        if let first = notificationPatterns.first,
           notificationChatDetector.poll(at: Diagnostics.now, phrase: first.text, similar: false,
             patterns: notificationPatterns, directOnly: true, collectOccurrences: true, utteranceEnded: utteranceEnded) {
            for occurrence in notificationChatDetector.occurrences {
                let words = occurrence.words
                // Freeze the actual panel owner before any inference. A newer notification must
                // never become the destination of this older request. — GPT-6.1 Sol
                let event = notificationReplies.presentedChatEvent
                var input: [UInt32]?
                starts.add(covering: words) { [self] in
                    if let id = reserveSpeech("notificationOpenChat", target: event?.uuidString ?? "", range: words,
                        revisionCheck: { [weak self] in self?.notificationChatDetector.permitsFixedRepeat(in: $0) == true },
                        cue: .dedicated(.notificationChat), startsAtOwner: true,
                        onAccepted: { _ in input = readPhysicalInputCounters() },
                        repeatAction: { [weak self] id in self?.requestNotificationChat(event: event, input: input, receipt: id) }) {
                        requestNotificationChat(event: event, input: input, receipt: id)
                    }
                }
            }
        }
        let inputPatterns = patterns(for: .switchInputPhrase)
        // A complete prefix + name is a directional choice, matched like Switch audio. Every
        // genuine named request runs in spoken order, so the last one heard is the final input
        // and a later name never erases an earlier one. The requests run after the detector call
        // returns, because changing the Mac input can reset detectors. — Claude Opus 5.5
        let namedInputs = activeSwitchInputCommands
        var namedRequests: [(microphone: String, range: Range<Int>)] = []
        switchInputNamedDetector.dispatchSpeaker(at: Diagnostics.now, commands: namedInputs, utteranceEnded: utteranceEnded,
            onDecision: { decision, _, _ in Diagnostics.shared.record("input.named.evaluated", info: ["decision": decision]) }
        ) { namedRequests.append(($0, $1)) }
        for namedInput in namedRequests {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: namedInputs.map(\.pattern))
            appCommandDetector.consume(overlapping: namedInput.range, switchPrefixes: patterns(for: .switchAppPhrase), openPrefixes: patterns(for: .openAppPhrase))
            starts.add(covering: namedInput.range) { [self] in
                if let id = reserveSpeech(PhraseSlot.switchInputPhrase.rawValue, target: namedInput.microphone, range: namedInput.range,
                    repeatAction: { [weak self] id in self?.requestInputSwitch(microphone: namedInput.microphone, receipt: id) }) {
                    requestInputSwitch(microphone: namedInput.microphone, receipt: id)
                }
            }
        }
        // With names configured, the bare phrase is also their opening words. It waits for the
        // recognizer's existing utterance end, as bare Unmute does, so “Switch input to Headset”
        // doesn't switch twice. The bare prefix always uses that existing boundary, including an unconfigured or conflicting name list; otherwise a partial unknown name could switch the default microphone. No timer is added. Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        let waitsForName = true
        if let first = inputPatterns.first, !waitsForName || utteranceEnded || commandContext.finalized,
           switchInputDetector.poll(at: Diagnostics.now, phrase: first.text, similar: first.similar,
                                    patterns: inputPatterns, directOnly: true, collectOccurrences: true, utteranceEnded: utteranceEnded,
                                    onDecision: { decision, _, _ in Diagnostics.shared.record("input.phrase.evaluated", info: ["decision": decision]) },
                                    allows: { [self] in finalTimingAllows(PhraseSlot.switchInputPhrase.rawValue, range: $0, owner: .bareInput, proof: &inputEndingProof) }) {
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: inputPatterns)
            let spoken = waitsForName ? StandaloneWake.tokenize(transcript).0 : []
            for occurrence in switchInputDetector.occurrences {
                if waitsForName, !SwitchInputNamedMicrophones.acceptsBarePhrase(words: spoken,
                        nextCommand: commandContext.sequence?.after(occurrence.words.upperBound),
                        occurrence: occurrence.words, named: namedInputs.map(\.pattern)) {
                    Diagnostics.shared.record("input.phrase.evaluated", info: ["decision": "rejected_named_continuation"])
                    continue
                }
                let words = occurrence.words
                starts.add(covering: words) { [self] in
                    if let id = reserveSpeech(PhraseSlot.switchInputPhrase.rawValue, range: words, finalizedArgument: waitsForName,
                        repeatAction: { [weak self] id in self?.requestInputSwitch(receipt: id) }) {
                        requestInputSwitch(receipt: id)
                    }
                }
            }
        }
        // A full prefix + destination is required. Consume matching app prefixes too: the
        // generic "Switch" app prefix must not also open an app named after a speaker.
        let speakerCommands = activeSpeakerCommands
        speakerOutputDetector.dispatchSpeaker(at: Diagnostics.now, commands: speakerCommands, utteranceEnded: utteranceEnded,
            onDecision: { decision, _, _ in Diagnostics.shared.record("speaker.phrase.evaluated", info: ["decision": decision]) }
        ) { output, range in
            standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: speakerCommands.map(\.pattern))
            appCommandDetector.consume(overlapping: range, switchPrefixes: patterns(for: .switchAppPhrase), openPrefixes: patterns(for: .openAppPhrase))
            starts.add(covering: range) { [self] in requestSpeakerOutput(output, range: range) }
        }
        let zooms = zoomPhraseDetectors.poll(at: Diagnostics.now, aliases: zoomPatterns, directOnly: true, utteranceEnded: utteranceEnded,
            onDecision: { command, decision in
                Diagnostics.shared.record("desktop.zoom.evaluated", info: ["command": command.rawValue, "decision": decision])
            })
        if !zooms.isEmpty {
            for accepted in zooms {
                standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: patterns(for: accepted.command.slot))
            }
            // One target for this frame's zooms, read when the first of them starts.
            var zoomPID: pid_t??
            for accepted in zooms {
                starts.add(covering: accepted.range) { [self] in
                    let pid = zoomPID ?? desktopCommands.zoomTarget
                    zoomPID = pid
                    requestZoom(accepted.command, range: accepted.range, pid: pid)
                }
            }
        }
        // App commands: polled here, each started at its own word position in the frame queue.
        for candidate in pollAppCommandCandidates() {
            let run = { [self] in if !quitting { performAppCommands([candidate]) } }
            if let range = candidate.wordRange { starts.add(covering: range, run) } else { starts.add(at: Int.max, run) }
        }
        // LITERAL POLICY: every genuine occurrence of each Voice audio action runs in spoken order
        // across actions, so “mute chat … unmute chat … mute chat” ends muted. Formerly only the
        // first occurrence per action (acceptedRange) ran and later ones were consumed. — Claude Opus 5.5
        let actions = VoiceAudioPhrase.allCases.flatMap { action -> [(action: VoiceAudioPhrase, position: Int, slot: PhraseSlot, range: Range<Int>)] in
            let entries = patterns(for: action)
            guard let first = entries.first,
                  audioPhraseDetectors[action, default: StandaloneWake()].poll(at: Diagnostics.now, phrase: first.pattern.text, similar: similarPhrases, patterns: entries.map(\.pattern),
                    collectOccurrences: true, utteranceEnded: utteranceEnded,
                    onDecision: { decision, quiet, stable in
                        Diagnostics.shared.record("voice.audio.phrase.evaluated", numbers: ["quiet_s": quiet, "stable_s": stable],
                            info: ["action": action.rawValue, "decision": decision])
                    }),
                  let detector = audioPhraseDetectors[action] else { return [] }
            return detector.occurrences.compactMap { occurrence -> (action: VoiceAudioPhrase, position: Int, slot: PhraseSlot, range: Range<Int>)? in
                guard let index = occurrence.patternIndex, entries.indices.contains(index) else { return nil }
                return (action, occurrence.words.lowerBound, entries[index].slot, occurrence.words)
            }
        }.sorted { $0.position < $1.position }
        // Ethan's chained commands keep their own execution. A positively identified existing
        // call can receive audio while another action owns busy. An opening without that proof
        // cannot supply a target, and an already-consumed occurrence is never replayed later.
        // Found by GPT-6.2 Sol. Fixed by GPT-6.2 Sol.
        // REGRESSION G1 (R12; Gemini 4 Neon, confirmed by GPT-6.2 Astra): the single Voice task used
        // to be created, and busy set, at the first audio word BEFORE its reservation. A refused,
        // covered, expired, sink-owned (regression fixture) or queued-first occurrence then left an
        // empty task that still set busy and, on cleanup, refreshed the shortcut notice from the
        // host. Now the batch starts once, at the first occurrence whose reservation hands back a
        // real transferable step, after that step is appended. A queued first step keeps its own
        // repeat callback and its original admission proof. Owning test:
        // CommandRegressionIntegrationTests (voiceAudioTaskLaunches / refusedShortcutLookups).
        // — Claude Opus 5.5
        let audio = VoiceAudioBatch()
        if !actions.isEmpty, !quitting {
            let wasBusy = busy
            if !wasBusy {
                for slot in PhraseSlot.allCases.dropFirst(2) where !slot.controlsDesktop {
                    standaloneWake.cancelPending(patterns: wakePatterns, endPatterns: patterns(for: slot)) // Consume fuzzy wakes too, so Hello Chad before mute cannot undo it.
                }
            }
            for item in actions {
                starts.add(covering: item.range) { [self] in
                    let sameFrame = activeSpokenAudio === audio
                    let joining = sameFrame ? nil : joinableSpokenAudio()
                    let hasOtherAudio = activeSpokenAudio != nil && !sameFrame
                    let needsCall = joining != nil || (sameFrame ? audio.independent : busy)
                    let scope = needsCall ? currentSpokenAudioScope : nil
                    if (needsCall && scope == nil) || (hasOtherAudio && joining == nil) {
                        _ = reserveSpeech(item.action.rawValue, range: item.range, discard: true,
                            discardReason: scope == nil ? .voiceUnknown : .callChanged, repeatAction: { _ in })
                        return
                    }
                    // OI-187: a Chat or spoken mic request freezes its call, physical input and
                    // channels when the scheduler accepts it, before any asynchronous Voice work.
                    // — Claude Opus 5.5
                    var intent: VoiceChatAudioIntent?
                    guard let id = reserveSpeech(item.action.rawValue, range: item.range,
                        requiresMeasuredTime: scope != nil && voice.usesDirectShortcutDispatch,
                        cue: .slot(item.slot), startsAtOwner: true,
                        onAcceptedAt: { [weak self] _, spokenAt in
                            guard let self else { return }
#if DEBUG
                            // The registry sink stops before even freezing native input. Only the
                            // constructor's actual Chat owner needs these injected observations.
                            // — GPT-6.1 Sol
                            if self.commandFixtureUsesSink(for: item.action.rawValue) { return }
#endif
                            if let direction = item.action.direction {
                                intent = self.voice.chatAudioIntent(targetMuted: direction.targetMuted, call: self.receiptSession,
                                                                    spokenAt: spokenAt, channels: direction.channels)
                            } else if let scope, self.voice.usesDirectShortcutDispatch, let channel = item.action.channel {
                                intent = self.voice.chatAudioIntent(targetMuted: channel.targetMuted, call: scope.call,
                                                                    spokenAt: spokenAt, channels: [.speakers])
                            }
                        },
                        repeatAction: { [weak self] id in
                            self?.repeatAudio(item.action, receipt: id, chatIntent: intent, scope: scope)
                        }) else { return }
                    // Joining appends to the running task's own ordered array; it never starts a
                    // second task, cue owner or queue. — Claude Opus 5.5
                    let batch = joining ?? audio
                    batch.reserved.append((item.action, item.slot, id, intent))
                    if scope != nil { batch.scopedSteps.insert(id) }
                    if batch.task == nil { startVoiceAudio(batch) }
                }
            }
        }
        // REGRESSION F3-ORDER (R12; GPT-6.2 Astra r11): this frame's complete saved phrases join the
        // same queue at their own words, so “fixture lamp pause music” starts the script first and
        // “pause music fixture lamp” pauses first. Each occurrence keeps its one admission, claim,
        // receipt, serial script group and action-time checks (runCustomOccurrence). An occurrence
        // overlapping a built-in start queued in this frame is still refused, as when the built-in
        // claimed first. Nothing waits for unfinished words. Owning tests: CUST-ORDER rows
        // (CommandRegressions.json). UNRUN. — Claude Opus 5.5
        if let registry = customScriptPhrases {
            for delivery in customDeliveries {
                for occurrence in commandContext.customOccurrences(in: delivery.utterance, registry: registry)
                where !starts.overlapsQueued(occurrence.wordRange) {
                    starts.add(at: occurrence.wordRange.lowerBound) { [self] in
                        runCustomOccurrence(occurrence, finalizedArgument: delivery.finalizedArgument)
                    }
                }
            }
        }
        starts.drain()
        // Any heard Voice audio action (even with an unavailable target or while quitting) ends this frame
        // before the wake check.
        if !actions.isEmpty { return }
        guard enabled, detectionRunning,
              let wakePattern = wakePatterns.first,
              standaloneWake.poll(at: Diagnostics.now, phrase: wakePattern.text, similar: wakePattern.similar, patterns: wakePatterns,
                  collectOccurrences: true, utteranceEnded: utteranceEnded, onDecision: { decision, quiet, stable in
                  Diagnostics.shared.record("phrase.wake.evaluated", numbers: ["quiet_s": quiet, "stable_s": stable], info: ["decision": decision])
              }) else { return }
        // Ethan's chain keeps each distinct heard occurrence. A repeated Start joins its
        // existing opening; it cannot toggle the call or become an unrelated busy rejection.
        // The detector still consumes revisions of the same recorded words once. — GPT-6.1 Sol
        for occurrence in standaloneWake.occurrences {
            let wakeRange = occurrence.words
            guard commandContext.permitsNewOccurrence(in: wakeRange),
                  !commandContext.claimedAcrossCommandOwner(wakeRange, action: PhraseSlot.wakePhrase.rawValue) else { continue }
            Diagnostics.shared.record("phrase.wake.detected", info: ["contextChecked": "true", "busy": String(busy)])
            if busy, let opening = voiceStartContext {
                commandContext.claim(wakeRange, action: PhraseSlot.wakePhrase.rawValue)
                let event = UUID()
                registerCommandOccurrence(event, action: PhraseSlot.wakePhrase.rawValue, logical: wakeRange)
                Diagnostics.shared.record("voice.wake.joined_opening", info: ["opening": opening.id.uuidString,
                    "occurrence": event.uuidString])
#if DEBUG
                commandFixtureJoinedOpenings.append(opening.id)
#endif
                showHomeForDetectedPhrase()
                feedback.play(PhraseSlot.wakePhrase.cue)
                lastEvent = "Voice is already opening."
                continue
            }
            if busy {
                // The detector consumed this complete wake. No scheduler receipt is created for
                // this deliberate refusal. Keep its existing recognition cue and call unchanged.
                let event = UUID()
                registerCommandOccurrence(event, action: PhraseSlot.wakePhrase.rawValue, logical: wakeRange)
                publishCommandSkip(event, reason: .commandBusy)
                // A detected wake still gets its cue while Voice is busy, without
                // scheduling another call or cancelling the work already underway.
                showHomeForDetectedPhrase()
                feedback.play(PhraseSlot.wakePhrase.cue)
                lastEvent = "Heard \(spokenWakePhrase) · finishing the current Voice action"
            } else if let id = reserveSpeech("wakePhrase", range: wakeRange,
                repeatAction: { [weak self] id in
                    self?.repeatWake(receipt: id)
                }) { beginVoice(trigger: "Heard \(spokenWakePhrase)", wakeRange: wakeRange, receipt: id) }
        }
    }

    // R9: one frame's Voice audio reservations, filled in word order by the frame queue and read
    // by the single Voice task once it runs. — Claude Opus 5.5
    private final class VoiceAudioBatch {
        var independent = false
        var reserved: [(VoiceAudioPhrase, PhraseSlot, UUID, VoiceChatAudioIntent?)] = []
        // REVIEW FIX (Astra, 8 December 2026): a later transcript frame used to discard every
        // fresh Voice audio command while this batch's task held busy, so “Mute mic … Silence
        // Voice” lost the speaker step even on a readable mic. The running task now stays open to
        // later spoken audio of the SAME generation and verified active call, and drains its
        // `reserved` array by index, so steps appended after an await still run in spoken order.
        // `open` turns false synchronously when the drain loop exits (or the task ends), so no
        // step can be appended after the task has decided it is finished. — Claude Opus 5.5
        var open = false
        var token: UUID?
        var call: String?
        var task: Task<Void, Never>?
        // Steps admitted during a busy owner or joined from a later frame are tied to the
        // verified call. — GPT-6.2 Sol
        var scopedSteps: Set<UUID> = []
        // F2: the exact permit of the scoped raw speaker step whose sender is in flight, or nil.
        // The live sender prepares in a detached task that task cancellation never reaches, so an
        // owner change revokes this permit itself (see observeReceiptCall). — Claude Opus 5.5
        var scopedRawPermit: SpokenDispatchPermission?
    }
    // F3: set from the sender's thread when the raw sender reaches its beforePost guard. An error
    // before that point is a definite no-key failure; after it, delivery is uncertain. — Claude Opus 5.5
    private final class RawSenderGuard: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func enter() { lock.lock(); value = true; lock.unlock() }
        var entered: Bool { lock.lock(); defer { lock.unlock() }; return value }
    }
    private struct SpokenAudioScope: Equatable {
        let call: String
        let generation: UUID
    }
    private var activeSpokenAudio: VoiceAudioBatch?
    private var currentSpokenAudioScope: SpokenAudioScope? {
        guard !quitting, !endingVoice, voiceStartContext == nil, observedVoicePresence == .active,
              let call = receiptSession else { return nil }
        return SpokenAudioScope(call: call, generation: generation)
    }
    private func joinableSpokenAudio() -> VoiceAudioBatch? {
        guard let scope = currentSpokenAudioScope, let batch = activeSpokenAudio, batch.open,
              batch.token == scope.generation, batch.call == scope.call,
              let task = batch.task, batch.independent || voiceTask == task else { return nil }
        return batch
    }
    private func cancelSpokenAudio() {
        guard let batch = activeSpokenAudio else { return }
        batch.open = false
        batch.scopedRawPermit?.invalidate()
        batch.task?.cancel()
    }
    // The single call-identity observation shared by the live Voice observer and the fixture
    // below: a changed or ended call cancels every pending spoken Voice audio step, which also
    // invalidates a late-joined step's dispatch permission before its post. — Claude Opus 5.5
    private func observeReceiptCall(_ presence: VoiceCallPresence, call: String?) {
        observedVoicePresence = presence
        receiptSession = presence == .active ? call?.lowercased() : nil
        lumaBeat.observe(call: receiptSession)
        // F2 (GPT-6.2 Astra review r3): the call scope below deliberately keeps permits through an
        // UNKNOWN read. A joined raw speaker key was admitted only for its verified active call, so
        // anything other than that same active call revokes its exact permit, even mid-preparation.
        // No other permit changes here. Found by GPT-6.2 Astra. Fixed by Claude Opus 5.5.
        if let batch = activeSpokenAudio, presence != .active || receiptSession != batch.call {
            if batch.independent { cancelSpokenAudio() }
            else { batch.scopedRawPermit?.invalidate() }
        }
        if speechCallScope.observe(receiptSession, known: presence == .inactive || receiptSession != nil) {
            for action in VoiceAudioPhrase.allCases {
                repetitions.cancelPending(command: repetitionKey(action.rawValue))
            }
        }
    }
    private func closeSpokenAudio(_ audio: VoiceAudioBatch) {
        audio.open = false
        if activeSpokenAudio === audio { activeSpokenAudio = nil }
    }
    // The scheduler's retained callback and batch carry one immutable intent, so another sixteen
    // commands cannot evict a queued request's call/time binding. — GPT-6.1 Sol
    // One combined Chat step inside the single Voice owner task. The shared transfer above
    // owns its one start cue, never a separate cue for each channel or repeat. — GPT-6.1 Sol
    private func runChatAudio(_ action: VoiceAudioPhrase, slot: PhraseSlot, id: UUID, permission: SpokenDispatchPermission,
                              frozenIntent: VoiceChatAudioIntent?) async {
        let intent: VoiceChatAudioIntent
        if let frozenIntent { intent = frozenIntent }
        else if let direction = action.direction {
            intent = VoiceChatAudioIntent(targetMuted: direction.targetMuted, call: nil, input: [], admittedAt: .distantPast,
                                         channels: direction.channels)
        } else { return }
        let root = repetitions.root(for: id) ?? id
#if DEBUG
        commandFixtureIsolation?.chatAudioInvocations.append((root, action.rawValue, intent))
#endif
        let journal = receipts
        let persistence = VoiceChatAudioPersistence(read: { call in
            let values = try journal.pendingChatAudio(forVerifiedCall: call)
            return Dictionary(uniqueKeysWithValues: values.compactMap { key, value in
                VoiceCallAudioChannel(rawValue: key).map { ($0, value) }
            })
        }, record: { call, channel, target in
            try journal.recordChatAudio(root, session: call, channel: channel.rawValue, target: target)
        }, resolve: { call, channel, observed in
            try journal.resolveChatAudio(session: call, channel: channel.rawValue, observed: observed)
        })
        let spotifyCall = spotifyVolume.callEpoch
        let outcome = await voice.setChatAudio(intent, permission: permission, persistence: persistence)
#if DEBUG
        commandFixtureIsolation?.chatAudioOutcomes.append((root, outcome))
#endif
        switch outcome.phase {
        // F1 (GPT-6.2 Astra review r3): a confirmation that only READ an already-matching state
        // posted nothing, so it is not a first effect. Passing the default true retired the
        // first-write deadline and let a later count send its first key after that deadline. Pass
        // the actual post evidence here only; other phases and owners keep the shared default.
        // Found by GPT-6.2 Astra. Fixed by Claude Opus 5.5. — Claude Opus 5.5
        case .confirmed: finishCommand(id, .confirmed, detail: outcome.detail, hasDispatched: !outcome.posts.isEmpty)
        case .sent: finishCommand(id, .submitted, detail: outcome.detail)
        case .unconfirmed: finishCommand(id, .unknown, detail: outcome.detail)
        case .notRun:
            let reason: CommandSkipReason?
            switch outcome.reason {
            case .desktopUnavailable: reason = .desktopUnavailable
            case .expired: reason = .admissionExpired
            case .noCall: reason = .voiceUnknown
            case .tooNew: reason = .tooNew
            case .callChanged: reason = .callChanged
            case .unsupported, .unreadable: reason = .controlsUnavailable
            case .input: reason = .userInput
            default: reason = nil
            }
            finishCommand(id, outcome.reason == .cancelled ? .superseded : .failedBeforeDispatch,
                          detail: outcome.detail, skip: outcome.posts.isEmpty ? reason : nil)
        }
        if outcome.phase == .confirmed { error = nil; showListening() }
        // B2 (Fable audit): the Spotify lease hears a spoken mic state only when Codex confirmed it,
        // and then only the state actually read back (confirmed means the requested state was
        // read). Never on unconfirmed or not-run: a requested state is not an effect. Chat keeps its
        // earlier behaviour and lets the native observer report. — Claude Opus 5.5
        if outcome.phase == .sent, intent.channels == [.speakers] {
            spotifyVolume.outputPhraseSent(intent.targetMuted, in: spotifyCall)
        }
        if outcome.phase == .sent, intent.channels == [.microphone] {
            // Match the existing manual shortcut's Spotify intent hook; this is
            // a requested direction, never microphone-state confirmation.
            // Found by Claude Opus 5.5; fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            spotifyVolume.microphonePhraseSent(intent.targetMuted, in: spotifyCall)
        }
        if outcome.phase == .confirmed, intent.channels == [.microphone] {
#if DEBUG
            commandFixtureIsolation?.spotifyMicrophoneReports.append(intent.targetMuted)
#endif
            spotifyVolume.confirmMicrophoneMute(intent.targetMuted, in: spotifyCall)
        }
        lastEvent = slot.settingsTitle + (outcome.phase == .confirmed ? " confirmed." : outcome.phase == .sent ? " shortcut sent." : outcome.phase == .unconfirmed ? " result unconfirmed." : " couldn’t run.")
    }
    // The former inline Voice audio task, unchanged except that it reads the batch. Only called
    // with at least one real reserved step (G1 above). — Claude Opus 5.5
    private func startVoiceAudio(_ audio: VoiceAudioBatch) {
            guard !audio.reserved.isEmpty else { return }
#if DEBUG
            commandFixtureIsolation?.voiceAudioTaskLaunches += 1
#endif
            audio.independent = busy
            if !audio.independent { busy = true }
            let token = generation
            audio.token = token; audio.call = receiptSession; audio.open = true
            activeSpokenAudio = audio
            let task = Task {
                var next = 0
                defer {
                    closeSpokenAudio(audio)
                    for (index, step) in audio.reserved.enumerated() {
                        finishCommand(step.2, audio.independent && index >= next ? .superseded : .unknown)
                    }
                    if !audio.independent, generation == token, voiceTask == audio.task {
                        busy = false; voiceTask = nil; refreshShortcutNotice()
                    }
                }
                do {
                    // A delayed transcript can contain both channels or opposite commands; apply them in
                    // spoken order. Index-based on purpose: a Swift for-in iterates a snapshot, so a
                    // step appended by a later frame during an await would be skipped. — Claude Opus 5.5
                    while next < audio.reserved.count {
                        guard generation == token, !quitting, !Task.isCancelled else { return }
                        let (action, slot, id, intent) = audio.reserved[next]
                        next += 1
                        let scopedStep = audio.scopedSteps.contains(id)
                        if scopedStep {
                            guard let scope = currentSpokenAudioScope, scope.call == audio.call else {
                                finishCommand(id, .failedBeforeDispatch, skip: .callChanged); continue
                            }
                            if voice.usesDirectShortcutDispatch, intent?.call != scope.call {
                                let reason: CommandSkipReason = intent?.call == nil ? .voiceUnknown : .callChanged
                                finishCommand(id, .failedBeforeDispatch, skip: reason); continue
                            }
                        }
                        // A joined step whose original dispatch window passed while the earlier step
                        // ran is reported as expired, never silently superseded or sent late.
                        // — Claude Opus 5.5
                        if scopedStep, let deadline = repetitions.dispatchDeadline(for: id),
                           repetitions.clock() > deadline {
                            finishCommand(id, .failedBeforeDispatch, detail: "The request expired.", skip: .admissionExpired); continue
                        }
                        guard repetitions.shouldRun(id), let permission = repetitions.dispatchPermission(for: id) else {
                            finishCommand(id, .superseded); continue
                        }
                        Diagnostics.shared.record("voice.audio.requested", info: ["action": action.rawValue, "phrase_slot": slot.rawValue])
#if DEBUG
                        let audioOwner = commandFixtureIsolation != nil && commandFixtureExecution.ownsVoiceAudio(action.rawValue)
#else
                        let audioOwner = false
#endif
                        // The two constructor-only audio capabilities are mutually exclusive.
                        // Neither permits the other owner's channels or real transport.
                        // Found by GPT-6.1 Sol. Fixed by GPT-6.2 Astra. — GPT-6.1 Sol; GPT-6.2 Astra
                        if !audioOwner, commandFixtureRefuses(action.rawValue) { finishCommand(id, .failedBeforeDispatch); continue }
                        // The owner starts once here, after admission and before either the
                        // combined reader or the legacy toggle path. — GPT-6.1 Sol
                        guard transferSpeech(id) else { continue }
                        // OI-187: the combined Chat request, and since 8 December 2026 spoken mic,
                        // reads first and reports what it saw. Neither uses the single-toggle path
                        // below or Spotify's requested-state phrase hooks. — Claude Opus 5.5
                        if action.direction != nil || intent != nil {
                            await runChatAudio(action, slot: slot, id: id, permission: permission, frozenIntent: intent)
                            guard generation == token else { return }
                            try Task.checkCancellation()
                            continue
                        }
                        guard let channel = action.channel else { continue }
                        // A scoped live speaker step uses the same frozen native input and call
                        // checks as Chat above. The older injected raw sender retains its exact
                        // cancellation permission and one-key outcome. — GPT-6.2 Sol
                        let spotifyCall = spotifyVolume.callEpoch
                        let senderGuard = RawSenderGuard()
                        let sent: Bool
                        do {
                            // F2 (GPT-6.2 Astra review r3): manual End and manual mute replace the
                            // generation and cancel this task, but the live sender prepares in a
                            // detached task that never sees that cancellation, and the generation
                            // check below runs only after the key. A joined step therefore revokes
                            // its own permit on cancellation (NativeVoice's existing handler
                            // pattern) and while in flight (observeReceiptCall), so the sender's
                            // final permission check refuses. A first-frame raw step keeps its
                            // original behaviour. Found by GPT-6.2 Astra. Fixed by Claude Opus 5.5.
                            if scopedStep { audio.scopedRawPermit = permission }
                            defer { if scopedStep { audio.scopedRawPermit = nil } }
                            sent = try await withTaskCancellationHandler(operation: {
                                try await voice.setAudio(channel, beforeShortcut: { senderGuard.enter(); try permission.check() })
                            }, onCancel: { if scopedStep { permission.invalidate() } })
                        } catch let failure where !(failure is CancellationError) && !senderGuard.entered && !Task.isCancelled {
                            // F3 (GPT-6.2 Astra review r3): an error before the sender reached its
                            // guard (for example a speaker binding that needs a restart) sent no key.
                            // Report this step as failed and continue to the next request, which
                            // still needs its own permit, call and time checks, only under the same
                            // generation and verified active call. Anything else (cancellation, an
                            // error after the guard, a changed or unknown call) stops as before,
                            // with no key replayed. Found by GPT-6.2 Astra. Fixed by Claude Opus 5.5.
                            finishCommand(id, .failedBeforeDispatch, detail: failure.localizedDescription)
                            // The outer catch reports a stopping error, so record only when continuing.
                            guard generation == token, observedVoicePresence == .active, let call = audio.call,
                                  receiptSession == call else { throw failure }
                            Diagnostics.shared.failure("voice.audio.failed", failure)
                            continue
                        } catch let failure where senderGuard.entered && !(failure is CancellationError) && !Task.isCancelled {
                            // Delivery may have happened. Keep the explanation on this command
                            // only, and never retry an uncertain shortcut. — GPT-6.3 Astra
                            guard generation == token else { return }
                            finishCommand(id, .unknown, detail: failure.localizedDescription)
                            throw failure
                        }
                        guard generation == token else { return }
                        guard sent else { finishCommand(id, .failedBeforeDispatch); continue }
                        finishCommand(id, .submitted)
                        error = nil
                        if channel.controlsSpeakers { spotifyVolume.outputPhraseSent(channel.targetMuted, in: spotifyCall) }
                        else { spotifyVolume.microphonePhraseSent(channel.targetMuted, in: spotifyCall) }
                        showListening()
                        lastEvent = channel.shortcutSentMessage
                    }
                    // Synchronously after the last index check: nothing can join a finished drain.
                    closeSpokenAudio(audio)
                } catch is CancellationError {
                    return
                } catch {
                    guard generation == token else { return }
                    // The command already owns the reason in Last command. — GPT-6.3 Astra
                    Diagnostics.shared.failure("voice.audio.failed", error)
                }
            }
            // The main-actor task body cannot run before this synchronous assignment. — Claude Opus 5.5
            audio.task = task
            if !audio.independent { voiceTask = task }
    }

#if DEBUG
    var commandFixtureContestedVolumeOwnerCount: Int { commandContext.contestedVolumeOwnerCount }
    var commandFixtureMeasuredContestedVolumeOwnerCount: Int { commandContext.measuredContestedVolumeOwnerCount }
    func commandFixtureNewCaptureGeneration() -> Bool {
        guard hasCommandFixtureHome, listener.commandFixtureNewCaptureGeneration() else { return false }
        commandFixtureTiming = SpeechTimingTracker(); commandFixtureAudioTime = 0
        return true
    }
    // Legacy callback tests exercise a deliberately unavailable Spotify player without
    // the all-action sink. A regression must still never reach native output hardware.
    func commandFixtureRefuseOutputVolumeDevice() -> Bool {
        guard hasCommandFixtureHome else { return false }
        readOutputVolumeDevice = { throw BridgeError.message("The fixture has no output device.") }
        return true
    }
    var englishPromptFixture: NemotronEnglish { listener.nemotronEnglish }
    var recognitionWordHintsFixture: [String] { listener.recognitionWordHints }
    var inputNoiseReductionFixtureApplied: Bool { listener.inputNoiseReductionEnabled }
    var commandFixtureOrphanedOutputVolumeRequests: Int { outputVolumeRequests.values.filter { $0.root == nil }.count }
    var commandFixtureOutputVolumeRequestCount: Int { outputVolumeRequests.count }
    // Record reservations and scheduled step counts through the ordinary recognition path.
    // Only a disposable, owned profile can replace the native effect with this sink.
    // Stop before any real catalogue lookup or navigation in a disposable profile.
    var commandFixtureRefuseChat: (() -> Void)?
    var commandFixtureChatSnapshot: ShowChatCommand.Snapshot?
    private(set) var commandFixtureChatAttempts: [UUID] = []
    private var commandFixtureDispatch: ((String, String, UUID) -> Void)?
    private var commandFixtureExecution = CommandFixtureExecution.sink
    // An execution mode is useful only on the constructor-armed instance. Every noncanonical
    // action, future action and post-construction sink retains the original inert path. — GPT-6.1 Sol
    private func commandFixtureUsesSink(for action: String) -> Bool {
        guard commandFixtureDispatch != nil else { return false }
        return commandFixtureIsolation == nil || !(commandFixtureExecution.ownsSpeakerOutput(action) || commandFixtureExecution.ownsVoiceAudio(action)
            || commandFixtureExecution.ownsDeviceValue(action) || commandFixtureExecution.ownsVoiceCall(action)
            || commandFixtureExecution.ownsSpotifyVolume(action) || commandFixtureExecution.ownsShowVoice(action)
            || commandFixtureExecution.ownsApp(action) || commandFixtureExecution.ownsAgentFlow(action))
    }
    func recordCommandFixtureDispatch(_ sink: @escaping (String, String, UUID) -> Void) -> Bool {
        guard hasCommandFixtureHome else { return false }
        commandFixtureDispatch = sink
        return true
    }
    // REGRESSION-ISOLATION: arm this model's no-live-capture/no-live-effect boundary. Requires the
    // owned profile and an installed dispatch sink; call before any frame, enable or phrase change.
    // Pending phrase-update, route, dock and recovery work is cancelled; later starts and effects
    // are refused and counted. The sink proves admission and scheduling only, not an effect.
    // Found by GPT-6.2 Astra; implemented by Claude Opus 5.5. — Claude Opus 5.5
    private var commandFixtureIsolation: CommandFixtureIsolation?
    private(set) var commandFixtureListenerStarts = 0
    // R10: capture/effect/observer edges reached while this model held a sink without a boundary.
    private(set) var commandFixtureUnarmedEdges = 0
    var commandFixtureArmedBoundary: CommandFixtureIsolation? { commandFixtureIsolation }
    // Observe the real one-shot check in the isolated test home. This gives tests
    // a completion signal without injecting more audio or advancing any clocks.
    var commandFixtureEndingTask: Task<Void, Never>? {
        hasCommandFixtureHome ? pendingPause?.task : nil
    }
    // R10 teardown for an armed model: names every model-owned task or queued repeat still live,
    // then cancels them, stops the (never started) listener and shuts the Reply owner. A second
    // call after the caller drains must return [] — nothing re-scheduled itself after teardown.
    // — Claude Opus 5.5
    func commandFixtureTeardown() async -> [String] {
        guard commandFixtureIsolation != nil else { return ["unarmed"] }
        // R10 (Astra r10 pre-reservation finding): close admission before anything is drained, so a
        // name lookup's loaded callback, which re-enters only while enabled, finds it closed.
        enabled = false
        let tasks: [(String, Task<Void, Never>?)] = [
            ("voiceStatus", voiceStatusTask), ("speedTail", speedTail), ("speechModelSwitch", speechModelSwitchTask),
            ("inputNoiseReduction", inputNoiseReductionTask), ("showChat", showChatTask), ("showVoice", showVoiceTask),
            ("modelBarLaunch", modelBarLaunchTask), ("modelBarLaunchExpiry", modelBarLaunchExpiry),
            ("speakerOutput", speakerOutputTask), ("desktop", desktopTask), ("permissionRecovery", permissionRecoveryTask),
            ("voice", voiceTask), ("spokenAudio", activeSpokenAudio?.independent == true ? activeSpokenAudio?.task : nil),
            ("listening", listeningTask), ("automaticStart", automaticStartTask),
            ("input", inputTask), ("phraseUpdate", phraseUpdateTask)]
        var live = tasks.compactMap { name, task in task == nil ? nil : name }
        if repetitions.hasPendingWork { live.append("repetitions") }
        if desktopCommands.nameLookupPending { live.append("nameLookup") }
        // Awaited, not just cancelled and nilled: these finish on their own, and the closed
        // admission above makes the lookup's callback inert. Synthetic catalogue and journal only.
        if await desktopCommands.drainNameLookupForCommandFixture(), !live.contains("nameLookup") { live.append("catalog") }
        _ = await commandSummaryTask?.value
        commandSummaryTask = nil
        cancelSpokenAudio()
        for (_, task) in tasks { task?.cancel() }
        voiceStatusTask = nil; speedTail = nil; speechModelSwitchTask = nil; inputNoiseReductionTask = nil
        showChatTask = nil; showVoiceTask = nil; modelBarLaunchTask = nil; modelBarLaunchExpiry = nil
        speakerOutputTask = nil; desktopTask = nil; permissionRecoveryTask = nil; voiceTask = nil
        listeningTask = nil; automaticStartTask = nil; inputTask = nil; phraseUpdateTask = nil
        inputGeneration = UUID()
        repetitions.cancelPending()
        listener.stop()
        // R11: the one window in which the coordinator's closing nil dismissal is expected.
        commandFixtureIsolation?.tearingDown = true
        await notificationReplies.shutdown()
        commandFixtureIsolation?.tearingDown = false
        return live
    }
    func armCommandFixtureIsolation() -> CommandFixtureIsolation? {
        guard hasCommandFixtureHome, commandFixtureDispatch != nil else { return nil }
        if let commandFixtureIsolation { return commandFixtureIsolation }
        let isolation = CommandFixtureIsolation()
        commandFixtureIsolation = isolation
        phraseUpdateTask?.cancel(); phraseUpdateTask = nil
        inputTask?.cancel(); inputTask = nil; inputGeneration = UUID()
        automaticStartTask?.cancel(); automaticStartTask = nil
        listeningTask?.cancel(); listeningTask = nil
        permissionRecoveryTask?.cancel(); permissionRecoveryTask = nil
        readOutputVolumeDevice = { [weak isolation] in
            isolation?.refusedReads.append("outputVolumeDevice")
            throw BridgeError.message("The regression fixture has no output device.")
        }
        return isolation
    }
    // Drive the real restart callbacks on an armed model only: microphone route change, listener
    // configuration change and stall, dock change and wake, and a phrase update (which schedules
    // the Apple-local restart). Each must stop at the refused start edge. — Claude Opus 5.5
    func commandFixtureAttemptRestarts() -> Bool {
        guard hasCommandFixtureHome, commandFixtureIsolation != nil else { return false }
        inputs.onRouteChange?()
        listener.onConfigurationChange?()
        listener.onStall?(Diagnostics.now)
        dock.onChange?()
        dock.onWake?()
        updatePhrases()
        return true
    }
    private var commandFixtureTiming = SpeechTimingTracker()
    private var commandFixtureAudioTime = 0.0
    private var hasCommandFixtureHome: Bool {
        guard let home = ProcessInfo.processInfo.environment["HCHAT_CONTROL_FIXTURE_HOME"],
              home == ProcessInfo.processInfo.environment["CFFIXED_USER_HOME"],
              FileManager.default.homeDirectoryForCurrentUser.resolvingSymlinksInPath().path == URL(fileURLWithPath: home).resolvingSymlinksInPath().path,
              FileManager.default.fileExists(atPath: home + "/control-fixture-owner") else { return false }
        return true
    }
    // Exercise the actual listener boundary with the interrupted frame's clock, without
    // recognition or device I/O. The same private-profile guard protects both fixtures. — GPT-6.1 Sol
    func commandFixtureBoundary(pause: Double?, capturedAt: Double?, inputAudioTime: Double?, continuousRollover: Bool = false) -> Bool {
        guard hasCommandFixtureHome else { return false }
        listener.commandFixtureClock(capturedAt: capturedAt, deadline: nil, inputAudioTime: inputAudioTime,
                                     reset: true, continuablePause: pause, continuousRollover: continuousRollover) { }
        commandFixtureTiming = SpeechTimingTracker(); commandFixtureAudioTime = 0
        return true
    }
    // Feed the real listener callbacks only in an owned, isolated app-test profile.
    // This is absent from Release and exposes no IPC or native-input test route. — GPT-6.1 Sol
    func commandFixtureDiscardAndRecoverStaleFrame() {
        guard hasCommandFixtureHome else { return }
        listener.commandFixtureDiscardAndRecoverStaleFrame()
        commandFixtureTiming = SpeechTimingTracker(); commandFixtureAudioTime = 0
    }
    func commandFixtureRunningModel(_ model: SpeechModel) {
        guard hasCommandFixtureHome else { return }
        speechSelection = SpeechModelSelection(saved: model, canRun: { _ in true })
    }
    func commandFixtureQuiet(seconds: Double, capturedAt: Double, inputTime: Double, deadline: Double, nativeCustomGrouping: Bool = true, level: Double = 0, audioTime: Double? = nil) {
        guard hasCommandFixtureHome else { return }
        listener.commandFixtureClock(capturedAt: capturedAt, deadline: deadline, inputAudioTime: inputTime) {
            // Production keeps decoded progress separate from newer captured input; a backlog
            // cannot impersonate a two-second modeled final. Existing rows keep equal clocks.
            // — GPT-6.1 Sol
            let decoded = audioTime ?? inputTime
            listener.onAudioActivity?(level, seconds, decoded)
            let result = SpeechUpdate(text: nil, audioTime: decoded, inputAudioTime: inputTime)
            // R12: the listener's one frame delivery, custom completions included. — Claude Opus 5.5
            listener.deliverCommandFrame(result, customGrouping: nativeCustomGrouping,
                                         deliverable: listener.commandFixtureDeliverable())
        }
    }
    func commandFixtureVoicePresence(_ presence: VoiceCallPresence, session: String?) {
        guard hasCommandFixtureHome else { return }
        observedVoicePresence = presence; receiptSession = session
    }
    // The real observer path (scope + pending-step cancellation), without any native read.
    // — Claude Opus 5.5
    func commandFixtureObserveCall(_ presence: VoiceCallPresence, session: String?) {
        guard hasCommandFixtureHome else { return }
        observeReceiptCall(presence, call: session)
    }
    // R12 G1: hold the frame's busy snapshot on an ARMED model only, so a busy-discarded Voice audio
    // occurrence can be checked for "no task, no busy change, no lookup". — Claude Opus 5.5
    func commandFixtureBusy(_ value: Bool) -> Bool {
        guard hasCommandFixtureHome, commandFixtureIsolation != nil else { return false }
        busy = value
        return true
    }
    private(set) var commandFixtureJoinedOpenings: [UUID] = []
    // Only an armed disposable profile may model an opening; this creates no task or call.
    func commandFixturePendingOpening() -> UUID? {
        guard hasCommandFixtureHome, commandFixtureIsolation != nil else { return nil }
        let context = VoiceStartContext()
        voiceStartContext = context
        busy = true
        return context.id
    }
    func commandFixtureReplaceVoiceTask(_ task: Task<Void, Never>?, previous: Task<Void, Never>?) -> Bool {
        guard hasCommandFixtureHome, commandFixtureIsolation != nil, voiceTask == previous else { return false }
        voiceTask = task
        busy = task != nil
        return true
    }
    var commandFixtureSpokenAudioTask: Task<Void, Never>? { activeSpokenAudio?.task }
    func commandFixtureFrame(_ text: String, reset: Bool = false, enabled: Bool = true,
                             timings: [(word: String, start: Double, end: Double)]? = nil, finalized: Bool = false,
                             capturedAt: Double? = nil, inputAudioTime: Double? = nil, liveDeadline: Double? = nil,
                             replyRecognition: NotificationReplyCore.Recognition? = nil,
                             completedCustom: [CustomCommandUtterance] = [], nativeCustomGrouping: Bool? = nil, genuineFinalCount: Int? = nil, finalizedWordCount: Int? = nil,
                             nativeSegments: Bool = false, level: Double = 0.2, audioTime: Double? = nil) -> Bool {
        guard hasCommandFixtureHome else { return false }
        self.enabled = enabled
        if reset { updatePhrases(); listener.onSession?(); commandFixtureTiming = SpeechTimingTracker(); commandFixtureAudioTime = 0 }
        commandFixtureAudioTime = audioTime ?? (commandFixtureAudioTime + 0.1)
        // Real onText always receives SpeechTimingTracker's aligned words, even
        // when the backend has no native spans. Empty timings are not that route.
        let aligned = commandFixtureTiming.update(text, at: commandFixtureAudioTime, supplied: timings)
        listener.commandFixtureClock(capturedAt: capturedAt, deadline: liveDeadline, inputAudioTime: inputAudioTime) {
            // `level` lets a fixture publish words on a quiet frame, as a streaming model does
            // when it decodes the last word after the speaker stops. — Claude Opus 5.5
            listener.onAudioActivity?(level, 0.1, aligned.last?.end ?? commandFixtureAudioTime)
            // Preserve the real callback order while testing the reply-to-wake
            // handoff; this route exists only in the isolated Debug fixture.
            // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            if let replyRecognition { listener.onReplyRecognition?(replyRecognition) }
            listener.deliverCommandText(text, aligned: aligned, native: timings)
            if finalized, runningSpeechModel != .appleLocal { listener.onUtteranceEnd?() }
            // R12 (Astra r11 F3 listener coverage): a custom route now goes through the listener's
            // one frame delivery: the same frame (the supplied timings, not aligned estimates), the
            // real Apple segment flag when `nativeSegments` (a missing genuine count is zero, as in
            // production), the frame owner's word-ordered queue, and the listener's Reply/session
            // guard. Without a route, injected completions still go straight to the observer after
            // the frame, as before. — Claude Opus 5.5
            let result = SpeechUpdate(text: text, audioTime: aligned.last?.end ?? commandFixtureAudioTime,
                utteranceEnded: finalized, wordTimings: timings, finalizedWordCount: finalizedWordCount,
                completedCommandUtterances: completedCustom, genuineFinalCount: genuineFinalCount)
            if let nativeCustomGrouping {
                listener.deliverCommandFrame(result, usesNativeSegments: nativeSegments && !nativeCustomGrouping,
                    customGrouping: nativeCustomGrouping, deliverable: listener.commandFixtureDeliverable())
            } else {
                listener.deliverCommandFrame(result)
                for utterance in completedCustom { listener.onCompletedCommandUtterance?(utterance) }
            }
        }
        return true
    }
#endif
    // Stops, new wakes, desktop changes and quit keep the words heard so far,
    // labelled `interrupted` because the opening's end may be missing.
    private func finishStartupSpeech(preserveRequested: Bool, boundary: StartupSpeechFile.Boundary = .interrupted) {
        guard let capture = startupSpeech else { return }
        startupSpeech = nil
        guard capture.published else { return }
        if preserveRequested {
            finishedStartupObservation = (capture.id, Diagnostics.now)
            startupSpeechFile.update(id: capture.id, text: capture.text, truncated: capture.truncated, boundary: boundary)
            // Metadata only: never the recognised words.
            Diagnostics.shared.record("voice.startup_speech.ready",
                numbers: ["characters": Double(capture.text.count), "seconds_after_open": capture.openSeconds],
                info: ["request": capture.id.uuidString, "boundary": boundary.rawValue,
                       "truncated": String(capture.truncated || boundary.mayBeIncomplete),
                       "opening_words": String(capture.hasOpeningWords), "alignment": capture.alignment.rawValue])
        }
        else { startupSpeechFile.cancel(id: capture.id) }
    }
    private func cancelStartupSpeech() {
        if let pending = reusedStartup { startupSpeechFile.cancel(id: pending.id) }
        reusedStartup = nil
        startupCommand = nil; newVoiceHandoff = nil
        voiceChatCreation.cancel(); voiceChatCreationInput = nil
        modelBarLaunch.cancel(); modelBarLaunchExpiry?.cancel(); postLaunchID = nil
        startupSpeech = nil
        finishedStartupObservation = nil
        if let id = lastStartupSpeechID { startupSpeechFile.cancel(id: id); lastStartupSpeechID = nil }
    }
    private func recordStartupSnapshot(_ capture: StartupSpeechBuffer, event: String, inputCharacters: Int) {
        Diagnostics.shared.record("voice.startup_speech.\(event)",
            numbers: ["input_characters": Double(inputCharacters), "captured_characters": Double(capture.text.count),
                      "seconds_after_open": capture.openSeconds],
            info: ["request": capture.id.uuidString, "alignment": capture.alignment.rawValue,
                   "opening_words": String(capture.hasOpeningWords)])
    }
    func quit(localUpdate transaction: UUID? = nil, expiresAt: Double? = nil) {
        if let transaction {
            let remaining = expiresAt.map { $0 - Date().timeIntervalSince1970 } ?? 0
            localUpdateQuit = (transaction, Diagnostics.now + max(0, min(120, remaining.isFinite ? remaining : 0)))
        } else { localUpdateQuit = nil }
        NSApp.terminate(nil)
    }
    func restoreAfterFailedUpdate() async {
        guard quitting else { return }
        // Keep an in-progress dock deadline (or an already-active session).
        // Changes to listening settings or docking invalidate this saved state.
        dock.refresh()
        if let saved = updateListeningDelay { dockDelay = saved }
        updateListeningDelay = nil
        quitting = false; busy = false; voiceTask = nil
        quittingForLocalUpdate = false; localUpdateTargetBuild = nil; localUpdateTargetVersion = nil
        localUpdateTargetCodeHash = nil
        outputVolumeCommands.resume()
        spotifyVolume.setEnabled(lowerSpotifyDuringChat)
        spotifyVolume.startVideoMusicObservation(enabled: restoreVideoMusicState) { [weak self] completion in
            self?.videoBridge.probeMusicBridge(completion)
        }
        voiceClarity.start()
        if voicePeerPriority.enabled { voicePeerMailbox.start() }
        updateVoiceCallMonitoring()
        microphone = await voice.reattachAfterFailedUpdate()
        confirmedVoiceStatusRead()
        showListening()
        // Re-evaluate the saved listening choice and current docking state.
        applyAutomaticListening()
    }
    func prepareToQuit(preservingSpotify: Bool = false) async -> Bool {
        guard !quitting, !runningCustomScript else { return false }
        let handoff = localUpdateQuit; localUpdateQuit = nil
        func markQuitting() {
            Diagnostics.shared.record("app.quit.requested")
            updateListeningDelay = dockDelay
            if enabled { updateListeningDelay?.resumeActiveSession() }
            quitting = true
        }
        if let handoff {
            guard canQuitLocalUpdate(transaction: handoff.transaction) else {
                Diagnostics.shared.record("speech.update.quit_refused", info: ["reason": "reservation-changed"])
                return false
            }
            // The original request owns one bounded wait. Readiness snapshots
            // can change between input buffers; try only at actual completed
            // command callbacks, with the SAME quiet/ownership/atomic claim.
            // No new command, capture, polling loop or settling delay. — Codex
            let accepted = await listener.atCommittedCaptureBoundary(deadline: handoff.deadline) { [self] in
                guard canQuitLocalUpdate(transaction: handoff.transaction) else { return .refused }
                guard canHandoffLocalUpdate else { return .waiting }
                guard localSpeechUpdate?.beginQuit(transaction: handoff.transaction) == true else { return .refused }
                guard listener.pauseCaptureForHandoff() else {
                    localSpeechUpdate?.refuseQuit()
                    return .waiting
                }
                // Commit admission in this same synchronous callback, before
                // resuming the suspended Quit cleanup on MainActor.
                markQuitting()
                return .accepted
            }
            guard accepted else {
                var evidence = listener.handoffEvidence
                evidence["quiet_seconds"] = standaloneWake.quietSeconds
                evidence["has_words"] = standaloneWake.hasTranscriptWords ? 1 : 0
                evidence["last_word_end"] = standaloneWake.latestWordAudioEnd ?? -1
                evidence["input_audio_time"] = listener.resultInputAudioTime ?? -1
                evidence["own_busy"] = busy || runningCustomScript || capturingStartupSpeech
                    || notificationReplies.hasOpenAttempt || switchingSpeakerOutput || repetitions.hasPendingWork ? 1 : 0
                Diagnostics.shared.record("speech.update.quit_refused", numbers: evidence,
                    info: ["reason": "committed-boundary-unavailable"])
                return false
            }
        } else { markQuitting() }
        if handoff != nil {
            let target = localSpeechUpdate?.snapshot
            localUpdateTargetBuild = target?.build.map(String.init); localUpdateTargetVersion = target?.version
            localUpdateTargetCodeHash = localSpeechUpdate?.preparedCodeHash
            quittingForLocalUpdate = true
            await localSpeechUpdate?.relinquishForQuit()
        }
        else if await localSpeechUpdate?.cancelCurrent() == false {
            // No capture/call cleanup has started yet. Keep the original listener
            // useful when its exact prepared worker's retirement is unconfirmed.
            // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            quitting = false; updateListeningDelay = nil
            Diagnostics.shared.record("speech.update.quit_refused", info: ["reason": "retirement-unconfirmed"])
            return false
        }
        spotifyVolume.videoMusicGate.invalidate()
        permissionRecoveryPending = false; permissionRecoveryTask?.cancel(); permissionRecoveryTask = nil
        // Begin releasing H Chat's Voice audio path before other quit work. — Claude Opus 5.5; GPT-6.2 Sol
        voiceClarity.stop()
        speechModelSwitchTask?.cancel(); speechModelSwitchTask = nil
        outputVolumeCommands.stopAccepting()
        await notificationReplies.shutdown()
        showVoiceTask?.cancel()
        cancelShowChat()
        let pendingAgentFlow = Array(agentFlowTasks.values)
        cancelAgentFlowRecording()
        for task in pendingAgentFlow { await task.value }
        let pendingSpeed = speedTail; pendingSpeed?.cancel()
        let pendingModelBar = modelBarLaunchTask
        modelBarLaunch.cancel(); pendingModelBar?.cancel(); modelBarLaunchExpiry?.cancel()
        voiceChatCreation.cancel(); voiceChatCreationInput = nil; reusedStartup = nil; postLaunchID = nil
        voiceStatusTask?.cancel(); voiceStatusTask = nil
        voiceCalls.stop()
        voicePeerMailbox.stop()
        videoBridge.stop()
        let previous = voiceTask
        let pendingSpokenAudio = activeSpokenAudio?.task
        voice.detachForQuit()
        stopLocal()
        await voicePeerPriority.shutdown()
        await previous?.value
        await pendingSpokenAudio?.value
        await pendingModelBar?.value
        await pendingSpeed?.value
        do { try await CodexVoiceSpeed.shared.shutdown() }
        catch { Diagnostics.shared.failure("voice.defaults.restore_failed", error) }
        await speakerOutputTask?.value // Let the helper finish microphone recovery before exit.
        // Both speech and agent volume writes drain here before the process exits.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        await outputVolumeCommands.finish()
        archive.flush()
        await startupSpeechFile.flush()
        await spotifyVolume.shutdown(preservingVolume: preservingSpotify)
        // Updates wait for model transfers (UpdateSafety); normal Quit stops them and
        // their staging folders are removed. Installed models are untouched.
        await speechModels.cancelAll()
        await voiceClarity.shutdown()
        return true
    }
}
