// The signed H Chat process owns notification reply sessions; the speech hook supplies only notification and media lifecycle facts. — GPT-6.1 Sol
import AppKit
import Combine
import CryptoKit
import Darwin
import Foundation

/// One editable settings store shared by Settings and the notification connection. — GPT-6.1 Sol
@MainActor final class NotificationReplySettings: ObservableObject {
    static let enabledKey = "notificationRepliesEnabled"
    @Published var enabled: Bool { didSet { defaults.set(enabled, forKey: Self.enabledKey); if oldValue != enabled { changed?() } } }
    @Published private var idleValue: Int
    @Published private var replyValue: Int
    // Clamp before publishing. Assigning an @Published property inside its own didSet recurses through the wrapper. — GPT-6.1 Sol
    var idleSeconds: Int {
        get { idleValue }
        set { let next = min(180, max(10, newValue)); guard next != idleValue else { return }; idleValue = next; defaults.set(next, forKey: "notificationReplyIdleSeconds"); changed?() }
    }
    var replySeconds: Int {
        get { replyValue }
        set { let next = min(180, max(10, newValue)); guard next != replyValue else { return }; replyValue = next; defaults.set(next, forKey: "notificationReplySeconds"); changed?() }
    }
    var changed: (() -> Void)?
    private let defaults: UserDefaults
    var limits: NotificationReplyCore.Limits { .init(idleSeconds: Double(idleSeconds), replySeconds: Double(replySeconds)) }
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        enabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? false
        idleValue = Int(NotificationReplyCore.Limits(idleSeconds: defaults.object(forKey: "notificationReplyIdleSeconds") as? Double ?? 60).idleSeconds)
        replyValue = Int(NotificationReplyCore.Limits(replySeconds: defaults.object(forKey: "notificationReplySeconds") as? Double ?? 120).replySeconds)
    }
}

/// An active capture is separate from frozen deliveries, so FIFO unlock cannot let a newer prepare overwrite an older reply. — GPT-6.1 Sol
@MainActor final class NotificationReplyCoordinator: ObservableObject {
    enum Readiness: String { case ready, disabled, listeningOff, listenerUnavailable, undocked, voiceActive, voiceUnknown, desktopUnavailable, codexUnavailable }
    enum Failure: String, Error { case invalidEvent, busy, differentInstance, unavailable }
    // OI199: a notification event owns transport; each genuinely accepted control owns
    // its own Last Command receipt. Keep this bounded metadata inside that same session.
    struct ControlAttempt: Equatable {
        let id: UUID
        let event: UUID
        let control: NotificationReplyControl
        let startedAt: Double
    }
    struct Presentation {
        let event: UUID; let phase: NotificationReplyCore.Phase; let reason: String
        // var so the panel can keep this event's exact reference after the coordinator retires it. — Claude Opus 5.5
        var spokenText: String
        var replyText = ""; var commandSeconds = NotificationReplyCore.Limits().commandSeconds; var confirmingReply = false; var canSayStopSpeaking = false; var deliveryPending = false; var deliveryCommitted = false
        // Display-only facts, added last with defaults so existing callers stay valid. replyAccepted
        // separates an interrupted reply from one that never started; confirmingFinish is a heard
        // End/Cancel still awaiting its native final. Neither grants any send or cancel. — Claude Opus 5.5
        var replyAccepted = false
        var manualFinish = false
        var confirmingFinish: NotificationReplyControl?
        var media: MediaHold = .none
        var canTypeReply = false
        var typingReply = false
        var canSubmitTypedReply = false
        var typingError: String?
        var canSayReply = true
        var canOpenChat = false
        var finishInstructions = NotificationReplyCore.Commands.finishHint
    }
    /// What the panel may say about the browser video during an accepted reply. Ethan asked for the
    /// video to stay paused while he replies. Only an owner holding Agent Flow Bridge's actual receipt
    /// may set this; the composing owner supplies correlated bridge facts. — Claude Opus 5.5; GPT-6.1 Sol
    enum MediaHold: Equatable { case none, paused, unconfirmed }
    let settings: NotificationReplySettings
    let instance = UUID()
    @Published private(set) var lastPhase: NotificationReplyCore.Phase?
    @Published private(set) var lastReason = ""
    var currentReadiness: () -> Readiness = { .listenerUnavailable }
    var refreshAdmissionReadiness: (() async -> Void)?
    // Typing still needs verified desktop/Voice/source identity, but a microphone
    // interruption cannot replace or destroy an already user-owned typed draft.
    var currentTypedReadiness: (() -> Readiness)?
    // Stopping an announcement still needs the listener and desktop, even away from the dock.
    // This port cannot authorize reply capture, submission, or Voice control. — GPT-6.1 Sol; GPT-6.3 Astra
    var currentDismissalReadiness: (() -> Readiness)?
    var commandForms: () -> NotificationReplyCore.Commands = { .init() }
    var sentenceTrial: ((String, CommandRejectionWords.Match, UUID, Range<Int>, ClosedRange<Double>) -> Void)?
    var commandRejectionWords: () -> CommandRejectionWords = { .init() }
    var commandQuietSeconds: () -> Double = { 0 }
    var resetRecognition: (() -> Void)?
    enum WakeMatch { case contains, whole, prefix }
    var matchesWake: ((_ text: String, _ match: WakeMatch) -> Bool)?
    var finalizeRecognition: ((Double) -> Void)?
    // Generalized from acceptedReply: one typed cue per accepted notification control.
    // This does not turn guard/API cancellation reasons into spoken commands. — GPT-6.1 Sol
    // Once per genuinely accepted control in its notification event (OI194/OI199 start).
    var acceptedControl: ((NotificationReplyControl, UUID) -> Void)?
    var commandOutcome: ((ControlAttempt, NotificationReplyCore.Phase, String, Bool?) -> Void)?
    var showPresentation: ((Presentation?) -> Void)?
    // REGRESSION-ISOLATION R10 (Astra r10-review): the default hold builds
    // DistributedReplyVideoTransport, which registers a real distributed observer at once, so a
    // fixture's inert hold must arrive through init, before that default could exist. Production
    // passes nothing and builds the same default as before. — Claude Opus 5.5
    var compositionVideo: NotificationReplyVideoHolding
    var outcome: ((UUID, NotificationReplyCore.Phase, String, Bool) -> Void)?
    var currentDesktop: () -> (executable: URL, pid: Int32)? = {
        guard let app = VoiceBridge.currentApplication(), let executable = try? CodexVoiceSpeed.executable(pid: app.processIdentifier) else { return nil }
        return (executable, app.processIdentifier)
    }
    struct DesktopProcess {
        let bundleIdentifier: String?, bundle: URL?, reportedExecutable: String?, actualExecutable: String?
        let launched: Date?
        let terminated: Bool
    }
    var readDesktopProcess: (Int32) -> DesktopProcess? = { pid in
        guard let app = NSRunningApplication(processIdentifier: pid) else { return nil }
        return .init(bundleIdentifier: app.bundleIdentifier, bundle: app.bundleURL,
                     reportedExecutable: app.executableURL?.path, actualExecutable: VoiceBridge.executable(pid),
                     launched: app.launchDate, terminated: app.isTerminated)
    }
    var configurationExecutable: (URL) throws -> URL = CodexVoiceSpeed.executable(inBundle:)
    private let files: NotificationReplyFiles
    private var sessions: [UUID: Session] = [:]
    private var active: UUID?
    private var timer: Timer?
    private var shown: UUID?
    // The event whose accepted-reply outcome was presented last. Display gating only. — Claude Opus 5.5
    private var lastOutcome: UUID?
    // The HUD can retain a finite reference after showPresentation(nil). Keep
    // only that rendered event identity, separately from send/outcome authority.
    // Its exact thread already belongs to the existing Session. — GPT-6.1 Sol
    private var presentedOriginEvent: UUID?
    private var openingOrigin = false
    var physicalInputCounters: () -> [UInt32] = CodexChatSpeed.physicalInputCounters
    private var originTasks: [UUID: Task<Void, Never>] = [:]
    private var originAgain: Set<UUID> = []
    private var deliveryTasks: [UUID: Task<Void, Never>] = [:]
    var submitRelay: (NotificationReplyBridge.Request) throws -> NotificationReplyBridge.Receipt = NotificationReplyBridge.submit
    var clock: () -> Double = { Diagnostics.now }
    var wallClock: () -> Double = { Date().timeIntervalSince1970 }
    var captureOrigin: (UUID, UUID?, String) async throws -> NotificationReplyOrigin = { thread, turn, question in
        try await Task.detached(priority: .utility) { try NotificationReplyOrigin.capture(thread: thread, turn: turn, question: question) }.value
    }
    var validateOrigin: (NotificationReplyOrigin) throws -> Void = { try $0.validate() }
    var validateSubmittedOrigin: (NotificationReplyOrigin, NotificationReplyOrigin.ReplyIdentity) throws -> Void = { try $0.validate(reply: $1) }
    var observeOrigin: (NotificationReplyOrigin, NotificationReplyOrigin.ReplyIdentity?, Bool) throws -> NotificationReplyOrigin.WatcherResult = {
        try $0.checkForUpdates(reply: $1, awaitingArrival: $2)
    }
    // Reuse ShowVoiceCommand's verified native deep-link route; never navigate by current selection. — GPT-6.1 Sol
    var openOrigin: (Int32, UUID) async -> Bool = { pid, thread in
        await NotificationReplyCoordinator.openNativeOrigin(pid, thread, { true }, { true })
    } { didSet { guardedOpenOrigin = nil } }
    var guardedOpenOrigin: ((Int32, UUID, @escaping () -> Bool, @escaping () -> Bool) async -> Bool)? = NotificationReplyCoordinator.openNativeOrigin
    private static func openNativeOrigin(_ pid: Int32, _ thread: UUID,
                                         _ beforeOpen: @escaping () -> Bool, _ stillValid: @escaping () -> Bool) async -> Bool {
        guard let link = URL(string: "codex://threads/" + thread.uuidString.lowercased()) else { return false }
        return await VoiceBridge.openChat(pid, link, activate: true, beforeOpen: beforeOpen, didOpen: {},
                                         stillValid: stillValid, beforeFocus: nil, accessibilityValid: nil)
    }
    private var now: Double { clock() }
    var interceptsSpeech: Bool {
        guard let active, let session = sessions[active] else { return false }
        return session.hiddenStopOnly ? session.core.phase == .announcing : session.core.interceptsSpeech
    }
    var isComposing: Bool { active.flatMap { sessions[$0]?.core.phase } == .composing }
    var hasOpenAttempt: Bool { sessions.values.contains { !$0.releaseAcknowledged || ($0.relay != nil && $0.core.canDispatch) || ($0.core.phase == .queued && $0.origin != nil) } || !deliveryTasks.isEmpty }
    func controlAttempt(event: UUID, control: NotificationReplyControl) -> ControlAttempt? {
        sessions[event]?.controlAttempts.last { $0.control == control }
    }
    var presentedChatEvent: UUID? { presentedOriginEvent.flatMap { sessions[$0]?.presentationDismissed == false ? $0 : nil } }
    var presentedControlState: [String: Any] {
        guard let event = presentedChatEvent, let session = sessions[event] else { return ["event": "", "canDismiss": false, "speechStopRequested": false] }
        return ["event": event.uuidString.lowercased(), "phase": session.core.phase.rawValue,
                "canDismiss": true, "speechStopRequested": session.core.hasRequestedSpeechStop]
    }
    // The agent action uses the panel's exact existing dismissal owner. It cannot
    // retract a claimed send or claim that native playback cleanup has finished. — GPT-6.1 Sol
    func dismissPresented(event: UUID) throws -> [String: Any] {
        guard presentedChatEvent == event, let session = sessions[event] else { throw Failure.unavailable }
        let sendMayStillComplete = deliveryTasks[event] != nil || session.relay?.sendClaimed == true
        dismiss(event: event)
        return ["sendMayStillComplete": sendMayStillComplete, "dismissed": session.presentationDismissed, "speechStopRequested": session.core.hasRequestedSpeechStop,
                "phase": session.core.phase.rawValue, "replySentByDismissal": false]
    }
    // Ethan permits Reply while Agent Flow records. Speech suppression belongs to the speaker;
    // this existing shared listener still respects Voice, desktop, settings and frame-loss guards. — GPT-6.1 Sol
    var readiness: Readiness { !settings.enabled ? .disabled : currentReadiness() }
    var typingReadiness: Readiness { !settings.enabled ? .disabled : currentTypedReadiness?() ?? currentReadiness() }
    func canUseSpokenReply(event: UUID) -> Bool {
        guard let core = sessions[event]?.core else { return false }
        return core.replyEnabled && core.spokenInputAvailable && !core.typedReply
    }
    var lifecycleCounts: (sessions: Int, watchers: Int, textBytes: Int, checkingBounds: Bool) {
        (sessions.count, sessions.values.reduce(0) { $0 + $1.observers.count },
         sessions.values.reduce(0) { $0 + $1.spokenText.utf8.count + $1.core.draftText.utf8.count }, timer != nil)
    }

