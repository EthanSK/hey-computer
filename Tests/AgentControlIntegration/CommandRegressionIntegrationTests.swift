// GateModel owner of the command regression gate. Every case in Tests/Fixtures/CommandRegressions.json,
// including the pure video/fixed cases, runs through the real listener callbacks, GateModel's
// command owners, admission and repeat scheduler, recorded at the isolated dispatch sink: the
// exact ordered action[:target] list (each repeated case's steps included), with unchanged frames
// after it. A missing expectation fails; nothing is skipped. scripts/test-command-regressions.sh
// runs this class on a disposable profile and checks the receipt's executed count.
// Found by GPT-6.2 Astra (R12); implemented by Claude Opus 5.5. — Claude Opus 5.5
//
// R10 NO-LIVE-CAPTURE / NO-EFFECTS BINDING (Astra next-native-isolation and r10 reviews):
//   • CommandFixtureProfile.validate() runs before any preference, singleton or model access, also
//     under a direct XCTest run. No regression receipt requested: skip with nothing constructed
//     (the gate script fails a skip). Requested but invalid: fail with nothing constructed.
//   • Each row gets a fresh model built through GateModelOwners with every dependency supplied
//     before construction: non-observing synthetic microphone hardware, preview speech models,
//     an inert video transport, both cue factories, a denying Voice transport, denying Spotify and
//     authorization fakes, an inert Voice-call reader, a fixed non-observing dock, a non-observing
//     desktop session, a private Reply owner with an inert video hold (no distributed observer),
//     a windowless HUD, a private command journal and synthetic desktop, frontmost, Codex and
//     accessibility reads. The validated construction token arms the boundary on GateModel.init's
//     first line, so no callback, task or mutation precedes it.
//   • Each row starts from owned preferences written before construction (no didSet mutation), and
//     a prior row's aliases, repetitions, custom commands and receipts cannot carry over.
//   • Counters: armed at construction, listener starts (0), unarmed edges (0), default denials (0),
//     refused capture starts after the real restart callbacks, refused observers, teardown residue
//     after drain (0). Scheduler counts prove admission and order only, never an OS effect or
//     readback order, which remain open.
//   • r10 delta: rows are built only through GateModel.commandFixture(_:construction:) from a
//     complete, non-optional CommandFixtureDependencies (no individual production fallback);
//     refused effects must be empty; synthetic reads are allowlisted with exact counts (the
//     output-volume device and Show Chat's input counters, one per reservation); every injected
//     frame must be accepted; every counter is rechecked after teardown; each receipt carries the
//     measured sums, never literals; each of the three methods writes its own receipt.
//   • R11 (Astra r10p1 native disposition): the coordinator's closing nil dismissal is counted
//     exactly per teardown call (teardownDismissals), and every other nil or presentation stays
//     an unexpected observer; the Reply attempt is cancelled and its inert media release
//     acknowledged before shutdown; saved-command rows run through the native or timed listener
//     route as well as the direct callback, republish their final on every unchanged frame and
//     expect exact sound-identity targets (customScript:#N).
//   • R12 (Gemini 4 Neon G1, confirmed by GPT-6.2 Astra r11): the Voice audio task starts only
//     after a reservation hands back a real step, and the host shortcut-notice lookup is refused
//     on every fixture path; both are measured (voiceAudioTaskLaunches, refusedShortcutLookups)
//     and must be zero, including the mixed, same-frame, expired and busy batch method. The
//     Reply probe's two nil dismissals are exported separately (probeDismissals). Saved-command
//     rows now expect two runs for two distinct occurrences, run in spoken order with built-ins
//     (CUST-ORD*), and the native route uses the real Apple segment flag, an explicit genuine
//     count and the listener's Reply/session delivery guard.
// Synthetic text and identities only. UNRUN; not cleared for execution. — Claude Opus 5.5
import AppKit
import CoreAudio
import Combine
import SQLite3
import XCTest
@testable import HelloChat

#if DEBUG

// Shared strict constructor and teardown only. Each concrete XCTest class retains its
// existing selectors. A raw shortcut fixture cannot opt into the combined Chat owner.
// Found by GPT-6.1 Sol. Fixed by GPT-6.2 Astra. — GPT-6.2 Astra
@MainActor class CommandFixtureTestCase: XCTestCase {
    fileprivate struct Inventory: Decodable {
        struct Speaker: Decodable { var names: String; var output: String }
        struct Input: Decodable { var names: [String]; var uid: String; var device: String }
        // R11: `customCommands` adds further synthetic saved commands after `custom` (command #1);
        // `disabled` names phrase slots whose Home command is switched off before construction.
        struct Setup: Decodable {
            var dictionaries: [String: [String]]?; var speakers: [Speaker]?; var inputs: [Input]?; var custom: [String]?
            var customCommands: [[String]]?; var disabled: [String]?
            var sentenceTiming: Bool?
            // Old saved data is loaded normally rather than passed through new-command
            // conflict validation. Effects still use the constructor-armed sink.
            var existingCustomCommands: [[String]]?
        }
        struct Expect: Decodable { var owner: String; var dispatch: [String]; var refusal: String?; var repeats: Int?; var progress: Double?; var beforeFinalDispatch: [String]? }
        // R11: `customRoute` sends the final (and its republications) through the listener's real
        // custom completion: "native" (genuine finals), "timed" (TimedCustomSpeech) or, absent,
        // the direct completed-utterance callback.
        struct Case: Decodable {
            var id: String; var slot: String; var text: String; var frames: [String]?; var untimed: Bool?; var final: Bool?
            var customRoute: String?; var expired: Bool?; var refusedTarget: String?; var finalOnFirstFrame: Bool?
            var realProgressClock: Bool?; var staleProgressFrame: Bool?
            var setup: Setup?; var expect: Expect?
            var arguments: [String]?
        }
        var schema: Int
        var cases: [Case]
    }
    // Every fake that stands for a real-world effect records a denial here; synthetic cue plays are
    // counted separately. Lock-protected because some fakes run off the main actor.
    fileprivate final class Ledger: @unchecked Sendable {
        private let lock = NSLock()
        private var deniedNames: [String] = [], cueNames: [String] = [], readNames: [String] = []
        private let trapsOnDenial: Bool
        init(trapsOnDenial: Bool = false) { self.trapsOnDenial = trapsOnDenial }
        func deny(_ name: String) {
            lock.lock(); deniedNames.append(name); lock.unlock()
            if trapsOnDenial { preconditionFailure("A combined Chat fixture reached a forbidden dependency: \(name)") }
        }
        private var cueObserver: ((String) -> Void)?
        func cue(_ name: String) {
            lock.lock(); cueNames.append(name); let observer = cueObserver; lock.unlock()
            observer?(name)
        }
        func observeCue(_ observer: ((String) -> Void)?) { lock.lock(); cueObserver = observer; lock.unlock() }
        func read(_ name: String) { lock.lock(); readNames.append(name); lock.unlock() }   // Synthetic, allowlisted.
        var denied: [String] { lock.lock(); defer { lock.unlock() }; return deniedNames }
        var cues: [String] { lock.lock(); defer { lock.unlock() }; return cueNames }
        var reads: [String] { lock.lock(); defer { lock.unlock() }; return readNames }
    }
    fileprivate struct Denied: Error { let name: String }
    // Sink records: the action[:target] list, plus each reservation's identity so synthetic reads
    // can be counted per reservation (a repeated step reuses its reservation's read).
    fileprivate final class Runs {
        var values: [String] = []
        var reservations: [(action: String, target: String, id: UUID)] = []
        func record(_ action: String, _ target: String, _ id: UUID) {
            values.append(target.isEmpty ? action : action + ":" + target)
            if !reservations.contains(where: { $0.action == action && $0.id == id }) { reservations.append((action, target, id)) }
        }
        func reservationCount(_ action: String) -> Int { reservations.filter { $0.action == action }.count }
    }
    // The only synthetic reads a row may make, each once per reservation of its owning action.
    private static let syntheticReads = ["outputVolumeDevice": PhraseSlot.outputVolumePhrase.rawValue,
                                         "physicalInputCounters": PhraseSlot.showChatPhrase.rawValue]
    private final class Player: FeedbackPlayback {
        let name: String, ledger: Ledger
        init(_ name: String, ledger: Ledger) { self.name = name; self.ledger = ledger }
        var currentTime = 0.0
        var volume: Float = 0
        var duration = 0.2
        func play() -> Bool { ledger.cue(name); return true }   // Synthetic: no audio device.
        func stop() {}
    }
    private final class InertVideoTransport: VideoBridgeTransport {
        let ledger: Ledger
        var onReply: (@MainActor (VideoBridgeReply) -> Void)?
        let sentenceTiming: Bool
        init(ledger: Ledger, sentenceTiming: Bool) {
            self.ledger = ledger
            self.sentenceTiming = sentenceTiming
        }
        func post(requestId: String, action: String, issuedAt: Int, seconds: Int?, volumePercent: Int?) {
            // Only timed fixtures need a playback read. Keep refusing every
            // media action, including one hidden in a timing test.
            guard sentenceTiming, action == "playbackStatus", seconds == nil, volumePercent == nil else {
                ledger.deny("video.post")
                return
            }
            Task { @MainActor [onReply] in
                onReply?(.init(requestId: requestId, action: action, state: "done", changed: false,
                    protocolVersion: 1, capabilities: ["videoPlaybackStateV1", "hostVideoPlaybackStateV1", "relayVideoPlaybackStateV1"],
                    playing: false, paused: true, confirmed: true, observedAt: issuedAt))
            }
        }
    }
    // OI-178/OI-186 (Chrome Zoom): the regression fixture never posts a tab-zoom request; any
    // attempt is a ledger denial. — Claude Opus 5.5
    private final class InertTabZoomTransport: TabZoomTransport {
        let ledger: Ledger
        var onReply: (@MainActor (String) -> Void)?
        init(ledger: Ledger) { self.ledger = ledger }
        func post(payload: String) { ledger.deny("tabZoom.post") }
    }
    fileprivate final class InertReplyVideo: NotificationReplyVideoHolding {
        var acquired = Set<UUID>(), released = Set<UUID>()
        func acquire(_ owner: UUID, changed: @escaping (NotificationReplyCoordinator.MediaHold) -> Void) { acquired.insert(owner); changed(.none) }
        func renew(_ owner: UUID) {}
        func release(_ owner: UUID, completion: @escaping (Bool) -> Void) { released.insert(owner); completion(true) }
    }
    fileprivate struct Row {
        let model: GateModel
        let engine: RepeatedCommands
        let ledger: Ledger
        let boundary: CommandFixtureIsolation
        let replies: NotificationReplyCoordinator
        let replyVideo: InertReplyVideo
        let directory: URL

        // Ethan’s rewind sound follows measured movement. This sink only observes
        // dispatch, so every rewind must still own its cue but stay silent here.
        // RewindCommandIntegrationTests exercises the reply and actual playback request.
        @MainActor var expectedStartSounds: [String] {
            boundary.startCues.compactMap { entry in
                guard let cue = entry.cue, PhraseSlot(rawValue: entry.action)?.isRewind != true else { return nil }
                if cue.hasPrefix("customScript.") { return FeedbackSounds.Cue.customScript.rawValue }
                return FeedbackSounds.DedicatedCommand(rawValue: cue)?.cue.rawValue ?? cue
            }
        }
    }
    fileprivate typealias Spans = [(word: String, start: Double, end: Double)]
    // The same conventions as Tests/CommandRegressionTests.swift's RegressionSpeech.
    fileprivate static func plain(_ marked: String) -> String {
        marked.replacingOccurrences(of: " | ", with: " ").replacingOccurrences(of: "|", with: " ")
    }
    fileprivate static func spans(_ marked: String) -> Spans {
        var clock = 1.0, spans: Spans = []
        for (index, piece) in marked.components(separatedBy: "|").enumerated() {
            if index > 0 { clock += 1.5 }
            for word in PhraseMatcher.words(piece) { spans.append((word, clock, clock + 0.15)); clock += 0.2 }
        }
        return spans
    }
    // `action:*` needs a real, non-empty target (Astra r10: an empty target no longer passes).
    fileprivate static func matches(_ expected: [String], _ actual: [String]) -> Bool {
        expected.count == actual.count && zip(expected, actual).allSatisfy { want, got in
            guard want.hasSuffix(":*") else { return want == got }
            let action = String(want.dropLast(2))
            return got.hasPrefix(action + ":") && got.count > action.count + 1
        }
    }
    // The only observers a row may refuse: construction-time shortcut and keybinding preparation.
    private static let constructionRefusals = ["shortcutLeaseRestore", "prepareShortcuts"]
    private static let syntheticPID = getpid()   // This test process; never a real target app.

    // Validated once per process, before the first preference or model access. Later methods reuse
    // the same answer (the first method writes the receipt, which a fresh check would refuse).
    private static var validated: Result<CommandFixtureProfile, Error>?
    fileprivate func regressionProfile() throws -> CommandFixtureProfile? {
        if let validated = Self.validated { return try validated.get() }
        guard ProcessInfo.processInfo.environment[CommandFixtureProfile.receiptKey] != nil else {
            throw XCTSkip("Command regression run not requested (no \(CommandFixtureProfile.receiptKey)); nothing was constructed")
        }
        let result = Result { () throws -> CommandFixtureProfile in
            let profile = try CommandFixtureProfile.validate(requireFreshReceipt: true)
            let outside = profile.derivedPathsOutsideProfile()
            guard outside.isEmpty else {
                throw CommandFixtureProfile.Refusal(description: "home-derived paths outside the profile: \(outside)")
            }
            return profile
        }
        Self.validated = result
        do { return try result.get() } catch {
            XCTFail(String(describing: error))   // Nothing has been constructed or written.
            return nil
        }
    }

    // Owned preferences for one row, written before construction so the model reads them in its
    // stored defaults instead of being mutated afterwards. Only this process's app domain inside
    // the validated profile is cleared; XCTest's own keys are left alone.
    private func resetOwnedPreferences(sentenceTiming: Bool = false) {
        let defaults = UserDefaults.standard
        for key in defaults.persistentDomainKeys() { defaults.removeObject(forKey: key) }
        try? FileManager.default.removeItem(at: CustomScriptPhrases.file)   // Inside the profile (validated).
        defaults.set(false, forKey: "soundEffects")
        defaults.set(false, forKey: "bringHomeForward")
        defaults.set(true, forKey: "similarPhrases")
        // The exhaustive literal registry witnesses retain their explicit supported policy;
        // CommandAdmissionIntegrationTests separately exercises default sentence timing.
        defaults.set(sentenceTiming, forKey: CommandTimingSettings.enabledPreferenceKey)
        // Astra r10 02:02 note: listener.stop() in teardown would otherwise schedule a transcript
        // archive boundary on the archive's private queue, outside the model's task list.
        defaults.set(false, forKey: "saveTranscripts")
    }

    fileprivate func makeRow(_ id: String, profile: CommandFixtureProfile, disabledCommands: Set<String> = [],
                         sentenceTiming: Bool = false,
                         appNames: [String] = ["Fixture"],
                         appFixture: ((inout DesktopCommands.Environment) -> Void)? = nil,
                         execution: CommandFixtureExecution = .sink, soundEffects: Bool = false,
                         preparePreferences: () -> Void = {}, journalDirectory: URL? = nil, trapsOnDenial: Bool = false,
                         constructionProbe: (@MainActor (CommandFixtureDependencies, CommandFixtureConstruction) throws -> Void)? = nil,
                         microphones: MicrophoneInputs.Hardware? = nil, docked: Bool = false,
                         sink: @escaping (String, String, UUID) -> Void) throws -> Row {
        resetOwnedPreferences(sentenceTiming: sentenceTiming)
        UserDefaults.standard.set(soundEffects, forKey: "soundEffects")
        for key in [PhraseList.defaultsKey, "phraseDictionaries", CommandAvailability.preferenceKey,
                    SpeakerOutputSettings.defaultsKey, SwitchInputNamedMicrophones.defaultsKey] {
            XCTAssertNil(UserDefaults.standard.object(forKey: key), "\(id): \(key) carried over from an earlier row")
        }
        // R11: a row's switched-off Home commands are owned preferences too, read at construction.
        if !disabledCommands.isEmpty { CommandAvailability(disabledIDs: disabledCommands).save() }
        preparePreferences() // Only after the private-domain reset; exercises first construction.
        if let journalDirectory {
            guard journalDirectory.standardizedFileURL.path.hasPrefix(profile.home.path + "/") else {
                throw CommandFixtureProfile.Refusal(description: "The reused journal escaped the private fixture profile")
            }
            let values = try journalDirectory.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
            guard values.isDirectory == true, values.isSymbolicLink == false,
                  journalDirectory.resolvingSymlinksInPath().path == journalDirectory.standardizedFileURL.path else {
                throw CommandFixtureProfile.Refusal(description: "The reused journal is not a real private fixture directory")
            }
        }
        let directory = try profile.rowDirectory(id)
        let ledger = Ledger(trapsOnDenial: trapsOnDenial), engine = RepeatedCommands()
        let cues = directory.appendingPathComponent("cues", isDirectory: true)   // Never created: no cue file is read.
        let feedback = FeedbackSounds(locate: { cues.appendingPathComponent($0.rawValue + ".wav") },
            createPlayer: { Player($0.deletingPathExtension().lastPathComponent, ledger: ledger) },
            createCustomPlayer: { _ in ledger.deny("cue.generated.player"); throw Denied(name: "cue.generated.player") },
            resolveCustom: { _ in ledger.deny("cue.generated.resolve"); throw Denied(name: "cue.generated.resolve") },
            defaults: .standard, playbackExecutor: FeedbackPlaybackExecutor(submit: { $0() }), record: { _, _, _ in })
        var transport = NativeVoice.Transport(snapshot: {
            VoiceSnapshot(pid: nil, inputRunning: false, recorderRunning: false, microphone: nil, accessibilityAllowed: true)
        }, send: { _, _ in ledger.deny("voice.send"); throw Denied(name: "voice.send") },
           activate: { _ in ledger.deny("voice.activate"); throw Denied(name: "voice.activate") })
        transport.requestEnd = { ledger.deny("voice.requestEnd"); throw Denied(name: "voice.requestEnd") }
        transport.retryEnd = { _ in ledger.deny("voice.retryEnd"); throw Denied(name: "voice.retryEnd") }
        transport.launch = { ledger.deny("voice.launch"); throw Denied(name: "voice.launch") }
        transport.unmute = { _ in ledger.deny("voice.unmute"); throw Denied(name: "voice.unmute") }
        transport.startSession = { .interactive }
        transport.wait = { _ in ledger.deny("voice.wait"); throw CancellationError() }
        transport.guardedShortcut = { _, _, _ in ledger.deny("voice.guardedShortcut"); throw Denied(name: "voice.guardedShortcut") }
        transport.audioTargetPID = { nil }
        transport.prepareNewVoiceSpeed = { _, _ in ledger.deny("voice.prepareNewVoiceSpeed"); throw Denied(name: "voice.prepareNewVoiceSpeed") }
        transport.finishLaunchDefaults = { _, _ in ledger.deny("voice.finishLaunchDefaults"); throw Denied(name: "voice.finishLaunchDefaults") }
        transport.prepareReuse = { _, _ in ledger.deny("voice.prepareReuse"); throw Denied(name: "voice.prepareReuse") }
        transport.currentCall = { ledger.deny("voice.currentCall"); return VoicePeerReceipt(status: .disabled) }
        transport.physicalInput = { ledger.deny("voice.physicalInput"); return [0] }
        let microphone = MicrophoneInput(id: 9_100, uid: "fixture.regression.microphone", name: "Fixture regression microphone")
        // A device-value row (visible finding 5) supplies its own fake microphones. — Claude Opus 5.5
        let inputs = MicrophoneInputs(defaults: .standard, hardware: microphones ?? .init(devices: { [microphone] }, systemDefault: { 9_100 }))
        let replyVideo = InertReplyVideo()
        let replies = NotificationReplyCoordinator(settings: NotificationReplySettings(defaults: .standard),
            directory: directory.appendingPathComponent("notification-replies-v1", isDirectory: true), compositionVideo: replyVideo)
        replies.showPresentation = { _ in ledger.deny("reply.presentation") }   // GateModel re-routes to its refusal.
        replies.currentDesktop = { (directory.appendingPathComponent("fixture-codex"), Self.syntheticPID) }
        replies.readDesktopProcess = { _ in ledger.deny("reply.readDesktopProcess"); return nil }
        replies.configurationExecutable = { _ in ledger.deny("reply.configurationExecutable"); throw Denied(name: "reply.configurationExecutable") }
        replies.submitRelay = { _ in ledger.deny("reply.submitRelay"); throw Denied(name: "reply.submitRelay") }
        replies.captureOrigin = { _, _, _ in ledger.deny("reply.captureOrigin"); throw Denied(name: "reply.captureOrigin") }
        replies.validateOrigin = { _ in ledger.deny("reply.validateOrigin"); throw Denied(name: "reply.validateOrigin") }
        replies.validateSubmittedOrigin = { _, _ in ledger.deny("reply.validateSubmittedOrigin"); throw Denied(name: "reply.validateSubmittedOrigin") }
        replies.observeOrigin = { _, _, _ in ledger.deny("reply.observeOrigin"); throw Denied(name: "reply.observeOrigin") }
        replies.openOrigin = { _, _ in ledger.deny("reply.openOrigin"); return false }
        // App, zoom and media owner: updatePhrases() inside init reads its catalogue, so it is
        // supplied before construction. No running-app list, installed-app scan or key post.
        var desktop = DesktopCommands.Environment()
        let target = AppCandidate(id: "fixture.active", names: appNames, url: nil, pid: Self.syntheticPID)
        desktop.session = { .interactive }; desktop.running = { [target] }; desktop.isFrontmost = { _ in true }
        desktop.reveal = { _ in true } // Inert: the sink claims an app request before any reveal.
        desktop.frontmostName = { "Fixture" }
        desktop.installed = { [] }
        desktop.verify = { _ in ledger.deny("desktop.verify"); return false }
        desktop.activate = { _ in ledger.deny("desktop.activate"); return false }
        desktop.open = { _ in ledger.deny("desktop.open"); return false }
        desktop.sleep = { _ in }
        desktop.zoom.frontmost = { Self.syntheticPID }
        desktop.zoom.session = { .interactive }
        desktop.zoom.accessibilityTrusted = { true }
        desktop.zoom.currentFlags = { [] }
        desktop.zoom.post = { _, _, _ in ledger.deny("desktop.zoom.post"); return false }
        desktop.mediaNextTrack = MediaPlayPauseShortcut(session: { .interactive }, accessibilityTrusted: { true },
            makeEvents: MediaPlayPauseShortcut.nextTrackEvents, post: { _ in ledger.deny("desktop.mediaNextTrack") })
        desktop.mediaPlayPause = MediaPlayPauseShortcut(session: { .interactive }, accessibilityTrusted: { true },
            post: { _ in ledger.deny("desktop.mediaPlayPause") })
        if case .appOwner = execution { try XCTUnwrap(appFixture)(&desktop) }
        // The complete dependency set: every field is non-optional, so a forgotten fake does not
        // compile, and the factory is the only way to attach the construction token.
        let dependencies = CommandFixtureDependencies(
            voice: NativeVoice(transport: transport, diagnostics: nil),
            speechModels: SpeechModelLibrary(preview: [.nemotron560: .init(availability: .bundled), .appleLocal: .init(availability: .system)]),
            videoBridge: VideoBridge(transport: InertVideoTransport(ledger: ledger, sentenceTiming: sentenceTiming), now: { 0 }, schedule: { _, _ in {} }),
            listeningAccess: .init(permission: { .authorized },
                authorize: { ledger.deny("listening.authorize"); throw Denied(name: "listening.authorize") },
                start: { ledger.deny("listening.start"); throw Denied(name: "listening.start") }),
            spotifyVolumeAccess: .init(read: { ledger.deny("spotify.read"); throw SpotifyControlError.unavailable },
                write: { _, _, _ in ledger.deny("spotify.write"); throw SpotifyControlError.unavailable },
                load: { nil }, save: { _ in }),   // The lease record is local state, never Spotify itself.
            spotifyAuthorization: { ledger.deny("spotify.authorize"); throw SpotifyControlError.unavailable },
            spotifyMusicAccess: .init(now: { 0 }, read: { _ in ledger.deny("spotify.music.read"); throw Denied(name: "spotify.music.read") },
                pause: { _, _, _ in ledger.deny("spotify.music.pause"); throw Denied(name: "spotify.music.pause") }),
            spotifyMusicBridgeValidator: { _ in ledger.deny("spotify.music.bridge"); return false },
            feedback: feedback, repetitions: engine, microphoneInputs: inputs,
            voiceCalls: VoiceCallMonitor(home: profile.home, read: { _, _ in
                ledger.deny("voiceCalls.read")
                return (VoiceCallRead(controlsPresent: false, controlsComplete: false, applicationAbsent: true, process: nil), nil, [], 0, [])
            }),
            dock: DockMonitor(fixedOnPower: docked, externalDisplays: docked ? 1 : 0),
            desktopSession: DesktopSessionMonitor(readState: { .interactive }, observe: false),
            notificationReplies: replies,
            notificationHUD: NotificationReplyHUD(defaults: .standard, showsWindows: false),
            receipts: SpokenCommandJournal(directory: journalDirectory ?? directory.appendingPathComponent("CommandReceipts", isDirectory: true)),
            desktopState: { .interactive },
            codexApplicationPID: { Self.syntheticPID },
            frontmostPID: { Self.syntheticPID },
            accessibilityTrusted: { true },
            physicalInputCounters: { ledger.read("physicalInputCounters"); return [0, 0, 0, 0] },   // Fixed four-slot snapshot.
            desktopCommands: DesktopCommands(environment: desktop),
            // No proof means no Chrome target: a zoom here stays on the denied native path.
            chromeTabZoom: ChromeTabZoom(transport: InertTabZoomTransport(ledger: ledger), now: { 0 }, schedule: { _, _ in {} },
                frontmost: { Self.syntheticPID }, proof: { _ in nil }))
        let construction = profile.construction(execution: execution, sink: sink)
        try constructionProbe?(dependencies, construction)
        guard let model = GateModel.commandFixture(dependencies, construction: construction) else {
            throw CommandFixtureProfile.Refusal(description: "\(id): the profile no longer validates; nothing was constructed")
        }
        // Post-construction fakes for owners that are never evaluated during construction: the
        // lazy history owner and Home's opener. No frame or callback has run yet.
        model.openHome = {}
        model.historyNavigation.session = { .interactive }; model.historyNavigation.trusted = { true }
        model.historyNavigation.frontmost = { Self.syntheticPID }
        model.historyNavigation.post = { _, _ in ledger.deny("history.post") }
        model.commandFixtureRefuseChat = {}
        return Row(model: model, engine: engine, ledger: ledger, boundary: construction.isolation,
                   replies: replies, replyVideo: replyVideo, directory: directory)
    }

    // Measured per-row isolation counters; a receipt reports their sums, never literals.
    fileprivate struct Measured {
        var listenerStarts = 0, unarmedEdges = 0, defaultDenials = 0, refusedEffects = 0
        var unexpectedReads = 0, unexpectedObservers = 0, rejectedFrames = 0, teardownResidue = 0
        var outputVolumeReads = 0, inputCounterReads = 0, refusedCaptureStarts = 0, syntheticCues = 0
        var teardownDismissals = 0   // R11: measured expected nil dismissals, two per row through the GateModel receiver.
        // R12 G1: Voice audio task creations and refused shortcut-setup lookups (both must stay 0).
        var voiceAudioTaskLaunches = 0, refusedShortcutLookups = 0
        // OI194/OI199: spoken roots started, distinct roots at the sink, bundled-cue requests made
        // by those starts and the fake bundled players that actually started. Saved-command rows
        // explicitly choose a static asset here; generated Tasks are refused at construction.
        var startedRoots = 0, sinkRoots = 0, staticCueRequests = 0, staticCues = 0
        static func + (a: Measured, b: Measured) -> Measured {
            Measured(listenerStarts: a.listenerStarts + b.listenerStarts, unarmedEdges: a.unarmedEdges + b.unarmedEdges,
                     defaultDenials: a.defaultDenials + b.defaultDenials, refusedEffects: a.refusedEffects + b.refusedEffects,
                     unexpectedReads: a.unexpectedReads + b.unexpectedReads, unexpectedObservers: a.unexpectedObservers + b.unexpectedObservers,
                     rejectedFrames: a.rejectedFrames + b.rejectedFrames, teardownResidue: a.teardownResidue + b.teardownResidue,
                     outputVolumeReads: a.outputVolumeReads + b.outputVolumeReads, inputCounterReads: a.inputCounterReads + b.inputCounterReads,
                     refusedCaptureStarts: a.refusedCaptureStarts + b.refusedCaptureStarts, syntheticCues: a.syntheticCues + b.syntheticCues,
                     teardownDismissals: a.teardownDismissals + b.teardownDismissals,
                     voiceAudioTaskLaunches: a.voiceAudioTaskLaunches + b.voiceAudioTaskLaunches,
                     refusedShortcutLookups: a.refusedShortcutLookups + b.refusedShortcutLookups,
                     startedRoots: a.startedRoots + b.startedRoots, sinkRoots: a.sinkRoots + b.sinkRoots,
                     staticCueRequests: a.staticCueRequests + b.staticCueRequests, staticCues: a.staticCues + b.staticCues)
        }
        var receiptFields: [String: Int] {
            ["listenerStarts": listenerStarts, "unarmedEdges": unarmedEdges, "defaultDenials": defaultDenials,
             "refusedEffects": refusedEffects, "unexpectedReads": unexpectedReads, "unexpectedObservers": unexpectedObservers,
             "rejectedFrames": rejectedFrames, "teardownResidue": teardownResidue, "outputVolumeReads": outputVolumeReads,
             "inputCounterReads": inputCounterReads, "refusedCaptureStarts": refusedCaptureStarts, "syntheticCues": syntheticCues,
             "teardownDismissals": teardownDismissals, "voiceAudioTaskLaunches": voiceAudioTaskLaunches,
             "refusedShortcutLookups": refusedShortcutLookups, "startedRoots": startedRoots, "sinkRoots": sinkRoots,
             "staticCueRequests": staticCueRequests, "staticCues": staticCues]
        }
    }
    fileprivate func measure(_ row: Row, allowedObservers: Set<String> = []) -> Measured {
        let reads = row.boundary.refusedReads + row.ledger.reads
        var counters = Measured()
        counters.listenerStarts = row.model.commandFixtureListenerStarts
        counters.unarmedEdges = row.model.commandFixtureUnarmedEdges
        counters.defaultDenials = row.ledger.denied.count
        counters.refusedEffects = row.boundary.refusedEffects.count
        counters.unexpectedReads = reads.filter { Self.syntheticReads[$0] == nil }.count
        counters.unexpectedObservers = row.boundary.refusedObservers
            .filter { !Self.constructionRefusals.contains($0) && !allowedObservers.contains($0) }.count
        counters.outputVolumeReads = reads.filter { $0 == "outputVolumeDevice" }.count
        counters.inputCounterReads = reads.filter { $0 == "physicalInputCounters" }.count
        counters.refusedCaptureStarts = row.boundary.refusedCaptureStarts
        counters.syntheticCues = row.ledger.cues.count
        counters.startedRoots = row.boundary.lifecycle.filter { $0.event == "start" }.count
        counters.sinkRoots = Set(row.boundary.lifecycle.filter { $0.event == "sink" }.map { $0.root }).count
        counters.staticCueRequests = row.expectedStartSounds.count
        counters.staticCues = row.ledger.cues.count
        counters.teardownDismissals = row.boundary.teardownDismissals
        counters.voiceAudioTaskLaunches = row.boundary.voiceAudioTaskLaunches
        counters.refusedShortcutLookups = row.boundary.refusedShortcutLookups
        return counters
    }

    // Construction-time evidence and per-row counter expectations shared by every method. Each
    // synthetic read must match its owning action's reservations exactly (`runs`); no other read,
    // no refused effect, no unexpected observer.
    fileprivate func boundaryProblems(_ row: Row, runs: Runs, allowedObservers: Set<String> = [], expectedVoiceTasks: Int = 0, expectedShortcutLookups: Int = 0) -> [String] {
        var problems: [String] = []
        if row.model.commandFixtureArmedBoundary !== row.boundary || !row.boundary.armedAtConstruction {
            problems.append("the boundary was not armed at construction")
        }
        let counters = measure(row, allowedObservers: allowedObservers)
        if counters.listenerStarts != 0 { problems.append("listener starts \(counters.listenerStarts)") }
        if counters.unarmedEdges != 0 { problems.append("unarmed edges \(counters.unarmedEdges)") }
        if counters.defaultDenials != 0 { problems.append("default denials reached \(row.ledger.denied)") }
        if counters.refusedEffects != 0 { problems.append("effects reached the refusal edge \(row.boundary.refusedEffects)") }
        if counters.unexpectedReads != 0 { problems.append("reads outside the synthetic allowlist \(row.boundary.refusedReads + row.ledger.reads)") }
        for (read, action) in Self.syntheticReads {
            let count = read == "outputVolumeDevice" ? counters.outputVolumeReads : counters.inputCounterReads
            let admitted = row.boundary.schedulerAdmissions.filter { $0.action == action }.count
            if count != admitted {
                problems.append("\(read) read \(count) times for \(admitted) admitted \(action) roots")
            }
        }
        for name in Self.constructionRefusals where row.boundary.refusedObservers.filter({ $0 == name }).count != 1 {
            problems.append("\(name) was not refused exactly once at construction")
        }
        if counters.unexpectedObservers != 0 { problems.append("unexpected refused observers \(row.boundary.refusedObservers)") }
        // R12 G1: the sink owns every first dispatch, so no Voice audio task may be created, and no
        // path may even ask for the host's shortcut-setup lookup (refused before any read).
        if counters.voiceAudioTaskLaunches != expectedVoiceTasks { problems.append("Voice audio task launched \(counters.voiceAudioTaskLaunches) times without a transferable step") }
        if counters.refusedShortcutLookups != expectedShortcutLookups { problems.append("shortcut-setup lookup requested \(counters.refusedShortcutLookups) times") }
        if row.replies.compositionVideo !== row.replyVideo { problems.append("the Reply video hold is not the inert fixture hold") }
        if row.model.saveTranscripts { problems.append("transcript saving is on, so teardown would queue archive work") }
        if row.model.commandFixtureOrphanedOutputVolumeRequests != 0 { problems.append("an output-volume request has no receipt root") }
        return problems
    }
    // Teardown: close admission, cancel and drain everything the model owns, prove nothing
    // re-scheduled itself, then recheck every boundary counter after the drain.
    // R11: each of the two teardown calls ends in the coordinator's one closing nil dismissal. It
    // is counted exactly per call (`dismissalsPerTeardown`: 1 through GateModel's receiver, 0 when
    // a method installed its own recording receiver), none before the first call and none between
    // calls. Any other nil or any presentation stays an unexpected refused observer. — Claude Opus 5.5
    fileprivate func teardownProblems(_ row: Row, runs: Runs, allowedObservers: Set<String> = [],
                                  dismissalsPerTeardown: Int = 1, expectedVoiceTasks: Int = 0, expectedShortcutLookups: Int = 0) async -> (problems: [String], residue: Int) {
        var problems: [String] = []
        let before = row.boundary.teardownDismissals
        if before != 0 { problems.append("\(before) teardown dismissals counted before teardown") }
        _ = await row.model.commandFixtureTeardown()
        let first = row.boundary.teardownDismissals - before
        for _ in 0..<200 { await Task.yield() }
        let drained = row.boundary.teardownDismissals - before - first
        let residue = await row.model.commandFixtureTeardown()
        let second = row.boundary.teardownDismissals - before - first - drained
        if first != dismissalsPerTeardown || drained != 0 || second != dismissalsPerTeardown {
            problems.append("teardown dismissals \(first), \(drained) between calls, \(second); expected \(dismissalsPerTeardown), 0, \(dismissalsPerTeardown)")
        }
        if !residue.isEmpty { problems.append("work re-scheduled after teardown \(residue)") }
        if row.engine.hasPendingWork { problems.append("repeat steps still pending after teardown") }
        if row.model.runningCustomScript { problems.append("a custom script process is running") }
        problems += boundaryProblems(row, runs: runs, allowedObservers: allowedObservers, expectedVoiceTasks: expectedVoiceTasks, expectedShortcutLookups: expectedShortcutLookups).map { "after teardown: " + $0 }
        return (problems, residue.count)
    }
    // Per-test journal and guarded, synthetic single-channel post. The teardown applies
    // the same counter checks as the sink, speaker and combined Chat owner tests.
    // Found by GPT-6.1 Sol. Fixed by GPT-6.2 Astra. — GPT-6.2 Astra
    // `manualLookups` counts manual/App Shortcut/API raw toggles: each makes one guarded shortcut
    // lookup through performShortcut but never launches a spoken Voice audio task. — Claude Opus 5.5
    func makeSingleChannelFixture(_ id: String, expectedTasks: @escaping () -> Int, manualLookups: @escaping () -> Int = { 0 },
                                  post: @escaping (String) -> Void) throws -> (GateModel, URL) {
        let profile = try XCTUnwrap(try regressionProfile())
        XCTAssertFalse(Diagnostics.emitsSystemLog)
        let runs = Runs()
        let execution = CommandFixtureExecution.singleChannelOwner(post: post)
        XCTAssertFalse(execution.ownsVoiceAudio(VoiceAudioPhrase.muteChat.rawValue))
        XCTAssertFalse(execution.ownsVoiceAudio(VoiceAudioPhrase.unmuteChat.rawValue))
        // Since 8 December 2026 spoken mic is directional and owned by the reading owner only.
        XCTAssertFalse(execution.ownsVoiceAudio(VoiceAudioPhrase.muteMicrophone.rawValue))
        XCTAssertFalse(execution.ownsVoiceAudio(VoiceAudioPhrase.unmuteMicrophone.rawValue))
        let row = try makeRow(id, profile: profile, execution: execution, trapsOnDenial: true, sink: runs.record)
        addTeardownBlock { @MainActor in
            let tasks = expectedTasks()
            let result = await self.teardownProblems(row, runs: runs, expectedVoiceTasks: tasks, expectedShortcutLookups: tasks + manualLookups())
            XCTAssertTrue(result.problems.isEmpty, result.problems.joined(separator: "\n"))
            XCTAssertEqual(result.residue, 0)
            XCTAssertTrue(runs.values.isEmpty, "A raw phrase was claimed by the sink: \(runs.values)")
            XCTAssertTrue(row.boundary.chatAudioInvocations.isEmpty)
            XCTAssertTrue(row.ledger.cues.isEmpty)
        }
        let problems = boundaryProblems(row, runs: runs)
        guard problems.isEmpty else { throw CommandFixtureProfile.Refusal(description: problems.joined(separator: "\n")) }
        row.model.openHome = { XCTFail("No window action") }
        return (row.model, row.directory.appendingPathComponent("CommandReceipts/recent.json"))
    }
}

@MainActor final class CommandRegressionIntegrationTests: CommandFixtureTestCase {
    // OI194/OI199 owner assertion over one row's recorded lifecycle: every root that reached the
    // sink started exactly once, before its first sink dispatch, with its matched cue owner, and no
    // root started without reaching the sink. Pure, so the main method also proves it refuses a
    // wrong matched cue and a missing start. UNRUN. — Claude Opus 5.5
    private static func lifecycleProblems(events: [(event: String, action: String, root: UUID)],
                                          cues: [(action: String, cue: String?, root: UUID)], slot: String,
                                          customCues: [UUID: String] = [:]) -> [String] {
        var problems: [String] = []
        let starts = events.filter { $0.event == "start" }.map { $0.root }
        let sinks = Set(events.filter { $0.event == "sink" }.map { $0.root })
        if Set(starts).count != starts.count { problems.append("a spoken root started more than once") }
        if Set(starts) != sinks { problems.append("\(starts.count) started roots for \(sinks.count) sink roots") }
        for root in sinks {
            let start = events.firstIndex { $0.event == "start" && $0.root == root }
            let cue = events.firstIndex { $0.event == "cue" && $0.root == root }
            let sink = events.firstIndex { $0.event == "sink" && $0.root == root }
            let lastSink = events.lastIndex { $0.event == "sink" && $0.root == root }
            let terminal = events.lastIndex { $0.event == "terminal" && $0.root == root }
            guard let start, let cue, let sink, let lastSink, let terminal,
                  start < cue, cue < sink, lastSink < terminal else {
                problems.append("a root did not follow start → cue → sink → terminal"); continue
            }
            let owner = events[start].action
            if events.contains(where: { $0.root == root && $0.action != owner }) {
                problems.append("a root changed action between start, cue, sink and terminal")
            }
            let matches = cues.filter { $0.root == root }
            if matches.count != 1 || matches.first?.action != owner {
                problems.append("a cue did not belong to its exact started root and action")
            }
            if owner == "customScript", matches.first?.cue != customCues[root] {
                problems.append("a saved command used another command's cue owner")
            }
        }
        if cues.count != starts.count { problems.append("\(cues.count) cue owners for \(starts.count) starts") }
        if Set(cues.map(\.root)) != Set(starts) { problems.append("cue roots differ from started roots") }
        for entry in cues where !(entry.cue.map { cueAllowed(action: entry.action, slot: slot, cue: $0) } ?? false) {
            problems.append("\(entry.action) started with cue \(entry.cue ?? "none")")
        }
        return problems
    }
    // The cue owner expected for a started action, from the slot→cue owner itself. Where the action
    // key loses the distinction (Voice speaker spellings, Switch versus Open app) the row's own slot
    // is exact when it owns that action; otherwise one of that action's slots.
    private static func cueAllowed(action: String, slot: String, cue: String) -> Bool {
        if let own = PhraseSlot(rawValue: action) { return cue == own.cue.rawValue }
        if action == "speakerOutput" { return cue == FeedbackSounds.DedicatedCommand.speakerOutput.rawValue }
        if action == "customScript" { return cue.hasPrefix("customScript.Fixture regression ") }
        let owners: [PhraseSlot]
        if let audio = VoiceAudioAction(rawValue: action) { owners = audio.slots }
        else if action == "app" { owners = [.switchAppPhrase, .openAppPhrase] }
        else { return false }
        if let rowSlot = PhraseSlot(rawValue: slot), owners.contains(rowSlot) { return cue == rowSlot.cue.rawValue }
        return owners.contains { $0.cue.rawValue == cue }
    }
    private func writeReceipt(_ fields: [String: Int], to url: URL) throws {
        try JSONSerialization.data(withJSONObject: fields, options: [.sortedKeys]).write(to: url, options: .withoutOverwriting)
    }

    // The real speaker queue suspends at one injected final effect edge, not the dispatch sink.
    // Close resolves current and future arrivals, so a failing assertion cannot strand teardown.
    // The actor records only synthetic values and owns no native API or executable. — GPT-6.1 Sol
    private actor SpeakerOwnerProbe {
        struct Call {
            let output: String
            let command: SpeakerDestinationCommand?
            let dispatchBefore: Double?
        }
        private var calls: [Call] = []
        private var pending: [Int: CheckedContinuation<SpeakerSwitchOutcome, Never>] = [:]
        private let arrivals: [XCTestExpectation]
        private var closed = false
        init(arrivals: [XCTestExpectation]) { self.arrivals = arrivals }
        func select(_ output: String, command: SpeakerDestinationCommand?, dispatchBefore: Double?) async -> SpeakerSwitchOutcome {
            let index = calls.count
            calls.append(Call(output: output, command: command, dispatchBefore: dispatchBefore))
            if index < arrivals.count { arrivals[index].fulfill() }
            if closed { return .failure("Fixture closed.", beforeDispatch: true) }
            return await withCheckedContinuation { pending[index] = $0 }
        }
        func snapshot() -> [Call] { calls }
        func complete(_ index: Int, with outcome: SpeakerSwitchOutcome) -> Bool {
            guard let continuation = pending.removeValue(forKey: index) else { return false }
            continuation.resume(returning: outcome)
            return true
        }
        func close() {
            closed = true
            let continuations = Array(pending.values)
            pending.removeAll()
            continuations.forEach { $0.resume(returning: .failure("Fixture closed.", beforeDispatch: true)) }
        }
        var pendingCount: Int { pending.count }
    }

    // Dispatch expiry advances only this scheduler's injected clock, never a host clock, delay,
    // microphone stream or user's command. Its lock also covers any permission read. — GPT-6.1 Sol
    private final class SpeakerOwnerClock: @unchecked Sendable {
        private let lock = NSLock()
        private var value = Diagnostics.now
        func read() -> Double { lock.lock(); defer { lock.unlock() }; return value }
        func set(_ value: Double) { lock.lock(); self.value = value; lock.unlock() }
    }

    // Review r1/r2 (8 December 2026): the injected relay port for the real Headset departure now
    // running inside the owner. It records argv only and never launches anything. A gated call
    // blocks its detached caller until the test releases it, so End can land during status or
    // Stop. Close releases every gate, so a failing assertion cannot strand teardown.
    // — Claude Opus 5.5
    private final class SpeakerRelayProbe: @unchecked Sendable {
        static let running = #"{"ok":true,"state":"running","running":true,"busy":false,"ownsMonitorMute":true,"muteMonitors":true}"#
        static let stopped = #"{"ok":true,"state":"stopped","running":false,"busy":false,"ownsMonitorMute":false}"#
        private let lock = NSLock()
        private var calls: [[String]] = []
        private var answers: [String]
        private var gates: [Int: (arrived: XCTestExpectation, release: DispatchSemaphore)] = [:]
        private var closed = false
        init(_ answers: [String]) { self.answers = answers }
        func gate(_ call: Int, _ arrived: XCTestExpectation) {
            lock.lock(); gates[call] = (arrived, DispatchSemaphore(value: 0)); lock.unlock()
        }
        func release(_ call: Int) { lock.lock(); let gate = gates[call]; lock.unlock(); gate?.release.signal() }
        var transport: SpeakerModeTransport {
            SpeakerModeTransport { [self] _, arguments, launch, _ in
                // Like the real runner: last live check at launch; a refused launch runs nothing and
                // isn't counted. The launch is recorded as it starts, before the scripted wait.
                guard launch.admit() else { return .expired }
                launch.started()
                lock.lock()
                calls.append(arguments)
                let gate = gates[calls.count], isClosed = closed
                let answer = answers.isEmpty ? nil : answers.removeFirst()
                lock.unlock()
                if let gate { gate.arrived.fulfill(); if !isClosed { gate.release.wait() } }
                // Running out of scripted answers is a refusal the scenario's counts will expose.
                return answer.map { .exited(status: 0, output: Data($0.utf8)) } ?? .notExecutable
            }
        }
        func close() { lock.lock(); closed = true; let all = gates.values.map(\.release); lock.unlock(); all.forEach { $0.signal() } }
        var snapshot: [[String]] { lock.lock(); defer { lock.unlock() }; return calls }
        var statusCalls: Int { snapshot.filter { $0 == SpeakerModeProvider.statusArguments }.count }
        var stopCalls: Int { snapshot.filter { $0 == SpeakerModeProvider.stopArguments }.count }
    }

    // Review r3 (F2, 8 December 2026): fake CoreAudio devices for the REAL NativeOutputRouting at
    // the owner, so a no-write "already uses" success is observed exactly as in production. Three
    // fixture outputs; `current` is the Mac output. Writes are counted, never performed. The first
    // device read can be held until the test releases it, so participants can expire or be
    // cancelled during the router's reads. Close releases it. — Claude Opus 5.5
    private final class SpeakerNativeProbe: @unchecked Sendable {
        private static let all = ["alpha", "beta", "gamma"].enumerated().map { index, name in
            NativeOutputRouting.Device(id: UInt32(900 + index), uid: "fixture-" + name, name: "Fixture output " + name)
        }
        private let lock = NSLock()
        private var current: NativeOutputRouting.Device
        private var writeCount = 0, readCount = 0
        private var hold: (arrived: XCTestExpectation, release: DispatchSemaphore)?
        private var closed = false
        init(current name: String) { current = Self.all.first { $0.name == name }! }
        func holdFirstRead(_ arrived: XCTestExpectation) { lock.lock(); hold = (arrived, DispatchSemaphore(value: 0)); lock.unlock() }
        func release() { lock.lock(); let held = hold; lock.unlock(); held?.release.signal() }
        func close() { lock.lock(); closed = true; let held = hold; lock.unlock(); held?.release.signal() }
        var hardware: NativeOutputRouting.Hardware {
            .init(devices: { [self] in
                lock.lock(); readCount += 1; let held = readCount == 1 ? hold : nil, isClosed = closed; lock.unlock()
                if let held { held.arrived.fulfill(); if !isClosed { held.release.wait() } }
                return Self.all
            }, snapshot: { [self] in
                lock.lock(); defer { lock.unlock() }
                return .init(output: .init(id: current.id, uid: current.uid), input: nil, alerts: nil)
            }, setOutput: { [self] device in lock.lock(); writeCount += 1; current = device; lock.unlock() })
        }
        var writes: Int { lock.lock(); defer { lock.unlock() }; return writeCount }
        func changeFixtureOutputToGamma() { lock.lock(); defer { lock.unlock() }; current = Self.all[2] }
        var fakeUID: String { lock.lock(); defer { lock.unlock() }; return current.uid }
    }

    @MainActor private final class SpeakerOwnerRunning {
        private(set) var values: [String] = []
        private var observer: AnyCancellable?
        init(_ model: GateModel) {
            observer = model.$lastCommandMessage.dropFirst().compactMap { $0 }.sink { [weak self] in self?.values.append($0) }
        }
        var count: Int { values.filter { $0 == HomeCommand.speakerOutput.title + " · Running" }.count }
        func stop() { observer?.cancel(); observer = nil }
    }

    // New words carry new measured audio ranges. Republication uses the same words/spans; no
    // live speech, recording or synthetic key is involved. — GPT-6.1 Sol
    @MainActor private final class SpeakerOwnerSpeech {
        private var text = "", timings: Spans = []
        private var audio = 1.0, first = true
        func say(_ phrase: String, row: Row, action: String = HomeCommand.speakerOutput.id,
                 deadline: Double? = nil, expired: Bool = false, reset: Bool = false, streaming: Bool = false) throws -> UUID {
            if reset { text = ""; timings = [] }
            let path = row.directory.appendingPathComponent("CommandReceipts/recent.json")
            let prior = (try? JSONDecoder().decode([SpokenCommandJournal.Entry].self, from: Data(contentsOf: path))) ?? []
            let previous = Set(prior.map(\.id))
            if !text.isEmpty { text += " " }
            text += phrase
            for word in PhraseMatcher.words(phrase) {
                timings.append((word, audio, audio + 0.1)); audio += 0.15
            }
            let now = Diagnostics.now
            XCTAssertTrue(row.model.commandFixtureFrame(text, reset: first || reset, timings: timings, finalized: !streaming,
                capturedAt: expired ? now - 30 : now, inputAudioTime: timings.last?.end,
                liveDeadline: expired ? now - 20 : (deadline ?? now + 600)))
            first = false
            let entries = try JSONDecoder().decode([SpokenCommandJournal.Entry].self, from: Data(contentsOf: path))
            return try XCTUnwrap(entries.last { $0.action == action && !previous.contains($0.id) }?.id,
                                 "Each distinct occurrence needs its own actual journal receipt")
        }
        func republish(row: Row) {
            XCTAssertTrue(row.model.commandFixtureFrame(text, timings: timings, finalized: true,
                capturedAt: Diagnostics.now, inputAudioTime: timings.last?.end, liveDeadline: Diagnostics.now + 600))
        }
        // Review r3 (F4): words that must NOT create a speaker receipt (speaker commands are off).
        // `streaming` keeps the utterance open, for a revision of the same occurrence
        // (visible findings 4/5). — Claude Opus 5.5
        func hear(_ phrase: String, row: Row, reset: Bool = false, streaming: Bool = false) {
            if reset { text = ""; timings = [] }
            if !text.isEmpty { text += " " }
            text += phrase
            for word in PhraseMatcher.words(phrase) {
                timings.append((word, audio, audio + 0.1)); audio += 0.15
            }
            let now = Diagnostics.now
            XCTAssertTrue(row.model.commandFixtureFrame(text, reset: first || reset, timings: timings, finalized: !streaming,
                capturedAt: now, inputAudioTime: timings.last?.end, liveDeadline: now + 600))
            first = false
        }
    }

    private func speakerOwnerEntry(_ id: UUID, row: Row) throws -> SpokenCommandJournal.Entry {
        let path = row.directory.appendingPathComponent("CommandReceipts/recent.json")
        let entries = try JSONDecoder().decode([SpokenCommandJournal.Entry].self, from: Data(contentsOf: path))
        return try XCTUnwrap(entries.first { $0.id == id })
    }
    private func awaitSpeakerOwnerIdle(_ row: Row) async {
        guard row.model.switchingSpeakerOutput else { return }
        let done = expectation(description: "The isolated speaker owner drains")
        let observer = row.model.$switchingSpeakerOutput.dropFirst().filter { !$0 }.first().sink { _ in done.fulfill() }
        await fulfillment(of: [done], timeout: 3)
        observer.cancel()
        XCTAssertFalse(row.model.switchingSpeakerOutput)
    }
    private func completeSpeakerOwner(_ probe: SpeakerOwnerProbe, _ index: Int, _ outcome: SpeakerSwitchOutcome) async {
        let completed = await probe.complete(index, with: outcome)
        XCTAssertTrue(completed, "Only a real suspended owner callback may be resolved")
    }
    private func assertSpeakerOwnerCount(_ probe: SpeakerOwnerProbe, _ count: Int) async {
        let calls = await probe.snapshot()
        XCTAssertEqual(calls.count, count)
    }
    private func assertSpeakerParticipant(_ id: UUID, row: Row, started: Bool) {
        let starts = row.boundary.lifecycle.filter { $0.event == "start" && $0.root == id }
        let cues = row.boundary.startCues.filter { $0.root == id }
        XCTAssertEqual(starts.count, started ? 1 : 0)
        XCTAssertEqual(cues.count, started ? 1 : 0)
        if started {
            XCTAssertEqual(starts.first?.action, HomeCommand.speakerOutput.id)
            XCTAssertEqual(cues.first?.cue, FeedbackSounds.DedicatedCommand.speakerOutput.rawValue)
        }
        XCTAssertFalse(row.boundary.lifecycle.contains { $0.event == "sink" && $0.root == id }, "Speaker participants use the actual owner, never the scripted sink")
    }
    private func speakerOwnerSettings(_ command: SpeakerDestinationCommand? = nil) -> SpeakerOutputSettings {
        SpeakerOutputSettings(destinations: [
            .init(names: "Alpha fixture", output: "Fixture output alpha", command: command),
            .init(names: "Beta fixture", output: "Fixture output beta"),
            .init(names: "Gamma fixture", output: "Fixture output gamma")])
    }