    init(settings: NotificationReplySettings? = nil, directory: URL = AppPaths.support.appendingPathComponent("notification-replies-v1"),
         compositionVideo: NotificationReplyVideoHolding? = nil) {
        self.settings = settings ?? NotificationReplySettings()
        self.compositionVideo = compositionVideo ?? NotificationReplyVideoHold()
        files = NotificationReplyFiles(directory: directory)
        self.settings.changed = { [weak self] in self?.cancelAll("settings-changed") }
    }

    func prepare(event: UUID, thread: UUID, turn: UUID?, question: String, spokenText: String, manualFinish: Bool = false, stopSpeaking: Bool = false, expiresAt: Double = .infinity) async throws -> [String: Any] {
        guard !spokenText.isEmpty, spokenText.count <= 2048, question.count <= 160 else { throw Failure.invalidEvent }
        // Refresh unknown evidence through the current monitor before creating an
        // attempt. Recheck every admission guard after the await; duplicate prepares
        // and disabled/listening/Voice/source changes still use their original rules.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        if sessions[event] == nil, readiness == .voiceUnknown {
            await refreshAdmissionReadiness?()
        }
        guard !Task.isCancelled else { throw Failure.unavailable }
        if let existing = sessions[event] {
            guard existing.thread == thread, existing.turn == turn, existing.question == question,
                  existing.core.manualFinish == manualFinish,
                  existing.core.stopSpeaking == stopSpeaking,
                  existing.spokenFingerprint == Data(SHA256.hash(data: Data(spokenText.utf8))) else { throw Failure.invalidEvent }
            return snapshot(existing)
        }
        guard active == nil else { throw Failure.busy }
        guard wallClock() < expiresAt else { throw Failure.unavailable }
        prune()
        let speech = readiness
        // A new typed offer has the same gate as a spoken one. An undocked manual
        // listener can still stop this exact announcement, without opening Reply. — GPT-6.3 Astra
        let dismissalOnly = stopSpeaking && (speech == .voiceActive || speech == .undocked)
            && currentDismissalReadiness?() == .ready
        let admitted: Readiness = dismissalOnly ? .ready : speech
        let session = Session(event: event, thread: thread, turn: turn, question: question, spokenText: spokenText, at: now, limits: settings.limits, commands: commandForms(), manualFinish: manualFinish, stopSpeaking: stopSpeaking, spokenInputAvailable: admitted == .ready, replyEnabled: speech == .ready)
        session.hiddenStopOnly = dismissalOnly && speech == .undocked
        session.presentationDismissed = [.undocked, .disabled, .listeningOff, .listenerUnavailable].contains(speech)
        session.core.approveSpokenControl = { [weak self, weak session] candidate in
            guard let self, let session else { return .reject }
            return self.approveSpokenControl(candidate, in: session)
        }
        if admitted == .ready, !session.hiddenStopOnly, let desktop = currentDesktop(),
           let launched = desktopLaunchDate(desktop.executable, desktop.pid) {
            session.boundDesktop = (desktop.executable, desktop.pid, launched)
        }
        sessions[event] = session; startTimer()
        if admitted == .ready, session.core.phase == .preparing {
            active = event
            if !session.hiddenStopOnly { resetRecognition?() }
        }
        if admitted != .ready { session.core.cancel(admitted.rawValue, unavailable: true) }
        publish(session)
        if admitted == .ready, !session.hiddenStopOnly, session.core.phase == .preparing {
            do {
                let origin = try await captureOrigin(thread, turn, question)
                guard sessions[event] === session, session.core.phase == .preparing, !session.hiddenStopOnly else { return snapshot(session) }
                // The existing control request lasts three seconds. Fresh Voice
                // evidence may take real work, but cannot extend that authority.
                // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
                if wallClock() >= expiresAt { session.core.cancel("prepare-expired", unavailable: true) }
                else if captureReadiness(session) != .ready { session.core.cancel(captureReadiness(session).rawValue, unavailable: true) }
                else { session.origin = origin; installObservers(session) }
            } catch {
                if !retainSpeechDismissalAfterOriginFailure(session, error: error) {
                    session.core.cancel(Self.reason(error), unavailable: true)
                }
            }
            publish(session)
        }
        await files.flush()
        if wallClock() >= expiresAt, session.core.phase == .preparing {
            session.core.cancel("prepare-expired", unavailable: true)
            publish(session)
            await files.flush()
        }
        return snapshot(session)
    }

    func audioStarted(event: UUID, instance: UUID, uptime: Double, wall: Double) throws -> [String: Any] {
        let session = try selected(event, instance)
        guard session.fallback == nil else { throw Failure.invalidEvent }
        if let started = session.started {
            guard started == uptime else { throw Failure.invalidEvent }; return snapshot(session)
        }
        guard validClock(uptime, wall, maxAge: 10), uptime >= session.core.preparedAt else {
            session.core.cancel("audio-start-stale"); publish(session); return snapshot(session)
        }
        if session.hiddenStopOnly, session.core.phase == .preparing {
            let capture = captureReadiness(session)
            guard capture == .ready else { cancelSession(session, reason: capture.rawValue); return snapshot(session) }
            resetRecognition?()
        }
        session.started = uptime; session.core.audioStarted(at: uptime)
        publish(session); return snapshot(session)
    }
    func audioEnded(event: UUID, instance: UUID, uptime: Double, wall: Double, completed: Bool) throws -> [String: Any] {
        let session = try selected(event, instance)
        guard session.fallback == nil else { throw Failure.invalidEvent }
        if let ended = session.core.audioEndedAt {
            guard ended == uptime else { throw Failure.invalidEvent }; return snapshot(session)
        }
        guard validClock(uptime, wall, maxAge: 5), let started = session.started, uptime >= started else {
            session.core.cancel("audio-end-stale"); publish(session); return snapshot(session)
        }
        session.core.audioEnded(at: uptime, completed: completed, now: now)
        if session.hiddenStopOnly, session.core.phase == .waiting { session.core.cancel(Readiness.undocked.rawValue) }
        publish(session); return snapshot(session)
    }
    func fallbackReady(event: UUID, instance: UUID, deliveredUptime: Double, deliveredWall: Double,
                       skipReason: String, expiresAt: Double) async throws -> [String: Any] {
        let session = try selected(event, instance)
        if let fallback = session.fallback {
            guard fallback.uptime == deliveredUptime, fallback.wall == deliveredWall, fallback.reason == skipReason else { throw Failure.invalidEvent }
            return snapshot(session) // An identical callback never opens or extends a second window.
        }
        guard ["agent-flow-speech-denied", "audio-unavailable-before-start"].contains(skipReason), session.started == nil,
              session.core.phase == .preparing, session.core.opportunityAt == nil,
              validClock(deliveredUptime, deliveredWall, maxAge: NotificationReplyCore.maxSetupSeconds) else { throw Failure.invalidEvent }
        if session.hiddenStopOnly {
            session.core.cancel(Readiness.undocked.rawValue); publish(session); return snapshot(session)
        }
        guard let origin = session.origin else { throw Failure.invalidEvent }
        let validate = validateOrigin
        do { try await Task.detached(priority: .utility) { try validate(origin) }.value }
        catch { cancelSession(session, reason: Self.reason(error)); return snapshot(session) }
        guard sessions[event] === session, session.core.phase == .preparing,
              session.started == nil, session.fallback == nil, !session.presentationDismissed else { return snapshot(session) }
        guard wallClock() < expiresAt else { cancelSession(session, reason: "fallback-request-expired"); return snapshot(session) }
        guard now - session.core.preparedAt <= NotificationReplyCore.maxSetupSeconds else {
            cancelSession(session, reason: "announcement-setup-limit"); return snapshot(session)
        }
        let available = dispatchReadiness(session)
        guard available == .ready else { cancelSession(session, reason: available.rawValue); return snapshot(session) }
        session.fallback = .init(uptime: deliveredUptime, wall: deliveredWall, reason: skipReason)
        // The old banner's time is retained separately. This FIRST opportunity begins
        // when this actor synchronously presents Say Reply, after both facts are known. — GPT-6.1 Sol
        session.core.fallbackReady(at: now)
        publish(session); return snapshot(session)
    }
    func cancel(event: UUID, instance: UUID, reason: String) throws -> [String: Any] {
        let session = try selected(event, instance)
        cancelSession(session, reason: "client-cancelled"); return snapshot(session)
    }
    func beginTyping(event: UUID) {
        guard active == event, shown == event, let session = sessions[event], session.core.canBeginTyping,
              !session.presentationDismissed, session.lease.valid, captureReadiness(session) == .ready,
              session.origin != nil else { return }
        // Like accepting spoken Reply, this is local draft admission, not a send.
        // Existing origin watches remain authoritative; final dispatch revalidates.
        if session.core.beginTyping(now: now) { resetRecognition?() }
        publish(session)
        checkOrigin(session)
    }
    func updateTypedText(event: UUID, text: String) {
        guard active == event, let session = sessions[event], !session.presentationDismissed,
              session.core.typingReply, session.lease.valid else { return }
        guard captureReadiness(session) == .ready else { cancelSession(session, reason: captureReadiness(session).rawValue); return }
        session.typingError = session.core.updateTypedText(text) ? nil : NotificationReplyHUDContent.cause("reply-size-limit")
        publish(session)
    }
    func submitTypedReply(event: UUID) {
        guard active == event, let session = sessions[event], !session.presentationDismissed,
              session.core.typingReply, session.lease.valid else { return }
        guard captureReadiness(session) == .ready else { cancelSession(session, reason: captureReadiness(session).rawValue); return }
        guard session.typingError == nil else { return }
        if session.core.submitTypedReply(now: now) { session.typingError = nil }
        // The same End boundary owns final FIFO/media cleanup and the one exact
        // dispatch. A button never submits around that existing boundary.
        publish(session)
    }
    func status(event: UUID, instance: UUID) throws -> [String: Any] {
        let session = try selected(event, instance)
        let capture = captureReadiness(session)
        if session.core.interceptsSpeech, capture != .ready { cancelSession(session, reason: capture.rawValue) }
        session.core.ownerSeen(at: now)
        if session.core.phase == .composing, session.core.manualFinish,
           session.core.ownerLeaseExpiresUptime.map({ now < $0 }) == true, let owner = session.videoOwner {
            compositionVideo.renew(owner)
        }
        publish(session)
        return snapshot(session)
    }

    func mediaReleased(event: UUID, instance: UUID, released: Bool, expiresAt: Double = .infinity) async throws -> [String: Any] {
        let session = try selected(event, instance)
        guard !session.releaseAcknowledged else { return snapshot(session) }
        if let owner = session.videoOwner {
            if !session.core.releaseRequested { cancelSession(session, reason: "media-release-before-dispatch") }
            let clean = await withCheckedContinuation { continuation in
                compositionVideo.release(owner) { continuation.resume(returning: $0) }
            }
            guard sessions[event] === session, !session.releaseAcknowledged else { return snapshot(session) }
            if clean, wallClock() >= expiresAt, session.core.canDispatch {
                cancelSession(session, reason: "media-release-request-expired")
            }
            if !clean || wallClock() >= expiresAt {
                return try finishMediaRelease(session, released: false, expiresAt: expiresAt)
            }
        }
        return try finishMediaRelease(session, released: released, expiresAt: expiresAt)
    }
    // Extraction of the existing post-FIFO admission. The named composing pause
    // must now finish too; origin, expiry and once-only dispatch stay here. — GPT-6.1 Sol
    private func finishMediaRelease(_ session: Session, released: Bool, expiresAt: Double) throws -> [String: Any] {
        let event = session.event
        session.releaseAcknowledged = true
        session.mediaReleaseConfirmed = released
        // OI194: the Stop cue now plays once on the core's genuine acceptance (publish), like the
        // other three controls; this confirmed cleanup is its separate result. The former
        // cleanup-time cue is gone. A cancellation reason alone never cues. — Claude Opus 5.5
        // A reply Ethan started that this release ends shows its cancellation first; publish below
        // still hides it. Anything else hides here as before. Display only. — Claude Opus 5.5
        let endsAcceptedReply = session.core.acceptedControls.contains(.reply) && session.core.interceptsSpeech
        if shown == event, !released || !session.core.canDispatch, !endsAcceptedReply { shown = nil; showPresentation?(nil) }
        guard released, session.core.canDispatch, dispatchReadiness(session) == .ready, let origin = session.origin,
              let body = session.core.body, let desktop = currentDesktop() else {
            if session.core.interceptsSpeech { session.core.cancel(released ? "media-release-before-dispatch" : "media-release-unconfirmed") }
            session.lease.cancel(); publish(session); return snapshot(session)
        }
        let claims = files.directory.appendingPathComponent("dispatch-claims"), lease = session.lease
        let validate = validateOrigin, wall = wallClock, submit = submitRelay
        let deadline = wall() + 60
        let prompt = try origin.candidateMessage(event: event, spokenText: session.spokenText, body: body, typed: session.core.typedReply)
        let request = NotificationReplyBridge.Request(id: UUID(), event: event, instance: instance,
                                                       thread: session.thread, prompt: prompt, expires: deadline)
        session.replyIdentity = try origin.replyIdentity(event: event, spokenText: session.spokenText, body: body, typed: session.core.typedReply)
        deliveryTasks[event] = Task { [weak self, weak session] in
            let reserved: Result<Void, Error> = await Task.detached(priority: .utility) {
                Result {
                    try origin.reserve(event: event, claims: claims, validate: { try validate(origin) }, valid: {
                        lease.valid && wall() < min(deadline, expiresAt) && kill(desktop.pid, 0) == 0
                    })
                }
            }.value
            guard let self, let session, self.sessions[event] === session else { return }
            defer {
                self.deliveryTasks[event] = nil
                self.publish(session)
                self.checkOrigin(session)
            }
            do {
                try reserved.get()
                guard lease.valid, self.dispatchReadiness(session) == .ready, wall() < deadline,
                      let current = self.currentDesktop(), current.pid == desktop.pid, current.executable == desktop.executable else {
                    throw Failure.unavailable
                }
                session.relay = .init(request: request.id, executable: desktop.executable, pid: desktop.pid, expires: deadline)
                self.publish(session)
                let receipt = try await Task.detached(priority: .utility) {
                    guard lease.valid, wall() < deadline else { throw Failure.unavailable }
                    return try submit(request)
                }.value
                self.receiveBridgeReceipt(receipt, event: event)
                if !lease.valid && session.core.canDispatch { throw Failure.unavailable }
            } catch {
                let unavailable = (error as? NotificationReplyBridge.Failure) == .dependencyUnavailable
                if session.relay?.sendClaimed == true {
                    self.cancelSession(session, reason: "relay-send-unconfirmed")
                } else {
                    session.lease.cancel()
                    session.core.cancel(unavailable ? "agent-bridge-unavailable" :
                        (session.relay == nil ? Self.reason(error) : "relay-start-unconfirmed"), unavailable: true)
                }
            }
        }
        return snapshot(session)
    }

    /// Agent Bridge has already verified the actual relay, exclusive claim and
    /// payload hash. This fresh authorization still belongs to the exact live
    /// H Chat attempt, source question, captured reply and desktop process.
    func authorizeBridgeSend(event: UUID, instance: UUID, request: UUID, relayThread: UUID, expiresAt: Double, preview: Bool = false) async throws -> [String: Any] {
        let session = try selected(event, instance)
        guard let relay = session.relay, relay.request == request, relayThread != session.thread, !relay.sendClaimed,
              relay.thread == relayThread || (preview && relay.thread == nil),
              session.releaseAcknowledged, session.core.canDispatch, session.lease.valid,
              dispatchReadiness(session) == .ready, !session.presentationDismissed, wallClock() < min(relay.expires, expiresAt),
              let origin = session.origin, let body = session.core.body, let identity = session.replyIdentity,
              let current = currentDesktop(), current.pid == relay.pid, current.executable == relay.executable else { throw Failure.unavailable }
        let validate = validateSubmittedOrigin
        try await Task.detached(priority: .utility) { try validate(origin, identity) }.value
        guard sessions[event] === session, session.relay === relay, !relay.sendClaimed, session.lease.valid,
              session.core.canDispatch, dispatchReadiness(session) == .ready, !session.presentationDismissed,
              wallClock() < min(relay.expires, expiresAt), let latest = currentDesktop(),
              latest.pid == relay.pid, latest.executable == relay.executable else { throw Failure.unavailable }
        guard relay.thread == relayThread || (preview && relay.thread == nil) else { throw Failure.unavailable }
        if preview {
            relay.thread = relayThread
        } else {
            try files.claimRelaySend(event)
            session.replyIdentity = identity.acceptingRelay(from: relayThread)
            relay.sendClaimed = true
            publish(session)
        }
        let message = try origin.candidateMessage(event: event, spokenText: session.spokenText, body: body, typed: session.core.typedReply)
        let digest = SHA256.hash(data: Data(message.utf8)).map { String(format: "%02x", $0) }.joined()
        return ["eventID": event.uuidString.lowercased(), "instance": instance.uuidString.lowercased(),
                "bridgeRequestID": request.uuidString.lowercased(), "relayThreadID": relayThread.uuidString.lowercased(),
                "threadID": session.thread.uuidString.lowercased(),
                "messageSHA256": digest,
                "sendBeforeWall": min(relay.expires, expiresAt)]
    }

    func receiveBridgeReceipt(_ receipt: NotificationReplyBridge.Receipt, event: UUID) {
        guard let session = sessions[event], let relay = session.relay, receipt.id == relay.request else { return }
        let exact = relay.sendClaimed && receipt.thread == session.thread && receipt.relay == relay.thread
        switch receipt.state {
        case .confirmed:
            if exact { checkOrigin(session) }
        case .accepted:
            if exact, let accepted = receipt.acceptedAt, accepted.isFinite,
               accepted <= min(relay.expires, wallClock() + 0.5), relay.nativeAcceptedWall == nil {
                relay.nativeAcceptedWall = accepted
                session.queuedAt = now - max(0, wallClock() - accepted)
                session.core.queued()
                publish(session)
                checkOrigin(session)
            }
        case .unknown:
            break // A lost local receipt cannot revoke an already dispatched native call.
        case .unavailable, .invalid, .conflict:
            session.lease.cancel()
            session.core.cancel(relay.sendClaimed ? "relay-send-unconfirmed" : "relay-start-unconfirmed", unavailable: true)
        }
    }

    func recognized(_ recognition: NotificationReplyCore.Recognition) {
        guard let id = active, let session = sessions[id] else { return }
        let capture = captureReadiness(session)
        guard capture == .ready else { cancelAll(capture.rawValue); return }
        // Typing may outlive capture. The retained typed draft needs no microphone,
        // but a spoken dismissal still requires the current shared listener. — GPT-6.1 Sol
        if session.core.typedReply, readiness != .ready { return }
        session.core.observe(recognition, now: now)
        if session.core.canYieldUnclaimedSpeech(recognition, now: now),
           matchesWake?(recognition.text, .whole) == true,
           matchesWake?(session.spokenText, .contains) != true {
            session.core.cancel("start-voice-command")
            // This exact, still-fresh frame continues through SpeechListener's
            // normal onText/onFrame callbacks. Do not discard or replay it.
            // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            publish(session, preservingRecognition: true)
            return
        }
        if let requested = session.core.finalizeThrough { finalizeRecognition?(requested) }
        publish(session)
    }
    // The same local control matcher owns admission; opening the notification chat retains
    // its physical-input snapshot. No external classifier gates Reply, Stop or navigation. — Codex
    private func approveSpokenControl(_ candidate: NotificationReplyCore.ControlCandidate, in session: Session) -> NotificationReplyCore.ControlDecision {
        if session.hiddenStopOnly && candidate.control != .stop { return .reject }
        let settings = commandRejectionWords(), key = candidate.control.spellingKey
        let words = candidate.words.map(\.text), range = candidate.range
        guard range.lowerBound >= 0, !range.isEmpty, range.upperBound <= words.count else { return .reject }
        if candidate.control == .stop, PhraseMatcher.isEmbeddedSilence(words, range: range) { return .reject }
        let span = Array(candidate.words[range])
        let nativeClock = span.first?.nativeClock
        let measured = nativeClock != nil && span.allSatisfy {
            $0.nativeClock == nativeClock && $0.nativeStart?.isFinite == true && $0.nativeEnd?.isFinite == true
                && $0.nativeStart! <= $0.nativeEnd!
        } && span.first!.nativeStart! <= span.last!.nativeEnd!
        let clock = measured ? nativeClock! : candidate.context
        let audio = measured ? span.first!.nativeStart!...span.last!.nativeEnd! : span[0].start...span[span.count - 1].end
        guard !session.rejectedControls.contains(where: {
            $0.control == candidate.control && $0.clock == clock && SpeechOccurrenceTimings.overlaps($0.audio, audio)
        }) else { return .reject }
        let rule = settings.entry(for: key)
        var breaks = Set<Int>()
        if rule.sentence.isActive {
            for index in words.indices.dropFirst() {
                let left = candidate.words[index - 1], right = candidate.words[index]
                if left.nativeClock != nil, left.nativeClock == right.nativeClock,
                   let end = left.nativeEnd, let start = right.nativeStart, end.isFinite, start.isFinite,
                   start - end + 1e-9 >= CommandEnding.threshold { breaks.insert(index) }
            }
        }
        if let match = settings.match(key, words: words, range: range, starts: candidate.utteranceStarts, breaks: breaks) {
            if match.sentenceMode == .trial {
                sentenceTrial?(key, match, clock, range, audio)
            } else {
                session.rejectedControls.append(.init(control: candidate.control, clock: clock, audio: audio))
                if session.rejectedControls.count > 64 { session.rejectedControls.removeFirst() }
                return .reject
            }
        }
        if !rule.after.isEmpty || (rule.sentence.mode == .on && !rule.sentence.after.isEmpty),
           now > span[span.count - 1].end + NotificationReplyCore.Limits.controlFreshnessSeconds { return .reject }
        if settings.needsFollowingContext(key, words: words, end: range.upperBound, starts: candidate.utteranceStarts, breaks: breaks), !candidate.finalized {
            // Native command flushing proves stable words, not silence. Reuse actual
            // decoded progress and the existing PCM quiet counter; no new listener/timer.
            let quiet = commandQuietSeconds()
            guard let progress = candidate.processedThrough, progress.isFinite, quiet.isFinite,
                  progress - (candidate.words.last?.end ?? .infinity) + 1e-9 >= CommandEnding.threshold,
                  quiet + 1e-9 >= CommandEnding.threshold else { return .pending }
        }
        if candidate.control == .openChat { session.navigationInput = physicalInputCounters() }
        return .allow
    }
    func processed(through time: Double) {
        guard let id = active, let session = sessions[id] else { return }
        session.core.processed(through: time, now: now)
    }
    func interrupted(_ reason: String) {
        let recognitionOnly = ["recognition-finalization-failed", "recognition-audio-gap", "recognition-failed", "recognition-stalled", "listening-stopped"].contains(reason)
        for session in sessions.values where !(recognitionOnly && (session.core.typedReply || !session.core.spokenInputAvailable)) {
            if session.core.interceptsSpeech || session.core.canDispatch || deliveryTasks[session.event] != nil {
                cancelSession(session, reason: reason)
            }
        }
    }
    // Losing the dock withdraws the offer. Only a user dismissal requests a speech stop,
    // and a draft Ethan already started retains its own delivery checks. — GPT-6.3 Astra
    func didUndock() {
        guard let active, let session = sessions[active], !session.hiddenStopOnly,
              !session.core.acceptedControls.contains(.reply) else { return }
        hidePresentation(session)
        if currentDismissalReadiness?() == .ready, session.core.restrictToSpeechDismissalOnly() {
            session.hiddenStopOnly = true
            dropOrigin(session)
            publish(session)
        } else { cancelSession(session, reason: Readiness.undocked.rawValue) }
    }
    private func hidePresentation(_ session: Session) {
        session.presentationDismissed = true
        if presentedOriginEvent == session.event { presentedOriginEvent = nil }
        if shown == session.event { shown = nil; showPresentation?(nil) }
    }
    func dismiss(event: UUID) {
        guard let session = sessions[event] else { return }
        hidePresentation(session)
        // Hiding cannot retract a queue already in flight; the eventual receipt remains authoritative. — GPT-6.1 Sol
        if session.core.interceptsSpeech {
            var reason = "user-dismissed"
            if deliveryTasks[event] == nil, session.relay?.sendClaimed != true {
                session.core.dismiss()
                reason = session.core.reason
            }
            cancelSession(session, reason: reason)
        }
    }
    // Explicit Open chat only: no draft, reply, cancellation or automatic-send
    // state changes. Revalidate the exact current Codex owner at the click and
    // use the existing UUID deep-link route, never a title/foreground fallback.
    // A retired heavy reply still retains its small Session/thread identity. — GPT-6.1 Sol
    func openPresentedOrigin(event: UUID, valid: @escaping () -> Bool = { true }, started: @escaping () -> Bool = { true }) async -> Bool {
        guard !openingOrigin, !Task.isCancelled, presentedOriginEvent == event,
              let session = sessions[event], !session.presentationDismissed,
              currentReadiness() != .desktopUnavailable,
              let desktop = currentDesktop(), desktopLaunchDate(desktop.executable, desktop.pid) != nil else { return false }
        openingOrigin = true
        defer { openingOrigin = false }
        let stillValid = { [weak self, weak session] in
            guard let self, let session else { return false }
            return valid() && !Task.isCancelled && self.presentedChatEvent == event && !session.presentationDismissed
        }
        let beforeOpen = { stillValid() && started() }
        let opened: Bool
        if let guardedOpenOrigin { opened = await guardedOpenOrigin(desktop.pid, session.thread, beforeOpen, stillValid) }
        else { opened = beforeOpen() ? await openOrigin(desktop.pid, session.thread) : false }
        Diagnostics.shared.record("notification.reply.open_chat", info: ["notification_event": event.uuidString,
            "thread": session.thread.uuidString, "opened": String(opened)])
        return opened
    }
    func cancelAll(_ reason: String) {
        for session in sessions.values where session.core.interceptsSpeech || session.core.canDispatch || deliveryTasks[session.event] != nil {
            cancelSession(session, reason: reason)
        }
    }
    func shutdown() async {
        presentedOriginEvent = nil
        cancelAll("app-closing")
        for session in sessions.values {
            if let owner = session.videoOwner {
                _ = await withCheckedContinuation { continuation in
                    compositionVideo.release(owner) { continuation.resume(returning: $0) }
                }
            }
        }
        timer?.invalidate(); timer = nil
        for task in originTasks.values { task.cancel() }; originTasks.removeAll()
        for task in deliveryTasks.values { await task.value }
        showPresentation?(nil); await files.flush()
    }
    private func cancelSession(_ session: Session, reason: String) {
        if session.interruptionReason == nil { session.interruptionReason = reason }
        Diagnostics.shared.record("notification.reply.interruption", info: ["notification_event": session.event.uuidString,
            "cause": reason, "send_claimed": String(session.relay?.sendClaimed == true), "phase": session.core.phase.rawValue])
        session.lease.cancel()
        // An in-flight queue command may already have succeeded. Its receipt decides queued/unknown; cancellation cannot promise unsent. — GPT-6.1 Sol
        if deliveryTasks[session.event] == nil {
            session.core.cancel(session.relay?.sendClaimed == true ? "relay-send-unconfirmed" : reason,
                                unavailable: session.relay?.sendClaimed == true)
        }
        publish(session)
    }

    private struct RejectedControl {
        let control: NotificationReplyControl
        let clock: UUID
        let audio: ClosedRange<Double>
    }
    private final class Session {
        struct Fallback { let uptime: Double; let wall: Double; let reason: String }
        let event: UUID, thread: UUID, turn: UUID?
        let question: String
        var spokenText: String
        let spokenFingerprint: Data
        var core: NotificationReplyCore
        var hiddenStopOnly = false
        var origin: NotificationReplyOrigin?
        var boundDesktop: (executable: URL, pid: Int32, launched: Date)?
        var videoOwner: UUID?
        var videoReleaseStarted = false
        var media: MediaHold = .none
        var started: Double?
        var fallback: Fallback?
        var releaseAcknowledged = false
        var mediaReleaseConfirmed: Bool?
        var presentationDismissed = false
        var controlAttempts: [ControlAttempt] = []
        var handledChatRequests = 0
        var navigationTask: Task<Void, Never>?
        var navigationInput: [UInt32]?
        var rejectedControls: [RejectedControl] = []
        var queuedAt: Double?
        var releaseRequestedAt: Double?
        var replyIdentity: NotificationReplyOrigin.ReplyIdentity?
        var navigationAttempted = false
        var interruptionReason: String?
        var typingError: String?
        final class Relay {
            let request: UUID
            let executable: URL
            let pid: Int32
            let expires: Double
            var thread: UUID?
            var sendClaimed = false
            var nativeAcceptedWall: Double?
            init(request: UUID, executable: URL, pid: Int32, expires: Double) {
                self.request = request; self.executable = executable; self.pid = pid; self.expires = expires
            }
        }
        var relay: Relay?
        var revision = 0, signature = ""
        var presentedTextRevision = -1
        var observers: [DispatchSourceFileSystemObject] = []
        let lease = NotificationReplyLease()
        init(event: UUID, thread: UUID, turn: UUID?, question: String, spokenText: String, at: Double, limits: NotificationReplyCore.Limits, commands: NotificationReplyCore.Commands, manualFinish: Bool, stopSpeaking: Bool, spokenInputAvailable: Bool = true, replyEnabled: Bool = true) {
            self.event = event; self.thread = thread; self.turn = turn; self.question = question; self.spokenText = spokenText
            spokenFingerprint = Data(SHA256.hash(data: Data(spokenText.utf8)))
            core = .init(at: at, limits: limits, commands: commands, manualFinish: manualFinish, stopSpeaking: stopSpeaking, spokenInputAvailable: spokenInputAvailable, replyEnabled: replyEnabled)
        }
        deinit { observers.forEach { $0.cancel() } }
    }
    private func selected(_ event: UUID, _ owner: UUID) throws -> Session {
        guard instance == owner else { throw Failure.differentInstance }
        guard let session = sessions[event] else { throw Failure.invalidEvent }
        return session
    }
    private func dispatchReadiness(_ session: Session) -> Readiness {
        guard settings.enabled else { return .disabled }
        return session.core.typedReply || !session.core.spokenInputAvailable ? typingReadiness : currentReadiness()
    }
    private func dropOrigin(_ session: Session) {
        session.lease.cancel()
        session.observers.forEach { $0.cancel() }; session.observers.removeAll()
        originTasks[session.event]?.cancel(); originTasks[session.event] = nil
        originAgain.remove(session.event)
        session.origin = nil; session.replyIdentity = nil
    }
    private func captureReadiness(_ session: Session) -> Readiness {
        if session.hiddenStopOnly {
            guard settings.enabled else { return .disabled }
            return currentDismissalReadiness?() ?? .listenerUnavailable
        }
        let value = dispatchReadiness(session)
        if value == .voiceActive, session.core.stopSpeaking,
           (!session.core.replyEnabled || [.preparing, .announcing].contains(session.core.phase)),
           currentDismissalReadiness?() == .ready { return .ready }
        if value == .codexUnavailable, session.core.manualFinish, session.core.phase == .composing,
           let desktop = session.boundDesktop, desktopLaunchDate(desktop.executable, desktop.pid) == desktop.launched {
            return .ready
        }
        return value
    }
    // Verify the already-bound process directly: CodexVoiceSpeed.executable(pid:)
    // re-enters global discovery and cannot prove continuity during its failure.
    // PID reuse and missing native identity stay closed. Found and fixed by GPT-6.1 Sol.
    private func desktopLaunchDate(_ executable: URL, _ pid: Int32) -> Date? {
        guard let process = readDesktopProcess(pid), !process.terminated, let bundle = process.bundle,
              VoiceBridge.isCodexApplication(bundleIdentifier: process.bundleIdentifier, bundlePath: bundle.path,
                  reportedExecutable: process.reportedExecutable, actualExecutable: process.actualExecutable),
              let launched = process.launched, (try? configurationExecutable(bundle)) == executable else { return nil }
        return launched
    }
    private func validClock(_ uptime: Double, _ wall: Double, maxAge: Double) -> Bool {
        uptime.isFinite && wall.isFinite && now - uptime >= -0.05 && now - uptime <= maxAge &&
            abs((wallClock() - wall) - (now - uptime)) <= 0.5
    }
    private func awaitingRelayArrival(_ session: Session) -> Bool {
        guard let relay = session.relay, relay.sendClaimed, session.core.phase != .delivered else { return false }
        // Reuse the existing queued-arrival allowance from actual native acceptance; never
        // extend the original send/claim deadline or hold the microphone/media for this wait. — GPT-6.1 Sol
        if let queued = session.queuedAt { return now - queued < 60 }
        return wallClock() < relay.expires
    }
    private func deliverySnapshot(_ session: Session) -> [String: Any] {
        let state: String
        if session.core.phase == .delivered { state = "arrived" }
        else if awaitingRelayArrival(session) || session.core.canDispatch || deliveryTasks[session.event] != nil { state = "pending" }
        else if session.relay?.sendClaimed == true || session.core.phase == .queued { state = "unconfirmed" }
        else { state = "not-submitted" }
        return ["state": state, "sendClaimed": session.relay?.sendClaimed ?? false,
                "sendBeforeWall": session.relay?.expires as Any? ?? NSNull(),
                // The observer pins each non-null deadline once. Pre-acceptance is bounded
                // by sendBeforeWall; publish the observation deadline only after native ACK.
                "observeBeforeWall": session.relay?.nativeAcceptedWall.map { $0 + 60 } as Any? ?? NSNull()]
    }
    private func snapshot(_ session: Session) -> [String: Any] {
        let limits = session.core.limits
        return ["outcomeProtocolVersion": 1, "questionID": session.question,
                "turnID": session.turn?.uuidString.lowercased() ?? "", "delivery": deliverySnapshot(session),
                "interruptionReason": session.interruptionReason as Any? ?? NSNull(),
                "protocolVersion": 1, "eventID": session.event.uuidString.lowercased(), "threadID": session.thread.uuidString.lowercased(),
                "instance": instance.uuidString.lowercased(), "statusFile": files.path(session.event).path,
                "phase": session.core.phase.rawValue, "reason": session.core.reason, "releaseRequested": session.core.releaseRequested,
                "releaseAcknowledged": session.releaseAcknowledged, "replyAccepted": session.core.acceptedControls.contains(.reply),
                "canSayReply": session.core.canSayReply,
                "manualFinish": session.core.manualFinish,
                "stopSpeaking": session.core.stopSpeaking,
                "ownerLeaseSeconds": NotificationReplyCore.ownerLeaseSeconds,
                "ownerLeaseExpiresUptime": session.core.ownerLeaseExpiresUptime as Any? ?? NSNull(),
                "opportunityKind": session.fallback != nil ? "visual" : session.core.audioEndedAt != nil ? "audio" : "none",
                "opportunityUptime": session.core.opportunityAt as Any? ?? NSNull(),
                "visualDeliveredUptime": session.fallback?.uptime as Any? ?? NSNull(),
                "visualDeliveredWall": session.fallback?.wall as Any? ?? NSNull(),
                "maxSetupSeconds": NotificationReplyCore.maxSetupSeconds,
                "maxAnnouncementSeconds": NotificationReplyCore.maxAnnouncementSeconds,
                "maxHoldSeconds": limits.maxHoldSeconds,
                "limits": ["commandSeconds": limits.commandSeconds, "idleSeconds": limits.idleSeconds, "replySeconds": limits.replySeconds,
                           "confirmationSeconds": limits.confirmationSeconds, "endConfirmationSeconds": limits.endConfirmationSeconds,
                           "commandDrainSeconds": limits.commandDrainSeconds, "maxHoldSeconds": limits.maxHoldSeconds]]
    }
    private func publish(_ session: Session, preservingRecognition: Bool = false) {
        if !session.core.acceptedControls.contains(.reply),
           ["listening-stopped", Readiness.listeningOff.rawValue, Readiness.listenerUnavailable.rawValue,
            Readiness.undocked.rawValue].contains(session.core.reason) { hidePresentation(session) }
        drainChatNavigation(session)
        if session.core.releaseRequested, session.releaseRequestedAt == nil { session.releaseRequestedAt = now }
        for control in NotificationReplyControl.allCases { acknowledge(control, in: session) }
        if session.core.acceptedControls.contains(.stop), session.core.releaseRequested, !session.presentationDismissed {
            dismiss(event: session.event)
        }
        if session.core.releaseRequested, active == session.event {
            active = nil
            if !preservingRecognition && (!session.hiddenStopOnly || session.started != nil) { resetRecognition?() }
        }
        updateVideoOwnership(session)
        let signature = session.core.phase.rawValue + ":" + session.core.reason + ":" + String(session.core.confirmingReply) + ":" + String(session.releaseAcknowledged) + ":" + String(session.relay?.sendClaimed ?? false) + ":" + String(describing: session.media)
            + ":" + String(describing: session.mediaReleaseConfirmed)
            + ":" + String(describing: session.relay?.nativeAcceptedWall) + ":" + (session.interruptionReason ?? "")
            + ":" + (deliverySnapshot(session)["state"] as? String ?? "")
            + ":" + String(session.core.typedReply) + ":" + (session.typingError ?? "")
        guard session.signature != signature else {
            if session.core.phase == .composing, session.presentedTextRevision != session.core.textRevision {
                present(session)
            }
            return
        }
        let first = session.signature.isEmpty
        session.signature = signature; session.revision += 1
        lastPhase = session.core.phase; lastReason = session.core.reason
        files.write(snapshot(session), event: session.event, revision: session.revision)
        Diagnostics.shared.record("notification.reply.phase", info: ["notification_event": session.event.uuidString, "phase": session.core.phase.rawValue, "reason": session.core.reason,
            "confirming_start": String(session.core.confirmingReply)])
        outcome?(session.event, session.core.phase, session.core.reason, first)
        if let attempt = session.controlAttempts.last {
            commandOutcome?(attempt, session.core.phase, session.core.reason, session.mediaReleaseConfirmed)
        }
        present(session)
        if session.releaseAcknowledged, !session.core.canDispatch, shown == session.event {
            shown = nil; showPresentation?(nil)
        }
        if session.core.phase == .queued {
            if session.queuedAt == nil { session.queuedAt = now }
            if session.releaseAcknowledged { session.spokenText = "" }
        }
        if [.cancelled, .unavailable, .delivered].contains(session.core.phase) { retireHeavyState(session) }
    }
    private func acknowledge(_ control: NotificationReplyControl, in session: Session) {
        guard session.core.acceptedControls.contains(control), !session.controlAttempts.contains(where: { $0.control == control }) else { return }
        session.controlAttempts.append(.init(id: UUID(), event: session.event, control: control, startedAt: wallClock()))
        acceptedControl?(control, session.event)
    }
    private func drainChatNavigation(_ session: Session) {
        guard session.navigationTask == nil, session.handledChatRequests < session.core.openChatRequests else { return }
        session.navigationTask = Task { @MainActor [weak self, weak session] in
            guard let self, let session else { return }
            defer { session.navigationTask = nil }
            while session.handledChatRequests < session.core.openChatRequests {
                let expires = min(self.now + session.core.limits.confirmationSeconds,
                                  session.core.openChatDeadlines[session.handledChatRequests])
                let input = session.navigationInput ?? self.physicalInputCounters()
                session.handledChatRequests += 1
                var attempt: ControlAttempt?
                let opened = await self.openPresentedOrigin(event: session.event, valid: { [weak self, weak session] in
                    guard let self, let session else { return false }
                    return self.now <= expires && !session.core.releaseRequested && self.captureReadiness(session) == .ready
                        && self.physicalInputCounters() == input
                }, started: { [weak self, weak session] in
                    guard let self, let session else { return false }
                    let accepted = ControlAttempt(id: UUID(), event: session.event, control: .openChat, startedAt: self.wallClock())
                    attempt = accepted
                    session.controlAttempts.append(accepted)
                    if session.controlAttempts.count > 64,
                       let old = session.controlAttempts.firstIndex(where: { $0.control == .openChat }) { session.controlAttempts.remove(at: old) }
                    self.acceptedControl?(.openChat, session.event)
                    return true
                })
                if let attempt { self.commandOutcome?(attempt, opened ? .delivered : .unavailable, opened ? "chat-opened" : "chat-open-unconfirmed", opened) }
                guard !Task.isCancelled else { return }
            }
        }
    }
    // Initial Say Reply still resumes after TTS. Only an accepted manual reply gets
    // a separate named share, including visual replies after the speaker exited. — GPT-6.1 Sol
    private func updateVideoOwnership(_ session: Session) {
        if session.core.phase == .composing, session.core.manualFinish, session.videoOwner == nil {
            let owner = UUID(); session.videoOwner = owner
            Diagnostics.shared.record("notification.reply.video_owner", info: ["notification_event": session.event.uuidString, "owner": owner.uuidString])
            compositionVideo.acquire(owner) { [weak self, weak session] media in
                guard let self, let session, self.sessions[session.event] === session,
                      !session.core.releaseRequested, session.media != media else { return }
                session.media = media
                Diagnostics.shared.record("notification.reply.video_state", info: ["notification_event": session.event.uuidString,
                    "owner": owner.uuidString, "state": String(describing: media)])
                self.publish(session)
            }
        }
        if session.core.releaseRequested, let owner = session.videoOwner, !session.videoReleaseStarted {
            session.videoReleaseStarted = true
            compositionVideo.release(owner) { [weak self, weak session] clean in
                guard let self, let session, self.sessions[session.event] === session else { return }
                session.media = clean ? .none : .unconfirmed
                if !clean, session.core.canDispatch { self.cancelSession(session, reason: "media-release-unconfirmed") }
            }
        }
    }
    private func present(_ session: Session) {
        // After release, a reply Ethan accepted used to vanish with no outcome: sent, unconfirmed and
        // failed all looked the same. Show this event's FIRST outcome on the panel already showing it;
        // the hide below still follows, and the panel owns its finite read time. Display only. — Claude Opus 5.5
        let accepted = session.core.acceptedControls.contains(.reply)
        // A claimed send that arrives after its unconfirmed outcome may still say Reply sent, but
        // only on the panel that last showed this event's outcome. — Claude Opus 5.5
        let outcome = accepted && !session.core.interceptsSpeech
            && (shown == session.event || (session.core.phase == .delivered && lastOutcome == session.event))
        guard (!session.releaseAcknowledged || session.core.canDispatch || outcome), !session.presentationDismissed, active == nil || active == session.event else { return }
        lastOutcome = accepted && [.cancelled, .unavailable, .delivered].contains(session.core.phase) ? session.event : nil
        session.presentedTextRevision = session.core.textRevision; shown = session.event
        presentedOriginEvent = session.event
        // Releasing shows the exact End-finished body being sent, from the same core state. — Claude Opus 5.5
        let draft = [.composing, .releasing].contains(session.core.phase) ? session.core.draftText : ""
        showPresentation?(.init(event: session.event, phase: session.core.phase, reason: session.core.reason,
            spokenText: session.spokenText, replyText: draft, commandSeconds: session.core.limits.commandSeconds,
            confirmingReply: session.core.confirmingReply, canSayStopSpeaking: session.core.canSayStopSpeaking,
            deliveryPending: session.releaseAcknowledged && session.core.canDispatch, deliveryCommitted: session.relay?.sendClaimed ?? false,
            replyAccepted: accepted, manualFinish: session.core.manualFinish, confirmingFinish: session.core.confirmingFinish, media: session.media,
            canTypeReply: session.core.canBeginTyping && session.origin != nil && session.lease.valid,
            typingReply: session.core.typingReply, canSubmitTypedReply: session.core.canSubmitTypedReply && session.typingError == nil,
            typingError: session.typingError, canSayReply: session.core.canSayReply, canOpenChat: true,
            finishInstructions: session.core.finishInstructions))
    }
    private func startTimer() {
        guard timer == nil else { return }
        let timer = Timer(timeInterval: 0.1, repeats: true) { [weak self] _ in Task { @MainActor in self?.checkBounds() } }
        RunLoop.main.add(timer, forMode: .common); self.timer = timer
    }
    func checkBounds() {
        for session in sessions.values {
            let capture = captureReadiness(session)
            if session.core.interceptsSpeech, capture != .ready { cancelSession(session, reason: capture.rawValue) }
            // Reuse the current recognizer context if an unclaimed wake crosses
            // only the normal Reply timeout. All other endings still discard it.
            // Found by Claude Opus 5.5. Fixed by GPT-6.1 Sol.
            let preserveWake = session.core.unclaimedRecognition(now: now).map {
                matchesWake?($0.text, .prefix) == true && matchesWake?(session.spokenText, .contains) != true
            } ?? false
            session.core.tick(now: now)
            publish(session, preservingRecognition: preserveWake && session.core.phase == .cancelled && session.core.reason == "no-command")
            if let relay = session.relay, wallClock() >= relay.expires, !awaitingRelayArrival(session) {
                if session.core.canDispatch || session.core.phase == .queued {
                    if relay.sendClaimed { session.core.relayDeliveryExpired(); publish(session) }
                    else { cancelSession(session, reason: "relay-send-unconfirmed") }
                }
                retireHeavyState(session)
            }
            if session.started == nil, session.core.opportunityAt == nil, session.core.releaseRequested, !session.releaseAcknowledged, now - session.core.preparedAt > 10 {
                session.releaseAcknowledged = true
                session.mediaReleaseConfirmed = false
                if shown == session.event { shown = nil; showPresentation?(nil) }
                publish(session)
            }
            if let queuedAt = session.queuedAt, now - queuedAt >= 60 {
                if session.core.phase == .queued { session.core.relayDeliveryExpired(); publish(session) }
                retireHeavyState(session)
            }
            let audioBound = session.core.manualFinish ? session.releaseRequestedAt ?? now : session.core.opportunityAt ?? session.started.map { $0 + NotificationReplyCore.maxAnnouncementSeconds }
                ?? session.core.preparedAt + NotificationReplyCore.maxSetupSeconds
            let releaseBound = session.core.manualFinish ? 7 : session.core.limits.maxHoldSeconds
            if session.core.releaseRequested, !session.releaseAcknowledged,
               now - audioBound > releaseBound {
                session.releaseAcknowledged = true; session.mediaReleaseConfirmed = false; session.lease.cancel()
                // Finish the existing cleanup timeout as an unsent outcome, rather
                // than hiding a releasing session with its draft/watchers retained.
                // Found by Claude Opus 5.5. Fixed by GPT-6.1 Sol.
                if session.core.phase == .releasing {
                    session.core.cancel("media-release-unconfirmed")
                }
                // A late cleanup timeout must preserve a prior Cancel or genuine
                // interruption reason in status/history as well as on the panel.
                // Found and fixed by GPT-6.1 Sol.
                publish(session)
            }
        }
        let observingArrival = sessions.values.contains { session in
            (session.core.phase == .queued && session.origin != nil) ||
            awaitingRelayArrival(session) ||
            (session.core.canDispatch && (session.relay.map { wallClock() < $0.expires } ?? false))
        }
        if active == nil, deliveryTasks.isEmpty, !observingArrival, sessions.values.allSatisfy({ $0.releaseAcknowledged }) {
            timer?.invalidate(); timer = nil
        }
    }
    private func installObservers(_ session: Session) {
        guard let origin = session.origin else { return }
        var paths = [origin.rollout]
        if !session.question.isEmpty {
            paths.append(origin.home.appendingPathComponent(".codex/state/question-reminders/\(session.thread.uuidString.lowercased())"))
        }
        for path in paths {
            let fd = open(path.path, O_EVTONLY | O_NOFOLLOW)
            guard fd >= 0 else { session.core.cancel("origin-watch-unavailable", unavailable: true); return }
            let source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .extend, .delete, .rename, .revoke], queue: .main)
            source.setCancelHandler { close(fd) }
            source.setEventHandler { [weak self, weak session] in if let session { self?.checkOrigin(session) } }
            session.observers.append(source); source.resume()
        }
    }
    func waitForPendingDelivery() async {
        for task in deliveryTasks.values { await task.value }
        await files.flush()
    }
    private func checkOrigin(_ session: Session) {
        guard let origin = session.origin else { return }
        guard originTasks[session.event] == nil else { originAgain.insert(session.event); return }
        let queued = session.core.phase == .queued || session.relay?.sendClaimed == true
        let event = session.event
        let reply = session.replyIdentity, observe = observeOrigin
        originTasks[session.event] = Task { [weak self, weak session] in
            let result: Result<NotificationReplyOrigin.WatcherResult, Error> = await Task.detached(priority: .utility) {
                Result { try observe(origin, reply, queued) }
            }.value
            guard let self, let session else { return }
            self.originTasks[session.event] = nil
            switch result {
            case .success(let observation):
                if case .arrived = observation {
                    if let relay = session.relay, relay.sendClaimed {
                        // Saved exact host-tool arrival is authoritative even if a later cancellation made navigation ineligible. — GPT-6.1 Sol
                        session.core.relayDelivered()
                        await self.openAcceptedOrigin(session, origin: origin, desktop: (relay.executable, relay.pid))
                    } else { session.core.delivered() }
                }
            case .failure(let error):
                // A pre-dispatch check may finish after our own exact message arrives.
                // Recheck with its new digest; do not revoke another cancellation reason. — GPT-6.1 Sol
                if reply == nil, session.replyIdentity != nil, self.deliveryTasks[event] != nil {
                    self.originAgain.remove(event); self.checkOrigin(session); return
                }
                if session.core.phase != .queued && session.core.phase != .delivered,
                   !self.retainSpeechDismissalAfterOriginFailure(session, error: error) {
                    self.cancelSession(session, reason: Self.reason(error))
                }
            }
            self.publish(session)
            if self.originAgain.remove(session.event) != nil { self.checkOrigin(session) }
        }
    }
    // Reply origin validation cannot remove the only stop listener while its
    // exact notification audio is still pending/playing. Revoke reply authority
    // and its watchers, preserving all native capture/instance/time bounds.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    private func retainSpeechDismissalAfterOriginFailure(_ session: Session, error: Error) -> Bool {
        guard let failure = error as? NotificationReplyOrigin.Failure else { return false }
        switch failure {
        case .originStale, .originUnavailable, .questionClosed: break
        case .duplicateDispatch, .submissionUnknown, .invalidContent: return false
        }
        guard !Task.isCancelled, sessions[session.event] === session, active == session.event,
              !session.releaseAcknowledged, session.relay?.sendClaimed != true,
              deliveryTasks[session.event] == nil, captureReadiness(session) == .ready,
              session.core.restrictToSpeechDismissalOnly() else { return false }
        if session.interruptionReason == nil { session.interruptionReason = failure.rawValue }
        dropOrigin(session)
        Diagnostics.shared.record("notification.reply.dismissal_only", info: ["notification_event": session.event.uuidString,
            "cause": failure.rawValue, "phase": session.core.phase.rawValue])
        return true
    }
    private func openAcceptedOrigin(_ session: Session, origin: NotificationReplyOrigin,
                                    desktop: (executable: URL, pid: Int32)) async {
        guard !session.navigationAttempted, let reply = session.replyIdentity else { return }
        session.navigationAttempted = true
        let validate = validateSubmittedOrigin
        let valid = await Task.detached(priority: .utility) { (try? validate(origin, reply)) != nil }.value
        guard valid, session.lease.valid, !session.presentationDismissed, dispatchReadiness(session) == .ready, !Task.isCancelled,
              let current = currentDesktop(), current.pid == desktop.pid, current.executable == desktop.executable else { return }
        let opened = await openOrigin(desktop.pid, session.thread)
        Diagnostics.shared.record("notification.reply.navigation", info: ["notification_event": session.event.uuidString,
            "thread": session.thread.uuidString, "opened": String(opened)])
    }
    private func prune() {
        let completed = sessions.values.filter { $0.releaseAcknowledged && deliveryTasks[$0.event] == nil }
            .sorted { $0.core.preparedAt < $1.core.preparedAt }
        for session in completed.prefix(max(0, sessions.count - 96)) {
            session.observers.forEach { $0.cancel() }
            sessions[session.event] = nil; files.retire(session.event)
        }
    }
    private func retireHeavyState(_ session: Session) {
        session.navigationTask?.cancel(); session.navigationTask = nil
        session.spokenText = ""
        // A claimed host send may arrive after cancellation. Retain only its digest and existing watcher until the same finite bound. — GPT-6.1 Sol
        if awaitingRelayArrival(session) { return }
        session.observers.forEach { $0.cancel() }; session.observers.removeAll()
        originTasks[session.event]?.cancel(); originTasks[session.event] = nil; originAgain.remove(session.event)
        session.spokenText = ""; session.origin = nil; session.replyIdentity = nil
    }
    nonisolated private static func reason(_ error: Error) -> String {
        (error as? NotificationReplyOrigin.Failure)?.rawValue ?? "origin-unavailable"
    }

}