    // This keeps the existing constructor-validated, complete dependency set and all zero-host-
    // effect checks. The only new positive counter is the explicitly injected selector; a physical
    // routing/helper/script fallback remains an unconditional refusal. Always drain before teardown.
    // — GPT-6.1 Sol
    // `native` (review r3, F2) finishes the owner with the real router on fake devices instead of
    // the injected selector. `preset` (review r3, F4) is written as the raw saved list before the
    // model is constructed, so a list the editor would refuse to save can still be loaded.
    private func withSpeakerOwner(_ id: String, calls expectedCalls: Int, relay: SpeakerRelayProbe? = nil,
        native: SpeakerNativeProbe? = nil, preset: SpeakerOutputSettings? = nil,
        constructionProbe: (@MainActor (CommandFixtureDependencies, CommandFixtureConstruction, CommandFixtureProfile) throws -> Void)? = nil,
        _ body: @MainActor (Row, SpeakerOwnerProbe, [XCTestExpectation], SpeakerOwnerSpeech, SpeakerOwnerRunning, Runs) async throws -> Void) async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let arrivals = (0..<expectedCalls).map { expectation(description: "\(id) fake selector \($0)") }
        let probe = SpeakerOwnerProbe(arrivals: arrivals), runs = Runs()
        let execution = CommandFixtureExecution.speakerOutputOwner(select: { output, command, deadline in
            await probe.select(output, command: command, dispatchBefore: deadline)
        }, transport: relay?.transport, nativeRoute: native.map { SpeakerFixtureRouter($0.hardware) })
        let row = try makeRow(id, profile: profile, execution: execution, soundEffects: true,
            preparePreferences: { preset?.save() },
            constructionProbe: { dependencies, construction in try constructionProbe?(dependencies, construction, profile) },
            sink: runs.record)
        let running = SpeakerOwnerRunning(row.model), speech = SpeakerOwnerSpeech()
        var caught: Error?
        do {
            if let preset { XCTAssertEqual(row.model.speakerOutputSettings, preset, "The raw saved list loads unchanged") }
            else { XCTAssertTrue(row.model.saveSpeakerOutputSettings(speakerOwnerSettings())) }
            try await body(row, probe, arrivals, speech, running, runs)
        } catch { caught = error }
        relay?.close()
        native?.close()
        await probe.close()
        await awaitSpeakerOwnerIdle(row)
        let pending = await probe.pendingCount
        XCTAssertEqual(pending, 0, "No suspended selector continuation may escape the test")
        let calls = await probe.snapshot()
        XCTAssertEqual(calls.count, expectedCalls)
        XCTAssertEqual(row.boundary.speakerOwnerInvocations, calls.count, "The owner edge and independent fake record agree")
        let teardown = await teardownProblems(row, runs: runs)
        XCTAssertTrue(teardown.problems.isEmpty, teardown.problems.joined(separator: "\n"))
        let counters = measure(row)
        XCTAssertEqual(counters.listenerStarts, 0)
        XCTAssertEqual(counters.unarmedEdges, 0)
        XCTAssertEqual(counters.defaultDenials, 0)
        XCTAssertEqual(counters.refusedEffects, 0)
        XCTAssertEqual(counters.unexpectedReads, 0)
        XCTAssertEqual(counters.unexpectedObservers, 0)
        XCTAssertEqual(counters.voiceAudioTaskLaunches, 0)
        XCTAssertEqual(counters.refusedShortcutLookups, 0)
        XCTAssertEqual(teardown.residue, 0)
        var receipt = counters.receiptFields
        receipt["speakerOwnerInvocations"] = row.boundary.speakerOwnerInvocations
        receipt["fakeSelectorCalls"] = calls.count
        receipt["pendingSelectorContinuations"] = pending
        receipt["relayStatusCalls"] = relay?.statusCalls ?? 0
        receipt["relayStopCalls"] = relay?.stopCalls ?? 0
        receipt["nativeRouteCalls"] = row.boundary.speakerOwnerNativeRoutes
        receipt["nativeOutputWrites"] = native?.writes ?? 0
        if native == nil { XCTAssertEqual(row.boundary.speakerOwnerNativeRoutes, 0, "Only an injected router finishes natively") }
        receipt["teardownResidue"] = teardown.residue
        receipt["startedRoots"] = row.boundary.lifecycle.filter { $0.event == "start" }.count
        receipt["startCueRequests"] = row.boundary.startCues.count
        receipt["playedFakeCues"] = row.ledger.cues.count
        receipt["sinkRoots"] = runs.values.count
        receipt["executed"] = 1
        receipt["bodyThrew"] = caught == nil ? 0 : 1
        try writeReceipt(receipt, to: profile.methodReceipt(id))
        running.stop()
        if let caught { throw caught }
    }

    func testSpeakerOwnerParticipantsStartAndSettleIndependently() async throws {
        for beforeSelection in [true, false] {
            try await withSpeakerOwner(beforeSelection ? "speaker-owner-before-selection" : "speaker-owner-participants", calls: 1) { row, probe, arrivals, speech, running, _ in
                let first = try speech.say("Switch audio Alpha fixture", row: row)
                let second: UUID
                if beforeSelection {
                    self.assertSpeakerParticipant(first, row: row, started: false)
                    second = try speech.say("Switch audio Alpha fixture", row: row)
                    self.assertSpeakerParticipant(second, row: row, started: false)
                    XCTAssertEqual(running.count, 0, "Waiting participants cannot start before the owner begins selection")
                    await self.fulfillment(of: [arrivals[0]], timeout: 3)
                } else {
                    await self.fulfillment(of: [arrivals[0]], timeout: 3)
                    self.assertSpeakerParticipant(first, row: row, started: true)
                    XCTAssertEqual(running.count, 1)
                    second = try speech.say("Switch audio Alpha fixture", row: row)
                }
                XCTAssertNotEqual(first, second)
                self.assertSpeakerParticipant(first, row: row, started: true)
                self.assertSpeakerParticipant(second, row: row, started: true)
                XCTAssertEqual(try self.speakerOwnerEntry(first, row: row).phase, .attempted)
                XCTAssertEqual(try self.speakerOwnerEntry(second, row: row).phase, .attempted)
                XCTAssertEqual(running.count, 2)
                await self.assertSpeakerOwnerCount(probe, 1)
                speech.republish(row: row)
                XCTAssertEqual(running.count, 2, "The same recognition revision cannot start either participant again")
                await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
                await self.awaitSpeakerOwnerIdle(row)
                XCTAssertEqual(try self.speakerOwnerEntry(first, row: row).phase, .confirmed)
                XCTAssertEqual(try self.speakerOwnerEntry(second, row: row).phase, .confirmed)
                XCTAssertEqual(row.ledger.cues, ["SpeakerOutput", "SpeakerOutput"])
                XCTAssertEqual(row.model.lastCommandMessage, HomeCommand.speakerOutput.title + " · Confirmed")
            }
        }
    }

    func testSpeakerOwnerQueuedExpiredParticipantNeverStarts() async throws {
        try await withSpeakerOwner("speaker-owner-queued-expired", calls: 1) { row, probe, arrivals, speech, running, _ in
            let clock = SpeakerOwnerClock(); row.engine.clock = clock.read
            let first = try speech.say("Switch audio Alpha fixture", row: row)
            await self.fulfillment(of: [arrivals[0]], timeout: 3)
            let deadline = Diagnostics.now + 30
            let expired = try speech.say("Switch audio Beta fixture", row: row, deadline: deadline)
            self.assertSpeakerParticipant(expired, row: row, started: false)
            XCTAssertEqual(running.count, 1)
            clock.set(deadline + 1)
            await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.awaitSpeakerOwnerIdle(row)
            self.assertSpeakerParticipant(first, row: row, started: true)
            self.assertSpeakerParticipant(expired, row: row, started: false)
            XCTAssertEqual(try self.speakerOwnerEntry(expired, row: row).phase, .failedBeforeDispatch)
            XCTAssertEqual(row.ledger.cues, ["SpeakerOutput"])
            XCTAssertEqual(running.count, 1)
            XCTAssertEqual(row.model.lastCommandMessage, "Heard Switch audio, but didn’t run because it came too late.")
        }
    }

    func testSpeakerOwnerExpiredRequestPreservesOtherPendingDestination() async throws {
        try await withSpeakerOwner("speaker-owner-stale-join", calls: 2) { row, probe, arrivals, speech, running, _ in
            let clock = SpeakerOwnerClock(); row.engine.clock = clock.read
            _ = try speech.say("Switch audio Alpha fixture", row: row)
            await self.fulfillment(of: [arrivals[0]], timeout: 3)
            let beta = try speech.say("Switch audio Beta fixture", row: row)
            let deadline = Diagnostics.now + 30
            // Expire inside the fake start cue: admission and claimStart were valid, but the
            // transfer's final permission recheck must refuse before joining the active result.
            // This is distinct from the previous test's expiry before any start. — GPT-6.1 Sol
            row.ledger.observeCue { name in if name == "SpeakerOutput" { clock.set(deadline + 1) } }
            defer { row.ledger.observeCue(nil) }
            let stale = try speech.say("Switch audio Alpha fixture", row: row, deadline: deadline)
            row.ledger.observeCue(nil)
            self.assertSpeakerParticipant(stale, row: row, started: true)
            XCTAssertEqual(try self.speakerOwnerEntry(stale, row: row).phase, .failedBeforeDispatch)
            XCTAssertEqual(running.count, 2)
            self.assertSpeakerParticipant(beta, row: row, started: false)
            await self.assertSpeakerOwnerCount(probe, 1)
            await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.fulfillment(of: [arrivals[1]], timeout: 3)
            let calls = await probe.snapshot()
            XCTAssertEqual(calls.map(\.output), ["Fixture output alpha", "Fixture output beta"])
            self.assertSpeakerParticipant(beta, row: row, started: true)
            XCTAssertEqual(try self.speakerOwnerEntry(beta, row: row).phase, .attempted)
            XCTAssertEqual(running.count, 3)
            await self.completeSpeakerOwner(probe, 1, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.awaitSpeakerOwnerIdle(row)
            XCTAssertEqual(try self.speakerOwnerEntry(stale, row: row).phase, .failedBeforeDispatch, "A refused transfer cannot inherit the active confirmed result or remove another destination")
        }
    }

    func testSpeakerOwnerFailureRemainsTruthfulForEveryParticipant() async throws {
        for beforeDispatch in [true, false] {
            try await withSpeakerOwner(beforeDispatch ? "speaker-owner-failure-before" : "speaker-owner-failure-unknown", calls: 1) { row, probe, arrivals, speech, running, _ in
                let first = try speech.say("Switch audio Alpha fixture", row: row)
                await self.fulfillment(of: [arrivals[0]], timeout: 3)
                let second = try speech.say("Switch audio Alpha fixture", row: row)
                XCTAssertEqual(running.count, 2)
                let outcome = SpeakerSwitchOutcome.failure("Fixture failed.", beforeDispatch: beforeDispatch)
                await self.completeSpeakerOwner(probe, 0, outcome)
                await self.awaitSpeakerOwnerIdle(row)
                for root in [first, second] {
                    self.assertSpeakerParticipant(root, row: row, started: true)
                    XCTAssertEqual(try self.speakerOwnerEntry(root, row: row).phase, outcome.phase)
                }
                XCTAssertEqual(row.model.lastCommandMessage, HomeCommand.speakerOutput.title + (beforeDispatch ? " · Couldn’t run" : " · Result unconfirmed"))
                XCTAssertEqual(row.ledger.cues, ["SpeakerOutput", "SpeakerOutput"], "Failure must not emit a later success cue")
            }
        }
    }

    func testSpeakerOwnerLaterOccurrenceNeedsANewSelection() async throws {
        try await withSpeakerOwner("speaker-owner-later-occurrence", calls: 2) { row, probe, arrivals, speech, running, _ in
            let first = try speech.say("Switch audio Alpha fixture", row: row)
            await self.fulfillment(of: [arrivals[0]], timeout: 3)
            await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.awaitSpeakerOwnerIdle(row)
            let later = try speech.say("Switch audio Alpha fixture", row: row)
            await self.fulfillment(of: [arrivals[1]], timeout: 3)
            XCTAssertNotEqual(first, later)
            XCTAssertEqual(try self.speakerOwnerEntry(later, row: row).phase, .attempted)
            XCTAssertEqual(row.model.lastCommandMessage, HomeCommand.speakerOutput.title + " · Running")
            XCTAssertEqual(running.count, 2)
            self.assertSpeakerParticipant(later, row: row, started: true)
            await self.completeSpeakerOwner(probe, 1, .failure("Fixture result unconfirmed."))
            await self.awaitSpeakerOwnerIdle(row)
            XCTAssertEqual(try self.speakerOwnerEntry(first, row: row).phase, .confirmed)
            XCTAssertEqual(try self.speakerOwnerEntry(later, row: row).phase, .unknown)
        }
    }

    func testSpeakerOwnerChangedActionRequiresValidatedExactCapability() async throws {
        try await withSpeakerOwner("speaker-owner-construction-action", calls: 2, constructionProbe: { dependencies, construction, profile in
            XCTAssertFalse(construction.isolation.armedAtConstruction)
            XCTAssertNil(GateModel.commandFixture(dependencies, construction: nil), "No token must mean no model construction")
            XCTAssertFalse(construction.isolation.armedAtConstruction)
            let marker = profile.home.appendingPathComponent(CommandFixtureProfile.markerName)
            let held = profile.home.appendingPathComponent("temporarily-held-owner-marker")
            do {
                try FileManager.default.moveItem(at: marker, to: held)
                defer { try? FileManager.default.moveItem(at: held, to: marker) }
                XCTAssertNil(GateModel.commandFixture(dependencies, construction: construction), "An invalidated profile must refuse the capability before construction")
                XCTAssertFalse(construction.isolation.armedAtConstruction)
                XCTAssertEqual(construction.isolation.speakerOwnerInvocations, 0)
            }
            XCTAssertTrue(FileManager.default.fileExists(atPath: marker.path))
            XCTAssertFalse(CommandFixtureExecution.sink.ownsSpeakerOutput(HomeCommand.speakerOutput.id))
            for action in PhraseSlot.allCases.map(\.rawValue) + VoiceAudioAction.allCases.map(\.rawValue) + ["customScript", "speakerOutput.extra", "SpeakerOutput", "speakerOutput ", "future-action"] {
                XCTAssertFalse(construction.execution.ownsSpeakerOutput(action), "Only the exact canonical speaker owner can leave the sink")
            }
            XCTAssertTrue(construction.execution.ownsSpeakerOutput(HomeCommand.speakerOutput.id))
        }) { row, probe, arrivals, speech, running, runs in
            let firstAction = SpeakerDestinationCommand(executable: "/fixture/never-run-first", arguments: ["first"], expectedState: "running")
            let secondAction = SpeakerDestinationCommand(executable: "/fixture/never-run-second", arguments: ["second"], expectedState: "running")
            XCTAssertTrue(row.model.saveSpeakerOutputSettings(self.speakerOwnerSettings(firstAction)))
            let first = try speech.say("Switch audio Alpha fixture", row: row, reset: true)
            await self.fulfillment(of: [arrivals[0]], timeout: 3)
            _ = try speech.say("Pause music", row: row, action: PhraseSlot.pauseMusicPhrase.rawValue, reset: true)
            XCTAssertEqual(runs.values, [PhraseSlot.pauseMusicPhrase.rawValue], "A different action must still execute only its inert sink")
            await self.assertSpeakerOwnerCount(probe, 1)
            XCTAssertTrue(row.model.saveSpeakerOutputSettings(self.speakerOwnerSettings(secondAction)))
            let second = try speech.say("Switch audio Alpha fixture", row: row, reset: true)
            self.assertSpeakerParticipant(second, row: row, started: false)
            await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.fulfillment(of: [arrivals[1]], timeout: 3)
            let calls = await probe.snapshot()
            XCTAssertEqual(calls.map(\.command), [firstAction, secondAction], "Same target cannot merge differently frozen saved actions")
            XCTAssertEqual(try self.speakerOwnerEntry(first, row: row).phase, .confirmed)
            XCTAssertEqual(try self.speakerOwnerEntry(second, row: row).phase, .attempted)
            self.assertSpeakerParticipant(second, row: row, started: true)
            XCTAssertEqual(running.count, 2)
            await self.completeSpeakerOwner(probe, 1, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.awaitSpeakerOwnerIdle(row)
        }
    }

    // Review r1/r2 (8 December 2026): the real Headset relay departure at the actual GateModel
    // owner, with an injected relay port. Alpha is the bound Headset; Beta and Gamma are ordinary
    // rows with no command. Nothing launches a relayctl, a helper or a route. — Claude Opus 5.5
    private var relayStart: SpeakerDestinationCommand {
        SpeakerDestinationCommand(executable: "/fixture/relayctl", arguments: ["start", "--prepare-source", "--mute-monitors"],
                                  expectedState: "running", thenSelectOutput: false, provider: SpeakerModeProvider.scarlettRelayV1.rawValue)
    }

    func testSpeakerOwnerRelayStopsBeforeOneOrdinarySelection() async throws {
        let relay = SpeakerRelayProbe([SpeakerRelayProbe.running, SpeakerRelayProbe.stopped])
        try await withSpeakerOwner("speaker-owner-relay-departure", calls: 2, relay: relay) { row, probe, arrivals, speech, running, _ in
            XCTAssertTrue(row.model.saveSpeakerOutputSettings(self.speakerOwnerSettings(self.relayStart)))
            let computer = try speech.say("Switch audio Beta fixture", row: row)
            await self.fulfillment(of: [arrivals[0]], timeout: 3)
            XCTAssertEqual(relay.snapshot, [["status"], ["stop"]], "Status then exactly one Stop before the ordinary selection")
            var calls = await probe.snapshot()
            XCTAssertEqual(calls.first?.output, "Fixture output beta")
            XCTAssertNil(calls.first?.command, "The ordinary row stays command-free")
            XCTAssertNil(calls.first?.dispatchBefore, "The Stop was the first effect, so the route carries no capture age")
            await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.awaitSpeakerOwnerIdle(row)
            XCTAssertEqual(try self.speakerOwnerEntry(computer, row: row).phase, .confirmed)
            XCTAssertEqual(row.model.speakerOutputStatus, "Stopped Scarlett to Headset Relay. Fixture confirmed.")
            // Selecting the Headset itself keeps its relay: no status, no Stop, its Start reaches the edge.
            let headset = try speech.say("Switch audio Alpha fixture", row: row)
            await self.fulfillment(of: [arrivals[1]], timeout: 3)
            XCTAssertEqual(relay.snapshot.count, 2)
            calls = await probe.snapshot()
            XCTAssertEqual(calls.last?.command, self.relayStart)
            await self.completeSpeakerOwner(probe, 1, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.awaitSpeakerOwnerIdle(row)
            XCTAssertEqual(try self.speakerOwnerEntry(headset, row: row).phase, .confirmed)
            for root in [computer, headset] { self.assertSpeakerParticipant(root, row: row, started: true) }
            XCTAssertEqual(row.ledger.cues, ["SpeakerOutput", "SpeakerOutput"], "One start cue per request, no success cue")
            XCTAssertEqual(running.count, 2)
        }
    }

    // End (the engine's real cancelPending) while the status read is blocked: zero effects, for a
    // running answer and for a cleanly stopped one.
    func testSpeakerOwnerRelayCancelledDuringStatusChangesNothing() async throws {
        for answer in [SpeakerRelayProbe.running, SpeakerRelayProbe.stopped] {
            let relay = SpeakerRelayProbe([answer])
            let id = answer == SpeakerRelayProbe.running ? "speaker-owner-relay-cancel-running" : "speaker-owner-relay-cancel-stopped"
            try await withSpeakerOwner(id, calls: 0, relay: relay) { row, probe, _, speech, _, _ in
                XCTAssertTrue(row.model.saveSpeakerOutputSettings(self.speakerOwnerSettings(self.relayStart)))
                let statusArrived = self.expectation(description: "status is running")
                relay.gate(1, statusArrived)
                let computer = try speech.say("Switch audio Beta fixture", row: row)
                await self.fulfillment(of: [statusArrived], timeout: 3)
                row.engine.cancelPending()
                relay.release(1)
                await self.awaitSpeakerOwnerIdle(row)
                XCTAssertEqual(relay.snapshot, [["status"]], "No Stop after cancellation")
                await self.assertSpeakerOwnerCount(probe, 0)
                XCTAssertEqual(try self.speakerOwnerEntry(computer, row: row).phase, .superseded)
                XCTAssertEqual(row.model.speakerOutputStatus, SpeakerSwitchText.ended)
                self.assertSpeakerParticipant(computer, row: row, started: true)
                XCTAssertEqual(row.ledger.cues, ["SpeakerOutput"])
            }
        }
    }

    // Turning the command off (its real cancelPending(command:)) while the Stop runs: the relay is
    // stopped, nothing is selected, and the result says exactly that.
    func testSpeakerOwnerRelayCancelledAfterStopIsTruthful() async throws {
        let relay = SpeakerRelayProbe([SpeakerRelayProbe.running, SpeakerRelayProbe.stopped])
        try await withSpeakerOwner("speaker-owner-relay-cancel-after-stop", calls: 0, relay: relay) { row, probe, _, speech, _, _ in
            XCTAssertTrue(row.model.saveSpeakerOutputSettings(self.speakerOwnerSettings(self.relayStart)))
            let stopArrived = self.expectation(description: "Stop is running")
            relay.gate(2, stopArrived)
            let computer = try speech.say("Switch audio Beta fixture", row: row)
            await self.fulfillment(of: [stopArrived], timeout: 3)
            row.engine.cancelPending(command: HomeCommand.speakerOutput.id)
            relay.release(2)
            await self.awaitSpeakerOwnerIdle(row)
            XCTAssertEqual(relay.snapshot, [["status"], ["stop"]])
            await self.assertSpeakerOwnerCount(probe, 0)
            XCTAssertEqual(try self.speakerOwnerEntry(computer, row: row).phase, .unknown, "A Stop ran, so the result is never Confirmed or before-dispatch")
            XCTAssertEqual(row.model.speakerOutputStatus, SpeakerSwitchText.endedAfterStop(["Scarlett to Headset Relay"]))
            XCTAssertEqual(row.ledger.cues, ["SpeakerOutput"])
        }
    }

    // The original contributor expires while status is blocked; a matching request joins in
    // flight and carries the Stop and selection alone. The expired one is never Confirmed.
    func testSpeakerOwnerRelayJoinCarriesWhileExpiredContributorDoesNot() async throws {
        let relay = SpeakerRelayProbe([SpeakerRelayProbe.running, SpeakerRelayProbe.stopped])
        try await withSpeakerOwner("speaker-owner-relay-join-expired", calls: 1, relay: relay) { row, probe, arrivals, speech, running, _ in
            let clock = SpeakerOwnerClock(); row.engine.clock = clock.read
            XCTAssertTrue(row.model.saveSpeakerOutputSettings(self.speakerOwnerSettings(self.relayStart)))
            let statusArrived = self.expectation(description: "status is running")
            relay.gate(1, statusArrived)
            let deadline = Diagnostics.now + 30
            let original = try speech.say("Switch audio Beta fixture", row: row, deadline: deadline)
            await self.fulfillment(of: [statusArrived], timeout: 3)
            let joiner = try speech.say("Switch audio Beta fixture", row: row)
            XCTAssertEqual(running.count, 2, "The matching in-flight request joins as an attempt")
            clock.set(deadline + 1)
            relay.release(1)
            await self.fulfillment(of: [arrivals[0]], timeout: 3)
            XCTAssertEqual(relay.snapshot, [["status"], ["stop"]])
            await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.awaitSpeakerOwnerIdle(row)
            XCTAssertEqual(try self.speakerOwnerEntry(joiner, row: row).phase, .confirmed)
            XCTAssertEqual(try self.speakerOwnerEntry(original, row: row).phase, .failedBeforeDispatch, "An expired contributor never inherits the later result")
            for root in [original, joiner] { self.assertSpeakerParticipant(root, row: row, started: true) }
        }
    }

    // A Beta request admitted before the Headset was bound is in flight; Beta is requested again
    // after binding. The plans differ, so the second never joins the first: it runs its own
    // departure afterwards.
    func testSpeakerOwnerRelayChangedPlanNeverJoins() async throws {
        let relay = SpeakerRelayProbe([SpeakerRelayProbe.running, SpeakerRelayProbe.stopped])
        try await withSpeakerOwner("speaker-owner-relay-plan-change", calls: 2, relay: relay) { row, probe, arrivals, speech, running, _ in
            let first = try speech.say("Switch audio Beta fixture", row: row)
            await self.fulfillment(of: [arrivals[0]], timeout: 3)
            XCTAssertTrue(relay.snapshot.isEmpty, "Nothing was bound when the first request was admitted")
            XCTAssertTrue(row.model.saveSpeakerOutputSettings(self.speakerOwnerSettings(self.relayStart)))
            // A new utterance after the settings change, as in the changed-action test: the earlier
            // words must not be re-read as another request.
            let second = try speech.say("Switch audio Beta fixture", row: row, reset: true)
            self.assertSpeakerParticipant(second, row: row, started: false)
            XCTAssertEqual(running.count, 1, "A changed plan waits instead of joining")
            await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.fulfillment(of: [arrivals[1]], timeout: 3)
            XCTAssertEqual(relay.snapshot, [["status"], ["stop"]], "The bound request runs its own departure")
            XCTAssertEqual(try self.speakerOwnerEntry(first, row: row).phase, .confirmed)
            XCTAssertEqual(try self.speakerOwnerEntry(second, row: row).phase, .attempted)
            await self.completeSpeakerOwner(probe, 1, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.awaitSpeakerOwnerIdle(row)
            XCTAssertEqual(try self.speakerOwnerEntry(second, row: row).phase, .confirmed)
            for root in [first, second] { self.assertSpeakerParticipant(root, row: row, started: true) }
            XCTAssertEqual(row.ledger.cues, ["SpeakerOutput", "SpeakerOutput"])
            XCTAssertEqual(running.count, 2)
        }
    }

    // Agent Control shares the same owner edge and departure.
    func testSpeakerOwnerRelayControlUsesTheSameDeparture() async throws {
        let relay = SpeakerRelayProbe([SpeakerRelayProbe.running, SpeakerRelayProbe.stopped])
        try await withSpeakerOwner("speaker-owner-relay-control", calls: 1, relay: relay) { row, probe, arrivals, _, running, _ in
            XCTAssertTrue(row.model.saveSpeakerOutputSettings(self.speakerOwnerSettings(self.relayStart)))
            let model = row.model
            let result = Task { @MainActor in await model.selectSpeakerOutputFromControl("Fixture output beta", dispatchBefore: Diagnostics.now + 600) }
            await self.fulfillment(of: [arrivals[0]], timeout: 3)
            XCTAssertEqual(relay.snapshot, [["status"], ["stop"]])
            await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
            let outcome = await result.value
            XCTAssertEqual(outcome.phase, .confirmed)
            XCTAssertEqual(outcome.message, "Stopped Scarlett to Headset Relay. Fixture confirmed.")
            XCTAssertEqual(running.count, 0, "No spoken root")
            XCTAssertTrue(row.ledger.cues.isEmpty)
        }
    }

    // Review r3 (F1, 8 December 2026): after a failed Headset Start the relay reports a fully known
    // idle error. The next ordinary switch takes ONE Stop with the full stopped acknowledgement,
    // then routes. The same error while the relay still owns the monitor mute stays refused, with
    // no Stop. — Claude Opus 5.5
    private static let relayIdleError =
        #"{"ok":true,"state":"error","running":false,"busy":false,"ownsMonitorMute":false,"message":"EPOS output did not start sending audio"}"#

    func testSpeakerOwnerRelayFailedStartRecoversOnce() async throws {
        for ownsMute in [false, true] {
            let status = ownsMute ? Self.relayIdleError.replacingOccurrences(of: #""ownsMonitorMute":false"#, with: #""ownsMonitorMute":true"#)
                                  : Self.relayIdleError
            let relay = SpeakerRelayProbe(ownsMute ? [status] : [status, SpeakerRelayProbe.stopped])
            let id = ownsMute ? "speaker-owner-relay-error-owned-mute" : "speaker-owner-relay-error-recovers"
            try await withSpeakerOwner(id, calls: ownsMute ? 0 : 1, relay: relay) { row, probe, arrivals, speech, running, _ in
                XCTAssertTrue(row.model.saveSpeakerOutputSettings(self.speakerOwnerSettings(self.relayStart)))
                let kitchen = try speech.say("Switch audio Beta fixture", row: row)
                if !ownsMute {
                    await self.fulfillment(of: [arrivals[0]], timeout: 3)
                    XCTAssertEqual(relay.snapshot, [["status"], ["stop"]], "One Stop clears the failed Start before the selection")
                    let calls = await probe.snapshot()
                    XCTAssertNil(calls.first?.dispatchBefore, "The Stop was the first effect")
                    await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
                }
                await self.awaitSpeakerOwnerIdle(row)
                if ownsMute {
                    XCTAssertEqual(relay.snapshot, [["status"]], "An error that owns the monitor mute is never stopped blindly")
                    XCTAssertEqual(try self.speakerOwnerEntry(kitchen, row: row).phase, .failedBeforeDispatch)
                    XCTAssertEqual(row.model.speakerOutputStatus,
                                   SpeakerSwitchText.relayDetail("Scarlett to Headset Relay", "EPOS output did not start sending audio"))
                } else {
                    XCTAssertEqual(try self.speakerOwnerEntry(kitchen, row: row).phase, .confirmed)
                    XCTAssertEqual(row.model.speakerOutputStatus, "Stopped Scarlett to Headset Relay. Fixture confirmed.")
                }
                self.assertSpeakerParticipant(kitchen, row: row, started: true)
                XCTAssertEqual(row.ledger.cues, ["SpeakerOutput"])
                XCTAssertEqual(running.count, 1)
            }
        }
    }

    // The same measured command may grow a count while ASR is revising it. A successful
    // read alone must not retire the first physical write's deadline. — GPT-6.2 Astra
    func testSpeakerOwnerFirstWriteDeadlineAfterNoChange() async throws {
        for wroteFirst in [false, true] {
            let kind = wroteFirst ? "launched" : "observed"
            let native = SpeakerNativeProbe(current: wroteFirst ? "Fixture output alpha" : "Fixture output beta")
            try await withSpeakerOwner("speaker-owner-expiry-" + kind, calls: 0, native: native) { row, _, _, speech, running, _ in
                let clock = SpeakerOwnerClock()
                row.engine.clock = clock.read
                let arrived = self.expectation(description: "First device read is held")
                native.holdFirstRead(arrived)
                let horizon = Diagnostics.now + 30
                let root = try speech.say("Switch audio Beta fixture", row: row, deadline: horizon, streaming: true)
                await self.fulfillment(of: [arrived], timeout: 3)
                // Test-only enumeration of privately held step IDs. Read the actual scheduler's
                // permission through its existing getter, without changing production code.
                let all = try XCTUnwrap(Mirror(reflecting: row.engine).children.first { $0.label == "steps" }?.value as? [UUID: Any])
                let ids = all.keys.filter { row.engine.root(for: $0) == root }
                XCTAssertEqual(ids.count, 1)
                let step = try XCTUnwrap(ids.first)
                let permission = try XCTUnwrap(row.engine.dispatchPermission(for: step))
                let deadline = try XCTUnwrap(permission.deadline)
                XCTAssertTrue(permission.permits())
                print("WITNESS before kind=\(kind) root=\(root) step=\(step) now=\(clock.read()) admittedDeadline=\(deadline) frameDeadline=\(horizon) writes=\(native.writes)")
                native.release()
                await self.awaitSpeakerOwnerIdle(row)
                let initial = try self.speakerOwnerEntry(root, row: row)
                print("WITNESS afterFirst kind=\(kind) root=\(root) phase=\(initial.phase) requested=\(String(describing: initial.requestedCount)) completed=\(String(describing: initial.completedCount)) expiry=\(String(describing: permission.deadline)) writes=\(native.writes) routes=\(row.boundary.speakerOwnerNativeRoutes) target=\(native.fakeUID)")
                XCTAssertEqual(initial.phase, .confirmed)
                XCTAssertEqual(native.writes, wroteFirst ? 1 : 0)
                XCTAssertEqual(native.fakeUID, "fixture-beta")
                XCTAssertEqual(permission.deadline, wroteFirst ? nil : deadline, "Only a real launch retires the first-write deadline")
                clock.set(deadline + 1)
                native.changeFixtureOutputToGamma()
                print("WITNESS revised kind=\(kind) root=\(root) now=\(clock.read()) permits=\(permission.permits()) target=\(native.fakeUID) append=two-times")
                XCTAssertEqual(permission.permits(), wroteFirst, "A read cannot authorize a later first physical write")
                speech.hear("two times", row: row)
                let end = Diagnostics.now + 3
                while row.engine.hasPendingWork && Diagnostics.now < end { await Task.yield() }
                await self.awaitSpeakerOwnerIdle(row)
                let final = try self.speakerOwnerEntry(root, row: row)
                print("WITNESS final kind=\(kind) root=\(root) phase=\(final.phase) requested=\(String(describing: final.requestedCount)) completed=\(String(describing: final.completedCount)) progressUpdates=\(running.count) writes=\(native.writes) routes=\(row.boundary.speakerOwnerNativeRoutes) target=\(native.fakeUID) pending=\(row.engine.hasPendingWork)")
                XCTAssertFalse(row.engine.hasPendingWork)
                XCTAssertEqual(row.boundary.lifecycle.filter { $0.event == "start" }.count, 1, "Same measured occurrence retains exactly one start")
                XCTAssertEqual(row.boundary.startCues.count, 1, "A count revision cannot request a second start cue")
                XCTAssertEqual(row.ledger.cues.count, 1, "The fake cue player confirms exactly one start cue")
                XCTAssertEqual(final.requestedCount, 2, "The same spoken receipt gained a trailing count")
                XCTAssertEqual(final.completedCount, wroteFirst ? 2 : 1, "Expired no-op must not complete a first write")
                XCTAssertEqual(native.writes, wroteFirst ? 2 : 0, "Never overwrite a changed output after only an expired no-op")
                XCTAssertEqual(native.fakeUID, wroteFirst ? "fixture-beta" : "fixture-gamma")
            }
        }
    }

    // Review r3 (F2): a success with no write ("Mac output already uses …") belongs only to the
    // participants live at the router's final check. The REAL NativeOutputRouting runs on fake
    // devices, with Beta already the Mac output; its first device read is held while the second
    // participant joins. Each variant asserts per-receipt phases, zero writes, one router call and
    // no Stop. "counted": the excluded participant asked for "two times"; superseding it means its
    // count never starts a second selection. — Claude Opus 5.5
    func testSpeakerOwnerNativeNoWriteOwnsOnlyLiveParticipants() async throws {
        for variant in ["mixed", "expired", "cancelled", "counted"] {
            let native = SpeakerNativeProbe(current: "Fixture output beta")
            // A bound relay that is already cleanly stopped: one status read, never a Stop.
            let relay = variant == "counted" ? nil : SpeakerRelayProbe([SpeakerRelayProbe.stopped])
            try await withSpeakerOwner("speaker-owner-native-already-" + variant, calls: 0, relay: relay, native: native) { row, _, _, speech, running, _ in
                let clock = SpeakerOwnerClock(); row.engine.clock = clock.read
                if relay != nil { XCTAssertTrue(row.model.saveSpeakerOutputSettings(self.speakerOwnerSettings(self.relayStart))) }
                let readArrived = self.expectation(description: "the router is reading devices")
                native.holdFirstRead(readArrived)
                let deadline = Diagnostics.now + 30
                let first = try speech.say("Switch audio Beta fixture", row: row, deadline: variant == "expired" ? deadline : nil)
                await self.fulfillment(of: [readArrived], timeout: 3)
                let second = try speech.say(variant == "counted" ? "Switch audio Beta fixture two times" : "Switch audio Beta fixture", row: row,
                                            deadline: variant == "cancelled" ? nil : deadline)
                XCTAssertEqual(running.count, 2, "The matching in-flight request joins as an attempt")
                if variant == "cancelled" { row.engine.cancelPending() } else { clock.set(deadline + 1) }
                native.release()
                await self.awaitSpeakerOwnerIdle(row)
                if variant == "counted" {
                    speech.republish(row: row)
                    await self.awaitSpeakerOwnerIdle(row)
                }
                XCTAssertEqual(native.writes, 0, "Already the Mac output: nothing is written")
                XCTAssertEqual(row.boundary.speakerOwnerNativeRoutes, 1, "One router call, no repeat")
                XCTAssertEqual(relay?.snapshot ?? [], relay == nil ? [] : [["status"]], "A clean status takes no Stop")
                let phases = try [first, second].map { try self.speakerOwnerEntry($0, row: row).phase }
                switch variant {
                case "mixed", "counted":
                    XCTAssertEqual(phases, [.confirmed, .failedBeforeDispatch], "Expired during the read: never Confirmed")
                    XCTAssertEqual(row.model.speakerOutputStatus, "Mac output already uses Fixture output beta.")
                case "expired":
                    XCTAssertEqual(phases, [.failedBeforeDispatch, .failedBeforeDispatch], "Nobody live: nothing Confirmed")
                    XCTAssertEqual(row.model.speakerOutputStatus, SpeakerSwitchText.expired)
                default:
                    XCTAssertEqual(phases, [.superseded, .superseded], "Cancelled during the read: nothing Confirmed")
                    XCTAssertEqual(row.model.speakerOutputStatus, SpeakerSwitchText.ended)
                }
                if variant == "counted" {
                    let entry = try self.speakerOwnerEntry(second, row: row)
                    XCTAssertEqual(entry.requestedCount, 2, "The excluded participant really asked for two")
                    XCTAssertEqual(entry.completedCount ?? 0, 0, "and none of them ran")
                }
                for root in [first, second] { self.assertSpeakerParticipant(root, row: row, started: true) }
                XCTAssertEqual(row.ledger.cues, ["SpeakerOutput", "SpeakerOutput"], "One start cue each, no success cue")
            }
        }
    }

    // Review r3 (F2): a typed Stop row without "Then select this output" whose relay is already
    // cleanly stopped launches nothing. Its Confirmed result belongs only to the participants still
    // live after the (held) status read. No Stop, no route, no selector. — Claude Opus 5.5
    private var typedStopOnly: SpeakerDestinationCommand {
        SpeakerDestinationCommand(executable: "/fixture/relayctl", arguments: ["stop"], expectedState: "stopped",
                                  thenSelectOutput: false, provider: SpeakerModeProvider.scarlettRelayV1.rawValue)
    }

    func testSpeakerOwnerTypedStopCleanStatusOwnsOnlyLiveParticipants() async throws {
        for variant in ["mixed", "expired", "cancelled"] {
            let relay = SpeakerRelayProbe([SpeakerRelayProbe.stopped])
            try await withSpeakerOwner("speaker-owner-typed-stop-" + variant, calls: 0, relay: relay) { row, _, _, speech, running, _ in
                let clock = SpeakerOwnerClock(); row.engine.clock = clock.read
                var settings = self.speakerOwnerSettings(self.relayStart)
                settings.destinations[2].command = self.typedStopOnly
                XCTAssertTrue(row.model.saveSpeakerOutputSettings(settings))
                XCTAssertEqual(row.model.speakerOutputSettings.modeEndpoints.count, 1, "Headset Start and the typed Stop are one relay")
                let statusArrived = self.expectation(description: "status is running")
                relay.gate(1, statusArrived)
                let deadline = Diagnostics.now + 30
                let first = try speech.say("Switch audio Gamma fixture", row: row, deadline: variant == "expired" ? deadline : nil)
                await self.fulfillment(of: [statusArrived], timeout: 3)
                let second = try speech.say("Switch audio Gamma fixture", row: row, deadline: variant == "cancelled" ? nil : deadline)
                XCTAssertEqual(running.count, 2)
                if variant == "cancelled" { row.engine.cancelPending() } else { clock.set(deadline + 1) }
                relay.release(1)
                await self.awaitSpeakerOwnerIdle(row)
                XCTAssertEqual(relay.snapshot, [["status"]], "Already stopped: no Stop, and the row's own Stop never runs")
                let phases = try [first, second].map { try self.speakerOwnerEntry($0, row: row).phase }
                switch variant {
                case "mixed":
                    XCTAssertEqual(phases, [.confirmed, .failedBeforeDispatch], "Expired during status: never Confirmed")
                    XCTAssertEqual(row.model.speakerOutputStatus, "Scarlett to Headset Relay is already stopped.")
                case "expired":
                    XCTAssertEqual(phases, [.failedBeforeDispatch, .failedBeforeDispatch])
                    XCTAssertEqual(row.model.speakerOutputStatus, SpeakerSwitchText.expired)
                default:
                    XCTAssertEqual(phases, [.superseded, .superseded])
                    XCTAssertEqual(row.model.speakerOutputStatus, SpeakerSwitchText.ended)
                }
                for root in [first, second] { self.assertSpeakerParticipant(root, row: row, started: true) }
                XCTAssertEqual(row.ledger.cues, ["SpeakerOutput", "SpeakerOutput"])
            }
        }
    }

    // Review r3 (F4): an ENABLED Headset command naming a relay this build doesn't know (a newer
    // build or a hand edit), plus an ordinary Computer row. The saved list loads unchanged and stays
    // editable, but speech, the receipt lookup and typed output.switch all refuse before any relay
    // call or route. Turning that row off keeps it, unused, and both paths work again. — Claude Opus 5.5
    func testSpeakerOwnerUnresolvedProviderRefusesSpeechAndControl() async throws {
        var unresolved = speakerOwnerSettings(relayStart)
        unresolved.destinations[0].command?.provider = "someRelayV9"
        let relay = SpeakerRelayProbe([])
        try await withSpeakerOwner("speaker-owner-unresolved-provider", calls: 2, relay: relay, preset: unresolved) { row, probe, arrivals, speech, running, runs in
            let model = row.model
            XCTAssertTrue(model.speakerOutputSettings.hasUnresolvedModeProvider)
            XCTAssertNotNil(model.speakerOutputSettings.issue, "The editor shows the issue; the list is not dropped")
            // Speech: no speaker command, so no receipt and no start.
            speech.hear("Switch audio Beta fixture", row: row)
            let path = row.directory.appendingPathComponent("CommandReceipts/recent.json")
            let entries = (try? JSONDecoder().decode([SpokenCommandJournal.Entry].self, from: Data(contentsOf: path))) ?? []
            XCTAssertFalse(entries.contains { $0.action == HomeCommand.speakerOutput.id }, "No spoken speaker receipt")
            XCTAssertNil(SpeakerOutputSettings.load().receiptTarget("Beta fixture"), "The receipt lookup can't resolve a speaker")
            // Typed output.switch: refused before any status, Stop or route. Bounded wait: if it ever
            // reached the selector it would suspend there, and the test must fail, not hang.
            @MainActor final class Answer { var outcome: SpeakerSwitchOutcome? }
            let answer = Answer(), answered = self.expectation(description: "output.switch answers at once")
            Task { @MainActor in
                answer.outcome = await model.selectSpeakerOutputFromControl("Fixture output beta", dispatchBefore: Diagnostics.now + 600)
                answered.fulfill()
            }
            await self.fulfillment(of: [answered], timeout: 3)
            XCTAssertEqual(answer.outcome?.phase, .failedBeforeDispatch)
            XCTAssertEqual(answer.outcome?.message, SpeakerSwitchText.unsupportedRelay)
            XCTAssertTrue(relay.snapshot.isEmpty, "No relay call")
            await self.assertSpeakerOwnerCount(probe, 0)
            XCTAssertFalse(model.switchingSpeakerOutput)
            // The same row turned off: kept and unused; speech and output.switch work again.
            var disabled = unresolved
            disabled.destinations[0].command?.enabled = false
            XCTAssertTrue(model.saveSpeakerOutputSettings(disabled))
            XCTAssertFalse(model.speakerOutputSettings.hasUnresolvedModeProvider)
            XCTAssertEqual(SpeakerOutputSettings.load().destinations[0].command?.provider, "someRelayV9", "Kept for correction")
            XCTAssertEqual(SpeakerOutputSettings.load().receiptTarget("Beta fixture"), "fixture output beta")
            let spoken = try speech.say("Switch audio Beta fixture", row: row, reset: true)
            await self.fulfillment(of: [arrivals[0]], timeout: 3)
            await self.completeSpeakerOwner(probe, 0, .init(phase: .confirmed, message: "Fixture confirmed."))
            await self.awaitSpeakerOwnerIdle(row)
            XCTAssertEqual(try self.speakerOwnerEntry(spoken, row: row).phase, .confirmed)
            let typed = Task { @MainActor in await model.selectSpeakerOutputFromControl("Fixture output beta", dispatchBefore: Diagnostics.now + 600) }
            await self.fulfillment(of: [arrivals[1]], timeout: 3)
            await self.completeSpeakerOwner(probe, 1, .init(phase: .confirmed, message: "Fixture confirmed."))
            let typedOutcome = await typed.value
            XCTAssertEqual(typedOutcome.phase, .confirmed)
            XCTAssertTrue(relay.snapshot.isEmpty, "A disabled row is never consulted")
            XCTAssertTrue(runs.values.isEmpty)
            self.assertSpeakerParticipant(spoken, row: row, started: true)
            XCTAssertEqual(running.count, 1)
            XCTAssertEqual(row.ledger.cues, ["SpeakerOutput"])
        }
    }

    func testEveryRegressionFixtureAtTheGateModelOwner() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        // Drain the private diagnostics writes after the last callbacks, before the scope closes.
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Fixtures/CommandRegressions.json")
        let inventory = try JSONDecoder().decode(Inventory.self, from: Data(contentsOf: url))
        XCTAssertEqual(inventory.schema, 2)
        var failures: [String] = [], executed = 0, armed = 0, totals = Measured()
        for item in inventory.cases {
            guard let expect = item.expect else { failures.append("\(item.id): every fixture needs an executable expect"); continue }
            let (failure, row, counters) = try await run(item, expect: expect, profile: profile)
            if let failure { failures.append(failure) }
            executed += 1
            if row.boundary.armedAtConstruction { armed += 1 }
            totals = totals + counters
        }
        let continued = try await checkContinuedArguments(profile)
        failures += continued.problems
        // OI194 mutation proofs at the owner assertion: the same checker must accept one correct
        // root and refuse a wrong cue, missing start, wrong Voice spelling, wrong root and
        // cross-action reuse of the same root. — Claude Opus 5.5; GPT-6.1 Sol
        let root = UUID(), pause = PhraseSlot.pauseVideoPhrase.rawValue
        let good: [(event: String, action: String, root: UUID)] = [("start", pause, root), ("cue", pause, root), ("sink", pause, root), ("terminal", pause, root)]
        let goodCue: [(action: String, cue: String?, root: UUID)] = [(pause, PhraseSlot.pauseVideoPhrase.cue.rawValue, root)]
        if !Self.lifecycleProblems(events: good, cues: goodCue, slot: pause).isEmpty { failures.append("the lifecycle checker refused a correct root") }
        let silence = VoiceAudioAction.silenceSpeakers.rawValue
        let mutations = [
            Self.lifecycleProblems(events: good, cues: [(pause, PhraseSlot.playVideoPhrase.cue.rawValue, root)], slot: pause),
            Self.lifecycleProblems(events: [("sink", pause, root)], cues: [], slot: pause),
            Self.lifecycleProblems(events: [("start", silence, root), ("cue", silence, root), ("sink", silence, root), ("terminal", silence, root)],
                                   cues: [(silence, PhraseSlot.silentPhrase.cue.rawValue, root)], slot: PhraseSlot.silencePhrase.rawValue),
            Self.lifecycleProblems(events: good, cues: [(pause, PhraseSlot.pauseVideoPhrase.cue.rawValue, UUID())], slot: pause),
            Self.lifecycleProblems(events: [("start", pause, root), ("cue", pause, root),
                                            ("sink", PhraseSlot.playVideoPhrase.rawValue, root),
                                            ("terminal", PhraseSlot.playVideoPhrase.rawValue, root)], cues: goodCue, slot: pause)]
        let refusedMutations = mutations.filter { !$0.isEmpty }.count
        if refusedMutations != mutations.count { failures.append("the lifecycle checker accepted \(mutations.count - refusedMutations) broken roots") }
        for failure in failures { XCTFail(failure) }
        print("CommandRegressionIntegration: executed \(executed) of \(inventory.cases.count) cases at the GateModel owner, \(failures.count) failures")
        // The gate script checks this receipt; a skipped, partial or failing run writes none. Every
        // number is a measured sum over the rows (the script compares them with their expectations).
        if failures.isEmpty, executed == inventory.cases.count, armed == executed {
            var receipt = totals.receiptFields
            receipt["executed"] = executed; receipt["total"] = inventory.cases.count; receipt["armedAtConstruction"] = armed
            receipt["lifecycleMutationsRefused"] = refusedMutations
            receipt["continuedArguments"] = continued.executed
            try writeReceipt(receipt, to: profile.receipt)
        }
    }

    // OI-196: after a measured provider boundary, the same armed listener and sink must show
    // the original suffix with the correct colour, and own only one dispatch. The command
    // gate runs this alongside its inventory, with separate guarded rows and teardown checks.
    // Found and fixed by GPT-6.2 Astra. — GPT-6.2 Astra
    private func checkContinuedArguments(_ profile: CommandFixtureProfile) async throws -> (problems: [String], executed: Int) {
        // Keep the measured continuation count in the release receipt. A failed colour, dispatch,
        // lifecycle or teardown check must also withhold that receipt. Opus identified the gap.
        let cases: [(prefix: String, suffix: String, expected: [String], arguments: [String])] = [
            ("Open app", "Fixture Editor", ["app:fixtureeditor"], ["Fixture Editor"]),
            ("Open app Fixture", "Editor", ["app:fixtureeditor"], ["Editor"]),
            ("Spotify volume", "plus ten", ["spotifyVolumePhrase:relative:10"], ["plus ten"]),
            ("Spotify volume", "−10", ["spotifyVolumePhrase:relative:-10"], ["−10"]),
            ("Set speed", "ultra fast", ["setSpeedPhrase:ultrafast"], ["ultra fast"]),
            // OI-178/OI-186: Set zoom's amount and unit continue its trigger; “to” stays neutral,
            // and the receipt target is the heard amount with “%”. — Claude Opus 5.5
            ("Set zoom", "to 150 percent", ["setZoomPhrase:150%"], ["150 percent"]),
            ("Show chat", "pause music notes", ["showChatPhrase:pause music notes"], ["pause music notes"]),
            ("Open app Show chat", "Yellow Show chat budget", ["app:showchatyellow", "showChatPhrase:budget"], ["Yellow", "budget"]),
            ("Fixture lights", "to 50", ["custom"], [])
        ]
        var failures: [String] = [], executed = 0
        for (index, item) in cases.enumerated() {
            let id = "continued-argument-\(index)", runs = Runs()
            let row = try makeRow(id, profile: profile, appNames: ["Fixture Editor", "Show Chat Yellow"], soundEffects: true, sink: runs.record)
            let model = row.model
            var problems = boundaryProblems(row, runs: runs), expected = item.expected
            var customControls: [String: String] = [:]
            let custom = item.expected == ["custom"]
            if custom {
                let script = row.directory.appendingPathComponent("never-run.sh")
                try Data("#!/bin/sh\nexit 97\n".utf8).write(to: script)
                try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
                let command = CustomScriptPhrases.Command(name: "Fixture regression \(id)", phrases: [item.prefix + " " + item.suffix],
                    executable: script.path, arguments: [], workingDirectory: nil)
                try model.saveCustomCommand(command, at: nil, replacing: try XCTUnwrap(model.customCommands))
                let key = try command.soundIdentity.key()
                customControls[key] = command.soundIdentity.control
                expected = ["customScript:" + key]
                UserDefaults.standard.set(FeedbackSounds.Cue.customScript.rawValue,
                    forKey: FeedbackSounds.preferenceKey(command.soundIdentity.control))
            }
            let first = Self.spans(item.prefix), last = Self.spans(item.suffix)
            let now = Diagnostics.now, duration = last.last!.end - last.first!.start
            let seam = now - duration
            func accept(_ value: Bool) { if !value { problems.append("the listener refused a synthetic frame") } }
            accept(model.commandFixtureFrame(item.prefix, reset: true, timings: first, capturedAt: seam - 0.25,
                inputAudioTime: first.last!.end, liveDeadline: now + 5, nativeCustomGrouping: custom ? true : nil))
            accept(model.commandFixtureBoundary(pause: nil, capturedAt: seam, inputAudioTime: first.last!.end + 0.25,
                                                continuousRollover: true))
            for _ in 0..<2 {
                accept(model.commandFixtureFrame(item.suffix, timings: last, finalized: true, capturedAt: now,
                    // NeuralSpeech's real ended result includes its completed hypothesis. A
                    // bare finalized flag with no completion is not that backend callback.
                    inputAudioTime: last.last!.end, liveDeadline: now + 5,
                    completedCustom: custom ? [CustomCommandUtterance(item.suffix)] : [],
                    nativeCustomGrouping: custom ? true : nil))
            }
            model.commandFixtureQuiet(seconds: 0.9, capturedAt: now + 0.9, inputTime: last.last!.end + 0.9,
                deadline: now + 5, nativeCustomGrouping: true)
            for _ in 0..<200 where row.engine.hasPendingWork || model.busy { await Task.yield() }
            if runs.values != expected { problems.append("dispatch expected \(expected), got \(runs.values)") }
            if model.transcript != item.suffix { problems.append("the raw suffix changed") }
            let shown = PhraseHighlights.Cache().runs(in: model.transcript, patterns: model.phrasePatterns,
                accepted: model.customTranscriptHighlights, commandPrefix: model.transcriptCommandPrefix)
            if shown.map(\.text).joined() != item.suffix { problems.append("the render changed its source text") }
            if shown.filter(\.argument).map(\.text) != item.arguments { problems.append("argument roles \(shown)") }
            if custom, shown.filter({ $0.kind == .exact && !$0.argument }).map(\.text).joined() != item.suffix {
                problems.append("the partial custom literal lost its exact phrase colour")
            }
            let expectedCustom = Dictionary(uniqueKeysWithValues: runs.reservations.compactMap { entry in
                customControls[entry.target].map { (entry.id, $0) }
            })
            problems += Self.lifecycleProblems(events: row.boundary.lifecycle, cues: row.boundary.startCues,
                slot: item.prefix.hasPrefix("Open app") ? PhraseSlot.openAppPhrase.rawValue : "", customCues: expectedCustom)
            let requested = row.expectedStartSounds
            if row.ledger.cues != requested { problems.append("bundled cues played \(row.ledger.cues) for starts \(requested)") }
            let teardown = await teardownProblems(row, runs: runs)
            problems += teardown.problems
            if teardown.residue != 0 { problems.append("teardown left \(teardown.residue) tasks") }
            failures += problems.map { "\(id): " + $0 }
            executed += 1
        }
        return (failures, executed)
    }

    private func run(_ item: Inventory.Case, expect: Inventory.Expect, profile: CommandFixtureProfile) async throws -> (String?, Row, Measured) {
        let runs = Runs()
        let disabledSlots = (item.setup?.disabled ?? []).map { PhraseSlot(rawValue: $0) }
        let disabledIDs = Set(disabledSlots.compactMap { $0.flatMap { HomeCommand.containing($0)?.id } })
        let row = try makeRow(item.id, profile: profile, disabledCommands: disabledIDs,
                              sentenceTiming: item.setup?.sentenceTiming ?? false) { action, target, id in runs.record(action, target, id) }
        // OI194: cues are enabled only for this row's fake players, after both cue factories, the
        // custom resolver and the recorder were bound at construction; the next row's owned
        // preferences reset it before its own construction. No audio device is reached.
        UserDefaults.standard.set(true, forKey: "soundEffects")
        let model = row.model, engine = row.engine
        var problems = boundaryProblems(row, runs: runs)
        if disabledSlots.contains(where: { $0.flatMap { HomeCommand.containing($0) } == nil }) {
            problems.append("unknown disabled slot \(item.setup?.disabled ?? [])")
        }
        for slot in disabledSlots.compactMap({ $0 }) where model.commandAvailability.isEnabled(slot) {
            problems.append("\(slot.rawValue) was not switched off before construction")
        }
        var rejectedFrames = 0
        // A false return means the frame never reached the listener; it is never rejection evidence.
        func accept(_ accepted: Bool) { if !accepted { rejectedFrames += 1 } }
        // Setup: spellings, synthetic destinations and scripts. Neither a speaker route nor an input
        // switch can run: the sink claims the dispatch and both effect edges refuse; no device list is read.
        if let dictionaries = item.setup?.dictionaries { model.phraseDictionaries = dictionaries }
        if let speakers = item.setup?.speakers {
            var settings = SpeakerOutputSettings()
            settings.destinations = speakers.map { .init(names: $0.names, output: $0.output) }
            if !model.saveSpeakerOutputSettings(settings) { problems.append("speaker setup was refused") }
        }
        if let inputs = item.setup?.inputs {
            model.switchInputNamedMicrophones = .init(microphones: inputs.map { .init(names: $0.names, uid: $0.uid, deviceName: $0.device) })
        }
        // R11: every synthetic saved command, in order; `customScript:#N` expects the Nth one's
        // exact sound identity (the reservation target), never a wildcard.
        let newPhrases: [[String]] = ((item.setup?.custom).map { [$0] } ?? []) + (item.setup?.customCommands ?? [])
        let existingPhrases = item.setup?.existingCustomCommands ?? []
        guard newPhrases.isEmpty || existingPhrases.isEmpty else {
            throw CommandFixtureProfile.Refusal(description: "A row must distinguish new editor commands from existing saved data")
        }
        let savedPhrases = existingPhrases.isEmpty ? newPhrases : existingPhrases
        var customTargets: [String] = []
        var customControls: [String: String] = [:]
        if !savedPhrases.isEmpty {
            // A never-run synthetic script inside the row directory only satisfies the editor's file
            // checks; isolation is the sink plus the refused customScript edge, not this file.
            let script = row.directory.appendingPathComponent("never-run.sh")
            try Data("#!/bin/sh\nexit 97\n".utf8).write(to: script)
            try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
            var existingCommands: [CustomScriptPhrases.Command] = []
            for (index, phrases) in savedPhrases.enumerated() {
                let command = CustomScriptPhrases.Command(name: "Fixture regression \(item.id)" + (index == 0 ? "" : " \(index + 1)"),
                    phrases: phrases, executable: script.path, arguments: [], workingDirectory: nil)
                if existingPhrases.isEmpty {
                    try model.saveCustomCommand(command, at: nil, replacing: try XCTUnwrap(model.customCommands))
                } else { existingCommands.append(command) }
                customTargets.append(try command.soundIdentity.key())
                customControls[try command.soundIdentity.key()] = command.soundIdentity.control
                // The wide matrix owns an explicit static override, so no generated Task can
                // outlive its row or preference reset. Generated defaults have separate drained
                // fake-player tests in CustomCommandFeedbackTests. — GPT-6.1 Sol
                UserDefaults.standard.set(FeedbackSounds.Cue.customScript.rawValue,
                    forKey: FeedbackSounds.preferenceKey(command.soundIdentity.control))
            }
            if !existingCommands.isEmpty {
                let file = CustomScriptPhrases.file // The validated fixture profile owns this path.
                try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try JSONEncoder().encode(existingCommands).write(to: file)
                model.loadCustomScriptPhrases()
                XCTAssertEqual(model.customCommands, existingCommands, "Old saved commands retain their exact identities")
            }
        }
        let customGrouping: Bool? = item.customRoute == "native" ? false : item.customRoute == "timed" ? true : nil
        if item.customRoute != nil, item.customRoute != "native", item.customRoute != "timed" {
            problems.append("unknown custom route \(item.customRoute ?? "")")
        }
        if item.customRoute != nil, savedPhrases.isEmpty || item.final != true { problems.append("a custom route needs saved commands and a final") }
        if item.finalOnFirstFrame == true, item.final != true || !(item.frames ?? []).isEmpty {
            problems.append("a first-final fixture needs one complete final frame")
        }
        if item.realProgressClock == true, expect.progress == nil || item.final == true || item.expired == true {
            problems.append("a real decoder-progress fixture needs progress and no synthetic final/expired first frame")
        }
        if item.realProgressClock == true, let progress = expect.progress,
           !progress.isFinite || !(2...3).contains(progress) {
            problems.append("a real decoder-progress fixture must advance between two and three seconds")
        }
        if customGrouping == false { model.commandFixtureRunningModel(.appleLocal) }
        func resolved(_ want: String) -> String {
            let marker = "customScript:#"
            guard want.hasPrefix(marker), let number = Int(want.dropFirst(marker.count)),
                  customTargets.indices.contains(number - 1) else { return want }
            return "customScript:" + customTargets[number - 1]
        }
        if problems.isEmpty {
            let untimed = item.untimed == true, final = item.final == true
            let text = Self.plain(item.text), spans = Self.spans(item.text)
            // R11: a saved-command row delivers its final through its route, and republishes that
            // same final through the same route on every unchanged frame below (same recording).
            let completed: [CustomCommandUtterance] = savedPhrases.isEmpty ? [] : [.init(text)]
            let native = customGrouping == false && !completed.isEmpty
            let frames = (item.frames ?? []) + [item.text]
            for (index, frame) in frames.enumerated() {
                let frameSpans = Self.spans(frame)
                if index == frames.count - 1, let progress = expect.progress {
                    // Decoded progress past the last word, as the listener reports it.
                    let now = Diagnostics.now, last = frameSpans.last?.end ?? 1
                    let realClock = item.realProgressClock == true
                    let horizon = SpeechFrameFreshness(liveSampleRate: 16_000).maximumAge!
                    accept(model.commandFixtureFrame(Self.plain(frame), reset: index == 0, timings: untimed ? nil : frameSpans,
                        capturedAt: realClock ? now : now - progress, inputAudioTime: last,
                        liveDeadline: now + (realClock ? horizon : 5)))
                    if !runs.values.isEmpty { problems.append("the amount was not held before decoded progress: \(runs.values)") }
                    // F2: let only this inert fixture's real host clock advance. Neither a
                    // production timer nor a live microphone is involved. The second frame
                    // retains the actual 16 kHz/8-buffer horizon, with a stale-frame control.
                    if realClock { try await Task.sleep(nanoseconds: UInt64(progress * 1_000_000_000)) }
                    let releasedAt = realClock ? Diagnostics.now : now
                    model.commandFixtureQuiet(seconds: progress, capturedAt: releasedAt, inputTime: last + progress,
                        deadline: item.staleProgressFrame == true ? releasedAt - 0.1 : releasedAt + (realClock ? horizon : 5),
                        level: realClock ? 0.2 : 0)
                } else {
                    // One-frame ordering needs both actions to be ready in that same frame.
                    // Separate streaming cases preserve an immediate built-in while a preceding
                    // script still needs its genuine final; no new global delay is implied.
                    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
                    let firstFinal = item.finalOnFirstFrame == true
                    accept(model.commandFixtureFrame(Self.plain(frame), reset: index == 0, timings: untimed ? nil : frameSpans,
                        finalized: firstFinal,
                        capturedAt: item.expired == true ? Diagnostics.now - 30 : Diagnostics.now,
                        inputAudioTime: frameSpans.last?.end,
                        liveDeadline: item.expired == true ? Diagnostics.now - 20 : nil,
                        completedCustom: firstFinal ? completed : [],
                        nativeCustomGrouping: completed.isEmpty ? nil : customGrouping,
                        genuineFinalCount: firstFinal && native ? 1 : nil, nativeSegments: native))
                }
            }
            if let expected = expect.beforeFinalDispatch {
                if runs.values != expected.map(resolved) { problems.append("before genuine final: expected \(expected), got \(runs.values)") }
            }
            // R12 (Astra r11 F3 listener coverage): the native route uses the real Apple segment
            // flag with an explicit genuine-final count of one (production reads a missing count as
            // zero), and both routes go through the listener's one frame delivery. — Claude Opus 5.5
            if final {
                accept(model.commandFixtureFrame(text, timings: untimed ? nil : spans, finalized: true,
                    capturedAt: item.expired == true ? Diagnostics.now - 30 : Diagnostics.now,
                    inputAudioTime: spans.last?.end,
                    liveDeadline: item.expired == true ? Diagnostics.now - 20 : nil,
                    completedCustom: completed, nativeCustomGrouping: completed.isEmpty ? nil : customGrouping,
                    genuineFinalCount: native ? 1 : nil, nativeSegments: native))
            }
            for _ in 0..<200 where engine.hasPendingWork { await Task.yield() }
            let settled = runs.values
            // Unchanged frames must not replay anything, including a republished custom final.
            for _ in 0..<3 {
                accept(model.commandFixtureFrame(text, timings: untimed ? nil : spans, finalized: final,
                    capturedAt: item.expired == true ? Diagnostics.now - 30 : Diagnostics.now,
                    inputAudioTime: spans.last?.end,
                    liveDeadline: item.expired == true ? Diagnostics.now - 20 : nil,
                    completedCustom: final ? completed : [], nativeCustomGrouping: final && !completed.isEmpty ? customGrouping : nil,
                    genuineFinalCount: final && native ? 1 : nil, nativeSegments: final && native))
            }
            for _ in 0..<200 where engine.hasPendingWork { await Task.yield() }
            if runs.values.count != settled.count { problems.append("unchanged frames replayed \(Array(runs.values.dropFirst(settled.count)))") }
            if engine.hasPendingWork { problems.append("repeat steps still pending") }
            let expected = expect.dispatch.map(resolved).flatMap { Array(repeating: $0, count: expect.repeats ?? 1) }
            if !Self.matches(expected, settled) { problems.append("dispatch expected \(expected), got \(settled)") }
            // OI196: read the production UI's actual parsed and accepted argument ranges at
            // the listener/GateModel owner, not an artificial accepted-name mark. — GPT-6.1 Sol
            if let expectedArguments = item.arguments {
                let shown = PhraseHighlights.runs(in: model.transcript, phrase: "", similar: model.similarPhrases,
                    patterns: model.phrasePatterns, accepted: model.customTranscriptHighlights,
                    commandPrefix: model.transcriptCommandPrefix).filter(\.argument).map(\.text)
                if shown != expectedArguments { problems.append("argument highlights expected \(expectedArguments), got \(shown)") }
            }
            // OI194/OI199: admitted → started → cue selected → sink → outcome, by root.
            let expectedCustom = Dictionary(uniqueKeysWithValues: runs.reservations.compactMap { entry in
                customControls[entry.target].map { (entry.id, $0) }
            })
            problems += Self.lifecycleProblems(events: row.boundary.lifecycle, cues: row.boundary.startCues,
                slot: item.slot, customCues: expectedCustom)
            let requested = row.expectedStartSounds
            let played = row.ledger.cues
            if played != requested { problems.append("bundled cues played \(played) for start requests \(requested)") }
            if let target = item.refusedTarget {
                let journalURL = row.directory.appendingPathComponent("CommandReceipts/recent.json")
                let entries = try JSONDecoder().decode([SpokenCommandJournal.Entry].self, from: Data(contentsOf: journalURL))
                if entries.count != 1 || entries.first?.phase != .failedBeforeDispatch || entries.first?.action != item.slot
                    || entries.first.map({ PhraseMatcher.words($0.target) }) != PhraseMatcher.words(target) {
                    problems.append("the refused command needs one correctly targeted failed receipt")
                }
                if item.expired == true || item.staleProgressFrame == true, row.boundary.expiredAdmissions.count != 1 {
                    problems.append("the command did not reach the expiry branch exactly once")
                }
                if item.expired == true || item.staleProgressFrame == true, let expired = row.boundary.expiredAdmissions.first,
                   expired.id != entries.first?.id || expired.action != item.slot || PhraseMatcher.words(expired.target) != PhraseMatcher.words(target) {
                    problems.append("the expired occurrence does not own the failed journal receipt")
                }
                if row.model.commandFixtureOutputVolumeRequestCount != 0 { problems.append("a refused command retained an output-volume request") }
            }
            // The real restart callbacks (route, configuration, stall, dock, wake, phrase update) must
            // each stop at the refused capture edge.
            let before = row.boundary.refusedCaptureStarts
            if !model.commandFixtureAttemptRestarts() { problems.append("restart callbacks were not driven") }
            for _ in 0..<50 { await Task.yield() }
            if row.boundary.refusedCaptureStarts < before + 3 { problems.append("restart callbacks were not refused at the capture edge") }
        }
        if rejectedFrames != 0 { problems.append("\(rejectedFrames) injected frames were not accepted") }
        let late = boundaryProblems(row, runs: runs).filter { !problems.contains($0) }
        problems += late
        let teardown = await teardownProblems(row, runs: runs)
        problems += teardown.problems
        var counters = measure(row)
        counters.rejectedFrames = rejectedFrames
        counters.teardownResidue = teardown.residue
        return (problems.isEmpty ? nil : "\(item.id) “\(Self.plain(item.text))”: " + problems.joined(separator: "; "), row, counters)
    }

    // R10 Reply ownership at the GateModel owner: a real protected Reply on the injected, inert
    // coordinator (the reviewed NotificationReplyIntegrationTests pattern, but on this row's private
    // profile directory). The fake HUD records presentations; no live panel, Voice refresh, relay,
    // origin navigation or video lease can run. Echo: our own announcement's wake phrase heard back
    // neither releases the Reply nor starts anything. Body: words after Reply that contain a command
    // phrase stay Reply content (no ambient admission). Title: the owned phase titles. UNRUN.
    // — Claude Opus 5.5
    private final class ReplyProbe {
        var time = 100.0
        let wallBase = 1_795_500_000.0
        var presentations: [NotificationReplyCoordinator.Presentation] = []
        var refreshes = 0, relays = 0, opens = 0, dismissals = 0
    }
    private func replyOrigin(in directory: URL) throws -> NotificationReplyOrigin {
        let home = directory.appendingPathComponent("origin-home", isDirectory: true)
        let sessions = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let thread = UUID(), file = sessions.appendingPathComponent("fixture.jsonl")
        try Data().write(to: file)
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(home.appendingPathComponent(".codex/state_5.sqlite").path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        XCTAssertEqual(sqlite3_exec(db, "CREATE TABLE threads (id TEXT PRIMARY KEY, rollout_path TEXT, archived INTEGER NOT NULL DEFAULT 0); INSERT INTO threads(id,rollout_path) VALUES ('\(thread.uuidString.lowercased())','\(file.path)');", nil, nil, nil), SQLITE_OK)
        return try NotificationReplyOrigin.capture(thread: thread, turn: nil, question: "", home: home)
    }

    func testReplyBodyEchoAndTitleStayOwnedAtTheGateModelOwner() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        // Drain the private diagnostics writes after the last callbacks, before the scope closes.
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let runs = Runs()
        // Ethan only wants Reply at the dock. Supply the dock here and keep the real
        // listener, desktop and Voice readiness checks in the path. — GPT-6.3 Astra
        let row = try makeRow("reply-ownership", profile: profile, docked: true) { action, target, id in runs.record(action, target, id) }
        let model = row.model, c = row.replies, probe = ReplyProbe()
        let origin = try replyOrigin(in: row.directory)
        // R11: a synthetic saved command whose complete phrase is later spoken inside the Reply body.
        let script = row.directory.appendingPathComponent("never-run.sh")
        try Data("#!/bin/sh\nexit 97\n".utf8).write(to: script)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        try model.saveCustomCommand(CustomScriptPhrases.Command(name: "Fixture reply body", phrases: ["Fixture lamp"],
            executable: script.path, arguments: [], workingDirectory: nil), at: nil, replacing: try XCTUnwrap(model.customCommands))
        // Fake HUD, readiness refresh, relay and navigation before prepare; real GateModel readiness
        // (synthetic desktop and Codex reads) and real outcome wiring stay in place.
        c.showPresentation = { if let value = $0 { probe.presentations.append(value) } else { probe.dismissals += 1 } }
        c.refreshAdmissionReadiness = { probe.refreshes += 1 }
        c.clock = { probe.time }; c.wallClock = { probe.wallBase + probe.time }
        // Synthetic process evidence: no verified Codex process, so this attempt never binds a
        // desktop, captures a live origin or becomes dispatchable. The private origin below is
        // what a capture would return. No NSRunningApplication or bundle metadata is read.
        c.readDesktopProcess = { _ in nil }
        c.captureOrigin = { _, _, _ in origin }
        c.validateOrigin = { _ in }
        c.submitRelay = { request in probe.relays += 1; return .init(id: request.id, state: .unknown) }
        c.openOrigin = { _, _ in probe.opens += 1; return false }
        c.settings.enabled = true
        XCTAssertTrue(model.commandFixtureFrame("", reset: true))
        XCTAssertEqual(c.readiness, .ready, "The docked fixture must genuinely admit a new Reply")
        func recognition(_ text: String, at start: Double) -> NotificationReplyCore.Recognition {
            let words = PhraseMatcher.words(text).enumerated().map {
                NotificationReplyCore.Word(text: $0.element, start: start + Double($0.offset) * 0.2, end: start + Double($0.offset) * 0.2 + 0.1)
            }
            return .init(batch: UUID(), text: text, words: words, stableWords: words.count)
        }
        func title(_ phase: NotificationReplyCore.Phase, for event: UUID) -> String? {
            probe.presentations.last { $0.event == event && $0.phase == phase }
                .map { NotificationReplyHUDContent.statusTitle($0.phase, reason: $0.reason) }
        }
        let event = UUID()
        _ = try await c.prepare(event: event, thread: origin.thread, turn: nil, question: "",
                                spokenText: "Say hello chat to continue.", manualFinish: true)
        _ = try c.audioStarted(event: event, instance: c.instance, uptime: 100, wall: probe.wallBase + 100)
        probe.time = 101
        _ = try c.audioEnded(event: event, instance: c.instance, uptime: 101, wall: probe.wallBase + 101, completed: true)
        probe.time = 103
        XCTAssertEqual(title(.waiting, for: event), "Say Reply", "Title: the owned waiting state is presented")

        // Echo: the announcement's own wake phrase heard back keeps the Reply and starts nothing.
        XCTAssertTrue(model.commandFixtureFrame("Hello chat", capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + 2,
                                                replyRecognition: recognition("Hello chat", at: 102)))
        XCTAssertTrue(c.interceptsSpeech, "Echo: the Reply still owns speech")
        XCTAssertNotEqual(try c.status(event: event, instance: c.instance)["reason"] as? String, "start-voice-command")
        XCTAssertEqual(runs.values, [], "Echo: no ambient command or wake was admitted")

        // Body: Reply, then words that contain a complete command phrase. They are Reply content only.
        probe.time = 105
        XCTAssertTrue(model.commandFixtureFrame("Reply", capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + 2,
                                                replyRecognition: recognition("Reply", at: 104)))
        c.processed(through: 104.6)
        probe.time = 107
        // R11: the body also holds a complete saved phrase, delivered as a native genuine final
        // through the listener's real custom completion. It stays Reply content too.
        let body = "Reply pause music now fixture lamp"
        XCTAssertTrue(model.commandFixtureFrame(body, capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + 2,
                                                replyRecognition: recognition(body, at: 104),
                                                completedCustom: [.init(body)], nativeCustomGrouping: false))
        c.processed(through: 105.2)
        for _ in 0..<50 { await Task.yield() }
        XCTAssertTrue(c.interceptsSpeech, "Body: the Reply still owns speech")
        XCTAssertEqual(runs.values, [], "Body: “pause music” and the saved “fixture lamp” inside a Reply are never ambient commands")
        XCTAssertFalse(model.runningCustomScript, "Body: no saved script started")
        XCTAssertEqual(title(.composing, for: event), "Listening to your reply", "Title: the owned composing state is presented")
        let composed = probe.presentations.last { $0.event == event && $0.phase == .composing }
        XCTAssertTrue(composed?.replyText.lowercased().contains("pause music now") == true,
                      "Body: the composing draft holds the spoken body, got \(composed?.replyText ?? "nil")")

        // R11 (Astra r10p1 Reply release): close the synthetic attempt explicitly, as
        // NotificationReplyIntegrationTests does at lines 58–62, before any coordinator shutdown.
        // Cancel alone never acknowledges the media release (the coordinator tracks
        // releaseAcknowledged separately), so the inert hold's release is then acknowledged. The
        // production lease rules are unchanged; nothing here relays, submits or opens an origin.
        _ = try c.cancel(event: event, instance: c.instance, reason: "fixture")
        for _ in 0..<10 { await Task.yield() }
        XCTAssertEqual(probe.relays, 0, "Cancel: no Reply was relayed")
        XCTAssertEqual(probe.opens, 0, "Cancel: no origin was opened")
        let released = try await c.mediaReleased(event: event, instance: c.instance, released: true)
        for _ in 0..<10 { await Task.yield() }
        let delivery = released["delivery"] as? [String: Any]
        XCTAssertEqual(released["releaseAcknowledged"] as? Bool, true, "Release: the inert media release is acknowledged")
        XCTAssertEqual(released["phase"] as? String, NotificationReplyCore.Phase.cancelled.rawValue,
                       "Release: the attempt ends cancelled, needing nothing further from the user")
        XCTAssertEqual(delivery?["state"] as? String, "not-submitted", "Release: no submission was attempted")
        XCTAssertEqual(delivery?["sendClaimed"] as? Bool, false, "Release: no send was claimed")
        XCTAssertFalse(c.hasOpenAttempt, "The Reply attempt is closed before the coordinator shuts down")
        XCTAssertFalse(c.interceptsSpeech, "Speech is free once the attempt is closed")
        XCTAssertTrue(row.replyVideo.acquired.isSubset(of: row.replyVideo.released), "Every inert video hold taken is released before shutdown")
        XCTAssertEqual(probe.relays, 0, "Release: no Reply was relayed")
        XCTAssertEqual(probe.opens, 0, "Release: no origin was opened")
        XCTAssertEqual(runs.values, [], "Release: no ambient command was admitted")

        // Prove nothing left the fixture. This method's own recording receiver replaced GateModel's
        // synthetic one, so GateModel counts no teardown dismissal; the probe sees exactly the
        // coordinator's one closing nil per shutdown call.
        var problems = boundaryProblems(row, runs: runs)
        let dismissedBeforeTeardown = probe.dismissals
        let teardown = await teardownProblems(row, runs: runs, dismissalsPerTeardown: 0)
        problems += teardown.problems
        XCTAssertEqual(probe.dismissals - dismissedBeforeTeardown, 2, "One closing dismissal per teardown shutdown")
        XCTAssertFalse(c.hasOpenAttempt, "The Reply attempt stays closed after teardown")
        XCTAssertFalse(c.interceptsSpeech, "Speech stays free after teardown")
        XCTAssertEqual(probe.relays, 0, "No Reply was relayed")
        XCTAssertEqual(probe.opens, 0, "No origin was opened")
        XCTAssertTrue(row.replyVideo.acquired.isSubset(of: row.replyVideo.released), "Every inert video hold taken is released by teardown")
        for problem in problems { XCTFail("reply-ownership: " + problem) }
        // Proof that this method ran to the end with no failure: its own receipt, measured counters only.
        if (testRun?.totalFailureCount ?? 1) == 0 {
            var counters = measure(row)
            counters.teardownResidue = teardown.residue
            var receipt = counters.receiptFields
            receipt["executed"] = 1; receipt["armedAtConstruction"] = row.boundary.armedAtConstruction ? 1 : 0
            receipt["admitted"] = runs.values.count; receipt["relays"] = probe.relays; receipt["opens"] = probe.opens
            // R12 (Astra r11 G1/F3 gate note): the two closing nils seen by this method's own receiver,
            // exported separately from GateModel's teardownDismissals (0 here) for the gate script.
            receipt["probeDismissals"] = probe.dismissals - dismissedBeforeTeardown
            try writeReceipt(receipt, to: profile.methodReceipt("reply"))
        }
    }

    // R12 G1 (Gemini 4 Neon; confirmed by GPT-6.2 Astra): the shared Voice audio task is created only
    // for a reservation that hands back a real transferable step. With the isolated sink owning every
    // first dispatch, none of these may launch a task, set busy or request the host's shortcut-setup
    // lookup: ordinary mixed audio in one frame, two back-to-back frames of the same turn (the second
    // adds a different audio action), a frame past its live deadline (expired admission) and a
    // busy occurrence without call proof. The sink records only real admissions, in spoken order. Synthetic
    // text only. UNRUN; not cleared for execution. — Claude Opus 5.5
    func testVoiceAudioBatchNeedsATransferableStepAtTheGateModelOwner() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let runs = Runs()
        let row = try makeRow("voice-audio-batch", profile: profile) { action, target, id in runs.record(action, target, id) }
        let model = row.model
        var problems = boundaryProblems(row, runs: runs)
        func settle() async { for _ in 0..<200 where row.engine.hasPendingWork { await Task.yield() } }
        func check(_ label: String, expected: [String]) {
            if runs.values != expected { problems.append("\(label): dispatch expected \(expected), got \(runs.values)") }
            if row.boundary.voiceAudioTaskLaunches != 0 { problems.append("\(label): a Voice audio task was launched") }
            if row.boundary.refusedShortcutLookups != 0 { problems.append("\(label): a shortcut-setup lookup was requested") }
        }
        // 1. Mixed audio and a later control in one frame (ORD-03's words), then unchanged republication.
        let mixed = "Mute chat next track", mixedSpans = Self.spans(mixed)
        // Combined Chat needs measured original speech time; the separate owner test covers
        // missing clocks and arrival-only fallbacks. — GPT-6.1 Sol
        XCTAssertTrue(model.commandFixtureFrame(mixed, reset: true, timings: mixedSpans,
            capturedAt: Diagnostics.now, inputAudioTime: mixedSpans.last?.end))
        XCTAssertTrue(model.commandFixtureFrame(mixed, timings: mixedSpans, finalized: true,
            capturedAt: Diagnostics.now, inputAudioTime: mixedSpans.last?.end))
        await settle()
        for _ in 0..<2 { XCTAssertTrue(model.commandFixtureFrame(mixed, timings: mixedSpans, finalized: true,
            capturedAt: Diagnostics.now, inputAudioTime: mixedSpans.last?.end)) }
        await settle()
        // OI-187: “Mute chat” is now the combined command's own receipt key.
        check("mixed", expected: ["muteChatPhrase", "nextTrackPhrase"])
        if model.busy { problems.append("mixed: busy was left set") }
        // 2. Two back-to-back frames of one turn: the second adds a different audio action.
        let first = "Mute chat", second = "Mute chat silence chat"
        XCTAssertTrue(model.commandFixtureFrame(first, reset: true, timings: Self.spans(first),
            capturedAt: Diagnostics.now, inputAudioTime: Self.spans(first).last?.end))
        XCTAssertTrue(model.commandFixtureFrame(second, timings: Self.spans(second),
            capturedAt: Diagnostics.now, inputAudioTime: Self.spans(second).last?.end))
        XCTAssertTrue(model.commandFixtureFrame(second, timings: Self.spans(second), finalized: true,
            capturedAt: Diagnostics.now, inputAudioTime: Self.spans(second).last?.end))
        await settle()
        check("same turn", expected: ["muteChatPhrase", "nextTrackPhrase", "muteChatPhrase", "silenceSpeakers"])
        if model.busy { problems.append("same turn: busy was left set") }
        // 3. Expired admission: the frame's live deadline has already passed.
        let expired = "Unmute chat"
        let now = Diagnostics.now
        XCTAssertTrue(model.commandFixtureFrame(expired, reset: true, timings: Self.spans(expired), finalized: true,
            capturedAt: now - 30, inputAudioTime: Self.spans(expired).last?.end, liveDeadline: now - 20))
        await settle()
        check("expired", expected: ["muteChatPhrase", "nextTrackPhrase", "muteChatPhrase", "silenceSpeakers"])
        if model.busy { problems.append("expired: busy was left set") }
        // 4. Busy without an identified call: consume the occurrence without starting anything.
        if !model.commandFixtureBusy(true) { problems.append("busy could not be held on the armed model") }
        let held = "Silence chat"
        XCTAssertTrue(model.commandFixtureFrame(held, reset: true, timings: Self.spans(held), finalized: true))
        await settle()
        check("busy", expected: ["muteChatPhrase", "nextTrackPhrase", "muteChatPhrase", "silenceSpeakers"])
        _ = model.commandFixtureBusy(false)
        let teardown = await teardownProblems(row, runs: runs)
        problems += teardown.problems
        for problem in problems { XCTFail("voice-audio-batch: " + problem) }
        if (testRun?.totalFailureCount ?? 1) == 0 {
            var counters = measure(row)
            counters.teardownResidue = teardown.residue
            var receipt = counters.receiptFields
            receipt["executed"] = 1; receipt["armedAtConstruction"] = row.boundary.armedAtConstruction ? 1 : 0
            receipt["admitted"] = runs.values.count
            try writeReceipt(receipt, to: profile.methodReceipt("voice-audio-batch"))
        }
    }

    // R10 (Astra r10 native-inventory finding): Show Chat's title argument is data. Real GateModel
    // input “Show chat pause music notes”: exactly one Show Chat reservation whose target is the
    // exact title “pause music notes” (no wildcard), and the complete Pause music phrase inside
    // the title is never an ambient command. The physical-input snapshot is the fixed synthetic
    // read, once. Existing CHATT-01 and ORD-I1 titles contain no command. UNRUN. — Claude Opus 5.5
    func testShowChatTitleArgumentStaysOwnedAtTheGateModelOwner() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        // Drain the private diagnostics writes after the last callbacks, before the scope closes.
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let runs = Runs()
        let row = try makeRow("show-chat-title", profile: profile) { action, target, id in runs.record(action, target, id) }
        let model = row.model
        var problems = boundaryProblems(row, runs: runs)
        let text = "Show chat pause music notes", spans = Self.spans(text)
        XCTAssertTrue(model.commandFixtureFrame(text, reset: true, timings: spans), "the first frame reached the listener")
        XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, finalized: true), "the final frame reached the listener")
        for _ in 0..<200 where row.engine.hasPendingWork { await Task.yield() }
        let settled = runs.values
        for _ in 0..<3 { XCTAssertTrue(model.commandFixtureFrame(text, timings: spans, finalized: true), "an unchanged frame reached the listener") }
        for _ in 0..<200 where row.engine.hasPendingWork { await Task.yield() }
        XCTAssertEqual(settled, [PhraseSlot.showChatPhrase.rawValue + ":pause music notes"],
                       "Only the exact Show Chat title is reserved; no ambient Pause music")
        XCTAssertEqual(runs.values, settled, "Unchanged frames replay nothing")
        XCTAssertFalse(runs.values.contains { $0.hasPrefix(PhraseSlot.pauseMusicPhrase.rawValue) }, "Pause music never escapes the title")
        XCTAssertEqual(row.ledger.reads, ["physicalInputCounters"], "One synthetic input snapshot, before the reservation")
        let teardown = await teardownProblems(row, runs: runs)
        problems += teardown.problems
        for problem in problems { XCTFail("show-chat-title: " + problem) }
        if (testRun?.totalFailureCount ?? 1) == 0 {
            var counters = measure(row)
            counters.teardownResidue = teardown.residue
            var receipt = counters.receiptFields
            receipt["executed"] = 1; receipt["armedAtConstruction"] = row.boundary.armedAtConstruction ? 1 : 0
            receipt["admitted"] = runs.values.count
            try writeReceipt(receipt, to: profile.methodReceipt("show-chat-title"))
        }
    }
    // Insert inside the maintained CommandRegressionIntegrationTests class. These cases exercise
    // real recognition → reservation → Voice owner → NativeVoice → private journal, never a
    // replacement outcome closure. Synthetic reads and keys only.
    // Test design by parent-verified GPT-6.1 Sol.
    @MainActor private final class ChatOwnerProbe {
        let call: String
        var actualCall: String
        let direct: Bool
        var nativePresence: VoicePeerReceipt.Status = .active
        var input: [UInt32] = [11, 22, 33, 44]
        var time = Diagnostics.now
        var microphone: Bool?, speakers: Bool?
        var posts: [VoiceCallAudioChannel] = []
        var reads = 0, rechecks = 0, inputReads = 0, waits = 0
        var pendingBeforePosts: [[String: Bool]] = []
        var journalFile: URL?
        var activeRoot: (() -> UUID?)?
        var finished = false
        var noEffectAfterGuard = false, missingReceiptAfterEffect = false
        // Mixed spoken-audio witness (8 December 2026 review fix): when true, the same owner also
        // takes the raw speaker-only toggle, recorded in one ordered event list with the mic keys.
        // — Claude Opus 5.5
        var mixed = false
        var rawSpeakerPosts: [String] = []
        var events: [String] = []
        var readStarted: XCTestExpectation?
        var holdFirstRead = false
        // Review r3 (F2/F3) raw speaker witnesses. The preparation hook runs after setAudio starts and
        // before the sender's final permission check, where the live sender prepares bindings and
        // events. It can hold there, run an owner change, or throw a definite pre-guard failure.
        // rawPostFailureAfterGuard throws after the fake key, an uncertain delivery. allowsInertEnd
        // enables an End port that only reports "no call"; it never ends anything. — Claude Opus 5.5
        var holdRawPreparation = false
        var rawPreparationStarted: XCTestExpectation?
        var onRawPreparation: (() -> Void)?
        var rawPreparationFailure: Error?
        var rawPostFailureAfterGuard: Error?
        var allowsInertEnd = false
        var endRequests = 0
        // Runs at each desktop-session check. setChatAudio makes its first one before its
        // permission check and its own time limit, so a change here lands after the previous
        // step finished and before the next step decides anything. — Claude Opus 5.5
        var onSession: (() -> Void)?
        private var rawHeld: CheckedContinuation<Void, Never>?
        private var held: CheckedContinuation<VoiceCallAudioReading, Never>?
        private var closed = false
        var beforeRead: (() -> Void)?
        var started = Int64((Date().timeIntervalSince1970 - 300) * 1000)
        init(microphone: Bool? = false, speakers: Bool? = false, direct: Bool = false) {
            self.microphone = microphone; self.speakers = speakers; self.direct = direct
            call = direct ? "\(UUID()):\(UUID())".lowercased() : "fixture-thread:fixture-call"
            actualCall = call
        }
        func sample() -> VoiceCallAudioReading {
            .init(call: actualCall, pid: 44_001, launch: Date(timeIntervalSince1970: 123),
                  startedAtMilliseconds: started, microphoneMuted: microphone, speakersMuted: speakers,
                  microphoneControl: microphone == nil ? nil : AnyHashable("fixture-microphone"),
                  speakerControl: speakers == nil ? nil : AnyHashable("fixture-speakers"),
                  surfaceControl: AnyHashable("fixture-floating-surface"), endControl: AnyHashable("fixture-end"))
        }
        func releaseRead() {
            let value = held; held = nil; value?.resume(returning: sample())
        }
        func releaseRawPreparation() { let value = rawHeld; rawHeld = nil; value?.resume() }
        func prepareRaw() async throws {
            if holdRawPreparation && !closed {
                await withCheckedContinuation { rawHeld = $0; rawPreparationStarted?.fulfill() }
            }
            onRawPreparation?()
            if let rawPreparationFailure { throw rawPreparationFailure }
        }
        func close() {
            closed = true; releaseRead(); releaseRawPreparation()
            beforeRead = nil; activeRoot = nil; onRawPreparation = nil; onSession = nil
        }
        var pendingContinuations: Int { (held == nil ? 0 : 1) + (rawHeld == nil ? 0 : 1) }
        func entries() throws -> [SpokenCommandJournal.Entry] {
            let file = try XCTUnwrap(journalFile)
            return try JSONDecoder().decode([SpokenCommandJournal.Entry].self, from: Data(contentsOf: file))
        }
        var ports: CommandFixtureChatAudioPorts {
            .init(read: { [self] budget in
                precondition(!direct, "Direct spoken audio must not read Voice controls")
                precondition(budget > 0 && budget <= 2, "Only the native reader ceiling within the operation deadline")
                reads += 1; beforeRead?()
                if holdFirstRead && reads == 1 && !closed {
                    return await withCheckedContinuation { held = $0; readStarted?.fulfill() }
                }
                return sample()
            }, recheck: { [self] budget in
                precondition(!direct, "Direct spoken audio must not read Voice controls again")
                precondition(budget > 0 && budget <= 2)
                rechecks += 1; return sample()
            }, post: { [self] command, pid, beforePost in
                precondition(pid == 44_001, "No host target is supplied")
                let channel: VoiceCallAudioChannel
                if command == VoiceCallAudioChannel.microphone.command { channel = .microphone }
                else if command == VoiceCallAudioChannel.speakers.command { channel = .speakers }
                else { preconditionFailure("Unexpected shortcut in a combined Chat fixture") }
                if direct {
                    try await prepareRaw()
                    try beforePost()
                    posts.append(channel); events.append(channel.rawValue + "-key")
                    return
                }
                try beforePost()
                // Observe the real durable record BEFORE this possible fake key. A failed or
                // omitted record cannot be hidden by an in-memory fixture persistence stand-in.
                let root = try XCTUnwrap(activeRoot?())
                let owner = try XCTUnwrap(try entries().first { $0.id == root && $0.session == call })
                // Chat and, since 8 December 2026, directional spoken mic receipts own possible keys.
                precondition(VoiceAudioPhrase(rawValue: owner.action)?.direction?.channels.contains(channel) == true)
                let pending = owner.pendingChatAudio ?? [:]
                precondition(pending[channel.rawValue] != nil, "Journal must save uncertainty before the possible key")
                pendingBeforePosts.append(pending); posts.append(channel); events.append(channel.rawValue + "-key")
                if !noEffectAfterGuard {
                    if channel == .microphone { microphone = !(microphone ?? false) }
                    else { speakers = !(speakers ?? false) }
                }
                if noEffectAfterGuard || missingReceiptAfterEffect { throw Denied(name: "fixture-possible-key-without-receipt") }
            }, input: { [self] in inputReads += 1; return input },
            clock: { [self] in time }, wait: { [self] duration in
                if closed { throw CancellationError() }
                precondition(duration >= 0 && duration.isFinite)
                waits += 1; time += duration // A fake clock; no sleep or host timer.
            }, session: { [self] in onSession?(); return .interactive }, forbidden: { name in
                preconditionFailure("A Chat owner fixture reached a forbidden port: \(name)")
            }, rawSpeakers: mixed ? { [self] command in
                rawSpeakerPosts.append(command); events.append("speaker-raw")
                if let rawPostFailureAfterGuard { throw rawPostFailureAfterGuard }
            } : nil, rawSpeakerPreparation: mixed ? { [self] in try await prepareRaw() } : nil,
            inertEnd: allowsInertEnd ? { [self] in endRequests += 1 } : nil,
            savedCall: direct ? { [self] in
                return .init(status: nativePresence,
                    call: nativePresence == .active ? VoicePeerCall(token: actualCall + ":44001") : nil,
                    startedAtMilliseconds: nativePresence == .active ? started : nil)
            } : nil)
        }
    }

    @MainActor private final class ChatOwnerSpeech {
        private var text = "", spans: Spans = []
        private var audio = 1.0, first = true
        func say(_ words: String, row: Row, expired: Bool = false, gap: Double = 0.05,
                 nativePoint: Bool = false, measured: Bool = true, hostClock: Bool = true, enabled: Bool = true,
                 capturedAt: Double? = nil) {
            if !text.isEmpty { text += " " }
            text += words
            for word in PhraseMatcher.words(words) {
                spans.append((word, audio, audio + (nativePoint ? 0 : 0.1))); audio += 0.1 + gap
            }
            let now = Diagnostics.now
            XCTAssertTrue(row.model.commandFixtureFrame(text, reset: first, enabled: enabled, timings: measured ? spans : nil, finalized: true,
                capturedAt: hostClock ? (expired ? now - 30 : capturedAt ?? now) : nil, inputAudioTime: hostClock ? spans.last?.end : nil,
                liveDeadline: expired ? now - 20 : now + 600))
            first = false
        }
        func republish(_ row: Row) {
            XCTAssertTrue(row.model.commandFixtureFrame(text, timings: spans, finalized: true,
                capturedAt: Diagnostics.now, inputAudioTime: spans.last?.end, liveDeadline: Diagnostics.now + 600))
        }
    }

    private func drainChatOwner(_ row: Row) async {
        // Yield-only bounded drain of the injected tasks. No wall delay, host polling, app launch
        // or continuation left open; a failure remains a test failure rather than a fallback.
        for _ in 0..<2_000 where row.model.busy || row.engine.hasPendingWork { await Task.yield() }
        XCTAssertFalse(row.model.busy)
        XCTAssertFalse(row.engine.hasPendingWork)
    }
    private func chatOwnerRows(_ row: Row, file: URL? = nil) throws -> [SpokenCommandJournal.Entry] {
        let path = file ?? row.directory.appendingPathComponent("CommandReceipts/recent.json")
        guard FileManager.default.fileExists(atPath: path.path) else { return [] }
        return try JSONDecoder().decode([SpokenCommandJournal.Entry].self, from: Data(contentsOf: path))
    }
    private func assertChatStart(_ root: UUID, action: VoiceAudioPhrase, row: Row, count: Int = 1, sound: Bool = true) {
        let starts = row.boundary.lifecycle.filter { $0.root == root && $0.event == "start" }
        let cues = row.boundary.startCues.filter { $0.root == root }
        XCTAssertEqual(starts.count, count)
        XCTAssertEqual(starts.map(\.action), Array(repeating: action.rawValue, count: count))
        XCTAssertEqual(cues.count, count)
        XCTAssertEqual(cues.compactMap(\.cue), Array(repeating: action.slots[0].cue.rawValue, count: count))
        XCTAssertFalse(row.boundary.lifecycle.contains { $0.root == root && $0.event == "sink" })
        XCTAssertEqual(row.ledger.cues.filter { $0 == action.slots[0].cue.rawValue }.count, sound ? count : 0)
    }
    private func finishChatOwner(_ row: Row, probe: ChatOwnerProbe, runs: Runs, tasks: Int,
                                 allowedObservers: Set<String> = [], shortcutLookups: Int? = nil) async {
        probe.close()
        await drainChatOwner(row)
        XCTAssertEqual(probe.pendingContinuations, 0)
        let teardown = await teardownProblems(row, runs: runs, allowedObservers: allowedObservers,
            expectedVoiceTasks: tasks, expectedShortcutLookups: shortcutLookups ?? tasks)
        XCTAssertEqual(teardown.residue, 0)
        XCTAssertTrue(teardown.problems.isEmpty, teardown.problems.joined(separator: "\n"))
        probe.finished = true
    }
    private func makeChatOwner(_ id: String, profile: CommandFixtureProfile, probe: ChatOwnerProbe,
                               sound: Bool = true, preparePreferences: () -> Void = {}, journal: URL? = nil,
                               docked: Bool = false, sink: Runs) throws -> Row {
        let row = try makeRow(id, profile: profile, execution: .chatAudioOwner(ports: probe.ports),
            soundEffects: sound, preparePreferences: preparePreferences, journalDirectory: journal, trapsOnDenial: true,
            constructionProbe: { dependencies, _ in
                XCTAssertNil(GateModel.commandFixture(dependencies, construction: nil), "No token constructs nothing")
            }, docked: docked, sink: sink.record)
        probe.journalFile = (journal ?? row.directory.appendingPathComponent("CommandReceipts", isDirectory: true))
            .appendingPathComponent("recent.json")
        probe.activeRoot = { row.boundary.chatAudioInvocations.last?.root }
        row.engine.clock = { probe.time }
        row.model.commandFixtureVoicePresence(.active, session: probe.call)
        // A thrown XCTUnwrap must also release a deliberately held fake read. This block never
        // sends End or any host operation; the maintained fixture teardown closes local tasks.
        addTeardownBlock { @MainActor in
            guard !probe.finished else { return }
            probe.close()
            _ = await row.model.commandFixtureTeardown()
        }
        return row
    }

    func testChatOwnerDefaultsStaySunkAndRawChannelsCannotEscapeCapability() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let sinkRuns = Runs(), sinkRow = try makeRow("chat-owner-default-sink", profile: profile, soundEffects: true, sink: sinkRuns.record)
        let sinkSpeech = ChatOwnerSpeech()
        sinkRow.model.commandFixtureVoicePresence(.active, session: "fixture-thread:fixture-call")
        sinkSpeech.say("Mute Chat", row: sinkRow)
        await drainChatOwner(sinkRow)
        sinkSpeech.say("Mute mic", row: sinkRow)
        await drainChatOwner(sinkRow)
        // The registry sink owns both directional phrases and freezes no intent for either.
        XCTAssertEqual(sinkRuns.values, [VoiceAudioPhrase.muteChat.rawValue, VoiceAudioPhrase.muteMicrophone.rawValue])
        XCTAssertTrue(sinkRow.boundary.chatAudioInvocations.isEmpty)
        XCTAssertEqual(sinkRow.boundary.voiceAudioTaskLaunches, 0)
        let old = await teardownProblems(sinkRow, runs: sinkRuns)
        XCTAssertTrue(old.problems.isEmpty, old.problems.joined(separator: "\n"))

        let runs = Runs(), probe = ChatOwnerProbe()
        let row = try makeChatOwner("chat-owner-raw-sink", profile: profile, probe: probe, sink: runs)
        let speech = ChatOwnerSpeech()
        // Directional spoken mic (8 December 2026) belongs to this reading owner; the raw speaker
        // toggle still cannot escape into it and stays with the sink. — Claude Opus 5.5
        // Drain between phrases: a later frame that arrives while the read-first mic task is still
        // running is consumed by the ordinary busy rule (superseded), which is the documented R2
        // availability trade-off, not the capability boundary this test checks. — Claude Opus 5.5
        speech.say("Mute mic", row: row)
        await drainChatOwner(row)
        speech.say("Silence Voice", row: row)
        await drainChatOwner(row)
        XCTAssertEqual(runs.values, [VoiceAudioPhrase.silenceSpeakers.rawValue])
        XCTAssertEqual(row.boundary.chatAudioInvocations.map(\.action), [VoiceAudioPhrase.muteMicrophone.rawValue])
        XCTAssertEqual(row.boundary.chatAudioInvocations.first?.intent.channels, [.microphone])
        XCTAssertEqual(probe.posts, [.microphone])
        XCTAssertTrue(CommandFixtureExecution.chatAudioOwner(ports: probe.ports).ownsVoiceAudio(VoiceAudioPhrase.unmuteMicrophone.rawValue))
        XCTAssertFalse(CommandFixtureExecution.chatAudioOwner(ports: probe.ports).ownsVoiceAudio(VoiceAudioPhrase.unsilenceSpeakers.rawValue))
        await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
    }

    func testChatOwnerBothDirectionsReadBeforePostingAndFinishOnce() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        for target in [true, false] {
            for mic in [true, false] { for speakers in [true, false] {
                let id = "chat-owner-states-\(target)-\(mic)-\(speakers)"
                let runs = Runs(), probe = ChatOwnerProbe(microphone: mic, speakers: speakers)
                let row = try makeChatOwner(id, profile: profile, probe: probe, sink: runs)
                let speech = ChatOwnerSpeech(), action: VoiceAudioPhrase = target ? .muteChat : .unmuteChat
                probe.beforeRead = {
                    XCTAssertEqual(row.boundary.chatAudioInvocations.count, 1)
                    XCTAssertEqual(row.boundary.startCues.count, 1, "Start and cue precede actual discovery/readback")
                }
                speech.say(target ? "Mute Chat" : "Unmute Chat", row: row)
                await drainChatOwner(row)
                let entry = try XCTUnwrap(try chatOwnerRows(row).first)
                XCTAssertEqual(entry.action, action.rawValue); XCTAssertEqual(entry.session, probe.call)
                XCTAssertEqual(entry.phase, .confirmed); XCTAssertTrue(entry.pendingChatAudio?.isEmpty ?? true)
                let invocation = try XCTUnwrap(row.boundary.chatAudioInvocations.first)
                XCTAssertEqual(invocation.root, entry.id); XCTAssertEqual(invocation.action, action.rawValue)
                XCTAssertEqual(invocation.intent.admittedAt.timeIntervalSince1970, entry.at, accuracy: 0.000_001)
                XCTAssertEqual(invocation.intent.call, probe.call); XCTAssertEqual(invocation.intent.input, [11, 22, 33, 44])
                let order: [VoiceCallAudioChannel] = target ? [.microphone, .speakers] : [.speakers, .microphone]
                let expected = order.filter { $0 == .microphone ? mic != target : speakers != target }
                XCTAssertEqual(probe.posts, expected); XCTAssertEqual(probe.rechecks, expected.count)
                XCTAssertEqual(probe.pendingBeforePosts.count, expected.count)
                XCTAssertGreaterThanOrEqual(probe.reads, expected.count + 2)
                XCTAssertEqual(row.boundary.chatAudioOutcomes.last?.outcome.phase, .confirmed)
                assertChatStart(entry.id, action: action, row: row)
                let starts = row.boundary.startCues.count, posts = probe.posts
                for _ in 0..<3 { speech.republish(row) }
                await drainChatOwner(row)
                XCTAssertEqual(probe.posts, posts); XCTAssertEqual(row.boundary.startCues.count, starts)
                XCTAssertEqual(row.boundary.chatAudioInvocations.count, 1)
                XCTAssertEqual(try chatOwnerRows(row).count, 1, "Same measured occurrence cannot replay")
                XCTAssertTrue(runs.values.isEmpty)
                await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
            }}
        }
    }

    func testChatOwnerFreezesCallInputAndSpokenTimeBeforeAsyncWork() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        for changedCall in [true, false] {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeChatOwner("chat-owner-frozen-\(changedCall)", profile: profile, probe: probe, sink: runs)
            let speech = ChatOwnerSpeech(); probe.holdFirstRead = true
            let read = expectation(description: "The fake combined reader is held")
            probe.readStarted = read
            speech.say("Mute Chat", row: row)
            await fulfillment(of: [read], timeout: 3)
            let entry = try XCTUnwrap(try chatOwnerRows(row).first)
            XCTAssertEqual(entry.phase, .attempted)
            if changedCall {
                row.model.commandFixtureVoicePresence(.active, session: "fixture-thread:new-call")
                probe.actualCall = "fixture-thread:new-call"
            } else { probe.input[1] += 1 }
            probe.releaseRead(); await drainChatOwner(row)
            let invocation = try XCTUnwrap(row.boundary.chatAudioInvocations.first)
            XCTAssertEqual(invocation.intent.call, probe.call)
            XCTAssertEqual(invocation.intent.input, [11, 22, 33, 44])
            XCTAssertEqual(invocation.intent.admittedAt.timeIntervalSince1970, entry.at, accuracy: 0.000_001)
            XCTAssertTrue(probe.posts.isEmpty)
            XCTAssertEqual(row.boundary.chatAudioOutcomes.last?.outcome.reason, changedCall ? .callChanged : .input)
            XCTAssertEqual(try chatOwnerRows(row).first?.phase, .failedBeforeDispatch)
            assertChatStart(entry.id, action: .muteChat, row: row)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
    }

    func testChatOwnerDurableUncertaintySurvivesReconstructionAndBlocksOpposite() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let firstRuns = Runs(), first = ChatOwnerProbe()
        first.noEffectAfterGuard = true
        let firstRow = try makeChatOwner("chat-owner-pending-original", profile: profile, probe: first, sink: firstRuns)
        ChatOwnerSpeech().say("Mute Chat", row: firstRow)
        await drainChatOwner(firstRow)
        let old = try XCTUnwrap(try first.entries().first)
        XCTAssertEqual(first.posts, [.microphone, .speakers])
        XCTAssertEqual(old.phase, .unknown)
        XCTAssertEqual(old.pendingChatAudio, ["microphone": true, "speakers": true])
        let directory = try XCTUnwrap(first.journalFile).deletingLastPathComponent()
        await finishChatOwner(firstRow, probe: first, runs: firstRuns, tasks: 1)
        let secondRuns = Runs(), second = ChatOwnerProbe()
        let secondRow = try makeChatOwner("chat-owner-pending-reload", profile: profile, probe: second,
            journal: directory, sink: secondRuns)
        ChatOwnerSpeech().say("Unmute Chat", row: secondRow)
        await drainChatOwner(secondRow)
        XCTAssertTrue(second.posts.isEmpty, "Observed false matches new direction but must not invert either unresolved prior toggle")
        XCTAssertEqual(secondRow.boundary.chatAudioOutcomes.last?.outcome.phase, .unconfirmed)
        let persisted = try second.entries()
        XCTAssertEqual(persisted.first { $0.id == old.id }?.pendingChatAudio, old.pendingChatAudio)
        XCTAssertEqual(persisted.last?.action, VoiceAudioPhrase.unmuteChat.rawValue)
        XCTAssertEqual(persisted.last?.phase, .unknown)
        await finishChatOwner(secondRow, probe: second, runs: secondRuns, tasks: 1)
    }

    func testChatOwnerPossiblePostWithMissingReceiptResolvesOnlyFromReadback() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let runs = Runs(), probe = ChatOwnerProbe()
        probe.missingReceiptAfterEffect = true
        let row = try makeChatOwner("chat-owner-missing-receipt-readback", profile: profile, probe: probe, sink: runs)
        let speech = ChatOwnerSpeech(); speech.say("Mute Chat", row: row)
        await drainChatOwner(row)
        XCTAssertEqual(probe.posts, [.microphone, .speakers])
        XCTAssertEqual(try probe.entries().first?.phase, .confirmed)
        XCTAssertTrue(try probe.entries().first?.pendingChatAudio?.isEmpty ?? true)
        speech.republish(row); await drainChatOwner(row)
        XCTAssertEqual(probe.posts, [.microphone, .speakers], "Missing sender acknowledgement is never retry permission")
        let entry = try XCTUnwrap(try probe.entries().first)
        assertChatStart(entry.id, action: .muteChat, row: row)
        await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
    }

    func testChatOwnerBusyExpiredDisabledAndWordTimingCannotStart() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        for reason in ["busy-no-call", "expired", "disabled", "disabled-listening", "required-gap-over-two", "arrival-only", "missing-host-clock"] {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeChatOwner("chat-owner-denied-" + reason, profile: profile, probe: probe,
                preparePreferences: {
                    if reason == "disabled" { CommandAvailability(disabledIDs: [PhraseSlot.muteChatPhrase.rawValue]).save() }
                }, sink: runs)
            if reason == "busy-no-call" {
                row.model.commandFixtureVoicePresence(.unknown, session: nil)
                XCTAssertTrue(row.model.commandFixtureBusy(true))
            }
            ChatOwnerSpeech().say("Mute Chat", row: row, expired: reason == "expired",
                gap: reason == "required-gap-over-two" ? 2.01 : 0.05,
                measured: reason != "arrival-only", hostClock: reason != "missing-host-clock", enabled: reason != "disabled-listening")
            if reason == "busy-no-call" { XCTAssertTrue(row.model.commandFixtureBusy(false)) }
            await drainChatOwner(row)
            XCTAssertEqual(probe.reads, 0); XCTAssertEqual(probe.inputReads, 0); XCTAssertTrue(probe.posts.isEmpty)
            XCTAssertTrue(row.boundary.chatAudioInvocations.isEmpty)
            XCTAssertTrue(row.boundary.startCues.isEmpty); XCTAssertTrue(row.ledger.cues.isEmpty)
            XCTAssertFalse(try chatOwnerRows(row).contains { $0.phase == .confirmed || $0.phase == .submitted })
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 0)
        }
        for gap in [1.0, 1.5, 2.0] {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeChatOwner("chat-owner-gap-\(gap)", profile: profile, probe: probe, sink: runs)
            ChatOwnerSpeech().say("Mute Chat", row: row, gap: gap)
            await drainChatOwner(row)
            XCTAssertEqual(probe.posts, [.microphone, .speakers])
            XCTAssertEqual(try chatOwnerRows(row).first?.phase, .confirmed)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
    }

    func testChatOwnerNativeSDKPointsAndNewerThanSpeechCall() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        for (tooNew, deliveryAge) in [(false, 0.0), (true, 1.0), (true, 2.0)] {
            let runs = Runs(), probe = ChatOwnerProbe()
            // Freeze the paired host/wall sample before filesystem-backed owner construction.
            // Slow setup must not turn a newer-call refusal into an older-call success. The
            // delivery ages exercise that boundary without sleeping or changing production clocks.
            let capturedAt = probe.time - deliveryAge
            let spokenWall = Date().timeIntervalSince1970 - deliveryAge
            if tooNew { probe.started = Int64((spokenWall + 0.5) * 1000) }
            let row = try makeChatOwner("chat-owner-sdk-points-\(tooNew)-\(deliveryAge)", profile: profile, probe: probe, sink: runs)
            // Supplying actual backend timings sets SpeechListener.hasAlignedNativeWordTimes;
            // the same zero-span arrival estimates with native:nil are the separate negative.
            ChatOwnerSpeech().say("Mute Chat", row: row, nativePoint: true, capturedAt: capturedAt)
            await drainChatOwner(row)
            let entry = try XCTUnwrap(try chatOwnerRows(row).first)
            let invocation = try XCTUnwrap(row.boundary.chatAudioInvocations.first)
            XCTAssertEqual(invocation.intent.admittedAt.timeIntervalSince1970, entry.at, accuracy: 0.000_001)
            if tooNew { XCTAssertGreaterThan(Double(probe.started), entry.at * 1000, "This fixture must actually describe a call newer than speech") }
            else { XCTAssertLessThanOrEqual(Double(probe.started), entry.at * 1000) }
            XCTAssertEqual(probe.posts, tooNew ? [] : [.microphone, .speakers])
            XCTAssertEqual(entry.phase, tooNew ? .failedBeforeDispatch : .confirmed)
            XCTAssertEqual(row.boundary.chatAudioOutcomes.last?.outcome.reason, tooNew ? .tooNew : nil)
            // Both outcomes now have a visible mark. The two established probes above
            // still require the real effect and the newer-call refusal. — GPT-6.3 Astra
            let marks = row.model.commandOutcomeHighlights
            XCTAssertEqual(marks.count, 1)
            let presented = PhraseHighlights.Cache().runs(in: row.model.transcript, patterns: row.model.phrasePatterns,
                accepted: marks, commandPrefix: row.model.transcriptCommandPrefix)
            XCTAssertEqual(presented.compactMap(\.outcome), [tooNew ? .skipped : .confirmed])
            if tooNew {
                XCTAssertTrue(row.model.lastCommandMessage?.contains("the Voice call started after you spoke") == true)
            }
            assertChatStart(entry.id, action: .muteChat, row: row)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
    }

    func testChatOwnerRepeatUsesFrozenIntentAndOneStartEvenWhenSoundOff() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let runs = Runs(), probe = ChatOwnerProbe()
        let row = try makeChatOwner("chat-owner-repeat-off", profile: profile, probe: probe, sound: false, sink: runs)
        let speech = ChatOwnerSpeech(); speech.say("Mute Chat three", row: row)
        await drainChatOwner(row)
        let entry = try XCTUnwrap(try chatOwnerRows(row).first)
        XCTAssertEqual(entry.phase, .confirmed)
        XCTAssertEqual(entry.requestedCount, 3); XCTAssertEqual(entry.completedCount, 3)
        XCTAssertEqual(row.boundary.chatAudioInvocations.count, 3)
        XCTAssertTrue(row.boundary.chatAudioInvocations.allSatisfy { $0.root == entry.id && $0.intent == row.boundary.chatAudioInvocations.first?.intent })
        XCTAssertEqual(probe.posts, [.microphone, .speakers], "Two no-op repeats cannot toggle already muted controls")
        assertChatStart(entry.id, action: .muteChat, row: row, sound: false)
        for _ in 0..<3 { speech.republish(row) }
        await drainChatOwner(row)
        XCTAssertEqual(row.boundary.chatAudioInvocations.count, 3)
        XCTAssertEqual(try chatOwnerRows(row).count, 1)
        await finishChatOwner(row, probe: probe, runs: runs, tasks: 3)
    }

    func testChatOwnerTwoDistinctOccurrencesEachStartAndCue() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let runs = Runs(), probe = ChatOwnerProbe()
        let row = try makeChatOwner("chat-owner-distinct-occurrences", profile: profile, probe: probe, sink: runs)
        let speech = ChatOwnerSpeech(); speech.say("Mute Chat", row: row)
        await drainChatOwner(row)
        speech.say("Mute Chat", row: row)
        await drainChatOwner(row)
        let entries = try chatOwnerRows(row)
        XCTAssertEqual(entries.count, 2); XCTAssertEqual(Set(entries.map(\.id)).count, 2)
        XCTAssertTrue(entries.allSatisfy { $0.phase == .confirmed })
        XCTAssertEqual(row.boundary.chatAudioInvocations.count, 2)
        XCTAssertEqual(probe.posts, [.microphone, .speakers])
        for entry in entries {
            XCTAssertEqual(row.boundary.lifecycle.filter { $0.root == entry.id && $0.event == "start" }.count, 1)
            XCTAssertEqual(row.boundary.startCues.filter { $0.root == entry.id }.count, 1)
        }
        XCTAssertEqual(row.ledger.cues.filter { $0 == PhraseSlot.muteChatPhrase.cue.rawValue }.count, 2)
        await finishChatOwner(row, probe: probe, runs: runs, tasks: 2)
    }

    // Directional spoken “Mute mic” / “Unmute mic” (8 December 2026; Fable audit section 4, native
    // rows 11-17). Installed 1245 posted one raw toggle per request (seven at 00:06 on 8 December),
    // so a repeated “Mute mic” could unmute. Each configured spelling now freezes a mic-only intent
    // and reaches the real NativeVoice reading owner with synthetic reads and keys. The ports trap
    // End, AX unmute, activation, launch and the unguarded raw sender, so H Chat's own capture,
    // the call and the physical input are untouched. — Claude Opus 5.5
    func testSpokenMicSetsOnlyTheMicrophoneForEveryConfiguredSpelling() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        var checked = 0
        for target in [true, false] {
            let action: VoiceAudioPhrase = target ? .muteMicrophone : .unmuteMicrophone
            let slot = action.slots[0]
            let formRuns = Runs(), formProbe = ChatOwnerProbe()
            let formRow = try makeChatOwner("spoken-mic-forms-\(target)", profile: profile, probe: formProbe, sink: formRuns)
            var seen = Set<String>()
            let forms = formRow.model.phraseConfiguration.phrases(for: slot).flatMap { phrase in
                [phrase] + (formRow.model.phraseDictionaries[slot.spellingKey(for: phrase)] ?? slot.stockSpellings(for: phrase))
            }.filter { seen.insert(PhraseList.key($0)).inserted }
            await finishChatOwner(formRow, probe: formProbe, runs: formRuns, tasks: 0)
            XCTAssertGreaterThanOrEqual(forms.count, target ? 4 : 1)
            for (index, text) in forms.enumerated() {
                // The speakers start in the OPPOSITE state too: Chat would key them, mic must not.
                let runs = Runs(), probe = ChatOwnerProbe(microphone: !target, speakers: !target)
                let row = try makeChatOwner("spoken-mic-\(target)-\(index)", profile: profile, probe: probe, sink: runs)
                let speech = ChatOwnerSpeech()
                speech.say(text, row: row)
                await drainChatOwner(row)
                let entry = try XCTUnwrap(try chatOwnerRows(row).first, text)
                XCTAssertEqual(entry.action, action.rawValue, text); XCTAssertEqual(entry.phase, .confirmed, text)
                XCTAssertTrue(entry.pendingChatAudio?.isEmpty ?? true)
                let invocation = try XCTUnwrap(row.boundary.chatAudioInvocations.first)
                XCTAssertEqual(row.boundary.chatAudioInvocations.count, 1, text)
                XCTAssertEqual(invocation.intent.channels, [.microphone], text)
                XCTAssertEqual(invocation.intent.targetMuted, target, text)
                XCTAssertEqual(invocation.intent.call, probe.call); XCTAssertEqual(invocation.intent.input, [11, 22, 33, 44])
                XCTAssertEqual(probe.posts, [.microphone], text)
                XCTAssertEqual(probe.microphone, target); XCTAssertEqual(probe.speakers, !target, "Speakers stay exactly as they were")
                XCTAssertEqual(probe.input, [11, 22, 33, 44], "Physical input identity unchanged")
                let outcome = try XCTUnwrap(row.boundary.chatAudioOutcomes.last?.outcome)
                XCTAssertEqual(outcome.detail, "The microphone is now \(target ? "muted" : "on").")
                XCTAssertFalse((row.model.lastCommandMessage ?? "").contains("Sent"), "Never reported as merely Sent")
                XCTAssertEqual(row.boundary.spotifyMicrophoneReports, [target], "Spotify hears only the confirmed state")
                assertChatStart(entry.id, action: action, row: row)
                for _ in 0..<3 { speech.republish(row) }
                await drainChatOwner(row)
                XCTAssertEqual(probe.posts, [.microphone]); XCTAssertEqual(row.boundary.chatAudioInvocations.count, 1)
                XCTAssertEqual(try chatOwnerRows(row).count, 1, "The same occurrence cannot replay")
                XCTAssertTrue(runs.values.isEmpty)
                await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
                checked += 1
            }
        }
        XCTAssertGreaterThanOrEqual(checked, 5)
    }

    // Rows 13 and 17: a count is one root with at most one key, an in-transcript opposite pair runs in
    // spoken order, and the 00:06 incident's seven separate “Mute mic” requests send ONE key. An
    // unconfirmed or refused request never reaches the Spotify lease. — Claude Opus 5.5
    func testSpokenMicRepeatsPairsAndTheSevenRequestIncident() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        do {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeChatOwner("spoken-mic-count", profile: profile, probe: probe, sink: runs)
            ChatOwnerSpeech().say("Mute mic three", row: row)
            await drainChatOwner(row)
            let entry = try XCTUnwrap(try chatOwnerRows(row).first)
            XCTAssertEqual(entry.phase, .confirmed); XCTAssertEqual(entry.requestedCount, 3); XCTAssertEqual(entry.completedCount, 3)
            XCTAssertEqual(row.boundary.chatAudioInvocations.count, 3)
            XCTAssertTrue(row.boundary.chatAudioInvocations.allSatisfy { $0.root == entry.id && $0.intent.channels == [.microphone] })
            XCTAssertEqual(probe.posts, [.microphone], "Two no-op repeats cannot toggle a muted microphone back")
            assertChatStart(entry.id, action: .muteMicrophone, row: row)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 3)
        }
        do {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeChatOwner("spoken-mic-pair", profile: profile, probe: probe, sink: runs)
            ChatOwnerSpeech().say("Mute mic unmute mic", row: row)
            await drainChatOwner(row)
            XCTAssertEqual(row.boundary.chatAudioInvocations.map(\.action),
                           [VoiceAudioPhrase.muteMicrophone.rawValue, VoiceAudioPhrase.unmuteMicrophone.rawValue], "Spoken order")
            XCTAssertEqual(row.boundary.chatAudioInvocations.map(\.intent.targetMuted), [true, false])
            XCTAssertEqual(probe.posts, [.microphone, .microphone]); XCTAssertEqual(probe.microphone, false)
            XCTAssertEqual(try chatOwnerRows(row).map(\.phase), [.confirmed, .confirmed])
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
        do {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeChatOwner("spoken-mic-seven", profile: profile, probe: probe, sink: runs)
            let speech = ChatOwnerSpeech()
            for _ in 0..<7 {
                speech.say("Mute mic", row: row, gap: 0.6)
                await drainChatOwner(row)
            }
            let entries = try chatOwnerRows(row)
            XCTAssertEqual(entries.count, 7); XCTAssertTrue(entries.allSatisfy { $0.phase == .confirmed })
            XCTAssertEqual(row.boundary.chatAudioInvocations.count, 7)
            XCTAssertEqual(probe.posts, [.microphone], "Seven same-direction requests send exactly one key")
            XCTAssertEqual(probe.microphone, true)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 7)
        }
        do {
            // A possible key without its readback stays unconfirmed: no Spotify report, and the next
            // opposite request on that call sends nothing.
            let runs = Runs(), probe = ChatOwnerProbe()
            probe.noEffectAfterGuard = true
            let row = try makeChatOwner("spoken-mic-unconfirmed", profile: profile, probe: probe, sink: runs)
            let speech = ChatOwnerSpeech()
            speech.say("Mute mic", row: row)
            await drainChatOwner(row)
            XCTAssertEqual(try chatOwnerRows(row).first?.phase, .unknown)
            XCTAssertEqual(try chatOwnerRows(row).first?.pendingChatAudio, ["microphone": true])
            probe.noEffectAfterGuard = false
            speech.say("Unmute mic", row: row, gap: 0.6)
            await drainChatOwner(row)
            XCTAssertEqual(probe.posts, [.microphone], "An unresolved mic key blocks the opposite request")
            XCTAssertEqual(row.boundary.chatAudioOutcomes.last?.outcome.channels[.microphone], .earlierUnconfirmed)
            XCTAssertTrue(row.boundary.spotifyMicrophoneReports.isEmpty)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 2)
        }
    }

    // Rows 12, 14 and 15: prefix ambiguity, admission refusals and the two fixture owners.
    func testSpokenMicAdmissionPrefixesAndOwnerBoundaries() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let raw = CommandFixtureExecution.singleChannelOwner(post: { _ in XCTFail("No raw post") })
        XCTAssertFalse(raw.ownsVoiceAudio(VoiceAudioPhrase.muteMicrophone.rawValue))
        XCTAssertFalse(raw.ownsVoiceAudio(VoiceAudioPhrase.unmuteMicrophone.rawValue))
        XCTAssertTrue(raw.ownsVoiceAudio(VoiceAudioPhrase.silenceSpeakers.rawValue))
        XCTAssertEqual(VoiceAudioPhrase.allCases.filter { $0.direction == nil }, [.silenceSpeakers, .unsilenceSpeakers])
        // No call identity: refused with the existing wording before any read or key.
        do {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeChatOwner("spoken-mic-no-call", profile: profile, probe: probe, sink: runs)
            row.model.commandFixtureVoicePresence(.active, session: nil)
            ChatOwnerSpeech().say("Mute mic", row: row)
            await drainChatOwner(row)
            XCTAssertTrue(probe.posts.isEmpty); XCTAssertEqual(probe.reads, 0)
            XCTAssertEqual(row.boundary.chatAudioOutcomes.last?.outcome.reason, .noCall)
            XCTAssertEqual(row.boundary.chatAudioOutcomes.last?.outcome.detail, "Couldn’t identify the current Voice call.")
            XCTAssertEqual(try chatOwnerRows(row).first?.phase, .failedBeforeDispatch)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
        // Missing speech time or missing call proof during busy leaves no command to replay.
        for reason in ["arrival-only", "missing-host-clock", "busy-no-call"] {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeChatOwner("spoken-mic-denied-" + reason, profile: profile, probe: probe, sink: runs)
            if reason == "busy-no-call" {
                row.model.commandFixtureVoicePresence(.inactive, session: nil)
                XCTAssertTrue(row.model.commandFixtureBusy(true))
            }
            let speech = ChatOwnerSpeech()
            speech.say("Mute mic", row: row, measured: reason != "arrival-only", hostClock: reason != "missing-host-clock")
            if reason == "busy-no-call" { XCTAssertTrue(row.model.commandFixtureBusy(false)) }
            await drainChatOwner(row)
            if reason == "busy-no-call" { speech.republish(row); await drainChatOwner(row) }
            XCTAssertTrue(row.boundary.chatAudioInvocations.isEmpty, reason)
            XCTAssertTrue(probe.posts.isEmpty); XCTAssertEqual(probe.reads, 0)
            XCTAssertFalse(try chatOwnerRows(row).contains { $0.phase == .confirmed || $0.phase == .submitted })
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 0)
        }
        // Streaming “Mute” → “Mute chat” is one Chat request on both channels, never mic-only.
        do {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeChatOwner("spoken-mic-chat-prefix", profile: profile, probe: probe, sink: runs)
            let now = Diagnostics.now
            XCTAssertTrue(row.model.commandFixtureFrame("Mute", reset: true, timings: [("mute", 1.0, 1.1)],
                capturedAt: now, inputAudioTime: 1.1, liveDeadline: now + 600))
            XCTAssertTrue(row.model.commandFixtureFrame("Mute chat", timings: [("mute", 1.0, 1.1), ("chat", 1.15, 1.25)],
                finalized: true, capturedAt: now, inputAudioTime: 1.25, liveDeadline: now + 600))
            await drainChatOwner(row)
            XCTAssertEqual(row.boundary.chatAudioInvocations.map(\.action), [VoiceAudioPhrase.muteChat.rawValue])
            XCTAssertEqual(row.boundary.chatAudioInvocations.first?.intent.channels, Set(VoiceCallAudioChannel.allCases))
            XCTAssertEqual(probe.posts, [.microphone, .speakers])
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
        // A split “Un mute mic” is Unmute only, never the embedded Mute.
        do {
            let runs = Runs(), probe = ChatOwnerProbe(microphone: true, speakers: false)
            let row = try makeChatOwner("spoken-mic-split-unmute", profile: profile, probe: probe, sink: runs)
            ChatOwnerSpeech().say("Un mute mic", row: row)
            await drainChatOwner(row)
            XCTAssertEqual(row.boundary.chatAudioInvocations.map(\.action), [VoiceAudioPhrase.unmuteMicrophone.rawValue])
            XCTAssertEqual(probe.posts, [.microphone]); XCTAssertEqual(probe.microphone, false)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
    }

    // REVIEW FIX (Astra, 8 December 2026): a fresh spoken speaker command in a LATER frame used to
    // be discarded while the directional mic request owned the Voice task (transcript 2f90a760,
    // line 1926: mic confirmed, silenceSpeakers superseded, no speaker post). These run with NO
    // drain between phrases. The first mic read is held open, so the later frame really arrives
    // while the task is suspended. One owner, one task, spoken order, one raw speaker key with
    // Sent, no replay on revision; stale posts are suppressed. — Claude Opus 5.5
    private func makeMixedOwner(_ id: String, profile: CommandFixtureProfile, probe: ChatOwnerProbe, runs: Runs,
                                preparePreferences: () -> Void = {}) throws -> Row {
        probe.mixed = true
        let row = try makeChatOwner(id, profile: profile, probe: probe, preparePreferences: preparePreferences, sink: runs)
        // Seed the real call-scope observer so a later change or End takes the production path.
        row.model.commandFixtureObserveCall(.active, session: probe.call)
        return row
    }
    private func holdMicThen(_ later: String, row: Row, probe: ChatOwnerProbe, first: String = "Mute mic") async -> ChatOwnerSpeech {
        let speech = ChatOwnerSpeech(); probe.holdFirstRead = true
        let read = expectation(description: "The mic read is held while a later frame arrives")
        probe.readStarted = read
        speech.say(first, row: row)
        await fulfillment(of: [read], timeout: 3)
        XCTAssertTrue(row.model.busy, "The spoken mic task owns busy while suspended")
        speech.say(later, row: row)
        return speech
    }

    func testLaterSpokenAudioJoinsTheRunningMicTaskInOrder() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let raw = VoiceBridge.outputMuteCommand
        // Adjacent frame with a readable mic that changes, one that already matches, and one that is
        // transiently unreadable for two reads.
        for mic in ["changes", "already-muted", "transient"] {
            let runs = Runs(), probe = ChatOwnerProbe(microphone: mic == "already-muted")
            let row = try makeMixedOwner("mixed-adjacent-" + mic, profile: profile, probe: probe, runs: runs)
            if mic == "transient" {
                // Unreadable for the first two reads only, then readable and unmuted once.
                probe.microphone = nil
                probe.beforeRead = { [probe] in if probe.reads == 3 { probe.microphone = false } }
            }
            let speech = await holdMicThen("Silence Voice", row: row, probe: probe)
            let admitted = try chatOwnerRows(row)
            XCTAssertEqual(admitted.map(\.action), [VoiceAudioPhrase.muteMicrophone.rawValue, VoiceAudioPhrase.silenceSpeakers.rawValue], mic)
            XCTAssertFalse(admitted.contains { $0.phase == .superseded }, "The later frame is admitted, not consumed as busy")
            XCTAssertEqual(row.boundary.voiceAudioTaskLaunches, 1, "Joined, not a second task")
            XCTAssertTrue(probe.rawSpeakerPosts.isEmpty, "Nothing is sent before the earlier mic step finishes")
            probe.releaseRead(); await drainChatOwner(row)
            XCTAssertEqual(probe.events, mic == "already-muted" ? ["speaker-raw"] : ["microphone-key", "speaker-raw"], mic)
            XCTAssertEqual(probe.rawSpeakerPosts, [raw])
            XCTAssertEqual(probe.microphone, true)
            let rows = try chatOwnerRows(row)
            XCTAssertEqual(rows.map(\.phase), [.confirmed, .submitted], mic)
            XCTAssertEqual(row.model.lastCommandMessage, PhraseSlot.silentPhrase.settingsTitle + " · Sent")
            XCTAssertEqual(row.boundary.voiceAudioTaskLaunches, 1)
            assertChatStart(rows[0].id, action: .muteMicrophone, row: row)
            speech.republish(row); await drainChatOwner(row)
            XCTAssertEqual(probe.rawSpeakerPosts, [raw], "A revised frame never sends the speaker key again")
            XCTAssertEqual(try chatOwnerRows(row).count, 2)
            XCTAssertTrue(runs.values.isEmpty)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
        // A later OPPOSITE mic request joins too and runs after the first: muted, then unmuted.
        do {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeMixedOwner("mixed-opposite-mic", profile: profile, probe: probe, runs: runs)
            _ = await holdMicThen("Unmute mic", row: row, probe: probe)
            probe.releaseRead(); await drainChatOwner(row)
            XCTAssertEqual(probe.events, ["microphone-key", "microphone-key"])
            XCTAssertEqual(probe.microphone, false)
            XCTAssertEqual(row.boundary.chatAudioInvocations.map(\.intent.targetMuted), [true, false])
            XCTAssertEqual(try chatOwnerRows(row).map(\.phase), [.confirmed, .confirmed])
            XCTAssertEqual(row.boundary.voiceAudioTaskLaunches, 1)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
        // Both spoken orders inside ONE frame.
        for (text, expected) in [("Mute mic Silence Voice", ["microphone-key", "speaker-raw"]),
                                 ("Silence Voice Mute mic", ["speaker-raw", "microphone-key"])] {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeMixedOwner("mixed-same-frame-\(expected[0])", profile: profile, probe: probe, runs: runs)
            ChatOwnerSpeech().say(text, row: row)
            await drainChatOwner(row)
            XCTAssertEqual(probe.events, expected, text)
            XCTAssertEqual(try chatOwnerRows(row).map(\.phase).sorted { $0.rawValue < $1.rawValue },
                           [SpokenCommandJournal.Phase.confirmed, .submitted].sorted { $0.rawValue < $1.rawValue }, text)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
        // A real pending non-audio owner can finish before or after this batch. Both commands
        // still send once in spoken order; the separate cleanup leaves the real owner intact.
        // Test by GPT-6.2 Sol.
        for otherFinishesFirst in [false, true] {
            let runs = Runs(), probe = ChatOwnerProbe(direct: true)
            let row = try makeMixedOwner("mixed-busy-direct-\(otherFinishesFirst)", profile: profile, probe: probe, runs: runs)
            let (idle, release) = AsyncStream<Void>.makeStream()
            let other = Task { for await _ in idle {} }
            defer { release.finish() }
            XCTAssertTrue(row.model.commandFixtureReplaceVoiceTask(other, previous: nil))
            let speech = ChatOwnerSpeech()
            probe.holdRawPreparation = true
            let first = expectation(description: "First direct audio key is prepared")
            probe.rawPreparationStarted = first
            speech.say("Mute mic", row: row)
            await fulfillment(of: [first], timeout: 3)
            probe.holdRawPreparation = false
            XCTAssertTrue(row.model.busy)
            if otherFinishesFirst {
                XCTAssertTrue(row.model.commandFixtureReplaceVoiceTask(nil, previous: other))
                release.finish()
                await other.value
            }
            speech.say("Silence Voice", row: row)
            let task = try XCTUnwrap(row.model.commandFixtureSpokenAudioTask)
            XCTAssertEqual(row.boundary.voiceAudioTaskLaunches, 1)
            XCTAssertTrue(probe.posts.isEmpty)
            probe.releaseRawPreparation()
            await task.value
            XCTAssertEqual(probe.posts, [.microphone, .speakers])
            XCTAssertEqual(try chatOwnerRows(row).map(\.phase), [.submitted, .submitted])
            XCTAssertEqual(row.model.busy, !otherFinishesFirst)
            if !otherFinishesFirst {
                XCTAssertTrue(row.model.commandFixtureReplaceVoiceTask(nil, previous: other))
                release.finish()
                await other.value
            }
            speech.republish(row); await drainChatOwner(row)
            XCTAssertEqual(probe.posts, [.microphone, .speakers])
            XCTAssertEqual(row.boundary.startCues.count, 2)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1, shortcutLookups: 0)
        }
        // After the task has finished, a new phrase starts its own task as before.
        do {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeMixedOwner("mixed-after-finish", profile: profile, probe: probe, runs: runs)
            let speech = ChatOwnerSpeech()
            speech.say("Mute mic", row: row); await drainChatOwner(row)
            speech.say("Silence Voice", row: row, gap: 0.6); await drainChatOwner(row)
            XCTAssertEqual(probe.events, ["microphone-key", "speaker-raw"])
            XCTAssertEqual(row.boundary.voiceAudioTaskLaunches, 2)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 2)
        }
    }

    func testLaterSpokenAudioNeverPostsStaleOrIntoAnotherOwner() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        // Changed call, ended call and an expired dispatch window while the mic step is suspended.
        for stale in ["changed-call", "ended-call", "expired"] {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeMixedOwner("mixed-stale-" + stale, profile: profile, probe: probe, runs: runs)
            _ = await holdMicThen("Silence Voice", row: row, probe: probe)
            XCTAssertEqual(try chatOwnerRows(row).count, 2, stale)
            switch stale {
            case "changed-call":
                row.model.commandFixtureObserveCall(.active, session: "fixture-thread:new-call")
                probe.actualCall = "fixture-thread:new-call"
            case "ended-call": row.model.commandFixtureObserveCall(.inactive, session: nil)
            // Only the injected clock moves past the step's real deadline (ChatOwnerSpeech's 600 s
            // live frame deadline minus word age); no sleep and no deadline change. — Claude Opus 5.5
            default: probe.time += 1_000
            }
            probe.releaseRead(); await drainChatOwner(row)
            XCTAssertTrue(probe.rawSpeakerPosts.isEmpty, stale + ": no late speaker key")
            XCTAssertTrue(probe.posts.isEmpty, stale + ": no late mic key")
            let speaker = try XCTUnwrap(try chatOwnerRows(row).first { $0.action == VoiceAudioPhrase.silenceSpeakers.rawValue })
            XCTAssertTrue([.superseded, .failedBeforeDispatch].contains(speaker.phase), "\(stale): \(speaker.phase)")
            if stale == "expired" { XCTAssertEqual(speaker.phase, .failedBeforeDispatch, "A genuine expiry is reported as such") }
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
        // A disabled later action is refused at admission and never joins.
        do {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeMixedOwner("mixed-disabled", profile: profile, probe: probe, runs: runs, preparePreferences: {
                CommandAvailability(disabledIDs: [HomeCommand.forAction(VoiceAudioPhrase.silenceSpeakers.rawValue)?.id ?? PhraseSlot.silentPhrase.rawValue]).save()
            })
            _ = await holdMicThen("Silence Voice", row: row, probe: probe)
            probe.releaseRead(); await drainChatOwner(row)
            XCTAssertEqual(probe.events, ["microphone-key"])
            XCTAssertFalse(try chatOwnerRows(row).contains { $0.action == VoiceAudioPhrase.silenceSpeakers.rawValue && $0.phase == .submitted })
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
        // Missing call authority while another owner is busy refuses without replay.
        do {
            let runs = Runs(), probe = ChatOwnerProbe()
            let row = try makeMixedOwner("mixed-busy-no-call", profile: profile, probe: probe, runs: runs)
            row.model.commandFixtureObserveCall(.inactive, session: nil)
            XCTAssertTrue(row.model.commandFixtureBusy(true))
            let speech = ChatOwnerSpeech()
            speech.say("Silence Voice", row: row)
            XCTAssertTrue(row.model.commandFixtureBusy(false))
            await drainChatOwner(row)
            speech.republish(row); await drainChatOwner(row)
            XCTAssertTrue(probe.rawSpeakerPosts.isEmpty); XCTAssertEqual(row.boundary.voiceAudioTaskLaunches, 0)
            XCTAssertEqual(try chatOwnerRows(row).map(\.phase), [.superseded])
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 0)
        }
        // These are changes after the occurrence was admitted and the first native shortcut
        // began preparing. The independent batch cannot send into a new call or use its deadline
        // or input stamp a second time. Test by GPT-6.2 Sol.
        for refusal in ["changed", "ended", "native-changed", "native-unknown", "expired", "input"] {
            let runs = Runs(), probe = ChatOwnerProbe(direct: true)
            let row = try makeMixedOwner("mixed-busy-direct-" + refusal, profile: profile, probe: probe, runs: runs)
            XCTAssertTrue(row.model.commandFixtureBusy(true))
            let speech = ChatOwnerSpeech()
            probe.holdRawPreparation = true
            let prepared = expectation(description: "First shortcut prepared for " + refusal)
            probe.rawPreparationStarted = prepared
            speech.say("Mute mic", row: row)
            await fulfillment(of: [prepared], timeout: 3)
            probe.holdRawPreparation = false
            speech.say("Silence Voice", row: row)
            let task = try XCTUnwrap(row.model.commandFixtureSpokenAudioTask)
            let changedCall = "\(UUID()):\(UUID())".lowercased()
            switch refusal {
            case "changed":
                row.model.commandFixtureObserveCall(.active, session: changedCall)
                probe.actualCall = changedCall
            case "ended":
                row.model.commandFixtureObserveCall(.inactive, session: nil)
                probe.nativePresence = .inactive
            case "native-changed": probe.actualCall = changedCall
            case "native-unknown": probe.nativePresence = .unknown
            case "expired": probe.time += 1_000
            default: probe.input[0] += 1
            }
            probe.releaseRawPreparation()
            await task.value
            XCTAssertTrue(probe.posts.isEmpty, refusal)
            XCTAssertTrue(row.model.busy, "The unrelated owner still owns busy")
            XCTAssertTrue(row.model.commandFixtureBusy(false))
            speech.republish(row); await drainChatOwner(row)
            XCTAssertTrue(probe.posts.isEmpty, refusal + ": no replay")
            XCTAssertFalse(try chatOwnerRows(row).contains { $0.phase == .submitted || $0.phase == .confirmed })
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1, shortcutLookups: 0)
        }
    }

    // REVIEW r3 F1 (GPT-6.2 Astra): a confirmation that only read an already-matching state is not
    // a first effect. Each direction starts matching; at the repeat's first read the provider state
    // changes and the injected clock moves past the original first-effect deadline. No late first
    // key, one root and cue, honest incomplete progress. Timely, genuinely posted and cancelled
    // controls keep their earlier behaviour. Found by GPT-6.2 Astra. Test by Claude Opus 5.5.
    func testSpokenAudioNoOpConfirmationKeepsTheFirstEffectDeadline() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        for (text, action) in [("Mute mic", VoiceAudioPhrase.muteMicrophone), ("Unmute mic", .unmuteMicrophone),
                               ("Mute Chat", .muteChat), ("Unmute Chat", .unmuteChat)] {
            let target = try XCTUnwrap(action.direction).targetMuted
            for mode in ["expired-no-post", "timely-no-post", "expired-did-post", "cancelled-no-post"] {
                let label = text + " " + mode
                let firstPosts = mode == "expired-did-post"
                let runs = Runs(), probe = ChatOwnerProbe(microphone: firstPosts ? !target : target, speakers: target)
                let row = try makeChatOwner("noop-deadline-\(action.rawValue)-\(mode)", profile: profile, probe: probe, sink: runs)
                // Seed the real call-scope observer so the cancelled control takes the production path.
                row.model.commandFixtureObserveCall(.active, session: probe.call)
                var changed = false
                probe.onSession = { [probe, row] in
                    // The repeat's own invocation is recorded before its first session check: the
                    // earlier step has already finished with its final matching readback, and the
                    // repeat has not yet checked its permit or taken its own time limit.
                    guard !changed, row.boundary.chatAudioInvocations.count == 2 else { return }
                    changed = true
                    if mode.hasPrefix("expired") { probe.time += 1_000 }
                    probe.microphone = !target // Provider-side change; same call, controls and input.
                    if mode == "cancelled-no-post" { row.model.commandFixtureObserveCall(.inactive, session: nil) }
                }
                ChatOwnerSpeech().say(text + " two", row: row)
                await drainChatOwner(row)
                XCTAssertTrue(changed, label + ": the repeat reached its own start")
                let entries = try chatOwnerRows(row)
                XCTAssertEqual(entries.count, 1, label + ": one root")
                let entry = try XCTUnwrap(entries.first)
                XCTAssertEqual(entry.requestedCount, 2, label)
                XCTAssertEqual(row.boundary.chatAudioInvocations.count, 2, label)
                switch mode {
                case "timely-no-post":
                    XCTAssertEqual(probe.posts, [.microphone], label + ": a timely follow-up still corrects the state")
                    XCTAssertEqual(entry.completedCount, 2, label); XCTAssertEqual(entry.phase, .confirmed, label)
                case "expired-did-post":
                    XCTAssertEqual(probe.posts, [.microphone, .microphone], label + ": a real first post keeps continuation")
                    XCTAssertEqual(entry.completedCount, 2, label); XCTAssertEqual(entry.phase, .confirmed, label)
                default:
                    XCTAssertEqual(probe.posts, [], label + ": no late first key")
                    XCTAssertEqual(entry.completedCount, 1, label + ": honest incomplete progress")
                    XCTAssertNotEqual(entry.phase, .confirmed, label)
                }
                assertChatStart(entry.id, action: action, row: row)
                await finishChatOwner(row, probe: probe, runs: runs, tasks: 2)
            }
        }
    }

    // REVIEW r3 F2 (GPT-6.2 Astra): a joined raw speaker key held inside the sender's preparation
    // window, after setAudio starts and before its final permission check. Manual End, a direct
    // manual End (owner replacement), an unknown, changed or ended call must each refuse that key.
    // A fresh later request still gets its own permit and one Sent key. Found by GPT-6.2 Astra.
    // Test by Claude Opus 5.5.
    func testJoinedSpeakerKeyIsRevokedWhenItsOwnerChangesDuringPreparation() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let raw = VoiceBridge.outputMuteCommand
        for scenario in ["shortcut-end", "manual-end", "unknown-call", "changed-call", "ended-call"] {
            let runs = Runs(), probe = ChatOwnerProbe()
            let manual = scenario.hasSuffix("-end") && scenario != "ended-call"
            probe.allowsInertEnd = manual
            probe.holdRawPreparation = true
            let preparing = expectation(description: scenario + ": the joined speaker sender is preparing")
            probe.rawPreparationStarted = preparing
            let row = try makeMixedOwner("joined-raw-revoke-" + scenario, profile: profile, probe: probe, runs: runs)
            let speech = await holdMicThen("Silence Voice", row: row, probe: probe)
            probe.releaseRead()
            await fulfillment(of: [preparing], timeout: 3)
            XCTAssertEqual(probe.events, ["microphone-key"], scenario)
            var shortcut: Task<String, Error>?
            switch scenario {
            case "shortcut-end": shortcut = Task { try await row.model.performShortcut(.end, playFeedback: false) }
            case "manual-end": row.model.manualMute()
            case "unknown-call": row.model.commandFixtureObserveCall(.unknown, session: nil)
            case "changed-call":
                row.model.commandFixtureObserveCall(.active, session: "fixture-thread:new-call")
                probe.actualCall = "fixture-thread:new-call"
            default: row.model.commandFixtureObserveCall(.inactive, session: nil)
            }
            for _ in 0..<50 { await Task.yield() } // Let the End task reach its own await first.
            probe.releaseRawPreparation()
            await drainChatOwner(row)
            if let shortcut { _ = try? await shortcut.value }
            XCTAssertTrue(probe.rawSpeakerPosts.isEmpty, scenario + ": the revoked joined key is never sent")
            XCTAssertEqual(probe.events, ["microphone-key"], scenario)
            XCTAssertEqual(probe.endRequests, manual ? 1 : 0, scenario)
            let speaker = try XCTUnwrap(try chatOwnerRows(row).first { $0.action == VoiceAudioPhrase.silenceSpeakers.rawValue })
            XCTAssertNotEqual(speaker.phase, .submitted, scenario)
            // An unrelated, later request is not affected by the revocation.
            probe.holdRawPreparation = false
            probe.actualCall = probe.call
            row.model.commandFixtureObserveCall(.active, session: probe.call)
            speech.say("Silence Voice", row: row, gap: 0.6)
            await drainChatOwner(row)
            XCTAssertEqual(probe.rawSpeakerPosts, [raw], scenario + ": a fresh request keeps its own permit")
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 2)
        }
    }

    // REVIEW r3 F3 (GPT-6.2 Astra): a definite speaker failure BEFORE the sender's guard sends no
    // key, so a later, independently admitted mic request under the same owner, generation and
    // verified call still runs. A changed or unknown call, a manual End and an error after the
    // guard (uncertain delivery) keep the earlier stop, with no replay. Found by GPT-6.2 Astra.
    // Test by Claude Opus 5.5.
    func testSpeakerPreparationFailureKeepsAnIndependentMicRequest() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        // Ethan's Last command should own this reason, even when there's no next command.
        // A separate app error would keep the same message on Home indefinitely. — GPT-6.3 Astra
        for afterGuard in [false, true] {
            let runs = Runs(), probe = ChatOwnerProbe()
            let reason = afterGuard ? "Fixture delivery uncertain" : "Couldn’t identify the current Voice call."
            if afterGuard { probe.rawPostFailureAfterGuard = BridgeError.message(reason) }
            else { probe.rawPreparationFailure = BridgeError.unidentifiedVoiceCall }
            let row = try makeMixedOwner(afterGuard ? "speaker-uncertain" : "speaker-missing-call",
                                         profile: profile, probe: probe, runs: runs)
            ChatOwnerSpeech().say("Silence Voice", row: row)
            await drainChatOwner(row)
            XCTAssertEqual(probe.rawSpeakerPosts.count, afterGuard ? 1 : 0)
            XCTAssertEqual(try chatOwnerRows(row).map(\.phase), [afterGuard ? .unknown : .failedBeforeDispatch])
            XCTAssertEqual(row.model.lastCommandDetail, reason)
            XCTAssertNil(row.model.error)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
        let bindingFailure = Denied(name: "fixture-speaker-binding-needs-restart")
        // Joined in a later frame, and both orders inside one frame.
        for shape in ["joined", "same-frame"] {
            let runs = Runs(), probe = ChatOwnerProbe()
            probe.rawPreparationFailure = bindingFailure
            let row = try makeMixedOwner("speaker-prepare-fails-" + shape, profile: profile, probe: probe, runs: runs)
            if shape == "joined" {
                _ = await holdMicThen("Silence Voice Unmute mic", row: row, probe: probe)
                probe.releaseRead()
            } else {
                ChatOwnerSpeech().say("Mute mic Silence Voice Unmute mic", row: row)
            }
            await drainChatOwner(row)
            XCTAssertNil(row.model.error, shape)
            XCTAssertEqual(row.model.lastCommandDetail, "The microphone is now on.", shape + ": the later mic command owns the row")
            XCTAssertTrue(probe.rawSpeakerPosts.isEmpty, shape)
            XCTAssertEqual(probe.events, ["microphone-key", "microphone-key"], shape + ": the later mic step still runs")
            XCTAssertEqual(probe.microphone, false, shape)
            let phases = Dictionary(uniqueKeysWithValues: try chatOwnerRows(row).map { ($0.action, $0.phase) })
            XCTAssertEqual(phases, [VoiceAudioPhrase.muteMicrophone.rawValue: .confirmed,
                                    VoiceAudioPhrase.silenceSpeakers.rawValue: .failedBeforeDispatch,
                                    VoiceAudioPhrase.unmuteMicrophone.rawValue: .confirmed], shape)
            XCTAssertEqual(row.boundary.voiceAudioTaskLaunches, 1, shape)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
        // Stop controls: the pending mic request never runs and nothing is replayed.
        for stop in ["changed-call", "unknown-call", "manual-end", "after-guard"] {
            let runs = Runs(), probe = ChatOwnerProbe()
            probe.allowsInertEnd = stop == "manual-end"
            let row = try makeMixedOwner("speaker-prepare-stops-" + stop, profile: profile, probe: probe, runs: runs)
            switch stop {
            case "after-guard": probe.rawPostFailureAfterGuard = Denied(name: "fixture-possible-speaker-key-without-receipt")
            default:
                probe.rawPreparationFailure = bindingFailure
                probe.onRawPreparation = { [probe, row] in
                    switch stop {
                    case "changed-call":
                        row.model.commandFixtureObserveCall(.active, session: "fixture-thread:new-call")
                        probe.actualCall = "fixture-thread:new-call"
                    case "unknown-call": row.model.commandFixtureObserveCall(.unknown, session: nil)
                    default: row.model.manualMute()
                    }
                }
            }
            _ = await holdMicThen("Silence Voice Unmute mic", row: row, probe: probe)
            probe.releaseRead()
            await drainChatOwner(row)
            XCTAssertNil(row.model.error, stop)
            XCTAssertEqual(probe.events, stop == "after-guard" ? ["microphone-key", "speaker-raw"] : ["microphone-key"], stop)
            XCTAssertEqual(probe.microphone, true, stop + ": the pending unmute never ran")
            let rows = try chatOwnerRows(row)
            let speaker = try XCTUnwrap(rows.first { $0.action == VoiceAudioPhrase.silenceSpeakers.rawValue })
            let pending = try XCTUnwrap(rows.first { $0.action == VoiceAudioPhrase.unmuteMicrophone.rawValue })
            XCTAssertNotEqual(pending.phase, .confirmed, stop)
            switch stop {
            case "after-guard": XCTAssertEqual(speaker.phase, .unknown, "An error after the guard stays uncertain")
            // A known call change stops the root first, so the scheduler keeps its superseded result.
            case "changed-call": XCTAssertEqual(speaker.phase, .superseded, stop)
            // Manual End cancels the task: the earlier cancellation stop (unknown) is preserved.
            case "manual-end": XCTAssertEqual(speaker.phase, .unknown, stop)
            default: XCTAssertEqual(speaker.phase, .failedBeforeDispatch, stop)
            }
            XCTAssertEqual(row.boundary.chatAudioInvocations.count, 1, stop)
            await finishChatOwner(row, probe: probe, runs: runs, tasks: 1)
        }
    }

    func testChatOwnerFirstConstructionMigratesDefaultsAndPreservesOptOutOnReload() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let runs = Runs(), probe = ChatOwnerProbe()
        let row = try makeChatOwner("chat-owner-first-migration", profile: profile, probe: probe,
            preparePreferences: {
                UserDefaults.standard.set("Mute Chat", forKey: PhraseSlot.mutePhrase.rawValue)
                UserDefaults.standard.set("Unmute Chat", forKey: PhraseSlot.unmutePhrase.rawValue)
                UserDefaults.standard.set([PhraseSlot.mutePhrase.rawValue], forKey: CommandAvailability.preferenceKey)
                UserDefaults.standard.set(false, forKey: CommandRepetition.preferencePrefix + PhraseSlot.mutePhrase.rawValue)
                UserDefaults.standard.set("off", forKey: "commandSound.MicrophoneMuted")
            }, sink: runs)
        XCTAssertTrue(UserDefaults.standard.bool(forKey: PhraseList.chatAudioMigrationKey))
        XCTAssertEqual(UserDefaults.standard.string(forKey: PhraseSlot.mutePhrase.rawValue), "Mute mic")
        XCTAssertEqual(UserDefaults.standard.string(forKey: PhraseSlot.muteChatPhrase.rawValue), "Mute Chat")
        XCTAssertFalse(row.model.commandAvailability.isEnabled(.muteChatPhrase), "Availability reloads the inherited opt-out in the first real constructor")
        XCTAssertEqual(UserDefaults.standard.object(forKey: "repeatCount.muteChatPhrase") as? Bool, false)
        XCTAssertEqual(UserDefaults.standard.string(forKey: "commandSound.ChatMuted"), "off")
        let migrated = UserDefaults.standard.dictionaryRepresentation().filter { !$0.key.hasPrefix("XC") && !$0.key.hasPrefix("Apple") && !$0.key.hasPrefix("NS") && !$0.key.hasPrefix("com.apple.") }
        ChatOwnerSpeech().say("Mute Chat", row: row)
        XCTAssertTrue(row.boundary.chatAudioInvocations.isEmpty)
        await finishChatOwner(row, probe: probe, runs: runs, tasks: 0)
        let againRuns = Runs(), again = ChatOwnerProbe()
        let reloaded = try makeChatOwner("chat-owner-migration-reload", profile: profile, probe: again,
            preparePreferences: { for (key, value) in migrated { UserDefaults.standard.set(value, forKey: key) } }, sink: againRuns)
        XCTAssertFalse(reloaded.model.commandAvailability.isEnabled(.muteChatPhrase))
        XCTAssertEqual(UserDefaults.standard.string(forKey: "commandSound.ChatMuted"), "off")
        ChatOwnerSpeech().say("Mute Chat", row: reloaded)
        XCTAssertEqual(again.reads, 0); XCTAssertTrue(reloaded.boundary.startCues.isEmpty)
        await finishChatOwner(reloaded, probe: again, runs: againRuns, tasks: 0)
    }

    func testChatOwnerShowChatTitleAndReplyBodyKeepTheirData() async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let titleRuns = Runs(), titleProbe = ChatOwnerProbe()
        let title = try makeChatOwner("chat-owner-title-data", profile: profile, probe: titleProbe, sink: titleRuns)
        ChatOwnerSpeech().say("Show Chat mute chat notes", row: title)
        await drainChatOwner(title)
        XCTAssertEqual(titleRuns.values, [PhraseSlot.showChatPhrase.rawValue + ":mute chat notes"])
        XCTAssertTrue(title.boundary.chatAudioInvocations.isEmpty); XCTAssertEqual(titleProbe.reads, 0)
        XCTAssertEqual(title.replies.currentReadiness(), .undocked, "Manual command capture does not enable Reply away from the dock")
        await finishChatOwner(title, probe: titleProbe, runs: titleRuns, tasks: 0)

        let runs = Runs(), probe = ChatOwnerProbe()
        let row = try makeChatOwner("chat-owner-reply-data", profile: profile, probe: probe, docked: true, sink: runs)
        let c = row.replies, reply = ReplyProbe(), origin = try replyOrigin(in: row.directory)
        c.showPresentation = { if let value = $0 { reply.presentations.append(value) } else { reply.dismissals += 1 } }
        c.refreshAdmissionReadiness = { reply.refreshes += 1 }
        c.clock = { reply.time }; c.wallClock = { reply.wallBase + reply.time }
        c.readDesktopProcess = { _ in nil }; c.captureOrigin = { _, _, _ in origin }; c.validateOrigin = { _ in }
        c.submitRelay = { request in preconditionFailure("No Reply submission in a data-ownership fixture") }
        c.openOrigin = { _, _ in preconditionFailure("No navigation in a data-ownership fixture") }
        c.settings.enabled = true
        // Reply capture requires no active Voice call. Exercise a genuinely admitted Reply,
        // rather than an unavailable attempt that never owned its words. — GPT-6.1 Sol
        row.model.commandFixtureVoicePresence(.inactive, session: nil)
        XCTAssertTrue(row.model.commandFixtureFrame("", reset: true))
        XCTAssertEqual(c.readiness, .ready, "Reply requires a docked, listening Mac without an active call")
        let event = UUID()
        _ = try await c.prepare(event: event, thread: origin.thread, turn: nil, question: "", spokenText: "Mute Chat", manualFinish: true)
        _ = try c.audioStarted(event: event, instance: c.instance, uptime: 100, wall: reply.wallBase + 100)
        reply.time = 101
        _ = try c.audioEnded(event: event, instance: c.instance, uptime: 101, wall: reply.wallBase + 101, completed: true)
        XCTAssertTrue(c.interceptsSpeech, "The private Reply must own speech before testing its content")
        func recognition(_ text: String, _ start: Double) -> NotificationReplyCore.Recognition {
            let words = PhraseMatcher.words(text).enumerated().map {
                NotificationReplyCore.Word(text: $0.element, start: start + Double($0.offset) * 0.2, end: start + Double($0.offset) * 0.2 + 0.1)
            }
            return .init(batch: UUID(), text: text, words: words, stableWords: words.count)
        }
        reply.time = 103
        XCTAssertTrue(row.model.commandFixtureFrame("Mute Chat", capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + 2,
            replyRecognition: recognition("Mute Chat", 102)))
        XCTAssertTrue(c.interceptsSpeech)
        reply.time = 105
        XCTAssertTrue(row.model.commandFixtureFrame("Reply", capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + 2,
            replyRecognition: recognition("Reply", 104)))
        c.processed(through: 104.6)
        reply.time = 107
        XCTAssertTrue(row.model.commandFixtureFrame("Reply Mute Chat Unmute Chat", finalized: true,
            capturedAt: Diagnostics.now, liveDeadline: Diagnostics.now + 2,
            replyRecognition: recognition("Reply Mute Chat Unmute Chat", 104)))
        c.processed(through: 105.5)
        XCTAssertTrue(c.interceptsSpeech)
        XCTAssertTrue(row.boundary.chatAudioInvocations.isEmpty); XCTAssertEqual(probe.reads, 0)
        XCTAssertTrue(row.boundary.startCues.isEmpty); XCTAssertTrue(probe.posts.isEmpty); XCTAssertTrue(runs.values.isEmpty)
        _ = try c.cancel(event: event, instance: c.instance, reason: "fixture")
        _ = try await c.mediaReleased(event: event, instance: c.instance, released: true)
        XCTAssertFalse(c.hasOpenAttempt)
        let before = reply.dismissals
        probe.close()
        let teardown = await teardownProblems(row, runs: runs, dismissalsPerTeardown: 0)
        XCTAssertEqual(reply.dismissals - before, 2)
        XCTAssertTrue(teardown.problems.isEmpty, teardown.problems.joined(separator: "\n"))
        probe.finished = true
    }

    // MARK: Set volume and Switch input first physical effect (visible findings 4–6)

    // GPT-6.2 Astra's first-effect review (8 December 2026, findings F1–F3, shown to Ethan as 4/5/6):
    // a readback-only confirmation must not retire the original first-effect deadline, and the output
    // writer must claim the spoken permit right before its first needed property write. These are fake
    // Mac output and input devices for the REAL output writer and Mac-input selector at their GateModel
    // owners. Nothing reads or writes CoreAudio, no microphone opens and no app is driven. One read or
    // write can be held (off the main thread only, so admission's own device read never blocks) while
    // the test revises, cancels or moves the injected clock; close releases it. — Claude Opus 5.5
    private final class DeviceValueProbe: @unchecked Sendable {
        enum Hold { case none, writerControls, write }
        static let speakers = SystemOutputVolume.Device(id: 700, uid: "fixture-speakers", name: "Fixture speakers")
        static let otherOutput = SystemOutputVolume.Device(id: 701, uid: "fixture-other-output", name: "Fixture other output")
        static let studio = MicrophoneInput(id: 11, uid: "fixture-studio", name: "Fixture Studio")
        static let desk = MicrophoneInput(id: 12, uid: "fixture-desk", name: "Fixture Desk")
        private let lock = NSLock()
        private var output = speakers
        private var levels: [UInt32: Float]
        private let elements: [UInt32]
        private var writeValues: [Float] = []
        private var failsWrite = false
        private var hold = Hold.none
        private var held: (arrived: XCTestExpectation, release: DispatchSemaphore)?
        private var closed = false
        private var inputDefault: AudioDeviceID
        private var selectedIDs: [AudioDeviceID] = []
        // One level is a main volume control (element 0); two are a preferred stereo pair (1, 2).
        init(levels: [Float], inputDefault: AudioDeviceID = 11) {
            elements = levels.count == 1 ? [0] : [1, 2]
            self.levels = Dictionary(uniqueKeysWithValues: zip(elements, levels))
            self.inputDefault = inputDefault
        }
        private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
        func hold(_ point: Hold, _ arrived: XCTestExpectation) { locked { hold = point; held = (arrived, DispatchSemaphore(value: 0)) } }
        func release() { locked { held }?.release.signal() }
        func close() { let gate = locked { closed = true; return held }; gate?.release.signal() }
        private func pause(at point: Hold) {
            guard !Thread.isMainThread else { return }
            let gate: (arrived: XCTestExpectation, release: DispatchSemaphore)? = locked {
                guard hold == point, let held, !closed else { return nil }
                hold = .none
                return held
            }
            guard let gate else { return }
            gate.arrived.fulfill()
            gate.release.wait()
        }
        var outputHardware: SystemOutputVolume.Hardware {
            .init(current: { [self] in locked { output } }, controls: { [self] _ in
                pause(at: .writerControls)
                return locked { elements.map { .init(selector: kAudioDevicePropertyVolumeScalar, element: $0, value: levels[$0] ?? 0) } }
            }, muted: { _ in false }, write: { [self] _, control, value in
                let fails = locked { () -> Bool in
                    writeValues.append(value)
                    if !failsWrite { levels[control.element] = value }
                    return failsWrite
                }
                if fails { throw SystemOutputVolume.Failure.write(-1) }
                pause(at: .write)
            })
        }
        var microphones: MicrophoneInputs.Hardware {
            .init(devices: { [Self.studio, Self.desk] }, systemDefault: { [self] in locked { inputDefault } })
        }
        var inputSwitch: SystemInputSwitch.Hardware {
            .init(devices: { [Self.studio, Self.desk] }, current: { [self] in locked { inputDefault } },
                  select: { [self] id in locked { selectedIDs.append(id); inputDefault = id }; return noErr })
        }
        func failWrites() { locked { failsWrite = true } }
        func changeOutput() { locked { output = Self.otherOutput } }
        // The provider's own default changing, as a newer app or device would. — Claude Opus 5.5
        func setInputDefault(_ id: AudioDeviceID) { locked { inputDefault = id } }
        var writes: [Float] { locked { writeValues } }
        var percents: [Int] { locked { elements.map { Int(((levels[$0] ?? 0) * 100).rounded()) } } }
        var selects: [AudioDeviceID] { locked { selectedIDs } }
        var currentInput: AudioDeviceID { locked { inputDefault } }
    }

    private static let studioEntryID = UUID(uuidString: "5A0D1E00-0000-4000-8000-000000000011")!

    private func withDeviceValueOwner(_ id: String, probe: DeviceValueProbe,
        _ body: @MainActor (Row, SpeakerOwnerSpeech, SpeakerOwnerClock) async throws -> Void) async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let runs = Runs()
        // Independent choices (Astra's witness): H Chat's command microphone is Desk, Switch input's
        // own destination is Studio, and the named “Studio” entry is Studio. None follows the
        // system default, so a newer provider default changes neither choice nor cancels anything.
        let row = try makeRow(id, profile: profile, execution: .deviceValueOwner(output: probe.outputHardware, input: probe.inputSwitch),
            preparePreferences: {
                UserDefaults.standard.set(DeviceValueProbe.desk.uid, forKey: MicrophoneInputs.StorageKeys.command.selected)
                UserDefaults.standard.set(DeviceValueProbe.studio.uid, forKey: MicrophoneInputs.StorageKeys.switchInput.selected)
                SwitchInputNamedMicrophones(microphones: [SwitchInputMicrophone(id: Self.studioEntryID, names: ["Studio"],
                    uid: DeviceValueProbe.studio.uid, deviceName: DeviceValueProbe.studio.name)]).save()
            }, microphones: probe.microphones, sink: runs.record)
        let clock = SpeakerOwnerClock()
        row.engine.clock = clock.read
        var caught: Error?
        do { try await body(row, SpeakerOwnerSpeech(), clock) } catch { caught = error }
        probe.close()
        await settleDeviceValue(row)
        XCTAssertTrue(runs.values.isEmpty, "The sink never owns Set volume or Switch input here")
        let teardown = await teardownProblems(row, runs: runs)
        XCTAssertEqual(teardown.residue, 0)
        XCTAssertTrue(teardown.problems.isEmpty, teardown.problems.joined(separator: "\n"))
        if let caught { throw caught }
    }
    // Bounded yield-only drain while the detached writer and scheduled steps finish. No sleep.
    private func settleDeviceValue(_ row: Row) async {
        let end = Diagnostics.now + 5
        while row.engine.hasPendingWork && Diagnostics.now < end { await Task.yield() }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertFalse(row.engine.hasPendingWork)
    }
    // The scheduler's existing permit for a root, through its existing getter (test-only lookup
    // of the private step IDs, as in testSpeakerOwnerFirstWriteDeadlineAfterNoChange).
    private func devicePermit(_ root: UUID, row: Row) throws -> SpokenDispatchPermission {
        let all = try XCTUnwrap(Mirror(reflecting: row.engine).children.first { $0.label == "steps" }?.value as? [UUID: Any])
        let step = try XCTUnwrap(all.keys.first { row.engine.root(for: $0) == root })
        return try XCTUnwrap(row.engine.dispatchPermission(for: step))
    }
    // Route synthetic speech through the actual parser, scheduler, duplicate
    // suppression and output owner. The fixture has no real audio devices.
    func testSpokenHistoryStepsOnlyTheNamedOutputOnce() async throws {
        let probe = DeviceValueProbe(levels: [0.7])
        try await withDeviceValueOwner("device-value-output-history", probe: probe) { row, speech, _ in
            let examples: [(String, Int, Bool)] = [
                ("Volume undo", 70, false), ("Set volume forty", 40, true),
                ("Volume zero", 0, true), ("Volume undo", 40, true),
                ("Set volume undo", 70, true), ("Volume redo", 40, true),
                ("Set volume redo", 0, true), ("Volume undo", 40, true),
                ("Volume plus ten", 50, true), ("Volume redo", 50, false),
                ("Volume plus ninety", 100, true), ("Volume plus ten", 100, true),
                ("Volume undo", 50, true)
            ]
            for (phrase, level, ran) in examples {
                let root = try speech.say(phrase, row: row, action: PhraseSlot.outputVolumePhrase.rawValue, reset: true)
                await self.settleDeviceValue(row)
                let writes = probe.writes
                speech.republish(row: row)
                await self.settleDeviceValue(row)
                XCTAssertEqual(probe.percents, [level], phrase)
                XCTAssertEqual(probe.writes, writes, "A duplicate frame must not apply the command twice")
                XCTAssertEqual(try self.speakerOwnerEntry(root, row: row).phase,
                               ran ? .confirmed : .failedBeforeDispatch, phrase)
            }
        }
    }

    private func assertOneStart(_ root: UUID, row: Row) {
        XCTAssertEqual(row.boundary.lifecycle.filter { $0.event == "start" }.map(\.root), [root], "One root, one start")
        XCTAssertEqual(row.boundary.startCues.map(\.root), [root], "One start cue request")
    }

    // Visible findings 4 and 6. Each variant says “Set volume forty” once (one root, one start) on a
    // fake 1-channel or stereo output. Revisions append “five” to the SAME occurrence. The expiry is
    // the step's own admitted deadline, moved past only on the injected scheduler clock.
    //  observed-expired:  already 40% → readback-only confirmation; after expiry “forty five” must not write.
    //  observed-timely:   the same revision before expiry writes 45%.
    //  wrote-expired:     a real first write retires expiry; the later correction may still write.
    //  inflight-wrote:    revised while the first REAL write is in flight; the writer recorded it, so
    //                     the correction still runs after expiry (the scheduler's in-flight path skips
    //                     its own completion mark).
    //  inflight-noop:     revised while a no-op set is in flight; expiry keeps the correction out.
    //  preflight-expired / preflight-cancelled: the permit expires / is cancelled during the writer's
    //                     control read; no write.
    //  stereo-timely:     one claim, both channels written.
    //  route-changed:     the output changes during the read; refused before any claim or write.
    //  write-failed:      the property write fails after the claim; uncertain.
    // — Claude Opus 5.5
    func testOutputVolumeFirstWriteKeepsTheSpokenDeadline() async throws {
        let volume = PhraseSlot.outputVolumePhrase.rawValue
        let variants = ["observed-expired", "observed-timely", "wrote-expired", "inflight-wrote", "inflight-noop",
                        "preflight-expired", "preflight-cancelled", "stereo-timely", "route-changed", "write-failed"]
        for variant in variants {
            let start: [Float] = variant == "stereo-timely" ? [0.8, 0.4]
                : ["observed-expired", "observed-timely", "inflight-noop"].contains(variant) ? [0.4] : [0.7]
            let probe = DeviceValueProbe(levels: start)
            try await withDeviceValueOwner("device-value-output-" + variant, probe: probe) { row, speech, clock in
                if variant == "write-failed" { probe.failWrites() }
                let arrived = self.expectation(description: "\(variant): the writer reached its held point")
                let holds: DeviceValueProbe.Hold = variant == "inflight-wrote" ? .write
                    : ["inflight-noop", "preflight-expired", "preflight-cancelled", "route-changed"].contains(variant) ? .writerControls : .none
                if holds != .none { probe.hold(holds, arrived) } else { arrived.fulfill() }
                let root = try speech.say("Set volume forty", row: row, action: volume, deadline: Diagnostics.now + 30, streaming: true)
                let permit = try self.devicePermit(root, row: row)
                let deadline = try XCTUnwrap(permit.deadline, "\(variant): a finite first-effect deadline")
                await self.fulfillment(of: [arrived], timeout: 5)
                switch variant {
                case "inflight-wrote", "inflight-noop":
                    speech.hear("five", row: row, streaming: true)
                    clock.set(deadline + 1)
                case "preflight-expired": clock.set(deadline + 1)
                case "preflight-cancelled": row.engine.cancelPending()
                case "route-changed": probe.changeOutput()
                default: break
                }
                probe.release()
                await self.settleDeviceValue(row)
                if ["observed-expired", "observed-timely", "wrote-expired"].contains(variant) {
                    let first = try self.speakerOwnerEntry(root, row: row)
                    XCTAssertEqual(first.phase, .confirmed, "\(variant): the first set confirms")
                    XCTAssertEqual(permit.deadline, variant == "wrote-expired" ? nil : deadline,
                                   "\(variant): only a real write retires the first-effect deadline")
                    if variant != "observed-timely" { clock.set(deadline + 1) }
                    speech.hear("five", row: row, streaming: true)
                    await self.settleDeviceValue(row)
                }
                let entry = try self.speakerOwnerEntry(root, row: row)
                print("DEVICE-VALUE output variant=\(variant) phase=\(entry.phase) writes=\(probe.writes) percents=\(probe.percents) deadline=\(String(describing: permit.deadline))")
                self.assertOneStart(root, row: row)
                switch variant {
                case "observed-expired", "inflight-noop":
                    XCTAssertEqual(probe.writes, [], "\(variant): a readback-only confirmation never authorizes a late first write")
                    XCTAssertEqual(probe.percents, [40])
                    XCTAssertEqual(entry.phase, .superseded)
                case "observed-timely":
                    XCTAssertEqual(probe.writes, [0.45]); XCTAssertEqual(probe.percents, [45])
                    XCTAssertEqual(entry.phase, .confirmed)
                case "wrote-expired", "inflight-wrote":
                    XCTAssertEqual(probe.writes, [0.4, 0.45], "\(variant): a real first write keeps its legitimate correction")
                    XCTAssertEqual(probe.percents, [45])
                    XCTAssertEqual(entry.phase, .confirmed)
                    XCTAssertNil(permit.deadline)
                case "preflight-expired":
                    XCTAssertEqual(probe.writes, [], "Expired during the control read: no write")
                    XCTAssertEqual(probe.percents, [70])
                    XCTAssertEqual(entry.phase, .failedBeforeDispatch)
                case "preflight-cancelled":
                    XCTAssertEqual(probe.writes, [], "Cancelled during the control read: no write")
                    XCTAssertEqual(probe.percents, [70])
                    XCTAssertEqual(entry.phase, .superseded)
                case "stereo-timely":
                    XCTAssertEqual(probe.writes.map { Int(($0 * 100).rounded()) }, [40, 20], "One claim completes both channels (balance kept)")
                    XCTAssertEqual(probe.percents, [40, 20])
                    XCTAssertEqual(entry.phase, .confirmed)
                    XCTAssertNil(permit.deadline)
                case "route-changed":
                    XCTAssertEqual(probe.writes, [])
                    XCTAssertEqual(entry.phase, .failedBeforeDispatch)
                    XCTAssertEqual(permit.deadline, deadline, "No claim before the route check")
                    XCTAssertEqual(row.model.lastCommandDetail?.hasPrefix("Output changed"), true)
                default: // write-failed
                    XCTAssertEqual(probe.writes, [0.4], "One attempted write, never retried")
                    XCTAssertEqual(probe.percents, [70])
                    XCTAssertEqual(entry.phase, .unknown, "A failed write after the claim stays uncertain")
                }
            }
        }
    }

    // Visible finding 5. “Switch input Studio” with the named entry's exact microphone, then the same
    // occurrence gains “two times”. Between the two, the provider's system default moves to Desk and
    // the injected inventory callback runs (the CoreAudio listener's job); both independent choices
    // stay as configured and nothing is cancelled.
    //  observed-expired:  Studio already selected → readback-only confirmation; after expiry the
    //                     count must not override the newer Desk default (unknown 1/2, no select).
    //  observed-timely:   before expiry the count legitimately selects Studio again.
    //  selected-expired:  a real first select retires expiry; the count may run after it.
    //  cancelled:         explicit cancellation before the count: nothing more runs.
    // Agent Control's explicit operation keeps its outcome-only contract (already selected: confirmed).
    // — Claude Opus 5.5
    func testNamedInputReadbackKeepsTheSpokenDeadline() async throws {
        let input = PhraseSlot.switchInputPhrase.rawValue
        for variant in ["observed-expired", "observed-timely", "selected-expired", "cancelled"] {
            let probe = DeviceValueProbe(levels: [0.5], inputDefault: variant == "selected-expired" ? 12 : 11)
            try await withDeviceValueOwner("device-value-input-" + variant, probe: probe) { row, speech, clock in
                let horizon = Diagnostics.now + 30
                let root = try speech.say("Switch input Studio", row: row, action: input, deadline: horizon, streaming: true)
                let permit = try self.devicePermit(root, row: row)
                // The first step runs inside the frame, so a real select has already retired the
                // admitted deadline here; the frame horizon bounds it from above. Non-fatal, so a
                // regression still reaches the late-select assertions below. — Claude Opus 5.5
                XCTAssertEqual(permit.deadline == nil, variant == "selected-expired",
                               "\(variant): only a real first select retires the deadline")
                let deadline = permit.deadline ?? horizon
                await self.settleDeviceValue(row)
                XCTAssertEqual(try self.speakerOwnerEntry(root, row: row).phase, .confirmed)
                XCTAssertEqual(row.model.lastCommandDetail, "Mac microphone set to Fixture Studio",
                               "Already selected still says it is set")
                XCTAssertEqual(probe.selects, variant == "selected-expired" ? [11] : [])
                XCTAssertEqual(permit.deadline, variant == "selected-expired" ? nil : deadline, "Only a real select retires the deadline")
                if variant == "cancelled" { row.engine.cancelPending() }
                probe.setInputDefault(12)
                row.model.inputs.refresh()
                XCTAssertEqual(row.model.inputs.selected?.uid, DeviceValueProbe.desk.uid, "The command microphone stays Desk")
                XCTAssertEqual(row.model.switchInputMicrophones.systemDefault, 12, "The inventory callback refreshed the destination list")
                XCTAssertEqual(row.model.switchInputMicrophones.selected?.uid, DeviceValueProbe.studio.uid, "Switch input's own choice stays Studio")
                if variant != "observed-timely" { clock.set(deadline + 1) }
                speech.hear("two times", row: row, streaming: true)
                await self.settleDeviceValue(row)
                let entry = try self.speakerOwnerEntry(root, row: row)
                print("DEVICE-VALUE input variant=\(variant) phase=\(entry.phase) requested=\(String(describing: entry.requestedCount)) completed=\(String(describing: entry.completedCount)) selects=\(probe.selects) current=\(probe.currentInput)")
                self.assertOneStart(root, row: row)
                switch variant {
                case "observed-expired":
                    XCTAssertEqual(probe.selects, [], "Never override the newer default after only a readback")
                    XCTAssertEqual(probe.currentInput, 12)
                    XCTAssertEqual(entry.phase, .unknown)
                    XCTAssertEqual(entry.requestedCount, 2); XCTAssertEqual(entry.completedCount, 1)
                case "observed-timely":
                    XCTAssertEqual(probe.selects, [11]); XCTAssertEqual(probe.currentInput, 11)
                    XCTAssertEqual(entry.phase, .confirmed)
                    XCTAssertEqual(entry.requestedCount, 2); XCTAssertEqual(entry.completedCount, 2)
                    // Agent Control's explicit operation: already selected is still plain Confirmed.
                    XCTAssertEqual(row.model.selectConfiguredInput(microphone: Self.studioEntryID.uuidString, valid: { true }), .confirmed)
                    XCTAssertEqual(probe.selects, [11], "and it writes nothing")
                case "selected-expired":
                    XCTAssertEqual(probe.selects, [11, 11], "A real first select keeps its legitimate count")
                    XCTAssertEqual(entry.phase, .confirmed)
                    XCTAssertEqual(entry.requestedCount, 2); XCTAssertEqual(entry.completedCount, 2)
                default: // cancelled
                    XCTAssertEqual(probe.selects, []); XCTAssertEqual(probe.currentInput, 12)
                    XCTAssertEqual(entry.phase, .confirmed, "Cancellation can't erase the completed first result")
                }
            }
        }
    }


    // MARK: Spoken End and Wake first effect (findings 7/8)

    // GPT-6.2 Astra's remaining first-effect review (root-qualified 8 December 2026, findings 7 and 8):
    // a spoken End or Wake, including every count it later gains, may act only on the Codex Voice
    // call its first step saw; an already-off/already-listening observation must not retire the
    // first-effect deadline; and the permission is rechecked at the actual End send / unmute. These
    // drive the REAL GateModel → NativeVoice → VoiceBridge.revalidateEnd owners on fake calls A and
    // B (CommandFixtureVoiceCallPorts). Nothing reaches Codex, a key, AX or audio. One identity read
    // or End activation can be held (off the main thread only) while the test moves the scheduler's
    // injected clock, cancels or replaces the call; close releases it. — Claude Opus 5.5
    private final class VoiceCallWorld: @unchecked Sendable {
        // `retryControls` (finding 7 residual): inside the automatic End retry, after the End
        // control is found and before the production guard and press. — Claude Opus 5.5
        enum Hold { case none, endActivation, identity, retryControls }
        struct Call { let name: String; var microphone: MicrophoneState }
        // What the End send does to the call: it disappears (default), it lingers (slow teardown,
        // so NativeVoice's 2 s confirmation retry runs), or it is replaced in the SAME Codex
        // process by another call before its absence is ever read. — Claude Opus 5.5
        enum AfterEnd { case gone, lingers, replacedBy(Call) }
        static let pid: Int32 = 55_101
        static func token(_ name: String) -> String {
            let n = name == "A" ? "A" : "B"
            return "\(n)0000000-0000-4000-8000-000000000001:\(n)0000000-0000-4000-8000-000000000002:\(pid)"
        }
        private let lock = NSLock()
        private var current: Call?
        private var effects: [String] = []
        private var hold = Hold.none
        private var held: (arrived: XCTestExpectation, release: DispatchSemaphore)?
        private var closed = false
        private var afterEnd = AfterEnd.gone
        private var identityReadable = true
        private var endRefusal: ChatAudioRefusal?
        func refuseEnd(_ reason: ChatAudioRefusal) { locked { endRefusal = reason } }
        init(_ call: Call?, afterEnd: AfterEnd = .gone) { current = call; self.afterEnd = afterEnd }
        // The End ledger can't identify the current call (identity read returns nil).
        func loseIdentity() { locked { identityReadable = false } }
        // Root's follow-up (8 December 2026): the retry's End control is gone or unusable when the
        // press looks for it, or the AXPress itself returns an error. — Claude Opus 5.5
        enum RetryFault { case none, controlGone, pressFails }
        private var retryFault = RetryFault.none
        func failRetry(_ fault: RetryFault) { locked { retryFault = fault } }
        private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
        func hold(_ point: Hold, _ arrived: XCTestExpectation) { locked { hold = point; held = (arrived, DispatchSemaphore(value: 0)) } }
        func release() { locked { held }?.release.signal() }
        func close() { let gate = locked { closed = true; return held }; gate?.release.signal() }
        private func pause(at point: Hold) {
            guard !Thread.isMainThread else { return }
            let gate: (arrived: XCTestExpectation, release: DispatchSemaphore)? = locked {
                guard hold == point, let held, !closed else { return nil }
                hold = .none
                return held
            }
            guard let gate else { return }
            gate.arrived.fulfill()
            gate.release.wait()
        }
        // The user (or Codex) changes the call between or during steps.
        func set(_ call: Call?) { locked { current = call } }
        var log: [String] { locked { effects } }
        var call: Call? { locked { current } }
        private struct StartRefused: Error {}
        var ports: CommandFixtureVoiceCallPorts {
            CommandFixtureVoiceCallPorts(snapshot: { [self] in
                let call = locked { current }
                return VoiceSnapshot(pid: Self.pid, inputRunning: false, recorderRunning: false, microphone: call?.microphone,
                                     accessibilityAllowed: true, endControlAvailable: call != nil, controlsComplete: true)
            }, identity: { [self] in
                pause(at: .identity)
                return locked { identityReadable ? current.map { Self.token($0.name) } : nil }
            }, activateForEnd: { [self] in
                locked { effects.append("activate") }
                pause(at: .endActivation)
                if let reason = locked({ endRefusal }) { throw reason }
            }, sendEnd: { [self] in
                locked {
                    effects.append("end-" + (current?.name ?? "none"))
                    switch afterEnd {
                    case .gone: current = nil
                    case .lingers: break
                    case .replacedBy(let next): current = next
                    }
                }
            }, pressEnd: { [self] _, beforePress in
                // Like VoiceBridge.pressEnd: find a usable End control, run the caller's check, then
                // press. The press is logged against the call present at that moment.
                guard locked({ current != nil && retryFault != .controlGone }) else { throw BridgeError.message("Couldn't find End Voice in Codex.") }
                pause(at: .retryControls)
                try beforePress()
                if locked({ retryFault == .pressFails }) {
                    // An attempted AXPress that errors: logged as attempted, the call unchanged.
                    locked { effects.append("pressFailed-" + (current?.name ?? "none")) }
                    throw BridgeError.message("Couldn't confirm Codex Voice. Check Voice in Codex.")
                }
                locked { effects.append("pressEnd-" + (current?.name ?? "none")); current = nil }
            }, unmute: { [self] _ in
                locked { effects.append("unmute-" + (current?.name ?? "none")); current?.microphone = .listening }
            }, start: { [self] in
                // Start, launch or chat navigation: a repeat must never get here. Logged, then refused,
                // so a regression is a visible assertion failure rather than a crash.
                locked { effects.append("start") }
                throw StartRefused()
            }, clock: { ProcessInfo.processInfo.systemUptime })
        }
    }

    private func withVoiceCallOwner(_ id: String, world: VoiceCallWorld,
        _ body: @MainActor (Row, SpeakerOwnerSpeech, SpeakerOwnerClock) async throws -> Void) async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let runs = Runs()
        let row = try makeRow(id, profile: profile, execution: .voiceCallOwner(ports: world.ports), sink: runs.record)
        let clock = SpeakerOwnerClock()
        row.engine.clock = clock.read
        var caught: Error?
        do { try await body(row, SpeakerOwnerSpeech(), clock) } catch { caught = error }
        world.close()
        await settleVoiceCall(row)
        XCTAssertTrue(runs.values.isEmpty, "The sink never owns spoken End or Wake here")
        // Each Voice action refreshes the shortcut notice, which the boundary refuses (counted, never
        // read from the host). The count depends on the scenario, so it is measured, not asserted.
        let teardown = await teardownProblems(row, runs: runs, expectedShortcutLookups: row.boundary.refusedShortcutLookups)
        XCTAssertEqual(teardown.residue, 0)
        XCTAssertTrue(teardown.problems.isEmpty, teardown.problems.joined(separator: "\n"))
        if let caught { throw caught }
    }
    // Bounded yield-only drain of the Voice task and scheduled steps. NativeVoice's own End
    // confirmation sleeps 0.3 s per read; nothing here adds a delay.
    private func settleVoiceCall(_ row: Row) async {
        // 14 s: an unconfirmed End waits NativeVoice's full 8 s confirmation timeout (finding 7
        // residual variants). The loop still returns as soon as the work drains.
        let end = Diagnostics.now + 14
        while (row.engine.hasPendingWork || row.model.busy) && Diagnostics.now < end { await Task.yield() }
        for _ in 0..<50 { await Task.yield() }
        XCTAssertFalse(row.engine.hasPendingWork)
        XCTAssertFalse(row.model.busy)
    }
    // Highlight, admission, one start and its cue request, and one receipt for one spoken root.
    private func assertSpokenAdmission(_ root: UUID, phrase: String, row: Row) {
        let shown = PhraseHighlights.Cache().runs(in: row.model.transcript, patterns: row.model.phrasePatterns,
            accepted: row.model.customTranscriptHighlights, commandPrefix: row.model.transcriptCommandPrefix)
        XCTAssertTrue(shown.contains { $0.kind != nil && $0.text.lowercased().contains(phrase.lowercased()) },
                      "\(phrase) is highlighted: \(shown)")
        XCTAssertEqual(row.boundary.lifecycle.filter { $0.root == root && $0.event == "start" }.count, 1, "One start")
        XCTAssertEqual(row.boundary.startCues.filter { $0.root == root }.count, 1, "One start cue request")
        XCTAssertFalse(row.boundary.lifecycle.contains { $0.root == root && $0.event == "sink" })
    }

    // Finding 7, between steps. “Bye Chat” streams, then the SAME occurrence gains “two times”.
    //  noCall-late:      no call → an observation, so the deadline stays; after expiry the count can't
    //                    end newly appeared call B.
    //  noCall-timely:    no call, then B appears before expiry: the occurrence is bound to “no call”,
    //                    so the count refuses B (fresh speech is the way to end B).
    //  ended-continuation: a real End of A retires expiry; the count after expiry runs and finds A
    //                    gone (a valid no-op continuation, confirmed 2/2).
    //  ended-replaced:   after a real End of A, replacement B appears; the count refuses B.
    //  fresh:            no call, B appears, then a NEW “Bye Chat” utterance ends B (its own root).
    //  manual:           the End button path (no receipt) still ends B; with no call it is a no-op.
    // — Claude Opus 5.5
    func testSpokenEndBindsItsFirstCallAndOnlyARealEndRetiresTheDeadline() async throws {
        let end = PhraseSlot.sleepPhrase.rawValue
        for variant in ["noCall-late", "noCall-timely", "ended-continuation", "ended-replaced", "fresh", "manual"] {
            let startsWithA = variant.hasPrefix("ended")
            let world = VoiceCallWorld(startsWithA ? .init(name: "A", microphone: .listening) : nil)
            try await withVoiceCallOwner("spoken-end-" + variant, world: world) { row, speech, clock in
                if variant == "manual" {
                    // An ordinary non-command frame switches H Chat on, as listening does, before
                    // the End button is pressed.
                    speech.hear("thanks", row: row)
                    row.model.manualMute()
                    await self.settleVoiceCall(row)
                    XCTAssertEqual(world.log, [], "A manual End with no call is a no-op")
                    world.set(.init(name: "B", microphone: .listening))
                    row.model.manualMute()
                    await self.settleVoiceCall(row)
                    XCTAssertEqual(world.log, ["activate", "end-B"], "The End button still ends the current call")
                    return
                }
                let root = try speech.say("Bye Chat", row: row, action: end, deadline: Diagnostics.now + 30, streaming: true)
                let permit = try self.devicePermit(root, row: row)
                let deadline = try XCTUnwrap(permit.deadline, "\(variant): a finite first-effect deadline")
                await self.settleVoiceCall(row)
                self.assertSpokenAdmission(root, phrase: "Bye Chat", row: row)
                XCTAssertEqual(try self.speakerOwnerEntry(root, row: row).phase, .confirmed, "\(variant): the first step confirms")
                XCTAssertEqual(permit.deadline, startsWithA ? nil : deadline,
                               "\(variant): only a real End send retires the first-effect deadline")
                world.set(.init(name: "B", microphone: .listening))
                if variant == "fresh" {
                    let second = try speech.say("Bye Chat", row: row, action: end, reset: true, streaming: true)
                    await self.settleVoiceCall(row)
                    XCTAssertNotEqual(second, root)
                    self.assertSpokenAdmission(second, phrase: "Bye Chat", row: row)
                    XCTAssertEqual(world.log, ["activate", "end-B"], "Independent later speech ends the new call")
                    XCTAssertEqual(try self.speakerOwnerEntry(second, row: row).phase, .confirmed)
                    return
                }
                if variant == "noCall-late" || variant == "ended-continuation" { clock.set(deadline + 1) }
                if variant == "ended-continuation" { world.set(nil) }
                speech.hear("two times", row: row, streaming: true)
                await self.settleVoiceCall(row)
                let entry = try self.speakerOwnerEntry(root, row: row)
                print("SPOKEN-END variant=\(variant) phase=\(entry.phase) requested=\(String(describing: entry.requestedCount)) completed=\(String(describing: entry.completedCount)) log=\(world.log)")
                XCTAssertEqual(row.boundary.lifecycle.filter { $0.event == "start" }.map(\.root), [root], "One root, one start")
                XCTAssertEqual(entry.requestedCount, 2)
                switch variant {
                case "ended-continuation":
                    XCTAssertEqual(world.log, ["activate", "end-A"], "One real End; the continuation finds A gone")
                    XCTAssertEqual(entry.phase, .confirmed); XCTAssertEqual(entry.completedCount, 2)
                case "ended-replaced":
                    XCTAssertEqual(world.log, ["activate", "end-A"], "The count must not end replacement call B")
                    XCTAssertEqual(world.call?.name, "B")
                    XCTAssertEqual(entry.phase, .unknown); XCTAssertEqual(entry.completedCount, 1)
                default: // noCall-late, noCall-timely
                    XCTAssertEqual(world.log, [], "\(variant): an observed no-call End never authorizes ending a later call")
                    XCTAssertEqual(world.call?.name, "B")
                    XCTAssertEqual(entry.phase, .unknown); XCTAssertEqual(entry.completedCount, 1)
                }
            }
        }
    }

    // Finding 7, inside one step: the End's permission is rechecked at the send, after the native
    // read and the 0.2 s activation (held here). The within-step same-call check is unchanged.
    // — Claude Opus 5.5
    func testSpokenEndRechecksPermissionAtTheEndSend() async throws {
        let end = PhraseSlot.sleepPhrase.rawValue
        for variant in ["expired", "cancelled", "replaced", "input", "desktop", "inTime"] {
            let world = VoiceCallWorld(.init(name: "A", microphone: .listening))
            try await withVoiceCallOwner("spoken-end-send-" + variant, world: world) { row, speech, clock in
                let arrived = self.expectation(description: "\(variant): End reached its activation")
                world.hold(.endActivation, arrived)
                let root = try speech.say("Bye Chat", row: row, action: end, deadline: Diagnostics.now + 30, streaming: true)
                let deadline = try XCTUnwrap(try self.devicePermit(root, row: row).deadline)
                await self.fulfillment(of: [arrived], timeout: 5)
                switch variant {
                case "expired": clock.set(deadline + 1)
                case "cancelled": row.engine.cancelPending()
                case "input": world.refuseEnd(.input)
                case "desktop": world.refuseEnd(.desktop)
                case "replaced": world.set(.init(name: "B", microphone: .listening))
                default: break
                }
                world.release()
                await self.settleVoiceCall(row)
                let entry = try self.speakerOwnerEntry(root, row: row)
                print("SPOKEN-END-SEND variant=\(variant) phase=\(entry.phase) log=\(world.log)")
                self.assertSpokenAdmission(root, phrase: "Bye Chat", row: row)
                switch variant {
                case "inTime":
                    XCTAssertEqual(world.log, ["activate", "end-A"]); XCTAssertEqual(entry.phase, .confirmed)
                case "input", "desktop":
                    XCTAssertEqual(world.log, ["activate"])
                    XCTAssertEqual(world.call?.name, "A")
                    XCTAssertEqual(entry.phase, .failedBeforeDispatch)
                    XCTAssertEqual(row.model.lastCommandMessage, "End Voice · Couldn’t run")
                    XCTAssertEqual(row.model.lastCommandDetail, variant == "input"
                        ? "A key press or click interrupted the command." : "The Mac desktop wasn’t available.")
                    XCTAssertNil(row.model.error, "A Voice refusal must not leave a second error on Home")
                case "expired":
                    XCTAssertEqual(world.log, ["activate"], "Expired during activation: no End")
                    XCTAssertEqual(world.call?.name, "A")
                    XCTAssertEqual(entry.phase, .failedBeforeDispatch)
                case "cancelled":
                    XCTAssertEqual(world.log, ["activate"], "Cancelled during activation: no End")
                    XCTAssertEqual(world.call?.name, "A")
                    XCTAssertEqual(entry.phase, .superseded)
                default: // replaced: the existing same-call check still refuses
                    XCTAssertEqual(world.log, ["activate"]); XCTAssertEqual(world.call?.name, "B")
                    XCTAssertEqual(entry.phase, .unknown)
                }
            }
        }
    }

    // Finding 7 residual (root, 8 December 2026; original finding GPT-6.2 Astra, retry edge found by
    // GPT-6.1 Sol). After a spoken “Bye Chat” really sends End to call A, NativeVoice keeps reading for
    // A's absence and, after 2 s, retries the End button once. That retry must reach only A.
    //  same-call-slow:   A tears down slowly; the retry presses A again and the End confirms.
    //  replacement:      call B replaces A in the same Codex process before any absence is read; the
    //                    retry must not press B. The first End was really sent, so the honest
    //                    result is unknown (End unconfirmed), never “failed before dispatch”.
    //  replaced-at-retry: A lingers; B replaces it after the retry found its End control; the
    //                    production check right before the press refuses B.
    //  identity-lost:    A lingers but can no longer be identified at the retry: no press.
    //  cancelled:        the occurrence is cancelled before the retry presses: no press.
    //  manual-slow / manual-replaced: the End button keeps its unbound behaviour and retries the
    //                    current End control, exactly as before.
    //  control-gone / press-fails (root's follow-up): the retry's End control can't be found, or the
    //                    admitted AXPress of A errors. The first End was sent, so the result stays
    //                    unknown through GateModel's generic path, never “failed before dispatch”.
    // — Claude Opus 5.5
    func testSpokenEndRetryPressesOnlyTheOriginalCall() async throws {
        let end = PhraseSlot.sleepPhrase.rawValue
        let b = VoiceCallWorld.Call(name: "B", microphone: .listening)
        for variant in ["same-call-slow", "replacement", "replaced-at-retry", "identity-lost", "cancelled",
                        "control-gone", "press-fails", "manual-slow", "manual-replaced"] {
            let after: VoiceCallWorld.AfterEnd = variant.hasSuffix("replacement") || variant == "manual-replaced" ? .replacedBy(b) : .lingers
            let world = VoiceCallWorld(.init(name: "A", microphone: .listening), afterEnd: after)
            try await withVoiceCallOwner("spoken-end-retry-" + variant, world: world) { row, speech, _ in
                let held = ["replaced-at-retry", "identity-lost", "cancelled"].contains(variant)
                let arrived = self.expectation(description: "\(variant): the End retry found its control")
                if held { world.hold(.retryControls, arrived) } else { arrived.fulfill() }
                if variant.hasPrefix("manual") {
                    speech.hear("thanks", row: row)
                    row.model.manualMute()
                    await self.fulfillment(of: [arrived], timeout: 10)
                    await self.settleVoiceCall(row)
                    print("SPOKEN-END-RETRY variant=\(variant) log=\(world.log)")
                    XCTAssertEqual(world.log, ["activate", "end-A", variant == "manual-slow" ? "pressEnd-A" : "pressEnd-B"],
                                   "\(variant): the End button's retry is unchanged")
                    return
                }
                if variant == "control-gone" { world.failRetry(.controlGone) }
                if variant == "press-fails" { world.failRetry(.pressFails) }
                let root = try speech.say("Bye Chat", row: row, action: end, deadline: Diagnostics.now + 30, streaming: true)
                await self.fulfillment(of: [arrived], timeout: 10)
                switch variant {
                case "replaced-at-retry": world.set(b)
                case "identity-lost": world.loseIdentity()
                case "cancelled": row.engine.cancelPending()
                default: break
                }
                world.release()
                await self.settleVoiceCall(row)
                let entry = try self.speakerOwnerEntry(root, row: row)
                print("SPOKEN-END-RETRY variant=\(variant) phase=\(entry.phase) log=\(world.log)")
                self.assertSpokenAdmission(root, phrase: "Bye Chat", row: row)
                XCTAssertFalse(world.log.contains("pressEnd-B"), "\(variant): never End a replacement call")
                XCTAssertFalse(world.log.contains("start"))
                if variant == "same-call-slow" {
                    XCTAssertEqual(world.log, ["activate", "end-A", "pressEnd-A"], "The same slow call keeps its one retry")
                    XCTAssertNil(world.call); XCTAssertEqual(entry.phase, .confirmed)
                } else if variant == "press-fails" {
                    XCTAssertEqual(world.log, ["activate", "end-A", "pressFailed-A"], "The admitted retry targeted A only")
                    XCTAssertEqual(world.call?.name, "A")
                    XCTAssertEqual(entry.phase, .unknown, "A failed retry press after a sent End stays unknown")
                } else {
                    XCTAssertEqual(world.log, ["activate", "end-A"], "\(variant): the original End only, no retry press")
                    XCTAssertEqual(world.call?.name, variant == "replacement" || variant == "replaced-at-retry" ? "B" : "A")
                    XCTAssertEqual(entry.phase, .unknown, "\(variant): End was sent but not confirmed; never a pre-dispatch failure")
                }
            }
        }
    }

    // R6 Show Voice (finding by GPT-6.2 Astra, Claude Fable 5.2 and Gemini 4 Neon): the real speech
    // owner (GateModel.repeatShowVoice → ShowVoiceCommand.perform) on fake ports. No call is read,
    // no URL opened, nothing focused. `open` follows VoiceBridge.openChat's order. — Claude Opus 5.5
    @MainActor private final class ShowVoiceWorld {
        var call: VoicePeerCall?
        var history: VoiceTimeline.RecentChat = .none
        var app: ShowVoiceCommand.App? = .init(pid: 42, launch: Date(timeIntervalSince1970: 1_000))
        var input: [UInt32] = [1, 2, 3, 4]
        var shown = true
        var throwsAfterSend = false
        var urls: [String] = []
        var afterSend: () -> Void = {}
        var ports: ShowVoiceCommand.Ports {
            .init(
                resolve: { [unowned self] in call.map { .init(status: .active, call: $0) } ?? .init(status: .inactive) },
                recent: { [unowned self] in history },
                application: { [unowned self] in app },
                input: { [unowned self] in input },
                frontmost: { [unowned self] in app?.pid },
                title: { _ in "Voice chat" },
                revalidate: { _ in true },
                open: { [unowned self] _, link, beforeOpen, didOpen, stillValid, beforeFocus, axValid in
                    guard beforeOpen() else { return false }
                    urls.append(link.lastPathComponent)
                    afterSend()
                    if throwsAfterSend { return false }
                    didOpen()
                    guard stillValid(), await beforeFocus(), stillValid(), axValid() else { return false }
                    return true
                },
                processAndInputUnchanged: { _ in { @Sendable in true } },
                confirm: { [unowned self] _, _, _ in shown })
        }
    }
    //  confirmed:      positive readback → Confirmed.
    //  wrong-chat:     frontmost but another chat selected → Sent (submitted), not Confirmed.
    //  thrown:         the URL may have been sent, then threw → unknown; the journal refuses fallback.
    //  expired:        expiry before the send edge → no URL, failedBeforeDispatch (fallback allowed).
    //  cancelled:      cancelled before the send → no URL, superseded.
    //  replaced-count: “Show voice two times”; call B replaces A before the count → one URL (A).
    //  launched-count: absent-app history launches Codex (Sent); the count refuses the launched
    //                  process → one URL, root unknown, no fallback.
    func testShowVoiceReportsOnlyWhatItVerified() async throws {
        let action = PhraseSlot.showVoicePhrase.rawValue
        let a = UUID(), b = UUID(), last = UUID()
        func call(_ thread: UUID) -> VoicePeerCall { VoicePeerCall(token: "\(thread):\(UUID()):42")! }
        for variant in ["confirmed", "wrong-chat", "thrown", "expired", "cancelled", "replaced-count", "launched-count"] {
            guard let profile = try regressionProfile() else { return }
            Diagnostics.beginCommandFixtureScope()
            defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
            let world = ShowVoiceWorld()
            world.call = variant == "launched-count" ? nil : call(a)
            if variant == "launched-count" {
                world.app = nil; world.history = .thread(last)
                world.afterSend = { world.app = .init(pid: 99, launch: Date(timeIntervalSince1970: 3_000)) }
            }
            if variant == "wrong-chat" { world.shown = false }
            if variant == "thrown" { world.throwsAfterSend = true }
            if variant == "replaced-count" { world.afterSend = { world.call = call(b) } }
            let runs = Runs()
            let row = try makeRow("show-voice-" + variant, profile: profile, execution: .showVoiceOwner(ports: world.ports), sink: runs.record)
            let clock = SpeakerOwnerClock()
            row.engine.clock = clock.read
            let speech = SpeakerOwnerSpeech()
            // Active variants record a stable fixture session on the receipt. With a nil session the
            // journal answers "ambiguous" before reading the phase, so a fallback check would prove
            // nothing. Absent-app history keeps no session and asserts that ambiguity.
            // — Claude Opus 5.5
            let session = variant == "launched-count" ? nil : "fixture-thread:show-voice-call"
            if let session { row.model.commandFixtureVoicePresence(.active, session: session) }
            let counted = variant.hasSuffix("-count")
            let root = try speech.say(counted ? "Show voice two times" : "Show voice", row: row, action: action, deadline: Diagnostics.now + 30)
            // Before the owner's task runs (same main actor): expire or cancel this root.
            if variant == "expired", let deadline = try devicePermit(root, row: row).deadline { clock.set(deadline + 1) }
            if variant == "cancelled" { row.engine.cancelPending() }
            await settleVoiceCall(row)
            let entry = try speakerOwnerEntry(root, row: row)
            let journal = SpokenCommandJournal(directory: row.directory.appendingPathComponent("CommandReceipts", isDirectory: true))
            XCTAssertEqual(entry.session, session, "\(variant): the receipt carries the fixture session, not a guess")
            // A matching later claim, anchored to the receipt's own time. decide returns the stored
            // phase for anything but failedBeforeDispatch, so the exact phase is asserted below.
            let fallback = try journal.decide(action: action, target: entry.target, session: session ?? "absent-app", frame: UUID(),
                                              from: entry.at - 1, through: entry.at + 1, allowFallback: true)
            print("SHOW-VOICE variant=\(variant) phase=\(entry.phase) urls=\(world.urls) fallback=\(fallback)")
            XCTAssertTrue(runs.values.isEmpty, "The sink never owns Show Voice here")
            let marks = row.model.commandOutcomeHighlights
            let presented = PhraseHighlights.Cache().runs(in: row.model.transcript, patterns: row.model.phrasePatterns,
                accepted: marks, commandPrefix: row.model.transcriptCommandPrefix)
            XCTAssertEqual(presented.filter(\.skipped).map(\.text), variant == "expired" ? ["Show voice"] : [], variant)
            if variant == "expired" {
                XCTAssertTrue(row.model.lastCommandMessage?.hasSuffix("but didn’t run because it came too late.") == true)
            } else {
                XCTAssertFalse((row.model.lastCommandMessage ?? "").contains("didn’t run because"), variant)
            }
            switch variant {
            case "confirmed": XCTAssertEqual(entry.phase, .confirmed); XCTAssertEqual(world.urls, [a.uuidString.lowercased()])
            case "wrong-chat": XCTAssertEqual(entry.phase, .submitted, "Frontmost on another chat is Sent, not Confirmed")
            case "thrown":
                XCTAssertEqual(entry.phase, .unknown, "A possible send is never failedBeforeDispatch")
                XCTAssertEqual(world.urls.count, 1)
            case "expired":
                XCTAssertEqual(world.urls, [], "Expired before the send edge: no URL")
                XCTAssertEqual(entry.phase, .failedBeforeDispatch)
            case "cancelled":
                XCTAssertEqual(world.urls, [], "Cancelled before the send: no URL")
                XCTAssertEqual(entry.phase, .superseded)
            case "replaced-count":
                XCTAssertEqual(world.urls, [a.uuidString.lowercased()], "The count never navigates to replacement call B")
                XCTAssertEqual(entry.phase, .unknown, "One real step then a refused count: unknown, not a pre-dispatch failure")
            default: // launched-count
                XCTAssertEqual(world.urls, [last.uuidString.lowercased()], "The count refuses the process this request launched")
                XCTAssertEqual(entry.phase, .unknown)
            }
            // Exact journal answers: a possible send is never granted a fallback; only the
            // pre-dispatch expiry is (the positive control that this claim can succeed at all).
            let expected = ["confirmed": "confirmed", "wrong-chat": "submitted", "thrown": "unknown", "expired": "fallbackGranted",
                            "cancelled": "superseded", "replaced-count": "unknown", "launched-count": "ambiguous"]
            XCTAssertEqual(fallback, expected[variant], "\(variant): the matching later claim's answer")
            let teardown = await teardownProblems(row, runs: runs)
            XCTAssertEqual(teardown.residue, 0)
            XCTAssertTrue(teardown.problems.isEmpty, teardown.problems.joined(separator: "\n"))
        }
    }

    // Keep common Open/Show phrases silent until the target resolves. Exercise the real detector,
    // queue, transfer and journal with only the resolved app ports replaced. A known launch may
    // still fail after the cue, but an unverified target never starts. — GPT-6.2 Astra
    func testAppCueBelongsToAnAdmittedResolvedTarget() async throws {
        let variants: [(String, String, Int)] = [
            ("bare-open", "Open", 0), ("bare-show", "Show", 0),
            ("prose", "Show a banner and it", 0), ("unknown", "Open app Unknown Lantern", 0),
            ("ambiguous", "Open app Fixture Editor", 0), ("verify-failed", "Open app Fixture Editor", 0),
            ("expired", "Open app Fixture Editor", 0), ("cancelled", "Open app Fixture Editor", 0),
            ("activate-failed", "Switch app Fixture Editor", 1), ("open-failed", "Open app Fixture Editor", 1),
            ("running", "Open app Fixture Editor", 1), ("alias", "Show Pencil", 1),
            ("excluded-native", "Open app Live", 0), ("allowed-ableton", "Open app Ableton", 1),
            ("fuzzy", "Open app Fixture Editer", 1), ("count", "Open app Fixture Editor two times", 2)
        ]
        for (variant, text, effects) in variants {
            guard let profile = try regressionProfile() else { return }
            Diagnostics.beginCommandFixtureScope()
            defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
            let runs = Runs(), clock = SpeakerOwnerClock()
            let installed = ["open-failed", "verify-failed"].contains(variant)
            let ableton = variant == "excluded-native" || variant == "allowed-ableton"
            let app = AppCandidate(id: ableton ? "com.ableton.live" : "fixture.editor", names: ableton ? ["Live"] : ["Fixture Editor"],
                url: URL(fileURLWithPath: "/Fixture/Editor.app"), pid: installed ? nil : getpid())
            let other = AppCandidate(id: "fixture.other", names: app.names, url: nil, pid: getpid() + 1)
            var attempts: [String] = [], verifications = 0
            weak var boundary: CommandFixtureIsolation?
            let row = try makeRow("app-cue-" + variant, profile: profile, appFixture: { desktop in
                desktop.running = { installed ? [] : variant == "ambiguous" ? [app, other] : [app] }
                desktop.installed = { installed ? [app] : [] }
                desktop.verify = { target in
                    verifications += 1
                    XCTAssertEqual(target.id, app.id)
                    XCTAssertTrue(boundary?.startCues.isEmpty == true, "The cue must follow path verification")
                    return variant != "verify-failed"
                }
                desktop.activate = { target in
                    XCTAssertFalse(installed)
                    XCTAssertEqual(boundary?.startCues.count, 1, "A cue must already exist at activation")
                    attempts.append(target.id)
                    return variant != "activate-failed"
                }
                desktop.open = { target in
                    XCTAssertTrue(installed)
                    XCTAssertEqual(boundary?.startCues.count, 1, "A cue must already exist at launch")
                    attempts.append(target.id)
                    return variant != "open-failed"
                }
            }, execution: .appOwner, soundEffects: true, preparePreferences: {
                UserDefaults.standard.set(ableton ? [:] : [app.id: ["Pencil"]], forKey: AppNameSpellings.defaultsKey)
            }, sink: runs.record)
            boundary = row.boundary
            row.engine.clock = clock.read
            // Preload only the fake catalogue, then let the production measured quiet close the
            // name. Expiry and cancellation happen before the queued main-actor task can run.
            _ = await row.model.desktopCommands.spellingChoices()
            let speech = SpeakerOwnerSpeech()
            speech.hear(text, row: row)
            let now = Diagnostics.now
            row.model.commandFixtureQuiet(seconds: 1, capturedAt: now + 1,
                inputTime: 2.0 + Double(PhraseMatcher.words(text).count) * 0.15, deadline: now + 5, nativeCustomGrouping: false)
            if variant == "expired" || variant == "cancelled" {
                let root = try XCTUnwrap(row.boundary.schedulerAdmissions.first { $0.action == "app" }?.id, variant)
                if variant == "expired" {
                    let deadline = try XCTUnwrap(try devicePermit(root, row: row).deadline)
                    clock.set(deadline + 1)
                } else { row.engine.cancelPending() }
            }
            let until = Diagnostics.now + 3
            while row.engine.hasPendingWork && Diagnostics.now < until { await Task.yield() }
            XCTAssertFalse(row.engine.hasPendingWork, variant)
            XCTAssertTrue(runs.values.isEmpty, variant)
            XCTAssertEqual(attempts, Array(repeating: app.id, count: effects), variant)
            XCTAssertEqual(verifications, installed ? 1 : 0, variant)
            let roots = row.boundary.schedulerAdmissions.filter { $0.action == "app" }.map(\.id)
            if effects > 0 || ["expired", "cancelled", "verify-failed", "unknown", "ambiguous"].contains(variant) {
                XCTAssertEqual(roots.count, 1, variant)
            }
            if effects > 0 {
                let root = try XCTUnwrap(roots.first, variant)
                assertOneStart(root, row: row)
                let slot: PhraseSlot = variant == "activate-failed" ? .switchAppPhrase : .openAppPhrase
                XCTAssertEqual(row.boundary.startCues.first?.cue, slot.cue.rawValue, variant)
                let entry = try speakerOwnerEntry(root, row: row)
                XCTAssertEqual(entry.phase, variant.hasSuffix("-failed") ? .unknown : .confirmed, variant)
            } else {
                XCTAssertTrue(row.boundary.startCues.isEmpty, variant)
                XCTAssertFalse(row.boundary.lifecycle.contains { $0.event == "start" }, variant)
            }
            let teardown = await teardownProblems(row, runs: runs)
            XCTAssertEqual(teardown.residue, 0, variant)
            XCTAssertTrue(teardown.problems.isEmpty, teardown.problems.joined(separator: "\n"))
        }
    }

    // Finding 8, between steps. “Hello Chat” streams, then the SAME occurrence gains “two times”.
    //  listening-late:     A already listening → an observation keeps the deadline; after expiry
    //                      (A gone) the count does nothing.
    //  listening-noCall:   A listening, then A ends before expiry: the count may not start a call.
    //  unmute-continuation: a real unmute of A retires expiry; A is muted again and the count
    //                      after expiry unmutes the SAME call A.
    //  unmute-replaced:    after a real unmute of A, replacement B (muted) is never unmuted.
    //  listening-replaced: A listening (bound), replacement B muted before expiry: refused.
    //  fresh:              A listening, then B muted and a NEW “Hello Chat” unmutes B (its own root).
    // Refused counts never end or touch the call. — Claude Opus 5.5
    func testSpokenWakeRepeatsActOnlyOnTheFirstCall() async throws {
        let wake = PhraseSlot.wakePhrase.rawValue
        for variant in ["listening-late", "listening-noCall", "unmute-continuation", "unmute-replaced", "listening-replaced", "fresh"] {
            let unmutes = variant.hasPrefix("unmute")
            let world = VoiceCallWorld(.init(name: "A", microphone: unmutes ? .muted : .listening))
            try await withVoiceCallOwner("spoken-wake-" + variant, world: world) { row, speech, clock in
                let root = try speech.say("Hello Chat", row: row, action: wake, deadline: Diagnostics.now + 30, streaming: true)
                let permit = try self.devicePermit(root, row: row)
                let deadline = try XCTUnwrap(permit.deadline, "\(variant): a finite first-effect deadline")
                await self.settleVoiceCall(row)
                self.assertSpokenAdmission(root, phrase: "Hello Chat", row: row)
                XCTAssertEqual(try self.speakerOwnerEntry(root, row: row).phase, .confirmed, "\(variant): the first step confirms")
                XCTAssertEqual(permit.deadline, unmutes ? nil : deadline,
                               "\(variant): only a real unmute/Start retires the first-effect deadline")
                XCTAssertEqual(world.log, unmutes ? ["unmute-A"] : [])
                switch variant {
                case "listening-late": world.set(nil); clock.set(deadline + 1)
                case "listening-noCall": world.set(nil)
                case "unmute-continuation": world.set(.init(name: "A", microphone: .muted)); clock.set(deadline + 1)
                default: world.set(.init(name: "B", microphone: .muted))
                }
                if variant == "fresh" {
                    let second = try speech.say("Hello Chat", row: row, action: wake, reset: true, streaming: true)
                    await self.settleVoiceCall(row)
                    XCTAssertNotEqual(second, root)
                    self.assertSpokenAdmission(second, phrase: "Hello Chat", row: row)
                    XCTAssertEqual(world.log, ["unmute-B"], "Independent later speech unmutes the new call")
                    XCTAssertEqual(try self.speakerOwnerEntry(second, row: row).phase, .confirmed)
                    return
                }
                speech.hear("two times", row: row, streaming: true)
                await self.settleVoiceCall(row)
                let entry = try self.speakerOwnerEntry(root, row: row)
                print("SPOKEN-WAKE variant=\(variant) phase=\(entry.phase) requested=\(String(describing: entry.requestedCount)) completed=\(String(describing: entry.completedCount)) log=\(world.log)")
                XCTAssertEqual(row.boundary.lifecycle.filter { $0.event == "start" }.map(\.root), [root], "One root, one start")
                XCTAssertEqual(entry.requestedCount, 2)
                switch variant {
                case "unmute-continuation":
                    XCTAssertEqual(world.log, ["unmute-A", "unmute-A"], "A real first unmute keeps its same-call count")
                    XCTAssertEqual(entry.phase, .confirmed); XCTAssertEqual(entry.completedCount, 2)
                case "unmute-replaced", "listening-replaced":
                    XCTAssertEqual(world.log, unmutes ? ["unmute-A"] : [], "\(variant): replacement B is never unmuted")
                    XCTAssertEqual(world.call?.name, "B"); XCTAssertEqual(world.call?.microphone, .muted)
                    XCTAssertEqual(entry.phase, .unknown); XCTAssertEqual(entry.completedCount, 1)
                default: // listening-late, listening-noCall
                    XCTAssertEqual(world.log, [], "\(variant): a repeat never starts, launches or navigates")
                    XCTAssertNil(world.call)
                    XCTAssertEqual(entry.phase, .unknown); XCTAssertEqual(entry.completedCount, 1)
                }
            }
        }
    }

    // Finding 8, inside one step: the unmute's identity read is held while the scheduler clock
    // passes the deadline or the occurrence is cancelled. No unmute, and the call is left exactly as
    // it was: no End. — Claude Opus 5.5
    func testSpokenWakeRechecksPermissionAtTheUnmute() async throws {
        let wake = PhraseSlot.wakePhrase.rawValue
        for variant in ["expired", "cancelled", "inTime"] {
            let world = VoiceCallWorld(.init(name: "A", microphone: .muted))
            try await withVoiceCallOwner("spoken-wake-unmute-" + variant, world: world) { row, speech, clock in
                let arrived = self.expectation(description: "\(variant): the unmute reached its identity read")
                world.hold(.identity, arrived)
                let root = try speech.say("Hello Chat", row: row, action: wake, deadline: Diagnostics.now + 30, streaming: true)
                let deadline = try XCTUnwrap(try self.devicePermit(root, row: row).deadline)
                await self.fulfillment(of: [arrived], timeout: 5)
                if variant == "expired" { clock.set(deadline + 1) }
                if variant == "cancelled" { row.engine.cancelPending() }
                world.release()
                await self.settleVoiceCall(row)
                let entry = try self.speakerOwnerEntry(root, row: row)
                print("SPOKEN-WAKE-UNMUTE variant=\(variant) phase=\(entry.phase) log=\(world.log)")
                self.assertSpokenAdmission(root, phrase: "Hello Chat", row: row)
                if variant == "inTime" {
                    XCTAssertEqual(world.log, ["unmute-A"]); XCTAssertEqual(entry.phase, .confirmed)
                } else {
                    XCTAssertEqual(world.log, [], "\(variant): no unmute, and never an End of the call")
                    XCTAssertEqual(world.call?.name, "A"); XCTAssertEqual(world.call?.microphone, .muted)
                    XCTAssertNotEqual(entry.phase, .confirmed)
                }
            }
        }
    }

    // Finding 9 (GPT-6.2 Astra, root-qualified 8 December 2026): one fake Spotify for the real spoken
    // owners (GateModel → SpotifyVoiceVolume's serial queue → SpotifyVolumeSession). `current` names
    // the running player, "1" or "2", and each has its own volume. Writes go through the production
    // SpotifyVolumeWrite.perform comparison with the same per-write process guard as
    // SpotifyVolumeControl.write. The lease receipt is in memory. One read or write can be held, off
    // the main thread only, while the test revises, cancels, restarts the player or moves the
    // injected clock; close releases it. Nothing sends an Apple event. — Claude Opus 5.5
    private final class SpotifyPlayerProbe: @unchecked Sendable {
        enum Hold { case none, read, write }
        private let lock = NSLock()
        private var current = "1"
        private var volumes: [String: Int]
        private var lease: SpotifyVolumeLease?
        private var writeLog: [String] = []
        private var saveCount = 0
        private var hold = Hold.none
        private var held: (arrived: XCTestExpectation, release: DispatchSemaphore)?
        private var closed = false
        init(volume: Int, lease: SpotifyVolumeLease? = nil) { volumes = ["1": volume]; self.lease = lease }
        private func locked<T>(_ body: () -> T) -> T { lock.lock(); defer { lock.unlock() }; return body() }
        func hold(_ point: Hold, _ arrived: XCTestExpectation) { locked { hold = point; held = (arrived, DispatchSemaphore(value: 0)) } }
        func release() { locked { held }?.release.signal() }
        func close() { let gate = locked { closed = true; return held }; gate?.release.signal() }
        private func pause(at point: Hold) {
            guard !Thread.isMainThread else { return }
            let gate: (arrived: XCTestExpectation, release: DispatchSemaphore)? = locked {
                guard hold == point, let held, !closed else { return nil }
                hold = .none
                return held
            }
            guard let gate else { return }
            gate.arrived.fulfill()
            gate.release.wait()
        }
        // Spotify quits and reopens as player 2 at this volume.
        func restartPlayer(volume: Int) { locked { current = "2"; volumes["2"] = volume } }
        var access: SpotifyVolumeSession.Access {
            .init(read: { [self] in
                pause(at: .read)
                return locked { volumes[current] }
            }, write: { [self] value, expected, exact in
                // Like SpotifyVolumeControl.write: the player is taken at the start of the write and
                // every read inside it must still be that player.
                let player = locked { current }
                return try SpotifyVolumeWrite.perform(value, expected: expected, read: { [self] in
                    let (now, level) = locked { (current, volumes[current]) }
                    guard now == player else { throw SpotifyControlError.volumeChanged }
                    return level
                }, exact: exact, set: { [self] requested in
                    locked { writeLog.append("\(player):\(requested)"); volumes[player] = requested }
                    pause(at: .write)
                })
            }, load: { [self] in locked { lease } },
               save: { [self] value in locked { lease = value; saveCount += 1 } },
               player: { [self] in locked { "fixture-spotify-" + current } })
        }
        var writes: [String] { locked { writeLog } }
        var saves: Int { locked { saveCount } }
        var savedLease: SpotifyVolumeLease? { locked { lease } }
        func volume(of player: String) -> Int? { locked { volumes[player] } }
    }

    private func withSpotifyVolumeOwner(_ id: String, probe: SpotifyPlayerProbe,
        _ body: @MainActor (Row, SpeakerOwnerSpeech, SpeakerOwnerClock) async throws -> Void) async throws {
        guard let profile = try regressionProfile() else { return }
        Diagnostics.beginCommandFixtureScope()
        defer { Diagnostics.shared.flush(); Diagnostics.endCommandFixtureScope() }
        let runs = Runs()
        let row = try makeRow(id, profile: profile, execution: .spotifyVolumeOwner(access: probe.access), sink: runs.record)
        let clock = SpeakerOwnerClock()
        row.engine.clock = clock.read
        var caught: Error?
        do { try await body(row, SpeakerOwnerSpeech(), clock) } catch { caught = error }
        probe.close()
        await settleDeviceValue(row)
        XCTAssertTrue(runs.values.isEmpty, "The sink never owns spoken Spotify volume here")
        let teardown = await teardownProblems(row, runs: runs)
        XCTAssertEqual(teardown.residue, 0)
        XCTAssertTrue(teardown.problems.isEmpty, teardown.problems.joined(separator: "\n"))
        if let caught { throw caught }
    }

    // Finding 9, between steps. Each variant says “Spotify volume forty” (or “plus ten”) once: one
    // root, one start. A revision appends “five” (or “two times”) to the SAME occurrence. Expiry is
    // the step's own admitted deadline, moved past only on the injected scheduler clock.
    //  observed-expired:  already 40 → a confirmation with no player write keeps the deadline; after
    //                     expiry “forty five” must not make a first write.
    //  observed-timely:   the same correction before expiry writes 45.
    //  wrote-expired:     a real first write (70 → 40) retires expiry; the later correction still writes.
    //  lease-noop:        already 40 under a saved lowered lease: the manual-override save still happens
    //                     (a real policy effect) but is not a player write, so after expiry the
    //                     correction can't write.
    //  observed-replaced: already 40 on player 1, then Spotify restarts as player 2, before expiry. The
    //                     occurrence is bound to player 1, so the correction refuses player 2.
    //  wrote-replaced:    a real write on player 1, then player 2: the correction refuses player 2.
    //  fresh:             already 40, expired, Spotify restarted: a NEW utterance sets player 2.
    //  relative-count:    “plus ten” then “two times”: the real first write lets the count run on the
    //                     same player after expiry.
    // — Claude Opus 5.5
    func testSpokenSpotifyVolumeKeepsItsDeadlineAndPlayerBetweenSteps() async throws {
        let spotify = PhraseSlot.spotifyVolumePhrase.rawValue
        let variants = ["observed-expired", "observed-timely", "wrote-expired", "lease-noop",
                        "observed-replaced", "wrote-replaced", "fresh", "relative-count"]
        for variant in variants {
            let wrote = ["wrote-expired", "wrote-replaced", "relative-count"].contains(variant)
            let lowered = SpotifyVolumeLease(original: 80, applied: 40, confirmed: true, cap: 40)
            let probe = SpotifyPlayerProbe(volume: variant == "relative-count" ? 50 : wrote ? 70 : 40,
                                           lease: variant == "lease-noop" ? lowered : nil)
            try await withSpotifyVolumeOwner("spotify-volume-" + variant, probe: probe) { row, speech, clock in
                let phrase = variant == "relative-count" ? "Spotify volume plus ten" : "Spotify volume forty"
                let root = try speech.say(phrase, row: row, action: spotify, deadline: Diagnostics.now + 30, streaming: true)
                let permit = try self.devicePermit(root, row: row)
                let deadline = try XCTUnwrap(permit.deadline, "\(variant): a finite first-effect deadline")
                await self.settleDeviceValue(row)
                XCTAssertEqual(try self.speakerOwnerEntry(root, row: row).phase, .confirmed, "\(variant): the first step confirms")
                XCTAssertEqual(permit.deadline == nil, wrote, "\(variant): only a real player write retires the first-effect deadline")
                if variant == "lease-noop" {
                    XCTAssertEqual(probe.saves, 1, "The intentional manual-override save is kept")
                    XCTAssertEqual(probe.savedLease?.mutePhase, .manualOverride)
                    XCTAssertEqual(probe.savedLease?.original, 80)
                }
                switch variant {
                case "observed-replaced", "wrote-replaced": probe.restartPlayer(volume: 40)
                case "observed-timely": break
                default: clock.set(deadline + 1)
                }
                if variant == "fresh" {
                    probe.restartPlayer(volume: 40)
                    let second = try speech.say("Spotify volume forty five", row: row, action: spotify, reset: true, streaming: true)
                    await self.settleDeviceValue(row)
                    XCTAssertNotEqual(second, root)
                    self.assertSpokenAdmission(second, phrase: "Spotify volume", row: row)
                    XCTAssertEqual(probe.writes, ["2:45"], "Independent later speech sets the new player")
                    XCTAssertEqual(try self.speakerOwnerEntry(second, row: row).phase, .confirmed)
                    return
                }
                speech.hear(variant == "relative-count" ? "two times" : "five", row: row, streaming: true)
                await self.settleDeviceValue(row)
                let entry = try self.speakerOwnerEntry(root, row: row)
                print("SPOTIFY-VOLUME variant=\(variant) phase=\(entry.phase) requested=\(String(describing: entry.requestedCount)) completed=\(String(describing: entry.completedCount)) writes=\(probe.writes) saves=\(probe.saves)")
                self.assertSpokenAdmission(root, phrase: "Spotify volume", row: row)
                switch variant {
                case "observed-expired", "lease-noop":
                    XCTAssertEqual(probe.writes, [], "\(variant): a confirmation without a player write never authorizes a late first write")
                    XCTAssertEqual(probe.volume(of: "1"), 40)
                    XCTAssertNotEqual(entry.phase, .confirmed)
                case "observed-timely":
                    XCTAssertEqual(probe.writes, ["1:45"]); XCTAssertEqual(entry.phase, .confirmed)
                case "wrote-expired":
                    XCTAssertEqual(probe.writes, ["1:40", "1:45"], "A real first write keeps its legitimate correction")
                    XCTAssertEqual(entry.phase, .confirmed)
                case "observed-replaced", "wrote-replaced":
                    XCTAssertEqual(probe.writes, wrote ? ["1:40"] : [], "\(variant): the correction never follows a restarted Spotify")
                    XCTAssertEqual(probe.volume(of: "2"), 40)
                    XCTAssertNotEqual(entry.phase, .confirmed)
                default: // relative-count
                    XCTAssertEqual(probe.writes, ["1:60", "1:70"], "The count after a real write runs on the same player")
                    XCTAssertEqual(entry.requestedCount, 2); XCTAssertEqual(entry.completedCount, 2)
                    XCTAssertEqual(entry.phase, .confirmed)
                }
            }
        }
    }

    // Finding 9, inside one step: the permit is claimed, and the player rechecked, at the real write,
    // after the player read (held here).
    //  inflight-wrote:       revised while the first REAL write (70 → 40) is held; the writer claimed
    //                        it, so after expiry the correction still writes 45 (the scheduler's
    //                        in-flight path skips its own completion mark).
    //  inflight-noop:        revised while the read of an already-40 player is held, then expiry: no
    //                        write at all.
    //  preflight-expired / preflight-cancelled: expiry / cancellation during the read: no write.
    //  replaced-during-read: Spotify restarts during the read; the claim-time recheck refuses player 2.
    //  inTime:               the held read is released in time: one write.
    // — Claude Opus 5.5
    func testSpokenSpotifyVolumeClaimsAtThePlayerWrite() async throws {
        let spotify = PhraseSlot.spotifyVolumePhrase.rawValue
        for variant in ["inflight-wrote", "inflight-noop", "preflight-expired", "preflight-cancelled", "replaced-during-read", "inTime"] {
            let probe = SpotifyPlayerProbe(volume: variant == "inflight-noop" ? 40 : 70)
            try await withSpotifyVolumeOwner("spotify-volume-step-" + variant, probe: probe) { row, speech, clock in
                let arrived = self.expectation(description: "\(variant): the player owner reached its held point")
                probe.hold(variant == "inflight-wrote" ? .write : .read, arrived)
                let root = try speech.say("Spotify volume forty", row: row, action: spotify, deadline: Diagnostics.now + 30, streaming: true)
                let permit = try self.devicePermit(root, row: row)
                let deadline = try XCTUnwrap(permit.deadline, "\(variant): a finite first-effect deadline")
                await self.fulfillment(of: [arrived], timeout: 5)
                switch variant {
                case "inflight-wrote", "inflight-noop":
                    speech.hear("five", row: row, streaming: true)
                    clock.set(deadline + 1)
                case "preflight-expired": clock.set(deadline + 1)
                case "preflight-cancelled": row.engine.cancelPending()
                case "replaced-during-read": probe.restartPlayer(volume: 70)
                default: break
                }
                probe.release()
                await self.settleDeviceValue(row)
                let entry = try self.speakerOwnerEntry(root, row: row)
                print("SPOTIFY-VOLUME-STEP variant=\(variant) phase=\(entry.phase) writes=\(probe.writes) deadline=\(String(describing: permit.deadline))")
                self.assertSpokenAdmission(root, phrase: "Spotify volume", row: row)
                switch variant {
                case "inflight-wrote":
                    XCTAssertEqual(probe.writes, ["1:40", "1:45"], "A real write in flight keeps its legitimate correction")
                    XCTAssertEqual(entry.phase, .confirmed); XCTAssertNil(permit.deadline)
                case "inTime":
                    XCTAssertEqual(probe.writes, ["1:40"]); XCTAssertEqual(entry.phase, .confirmed)
                case "replaced-during-read":
                    XCTAssertEqual(probe.writes, [], "Never write to a Spotify that restarted after the read")
                    XCTAssertEqual(probe.volume(of: "2"), 70)
                    XCTAssertEqual(permit.deadline, deadline, "Refused before the claim")
                    XCTAssertNotEqual(entry.phase, .confirmed)
                default: // inflight-noop, preflight-expired, preflight-cancelled
                    XCTAssertEqual(probe.writes, [], "\(variant): no player write")
                    XCTAssertNotEqual(entry.phase, .confirmed)
                }
            }
        }
    }

}

extension CommandRegressionIntegrationTests {
    // Exercise the actual listener/admission/scheduler with inert effects. An obsolete saved
    // verifier setting cannot add an API dependency or suppress a local complete command. — Codex
    func testDirectCommandsDispatchWithoutAnExternalIntentVerdict() async throws {
        guard let profile = try regressionProfile() else { return }
        for (index, text) in ["Pause video", "Please pause video while the film keeps talking", "Next track two times"].enumerated() {
            var runs: [String] = []
            let row = try makeRow("direct-dispatch-\(index)", profile: profile,
                preparePreferences: { UserDefaults.standard.set(true, forKey: "commandVerificationEnabled") }) { action, _, _ in runs.append(action) }
            let now = Diagnostics.now
            XCTAssertTrue(row.model.commandFixtureFrame(text, reset: true, timings: Self.spans(text),
                capturedAt: now, inputAudioTime: Self.spans(text).last!.end, liveDeadline: now + 5))
            for _ in 0..<500 where row.engine.hasPendingWork { await Task.yield() }
            XCTAssertEqual(runs.count, index == 2 ? 2 : 1, text)
            _ = await row.model.commandFixtureTeardown()
            XCTAssertTrue(row.ledger.denied.isEmpty)
        }
    }
}

private extension UserDefaults {
    // Every visible key except XCTest's and the system's. removeObject(forKey:) only ever removes
    // from this process's own app domain, which the validated CFFIXED_USER_HOME keeps in the profile.
    func persistentDomainKeys() -> [String] {
        dictionaryRepresentation().keys.filter { !$0.hasPrefix("XC") && !$0.hasPrefix("Apple") && !$0.hasPrefix("NS") && !$0.hasPrefix("com.apple.") }
    }
}
#endif