/// Cancellation crosses only the app's existing background validation/queue boundary, without actor-unsafe UI reads. — GPT-6.1 Sol
private final class NotificationReplyLease: @unchecked Sendable {
    private let lock = NSLock()
    private var live = true
    var valid: Bool { lock.lock(); defer { lock.unlock() }; return live }
    func cancel() { lock.lock(); live = false; lock.unlock() }
}

/// Small private status writes are serialized off the UI thread and contain no recognized words. — GPT-6.1 Sol
private final class NotificationReplyFiles {
    let directory: URL
    private let queue = DispatchQueue(label: "HelloChat.notification-reply-files", qos: .utility)
    private var revisions: [UUID: Int] = [:]
    init(directory: URL) { self.directory = directory }
    func claimRelaySend(_ event: UUID) throws {
        let claims = directory.appendingPathComponent("dispatch-claims")
        try FileManager.default.createDirectory(at: claims, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let fd = open(claims.appendingPathComponent(event.uuidString.lowercased() + ".relay-send").path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw NotificationReplyCoordinator.Failure.unavailable }
        defer { close(fd) }
        guard fsync(fd) == 0 else { throw NotificationReplyCoordinator.Failure.unavailable }
    }
    func path(_ event: UUID) -> URL { directory.appendingPathComponent(event.uuidString.lowercased() + ".json") }
    func write(_ object: [String: Any], event: UUID, revision: Int) {
        queue.async { [self] in
            guard revision > revisions[event, default: 0] else { return }
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
                let temporary = directory.appendingPathComponent(UUID().uuidString + ".tmp")
                let fd = open(temporary.path, O_CREAT | O_EXCL | O_WRONLY | O_NOFOLLOW, 0o600)
                guard fd >= 0 else { throw POSIXError(.EIO) }
                let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
                try handle.write(contentsOf: JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]))
                try handle.close()
                guard rename(temporary.path, path(event).path) == 0 else { throw POSIXError(.EIO) }
                revisions[event] = revision
            } catch { Diagnostics.shared.failure("notification.reply.status_failed", error) }
        }
    }
    func flush() async { await withCheckedContinuation { continuation in queue.async { continuation.resume() } } }
    func retire(_ event: UUID) {
        queue.async { [self] in revisions[event] = nil; try? FileManager.default.removeItem(at: path(event)) }
    }
}