extension CommandRegressionIntegrationTests {
    func testSendAgentFlowChoosesOneRecipientAtTheEndOfSpeech() async throws {
        guard let profile = try regressionProfile() else { return }
        typealias Action = AgentFlowRecording.Action
        let cases: [(String, Action?)] = [
            ("Send Agent Flow", .sendToCurrentCodexChat),
            ("Send Agents Flow new chat", .sendToNewCodexChat),
            ("Send Agent Flow um new chat", .sendToNewCodexChat),
            ("Send Agent Flow new", nil),
            ("Send Agent Flow um", nil),
            ("Send Agent Flow to my friend", nil),
            ("I said Send Agent Flow", nil),
            ("Send Agent Flow new chat please wait", nil),
            ("Send Agent Flow twice", nil)
        ]
        for (text, expected) in cases {
            var client: AgentFlowRecording!
            var sent = [Action]()
            let target = AgentFlowRecording.Target(pid: 42, launchedAt: Date(timeIntervalSince1970: 100))
            var access = AgentFlowRecording.Access()
            access.dependency = { .available }; access.target = { target }; access.sendDependency = { .available }
            access.launch = { XCTFail("No launch"); return false }
            access.send = { id, action, _, expires in
                if action != .recordingStatus { sent.append(action); XCTAssertNotNil(expires) }
                client.receive(object: id.uuidString, fields: ["version": 1, "recordingStartOnlyProtocol": 1,
                    "recordingStopProtocol": 1, "recordingCodexSendProtocol": 1, "stopping": false,
                    "action": action.rawValue, "providerPid": 42, "phase": "ready",
                    "recording": action != .recordingStatus, "starting": false])
            }
            client = AgentFlowRecording(access: access, observeNative: false)
            let row = try makeRow("send-dictation-" + UUID().uuidString, profile: profile, appNames: ["Agent Flow"],
                execution: .agentFlowOwner(client: client)) { _, _, _ in XCTFail("Unexpected fallback") }
            row.model.commandTimingEnabled = false
            let now = Diagnostics.now
            var times = Self.spans(text)
            if times.count > 3, text.hasPrefix("Send") {
                for j in 3..<times.count { times[j].start += 0.42; times[j].end += 0.42 }
                let prefix = text.split(separator: " ").prefix(3).joined(separator: " ")
                XCTAssertTrue(row.model.commandFixtureFrame(prefix, reset: true, timings: Array(times.prefix(3)),
                    capturedAt: now, inputAudioTime: times[2].end + 0.4, liveDeadline: now + 5))
                for _ in 0..<10 { await Task.yield() }
                XCTAssertTrue(sent.isEmpty, "Recording started before the destination settled")
            }
            let timer = text == "Send Agent Flow"
            for iteration in 0...1 {
                XCTAssertTrue(row.model.commandFixtureFrame(text,
                    reset: iteration == 0 && !(times.count > 3 && text.hasPrefix("Send")), timings: times,
                    capturedAt: now + 0.05, inputAudioTime: times.last!.end + (timer ? 0 : 0.8), liveDeadline: now + 5))
                if iteration == 0 {
                    if timer {
                        try await Task.sleep(for: .milliseconds(360))
                        XCTAssertTrue(sent.isEmpty)
                    }
                    try await Task.sleep(for: .milliseconds(timer || expected != nil ? 480 : 810))
                }
                for _ in 0..<300 where row.engine.hasPendingWork { await Task.yield() }
                XCTAssertEqual(sent, expected.map { [$0] } ?? [], text)
            }
            _ = await row.model.commandFixtureTeardown()
        }
    }

    func testAgentFlowRecordingUsesTheRealTypedOwnerAndPreservesOverlaps() async throws {
        guard let profile = try regressionProfile() else { return }
        let phrases = ["Agent Flow", "Agents flow", "Agentflow", "Agent flo", "Asian flow", "Start Agent Flow",
                       "Start Agents flow", "Start Agentflow", "Stop Agent Flow", "Stop Agentflow",
                       "I was talking about Agent Flow in H Chat", "Start Agent Flow three times",
                       "Agent Flow three times", "Open Agent Flow", "Show chat Agent Flow", "Agent"]
        for text in phrases {
            let stop = text.hasPrefix("Stop ")
            var recording = stop, captureStarts = 0, starts = 0, stops = 0, probes = 0
            var client: AgentFlowRecording!
            let target = AgentFlowRecording.Target(pid: 42, launchedAt: Date(timeIntervalSince1970: 100))
            var access = AgentFlowRecording.Access()
            access.dependency = { .available }; access.target = { target }
            access.launch = { XCTFail("An existing provider must not be launched"); return false }
            access.send = { id, action, _, expires in
                if action == .startRecording {
                    starts += 1
                    XCTAssertNotNil(expires, "Original action deadline crosses the existing native wire")
                    if !recording { recording = true; captureStarts += 1 }
                } else if action == .stopRecording {
                    XCTAssertNotNil(expires)
                    stops += 1
                    recording = false
                } else { probes += 1 }
                client.receive(object: id.uuidString, fields: ["version": 1, "recordingStartOnlyProtocol": 1, "recordingStopProtocol": 1, "stopping": false,
                    "action": action.rawValue, "providerPid": 42, "phase": "ready", "recording": recording, "starting": false])
            }
            client = AgentFlowRecording(access: access, observeNative: false)
            var sinks: [String] = []
            let row = try makeRow("agent-flow-" + UUID().uuidString, profile: profile, appNames: ["Agent Flow"],
                execution: .agentFlowOwner(client: client)) { action, _, _ in sinks.append(action) }
            let now = Diagnostics.now, times = Self.spans(text)
            XCTAssertTrue(row.model.commandFixtureFrame(text, reset: true, timings: times,
                capturedAt: now, inputAudioTime: times.last!.end, liveDeadline: now + 5))
            for _ in 0..<1000 where row.engine.hasPendingWork { await Task.yield() }
            let expected = text.hasPrefix("Start ") ? 1 : 0
            XCTAssertEqual(starts, expected, text)
            XCTAssertEqual(stops, stop ? 1 : 0, text)
            XCTAssertEqual(probes, text == "Start Agent Flow three times" ? 3 : expected + (stop ? 1 : 0), text)
            XCTAssertEqual(captureStarts, expected, "Repeated Start never toggles or replaces capture: " + text)
            if expected > 0 || stop {
                XCTAssertEqual(row.boundary.lifecycle.filter { $0.event == "start" }.count, 1, "One cue/start for the occurrence, including repeats")
                XCTAssertTrue(sinks.isEmpty)
                XCTAssertTrue(row.model.commandFixtureFrame(text, timings: times,
                    capturedAt: now + 0.05, inputAudioTime: times.last!.end, liveDeadline: now + 5))
                for _ in 0..<200 where row.engine.hasPendingWork { await Task.yield() }
                XCTAssertEqual(starts, expected, "Same recorded occurrence cannot dispatch twice")
                XCTAssertEqual(stops, stop ? 1 : 0, "Never send Stop twice")
            }
            if text == "Start Agent Flow" || text == "Stop Agent Flow" {
                // Mix a real spoken admission with explicit control of the same
                // recorder. No command may escape to a real provider or toggle.
                let expires = Date().timeIntervalSince1970 + 3
                let reversal = Task { @MainActor in await row.model.controlAgentFlowRecording(stop: !stop, before: expires) }
                try await Task.sleep(for: .milliseconds(10))
                let last = await row.model.controlAgentFlowRecording(stop: stop, before: expires)
                let intermediate = await reversal.value
                XCTAssertEqual(intermediate.state, .unavailable)
                XCTAssertEqual(last.state, .confirmed)
                XCTAssertEqual(recording, !stop)
                XCTAssertEqual(starts + stops, 1, "Rapid reversal skipped both redundant writes")
                let opposite = await row.model.controlAgentFlowRecording(stop: !stop, before: expires)
                XCTAssertEqual(opposite.state, .confirmed)
                XCTAssertEqual(recording, stop)
                XCTAssertEqual(starts + stops, 2, "One effective change per direction")
            }
            _ = await row.model.commandFixtureTeardown()
            XCTAssertTrue(row.ledger.denied.isEmpty)
        }
    }

    func testAgentFlowRecordingDependencyAndFailedReceiptsCannotClaimSuccess() async throws {
        guard let profile = try regressionProfile() else { return }
        for dependency in [AgentFlowRecording.Dependency.missing, .updateRequired, .available] {
            var client: AgentFlowRecording!, sent = 0
            let target = AgentFlowRecording.Target(pid: 42, launchedAt: Date(timeIntervalSince1970: 100))
            var access = AgentFlowRecording.Access()
            access.dependency = { dependency }; access.target = { target }
            access.send = { id, action, _, _ in
                sent += 1
                client.receive(object: id.uuidString, fields: ["version": 1, "recordingStartOnlyProtocol": 1,
                    "action": action.rawValue, "providerPid": 42, "phase": action == .recordingStatus ? "ready" : "failed",
                    "recording": false, "starting": false])
            }
            client = AgentFlowRecording(access: access, observeNative: false)
            let row = try makeRow("agent-flow-failure-" + UUID().uuidString, profile: profile,
                execution: .agentFlowOwner(client: client)) { _, _, _ in XCTFail("Real owner cannot use the generic sink") }
            let now = Diagnostics.now, text = "Start Agent Flow", times = Self.spans(text)
            XCTAssertTrue(row.model.commandFixtureFrame(text, reset: true, timings: times,
                capturedAt: now, inputAudioTime: times.last!.end, liveDeadline: now + 5))
            for _ in 0..<1000 where row.engine.hasPendingWork { await Task.yield() }
            XCTAssertEqual(sent, dependency == .available ? 2 : 0)
            let entry = try XCTUnwrap(try chatOwnerRows(row).last)
            XCTAssertNotEqual(entry.phase, .confirmed)
            XCTAssertEqual(entry.phase, dependency == .available ? .unknown : .failedBeforeDispatch)
            let control = HAgentControl(row.model, zoom: InterfaceZoom(), updater: AppUpdater())
            XCTAssertEqual(control.operations["agentFlow.status"]?.kind, "read")
            XCTAssertEqual(control.operations["agentFlow.start"]?.kind, "action")
            func request(_ name: String, _ arguments: [String: Any] = [:], expires: Double = Date().timeIntervalSince1970 + 5) throws -> HControlRequest {
                try HControlRequest(JSONSerialization.data(withJSONObject: ["version": 1, "id": UUID().uuidString,
                    "expiresAt": expires, "operation": name, "arguments": arguments]))
            }
            do { _ = try await control.handle(request("agentFlow.start", ["toggle": true])); XCTFail("No generic toggle or extra field is supported") }
            catch HControlFailure.invalid {}
            let status = try await control.handle(request("agentFlow.status"))
            XCTAssertEqual(status.state, dependency == .available ? .confirmed : .unavailable)
            XCTAssertEqual(sent, dependency == .available ? 3 : 0, "Read-only control probes without starting")
            let started = try await control.handle(request("agentFlow.start"))
            XCTAssertEqual(started.state, dependency == .available ? .unknown : .unavailable)
            XCTAssertEqual(sent, dependency == .available ? 5 : 0, "The explicit action shares the same typed start-only owner")
            _ = await row.model.commandFixtureTeardown()
            XCTAssertTrue(row.ledger.denied.isEmpty)
        }
    }
}
