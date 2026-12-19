// Coordinate one native Voice request, with fresh call checks and bounded readiness.
import AppKit
import ApplicationServices
import Foundation

// Cancellation is owned by the specific opening task, so a later wake cannot
// overwrite an environmental pause's instruction to preserve the current call.
@MainActor final class VoiceStartContext {
    let id = UUID()
    private let remoteOwner: (request: UUID, generation: UUID)?
    private(set) var remoteCancelled = false
    private(set) var resolvedCall = false
    var preserveCallOnCancellation = false
    var beforeRemoteDispatch: (() throws -> Void)?
    var didLaunchApplication: (() -> Void)?
    // Finding 8 (GPT-6.2 Astra, root-qualified 8 December 2026). A later count of a spoken Wake
    // may only act on the call its first step saw, so it can never launch Codex, navigate to a
    // chat or send Start: GateModel.repeatWake sets this false. Every other opening keeps true.
    // — Claude Opus 5.5
    var mayCreateCall = true
    // True once THIS opening performed a real native effect (launch, chat navigation, reuse press,
    // Start). Observing an already-open call is not an effect, so it can't retire the spoken
    // repeat deadline. The unmute effect is reported separately by setMicrophone. — Claude Opus 5.5
    private(set) var hasDispatched = false
    func didDispatchEffect() { hasDispatched = true }
    // A refused spoken step leaves the call untouched: recoverFromStartFailure must not stop()
    // (End) it. Returns the refusal to throw. — Claude Opus 5.5
    nonisolated func keepCall(refusing error: Error) -> Error {
        MainActor.assumeIsolated { preserveCallOnCancellation = true }
        return error
    }
    var prepareNewCall: (() async -> Void)?
    var beforeSpokenStart: (@MainActor () async throws -> Void)?
    var sentAt: Date?
    var defaultsExecutable: URL?
    private(set) var requestedNewCall = false
    private(set) var requestedPID: Int32?
    var reusedThread: UUID?
    var confirmedReuse: VoicePeerReceipt?
    var dispatchInput: [UInt32]?
    private var handedToModelBar = false
    init(remoteOwner: (request: UUID, generation: UUID)? = nil) { self.remoteOwner = remoteOwner }
    func matches(request: UUID, generation: UUID) -> Bool {
        remoteOwner?.request == request && remoteOwner?.generation == generation
    }
    func didResolveCall() { resolvedCall = true }
    func withdrawBeforeNativeStart() {
        preserveCallOnCancellation = true
        remoteCancelled = true
    }
    func didRequestNewCall(pid: Int32? = nil) { requestedNewCall = true; requestedPID = pid }
    func takeNewCallHandoff() -> Bool {
        guard requestedNewCall, !handedToModelBar, requestedPID != nil, sentAt != nil else { return false }
        handedToModelBar = true
        return true
    }
}

// Codex owns the conversation, audio and UI. HelloChat has no WebRTC client and
// applies speed to the identified call through Model Bar after Start. Start uses Codex's global "Voice chat hotkey"; the
// composer's "Toggle voice chat" remains untouched. End stays dedicated.
@MainActor final class NativeVoice {
    typealias ReuseTarget = VoiceChatReuseTarget
    // Any attempted AX press, including an error result, has uncertain effects.
    // It must never be followed by a global Start or an automatic End.
    typealias ReusePressAttempted = VoiceChatReusePressAttempted
    struct Transport {
        var snapshot: () async -> VoiceSnapshot
        var send: (String, Int32) async throws -> Void
        var activate: (Int32) throws -> Void
        var requestEnd: (() async throws -> Int32?)? = nil
        // Finding 7: a spoken End's direct native path. It carries the occurrence's permission and
        // call binding into VoiceBridge.revalidateEnd, which checks them at the actual End send.
        // When it is nil (older fixtures), a spoken End uses requestEnd unchanged. — Claude Opus 5.5
        var requestBoundEnd: ((SpokenEndRequest) async throws -> Int32?)? = nil
        var retryEnd: ((Int32) async throws -> Void)? = nil
        // Finding 7 residual (8 December 2026; original finding GPT-6.2 Astra, this retry edge found
        // by GPT-6.1 Sol): a spoken End's single automatic confirmation retry. It runs
        // VoiceBridge.admitEndRetry AFTER the End control is found, immediately before the AXPress,
        // so the press reaches only the call this occurrence actually ended, while it still owns
        // its permission. nil means a spoken End gets no automatic retry at all; it never falls
        // back to the unbound retryEnd. — Claude Opus 5.5
        var retryBoundEnd: ((Int32, SpokenEndRequest) async throws -> Void)? = nil
        var launch: (() async throws -> Void)? = nil
        var unmute: ((Int32) async throws -> Void)? = nil
        var startSession: () -> DesktopSessionState = { .interactive }
        var now: () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }
        var wait: (TimeInterval) async throws -> Void = { try await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
        var guardedShortcut: ((String, Int32, @escaping () throws -> Void) async throws -> Void)? = nil
        var audioTargetPID: () -> Int32? = { nil }
        var prepareNewVoiceSpeed: (@MainActor (Int32?, VoiceStartContext) async throws -> Void)? = nil
        var finishLaunchDefaults: (@MainActor (VoiceStartContext, Date?) async throws -> Void)? = nil
        // The opening is passed so the reuse navigation can apply the same spoken-command
        // freshness check before it moves Codex, and hand off that freshness once the
        // navigation (the first native effect) has happened. See prepareVoiceReuse. — Claude Opus 5.5
        var prepareReuse: ((Int32, VoiceStartContext) async throws -> ReuseTarget?)? = nil
        var currentCall: (() async -> VoicePeerReceipt)? = nil
        // Explicit direct-shortcut policy: these injected native metadata reads
        // replace AX admission only, never claim microphone/output state. — GPT-6.1 Sol
        var savedCallStatus: (() -> VoicePeerReceipt)? = nil
        var shortcutSnapshot: (() async -> VoiceSnapshot?)? = nil
        var physicalInput: () -> [UInt32] = CodexChatSpeed.physicalInputCounters
        // OI-187 passive reads of both Voice audio channels; nil refuses Mute Chat / Unmute Chat.
        // The async read is the bounded discovery and readback. The sync recheck runs inside
        // VoiceBridge.post's beforePost, off the main actor, after key preparation. Fixtures get
        // no host fallback. — Claude Opus 5.5
        var readCallAudio: ((TimeInterval) async -> VoiceCallAudioReading)? = nil
        var recheckCallAudio: ((TimeInterval) -> VoiceCallAudioReading)? = nil
        static var live: Self {
            Self(snapshot: {
                    await Task.detached(priority: .utility) {
                        var state = VoiceBridge.snapshot()
                        if state.accessibilityAllowed, state.microphone == nil,
                           let pid = state.pid, let app = VoiceBridge.currentApplication(),
                           app.processIdentifier == pid, let launchDate = app.launchDate {
                            state.savedVoiceActive = VoiceTimeline.activeSessions(
                                database: VoiceTimeline.databaseURL(), since: launchDate).map { !$0.isEmpty }
                        }
                        return state
                    }.value
                 },
                 send: { command, pid in
                    try await Task.detached(priority: .userInitiated) {
                        try VoiceBridge.post(command: command, pid: pid, record: { event, numbers, info in
                            Diagnostics.shared.record(event, numbers: numbers, info: info)
                        })
                    }.value
                 },
                 activate: { pid in
                    guard let app = VoiceBridge.currentApplication(), app.processIdentifier == pid else {
                        throw BridgeError.message("Open Codex, then try again.")
                    }
                    app.activate(options: [])
                 }, launch: { try await VoiceBridge.launchCodex() }, unmute: { pid in
                    try await Task.detached(priority: .userInitiated) {
                        try VoiceBridge.pressUnmute(pid: pid, record: { event, numbers, info in
                            Diagnostics.shared.record(event, numbers: numbers, info: info)
                        })
                    }.value
                 }, startSession: { .current },
                 guardedShortcut: { command, pid, check in
                    try await Task.detached(priority: .userInitiated) {
                        let baseline = VoiceBridge.currentApplication()?.launchDate
                        try VoiceBridge.post(command: command, pid: pid, beforePost: {
                            try check()
                            if command == VoiceBridge.startCommand {
                                guard let app = VoiceBridge.currentApplication(), app.processIdentifier == pid,
                                      app.launchDate == baseline, VoicePeerControl.shortcutStatus().status == .inactive else { throw SpokenCallReplaced() }
                            }
                        }, record: { event, numbers, info in
                            Diagnostics.shared.record(event, numbers: numbers, info: info)
                        })
                    }.value
                 }, audioTargetPID: { VoiceBridge.currentApplication()?.processIdentifier },
                 prepareReuse: { pid, opening in
                    try await CodexChatSpeed.prepareVoiceReuse(pid: pid, beforeNavigate: opening.beforeRemoteDispatch,
                        didNavigate: {
                            MainActor.assumeIsolated {
                                opening.didDispatchEffect()
                                opening.didLaunchApplication?()
                            }
                        })
                 },
                 currentCall: { await Task.detached { VoicePeerControl.shortcutStatus() }.value },
                 savedCallStatus: { VoicePeerControl.shortcutStatus() },
                 shortcutSnapshot: {
                    // Call identity is metadata-only even when reuse is enabled;
                    // an eligible reuse target owns its separate button lookup. — GPT-6.1 Sol
                    return await Task.detached { shortcutState() }.value
                 },
                 readCallAudio: { budget in
                    await Task.detached(priority: .userInitiated) { VoiceCallAudioReading.live(budget: budget) }.value
                 },
                 recheckCallAudio: { budget in VoiceCallAudioReading.live(budget: budget) })
            // Ethan clarified that Ultrafast must be set AFTER launch through Model Bar,
            // preserving model and reasoning. The former temporary fixed-model preset
            // also failed its live-call defaults restoration on the M1. Do not change
            // ordinary defaults before Start. Existing receipts retain their recovery
            // owner in CodexVoiceSpeed; injected legacy transactions stay testable. — GPT-6.1 Sol
        }
    }
    private let transport: Transport
    private let diagnostics: Diagnostics?
    private let confirmationTimeout: TimeInterval
    private let launchTimeout: TimeInterval
    private let minimumLaunchWait: TimeInterval
    private let endConfirmationTimeout: TimeInterval
    private(set) var connected = false
    private(set) var lastError: String?
    var onNewCall: ((VoiceStartContext) -> Void)?
    private var pendingUntil: Date?
    private var pendingOpeningID: UUID?
    private var pendingOpeningSentAt: Date?
    private var pendingOpeningSend: ChatAudioPostAttempt?
    private var explicitOpeningEndPending = false
    private var lastVoicePID: Int32?
    private var ending: Task<Bool, Error>?
    private(set) var endSentUnverified = false
    var usesDirectShortcutDispatch: Bool { transport.savedCallStatus != nil }
    private var detachedForQuit = false

    init(transport: Transport = .live, diagnostics: Diagnostics? = nil, confirmationTimeout: TimeInterval = 15, launchTimeout: TimeInterval = 10, endConfirmationTimeout: TimeInterval = 8, minimumLaunchWait: TimeInterval = 5) {
        self.transport = transport; self.diagnostics = diagnostics; self.confirmationTimeout = confirmationTimeout
        self.launchTimeout = launchTimeout
        self.minimumLaunchWait = minimumLaunchWait
        self.endConfirmationTimeout = endConfirmationTimeout
    }

    // A confirmed call can still lack a readable microphone control.
    @discardableResult func start(context: VoiceStartContext? = nil, onRequestAccepted: () -> Void = {}) async throws -> MicrophoneState? {
        let opening = context ?? VoiceStartContext()
        let result: MicrophoneState?
        do { result = try await open(opening, onRequestAccepted: onRequestAccepted) }
        catch {
            try await transport.finishLaunchDefaults?(opening, nil)
            throw error
        }
        if !opening.requestedNewCall { try await transport.finishLaunchDefaults?(opening, nil) }
        return result
    }

    private func open(_ opening: VoiceStartContext, onRequestAccepted: () -> Void) async throws -> MicrophoneState? {
        try checkStartAllowed()
        try opening.beforeRemoteDispatch?()
        let starting = Diagnostics.now
        diagnostics?.record("voice.open.requested")
        // Ethan wants the start sound to acknowledge each accepted wake, even
        // when it reuses an open call. This confirms detection, not connection.
        // Do it before the potentially slow native-control scan, exactly once.
        onRequestAccepted()
        lastError = nil
        // A wake establishes native saved-call ownership under the direct policy;
        // opted-in button reuse retains its separate control path. — GPT-6.1 Sol
        // A legacy fixture establishes ownership from fresh controls. In particular,
        // an End-only presentation doesn't tell us whether its mic is muted.
        connected = false
        var state = await dispatchSnapshot()
        if transport.savedCallStatus != nil, !state.applicationAbsent, state.savedVoiceActive == nil {
            throw BridgeError.unidentifiedVoiceCall
        }
        try checkStartAllowed()
        // Retry a missing process, but don't spend the spoken Start's deadline
        // repeatedly scanning an already identified app. The fresh pre-dispatch
        // scan below still adopts a call that appears meanwhile. Ethan's manual
        // Ctrl+Shift+V worked while these redundant reads expired spoken Start.
        // Found and fixed by GPT-6.1 Sol.
        for _ in 0..<2 where state.accessibilityAllowed
            && state.microphone == nil && !state.endControlAvailable
            && state.pid == nil {
            try await Task.sleep(nanoseconds: 120_000_000)
            try checkStartAllowed()
            state = await dispatchSnapshot()
            try checkStartAllowed()
        }
        guard state.accessibilityAllowed else {
            throw BridgeError.message("Allow Accessibility for Hey Computer in System Settings.")
        }
        guard state.pid != nil || state.applicationAbsent else {
            throw BridgeError.message("Couldn't identify the active Codex window.")
        }
        let windowStateKnown = state.applicationWindowStateKnown ?? state.controlsComplete
        let waitForApplication = state.pid == nil || state.applicationLaunching
            || (windowStateKnown && !state.applicationHasWindow)
            || (!state.applicationReady && state.controlsComplete)
        // Waiting for an existing renderer is not permission to reopen it.
        // Ethan's no-extra-window requirement also applies when AX is unreadable
        // or process discovery is ambiguous. Only proven absence or a confirmed
        // closed last window permits launch; fresh Voice controls still win.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        let openApplication = state.pid == nil && state.applicationAbsent
            || (!state.applicationLaunching && windowStateKnown && !state.applicationHasWindow
                && state.microphone == nil && !state.endControlAvailable)
        // A newly launched desktop can read its saved speed as soon as its renderer starts.
        let prepareBeforeLaunch = state.pid == nil && transport.launch != nil
        if prepareBeforeLaunch {
            try requireNewCallAllowed(opening)
            try opening.beforeRemoteDispatch?()
            try await transport.prepareNewVoiceSpeed?(nil, opening)
            try checkStartAllowed()
        }
        var lastObservedPID = state.pid
        var relaunchedAfterExit = false
        var launchedAt = transport.now()
        var launchDeadline = launchedAt + launchTimeout
        if openApplication, let launch = transport.launch {
            try checkStartAllowed()
            diagnostics?.record("voice.application.launch_requested")
            try requireNewCallAllowed(opening)
            try opening.beforeRemoteDispatch?()
            try await launch()
            opening.didDispatchEffect()
            opening.didLaunchApplication?()
            try checkStartAllowed()
            state = await dispatchSnapshot()
            if let pid = state.pid { lastObservedPID = pid }
        }
        // Ethan confirmed that a visible launch shell accepted Start too early.
        // After opening/reopening only, allow five seconds for registration and
        // require a real app action. An explicitly unready web shell must never
        // become ready merely because a timer expires.
        // Already-open chats retain their immediate path; no retry sends Start.
        while waitForApplication {
            if state.microphone != nil || state.endControlAvailable { break }
            let elapsed = transport.now() - launchedAt
            if state.pid != nil && !state.applicationLaunching && state.applicationHasWindow
                && state.applicationReady && elapsed >= minimumLaunchWait { break }
            guard transport.launch != nil, transport.now() < launchDeadline else {
                throw BridgeError.message("Codex didn't open. Try again.")
            }
            try checkStartAllowed()
            if state.pid == nil, state.applicationAbsent, lastObservedPID != nil,
               !relaunchedAfterExit, let launch = transport.launch {
                // A user restart can remove the old process after our first
                // reopen request. Retry launch once, never retry the Voice key.
                relaunchedAfterExit = true
                launchedAt = transport.now()
                // The replacement gets its own bounded readiness window. Its
                // five-second settling time must fit inside that window.
                launchDeadline = launchedAt + launchTimeout
                diagnostics?.record("voice.application.relaunch_after_exit")
                try requireNewCallAllowed(opening)
                try opening.beforeRemoteDispatch?()
                try await launch()
                opening.didDispatchEffect()
                opening.didLaunchApplication?()
                try checkStartAllowed()
                state = await dispatchSnapshot()
                continue
            }
            try await transport.wait(0.3)
            state = await dispatchSnapshot()
            if let pid = state.pid { lastObservedPID = pid }
        }
        try checkStartAllowed()
        if waitForApplication { diagnostics?.record("voice.application.ready") }
        guard let pid = state.pid else {
            throw BridgeError.message("Couldn't identify the active Codex window.")
        }
        guard state.accessibilityAllowed else {
            throw BridgeError.message("Allow Accessibility for Hey Computer in System Settings.")
        }
        if confirmOpening(state, context: opening, startedAt: starting) { return state.microphone }
        // Ethan's "Codex is using the microphone" false block: process audio
        // input can remain active after Voice closes, or belong to dictation.
        // Fresh positive Voice controls reuse the call; audio activity alone
        // does not block an explicit start.
        if state.inputRunning {
            diagnostics?.record("voice.input_activity.ignored", info: ["controls_complete": String(state.controlsComplete)])
        }
        let confirmationDeadline = Date().addingTimeInterval(confirmationTimeout)
        if state.endControlAvailable || state.savedVoiceActive == true { lastVoicePID = pid }
        if !state.endControlAvailable {
            // Ethan's "err on the side of trying to start" applies when AX
            // remains unknown after the bounded retries. Send one native
            // request, never a retry loop. Positive Voice controls above still
            // win, and End/cleanup retain their stricter ownership rules.
            if !state.controlsComplete {
                diagnostics?.record("voice.open.uncertain_fallback", info: ["scan_failure": state.scanFailure])
            }
            try checkStartAllowed()
            // Ethan's file handoff removes the need to make Codex frontmost or
            // navigate a composer. Start is already a global native action.
            // Keep the fresh reuse check, without the old activation delay.
            try opening.beforeRemoteDispatch?()
            // A repeated Wake never prepares a new call's speed: it can't start one. — Claude Opus 5.5
            if !prepareBeforeLaunch, opening.mayCreateCall { try await transport.prepareNewVoiceSpeed?(pid, opening) }
            try checkStartAllowed()
            let activated = await dispatchSnapshot()
            try checkStartAllowed()
            guard activated.pid == pid else { throw BridgeError.message("Codex closed while opening Voice.") }
            if transport.savedCallStatus != nil, activated.savedVoiceActive == nil { throw SpokenCallReplaced() }
            guard activated.accessibilityAllowed else {
                throw BridgeError.message("Allow Accessibility for Hey Computer in System Settings.")
            }
            if confirmOpening(activated, context: opening, startedAt: starting) { return activated.microphone }
            if waitForApplication, !activated.applicationReady || !activated.applicationHasWindow || activated.applicationLaunching {
                throw BridgeError.message("Codex didn't open. Try again.")
            }
            // The global Start shortcut can also cancel a pending or active
            // call. Respect any fresh reservation, and require a complete
            // negative scan before retrying a known call on the same process.
            if activated.endControlAvailable || activated.savedVoiceActive == true {
                lastVoicePID = pid
            } else if activated.savedVoiceActive == false || activated.controlsComplete || lastVoicePID != pid {
                // Finding 8: chat navigation, a reuse press and Start all create or select a call.
                try requireNewCallAllowed(opening)
                pendingUntil = Date().addingTimeInterval(confirmationTimeout)
                pendingOpeningID = opening.id
                do {
                    let reuse = try await transport.prepareReuse?(pid, opening)
                    try checkStartAllowed()
                    // A configured reuse hook also returns nil when reuse is off.
                    // Re-read only after a real preparation effect or an eligible
                    // reuse target; the existing fresh scan already covers the
                    // ordinary shortcut path. Found and fixed by GPT-6.1 Sol.
                    if reuse != nil || opening.hasDispatched {
                        let afterSelection = await dispatchSnapshot()
                        try checkStartAllowed()
                        guard afterSelection.pid == pid, afterSelection.accessibilityAllowed else {
                            throw BridgeError.message("Codex changed while opening Voice.")
                        }
                        if confirmOpening(afterSelection, context: opening, startedAt: starting) { return afterSelection.microphone }
                        guard !afterSelection.endControlAvailable, afterSelection.savedVoiceActive != true else {
                            throw BridgeError.message("Couldn't confirm Codex Voice. Check Voice in Codex.")
                        }
                    }
                    opening.reusedThread = reuse?.thread
                    if reuse != nil { opening.preserveCallOnCancellation = true }
                    await opening.prepareNewCall?()
                    try checkStartAllowed()
                    // Mailbox publication can suspend. Check ownership again before
                    // stopping Skydive. Both actual Start routes recheck at send. — GPT-6.3 Astra
                    if let beforeStart = opening.beforeSpokenStart {
                        opening.beforeSpokenStart = nil
                        let fresh = await dispatchSnapshot()
                        try checkStartAllowed()
                        guard fresh.pid == pid, fresh.accessibilityAllowed, !fresh.endControlAvailable,
                              fresh.savedVoiceActive == false || (transport.savedCallStatus == nil && fresh.savedVoiceActive == nil)
                        else { throw opening.keepCall(refusing: SpokenCallReplaced()) }
                        try opening.beforeRemoteDispatch?()
                        try await beforeStart()
                        try checkStartAllowed()
                    }
                    opening.sentAt = Date()
                    opening.dispatchInput = transport.physicalInput()
                    let openingAttempt = ChatAudioPostAttempt()
                    pendingOpeningSend = openingAttempt; pendingOpeningSentAt = opening.sentAt
                    if let reuse {
                        let cancellation = SpokenDispatchPermission(expires: nil, clock: { ProcessInfo.processInfo.systemUptime })
                        let beforeDispatch = opening.beforeRemoteDispatch
                        do {
                            try await withTaskCancellationHandler(operation: {
                                try await reuse.press {
                                    try cancellation.check()
                                    try beforeDispatch?()
                                    try cancellation.check()
                                    openingAttempt.markPassed()
                                }
                            }, onCancel: { cancellation.invalidate() })
                        } catch let failure as ReusePressAttempted {
                            // An attempted press has uncertain effects: count it as dispatched.
                            opening.didDispatchEffect()
                            opening.didRequestNewCall(pid: pid)
                            opening.preserveCallOnCancellation = true
                            if opening.takeNewCallHandoff() { onNewCall?(opening) }
                            throw failure.underlying
                        }
                        opening.preserveCallOnCancellation = true
                    } else if let guarded = transport.guardedShortcut {
                        let cancellation = SpokenDispatchPermission(expires: nil, clock: transport.now)
                        let check = opening.beforeRemoteDispatch
                        try await withTaskCancellationHandler(operation: {
                            try await guarded(VoiceBridge.startCommand, pid) {
                                try cancellation.check(); try check?(); try cancellation.check()
                                openingAttempt.markPassed()
                            }
                        }, onCancel: { cancellation.invalidate() })
                    } else {
                        try opening.beforeRemoteDispatch?()
                        openingAttempt.markPassed()
                        try await transport.send(VoiceBridge.startCommand, pid)
                    }
                    opening.didDispatchEffect()
                    try checkStartAllowed()
                    lastVoicePID = pid
                    if reuse == nil, let before = opening.dispatchInput {
                        // The global Start shortcut was posted at the HID event tap, which
                        // counts as one "physical" keyDown. Move the cancellation baseline
                        // past that one own keypress before Model Bar is armed, or the
                        // after-launch Ultrafast setup cancels itself every time.
                        // The existing-chat button route is an AX press, not a key event,
                        // so it keeps its pre-dispatch baseline unchanged.
                        // Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
                        opening.dispatchInput = await settleOwnShortcutInput(before)
                    }
                    opening.didRequestNewCall(pid: pid)
                    pendingOpeningSentAt = opening.sentAt
                    // Selecting the old chat is preparation, not time spent
                    // confirming a call that has not been started yet.
                    pendingUntil = Date().addingTimeInterval(confirmationTimeout)
                    // Arm only after a successful dispatch, before a native confirmation
                    // read can suspend or be cancelled. The existing observer still must
                    // prove this exact new call before Model Bar can act. — GPT-6.1 Sol
                    if opening.takeNewCallHandoff() { onNewCall?(opening) }
                    // Release is now armed at the successful native dispatch, before
                    // another AX read can delay confirmation. The existing session
                    // observer/finite expiry owns cleanup, never a call-ending action. — GPT-6.1 Sol
                    try await transport.finishLaunchDefaults?(opening, opening.sentAt)
                }
                catch {
                    if !explicitOpeningEndPending { clearPendingOpening(ownedBy: opening.id) }
                    throw error
                }
                diagnostics?.record("voice.shortcut.sent", numbers: ["ms_since_request": (Diagnostics.now - starting) * 1000],
                                    info: ["command": VoiceBridge.startCommand, "delivery": opening.reusedThread == nil ? "global_hotkey" : "existing_chat_button"])
            }
        }
        try checkStartAllowed()
        while Date() < (pendingUntil ?? confirmationDeadline) {
            try checkStartAllowed()
            try await Task.sleep(nanoseconds: 300_000_000)
            let fresh = await dispatchSnapshot()
            try checkStartAllowed()
            // A transient application lookup is unknown, not proof of exit.
            // Keep waiting for this start without resending its toggle.
            if fresh.pid == nil { continue }
            guard fresh.pid == pid else { throw BridgeError.message("Codex closed while opening Voice.") }
            if let expected = opening.reusedThread, fresh.voiceConnectionEvidence != nil {
                guard opening.dispatchInput == transport.physicalInput() else { throw CancellationError() }
                let observed = await transport.currentCall?()
                try checkStartAllowed()
                guard let observed, observed.status == .active, let call = observed.call,
                      call.thread == expected, call.pid == pid,
                      let sent = opening.sentAt, let started = observed.startedAtMilliseconds,
                      Double(started) >= sent.timeIntervalSince1970 * 1000,
                      Double(started) <= min(Date().timeIntervalSince1970, sent.timeIntervalSince1970 + 30) * 1000 else {
                    if observed?.status == .active, observed?.call?.thread != expected {
                        throw BridgeError.message("Codex opened a different Voice chat. The call was left running.")
                    }
                    continue
                }
                opening.confirmedReuse = observed
            }
            if confirmOpening(fresh, context: opening, startedAt: starting) { return fresh.microphone }
        }
        throw BridgeError.message("Couldn't confirm Codex Voice. Check Voice in Codex.")
    }

    nonisolated private static func shortcutState() -> VoiceSnapshot {
        let before = VoiceBridge.currentApplication()
        var receipt = VoicePeerControl.shortcutStatus()
        let app = VoiceBridge.currentApplication()
        if before?.processIdentifier != app?.processIdentifier || before?.launchDate != app?.launchDate
            || (receipt.status == .active && receipt.call?.pid != app?.processIdentifier) { receipt = .init(status: .unknown) }
        var state = VoiceSnapshot(pid: app?.processIdentifier, inputRunning: false, recorderRunning: false,
                                  microphone: nil, accessibilityAllowed: AXIsProcessTrusted())
        state.controlsComplete = false
        state.savedVoiceActive = receipt.status == .active ? true : receipt.status == .inactive ? false : nil
        state.savedCallConfirmed = receipt.status == .active
        state.applicationAbsent = app == nil && NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").allSatisfy(\.isTerminated)
        state.applicationLaunching = app.map { !$0.isFinishedLaunching } ?? false
        state.applicationReady = app?.isFinishedLaunching == true
        state.applicationWindowStateKnown = false
        return state
    }
    private func dispatchSnapshot() async -> VoiceSnapshot {
        if let state = await transport.shortcutSnapshot?() { return state }
        return await snapshot()
    }

    private func confirmOpening(_ state: VoiceSnapshot, context: VoiceStartContext, startedAt: TimeInterval) -> Bool {
        guard let evidence = state.voiceConnectionEvidence else { return false }
        if context.reusedThread != nil, context.confirmedReuse == nil { return false }
        context.didResolveCall()
        connected = true
        lastVoicePID = state.pid
        clearPendingOpening()
        diagnostics?.record("voice.open.confirmed", numbers: ["ms_since_request": (Diagnostics.now - startedAt) * 1000],
                            info: ["microphone": state.microphone?.rawValue ?? "unknown", "confirmation": evidence])
        return true
    }

    func readStatus() async -> VoiceSnapshot { await snapshot() }

    // Finding 8: the identity of the current Voice call (VoicePeerCall.token), or nil when the
    // transport can't identify one. Uses the existing currentCall read; no new native read.
    // — Claude Opus 5.5
    func currentCallIdentity() async -> String? {
        guard let receipt = await transport.currentCall?(), receipt.status == .active else { return nil }
        return receipt.call?.token
    }

    // Finding 8: a repeated Wake must not act unless it may create or select a call.
    private func requireNewCallAllowed(_ opening: VoiceStartContext) throws {
        guard opening.mayCreateCall else { throw SpokenCallReplaced() }
    }

    // Finding 8: `beforeUnmute` runs immediately before the unmute key, after the fresh read, so a
    // spoken Wake can check its call binding and claim its permission at the real effect. The
    // result is true only when this call sent the unmute; an already-listening read is false.
    // — Claude Opus 5.5
    @discardableResult func setMicrophone(_ state: MicrophoneState, beforeUnmute: (() async throws -> Void)? = nil) async throws -> Bool {
        try checkAttached()
        if state == .muted { return try await end() }
        else {
            try checkStartAllowed()
            guard connected else { throw BridgeError.message("Codex Voice is off.") }
            let fresh = await snapshot()
            guard let pid = fresh.pid, let microphone = fresh.microphone else {
                throw BridgeError.message("Couldn't confirm Codex Voice. Check Voice in Codex.")
            }
            if microphone == .listening { return false }
            try checkStartAllowed() // Waking a muted existing call uses the same background key path as explicit Unmute.
            guard let unmute = transport.unmute else {
                throw BridgeError.message("Couldn't unmute chat. Use the microphone in Codex.")
            }
            try await beforeUnmute?()
            try await unmute(pid)
            try await confirmAudio(.unmuteMicrophone, pid: pid)
            return true
        }
    }

    // Ethan, 10 December 2026: configured audio shortcuts send directly once,
    // without AX admission or readback. Spoken microphone and combined Chat use
    // the same policy through sendChatAudioShortcuts. This supersedes the earlier
    // read-first directional policy: a toggle's resulting state is unverified.
    // — GPT-6.1 Sol
    @discardableResult
    func setAudio(_ action: VoiceAudioAction, beforeShortcut: (() throws -> Void)? = nil, onRecognized: (() -> Void)? = nil) async throws -> Bool {
        try checkStartAllowed()
        guard let pid = transport.audioTargetPID() else {
            diagnostics?.record("voice.audio.skipped", info: ["action": action.rawValue, "reason": "codex_unavailable"])
            return false
        }
        onRecognized?()
        try checkStartAllowed()
        let expected = transport.savedCallStatus?()
        if transport.savedCallStatus != nil {
            guard expected?.status == .active, expected?.call?.pid == pid else {
                throw BridgeError.unidentifiedVoiceCall
            }
        }
        let readSaved = transport.savedCallStatus
        let check: () throws -> Void = {
            try beforeShortcut?()
            if let readSaved {
                let fresh = readSaved()
                guard fresh.status == .active, fresh.call == expected?.call,
                      fresh.startedAtMilliseconds == expected?.startedAtMilliseconds else { throw SpokenCallReplaced() }
            }
        }
        let command = action.controlsSpeakers ? VoiceBridge.outputMuteCommand : VoiceBridge.muteCommand
        let startedAt = Diagnostics.now
        diagnostics?.record("voice.audio.shortcut_attempted", info: ["action": action.rawValue, "command": command, "pid": String(pid)])
        do {
            if let guarded = transport.guardedShortcut, beforeShortcut != nil || readSaved != nil { try await guarded(command, pid, check) }
            else { try check(); try await transport.send(command, pid) }
        }
        catch {
            diagnostics?.failure("voice.audio.shortcut_failed", error)
            throw error
        }
        diagnostics?.record(action.controlsSpeakers ? "voice.output.shortcut_sent" : "voice.microphone.shortcut_sent",
            numbers: ["ms": (Diagnostics.now - startedAt) * 1000],
            info: ["command": command, "action": action.rawValue, "pid": String(pid), "effect": "unverified"])
        try checkAttached()
        return true
    }

    private func confirmAudio(_ action: VoiceAudioAction, pid: Int32) async throws {
        // Native audio controls update asynchronously. Observe completion for at
        // most two seconds, returning immediately when it arrives; never resend
        // a toggle just because the first read still shows the previous state.
        let deadline = transport.now() + 2
        repeat {
            let confirmed = await snapshot()
            try checkAttached()
            if confirmed.applicationAbsent || (confirmed.pid != nil && confirmed.pid != pid) { break }
            if confirmed.pid == pid, action.isMuted(in: confirmed) == action.targetMuted {
                connected = true; lastError = nil
                return
            }
            let remaining = deadline - transport.now()
            guard remaining > 0 else { break }
            try await transport.wait(min(0.1, remaining))
        } while transport.now() <= deadline
        if action.controlsSpeakers { throw BridgeError.outputUnconfirmed }
        throw BridgeError.message("Couldn't confirm Codex Voice. Check Voice in Codex.")
    }

    // OI-187 (Ethan, 7 December 2026): Mute Chat / Unmute Chat put BOTH channels of the current
    // Voice call in one muted state. Unlike setAudio's single explicit toggle, this reads first.
    // - The request is frozen at admission (call, physical input, time). A missing, different or
    //   newer call refuses before any key; a later call is never adopted.
    // - Reads, never keys, retry with a short backoff under one horizon. Keys must also land
    //   before the original first-dispatch deadline captured here, so didDispatch cannot extend it.
    // - Each mismatched readable channel gets at most ONE guarded process-targeted key pair. Its
    //   beforePost re-reads after key preparation and requires the same process, launch, call,
    //   control and channel state, unchanged physical input, an interactive desktop, a live
    //   permit and the deadline. Both channels are read again after every key.
    // - A possible key leaves a marker for that call and channel until a fresh read shows its
    //   expected state or another call is proven active. While it is unresolved, no key is sent
    //   on that channel, for this or an opposite request. Contrary labels, timeouts, a new
    //   direction and cancellation are not proof that a key failed. GateModel adds the journal's
    //   per-channel restart evidence through the existing locked journal.
    // - A channel someone else changes is left as it is; nothing compensates. Unknown state is
    //   never toggled. setMicrophone(.muted), routing and AX presses are never used.
    // Confirmed needs a final fresh same-call read with both channels in the requested state; a
    // no-op counts. Owning tests: Tests/NativeVoiceTests.swift (combined Chat audio). — Claude Opus 5.5
    private(set) var unresolvedChatAudio: [String: VoiceChatAudioPending] = [:]
    func setChatAudio(_ intent: VoiceChatAudioIntent, permission: SpokenDispatchPermission?,
                      persistence: VoiceChatAudioPersistence? = nil, horizon: TimeInterval = 3) async -> VoiceChatAudioOutcome {
        typealias Outcome = VoiceChatAudioOutcome
        if transport.savedCallStatus != nil { return await sendChatAudioShortcuts(intent, permission: permission) }
        let target = intent.targetMuted
        // Directional spoken mic (8 December 2026): the request names the channels it owns. Chat
        // owns both, in the established safe order; “Mute mic” / “Unmute mic” own only the
        // microphone. Every freeze, key choice, completion check, final read and result below
        // iterates `order`, so a channel outside the request is never keyed, never judged and never
        // reported. Shared per call|channel uncertainty still applies across mic and Chat requests.
        // — Claude Opus 5.5
        let order: [VoiceCallAudioChannel] = (target ? [.microphone, .speakers] : [.speakers, .microphone])
            .filter(intent.channels.contains)
        func refuse(_ reason: Outcome.Reason) -> Outcome {
            Outcome(targetMuted: target, phase: .notRun, reason: reason)
        }
        guard !order.isEmpty else { return refuse(.unsupported) }
        do { try checkStartAllowed() }
        catch is CancellationError { return refuse(.cancelled) }
        catch { return refuse(.desktopUnavailable) }
        guard let read = transport.readCallAudio, let recheck = transport.recheckCallAudio,
              let guarded = transport.guardedShortcut, let persistence else { return refuse(.unsupported) }
        guard let permission, permission.permits() else { return refuse(.expired) }
        guard let call = intent.call?.lowercased(), !call.isEmpty else { return refuse(.noCall) }
        guard transport.physicalInput() == intent.input else { return refuse(.input) }
        // Preserve the original deadline through BOTH posts and their readbacks. didDispatch may
        // relax a scheduler permit; it must not grant this operation a new horizon. — GPT-6.1 Sol
        let deadline = min(transport.now() + max(0, horizon), permission.deadline ?? .infinity)
        let cancellation = SpokenDispatchPermission(expires: nil, clock: transport.now)
        let currentInput = transport.physicalInput, session = transport.startSession, clock = transport.now
        var bound: VoiceCallAudioReading?, owner: VoiceCallAudioReading?, latest: VoiceCallAudioReading?
        var lastTimely: VoiceCallAudioReading?
        var known: [VoiceCallAudioChannel: (AnyHashable, Bool)] = [:]
        var pending: [VoiceCallAudioChannel: Bool] = [:]
        var posted: [VoiceCallAudioChannel] = [], changed = Set<VoiceCallAudioChannel>()
        var stop: Outcome.Reason?, message: String?, reads = 0
        var lastRead = VoiceCallAudioReading()
        let backoff: [TimeInterval] = [0.05, 0.1, 0.15, 0.25, 0.4]
        while stop == nil && transport.now() < deadline {
            // Use the reader's existing two-second ceiling within this operation's original
            // deadline. Repeating a truncated 120 ms scan cannot discover a 150 ms tree.
            // This is an IPC limit, not an added wait after a readable control. — GPT-6.1 Sol
            let reading = await read(min(2, deadline - transport.now()))
            lastRead = reading
            reads += 1
            latest = nil // Never keep a previous success when the newest read or guard fails.
            guard transport.now() < deadline else { stop = .expired; latest = nil; break }
            guard !Task.isCancelled, !detachedForQuit else { stop = .cancelled; cancellation.invalidate(); break }
            guard transport.physicalInput() == intent.input else { stop = .input; break }
            guard transport.startSession() == .interactive else { stop = .desktopUnavailable; break }
            latest = nil // A failed/partial latest sample cannot retain an old success.
            var acted = false
            if reading.identified {
                guard reading.call == call else { stop = .callChanged; break }
                guard let started = reading.startedAtMilliseconds,
                      Double(started) <= intent.admittedAt.timeIntervalSince1970 * 1000 else { stop = .tooNew; break }
                if let bound { guard reading.sameCall(as: bound) else { stop = .callChanged; break } }
                else { bound = reading }
                if reading.hasOwner {
                    if let owner { guard reading.sameOwner(as: owner) else { stop = .controlChanged; break } }
                    else { owner = reading }
                    latest = reading
                    lastTimely = reading
                    do {
                        // This is the unique verified active call, not a guessed latest session.
                        pending = try persistence.read(call)
                        unresolvedChatAudio = unresolvedChatAudio.filter { $0.key.hasPrefix(call + "|") }
                    } catch { stop = .keyFailed; message = error.localizedDescription; break }
                    // Freeze BOTH readable channels before choosing a key. The sibling may
                    // change while the first key settles; first sight after that key is too late.
                    // Found by GPT-6.2 Astra. Fixed by GPT-6.1 Sol.
                    for channel in order {
                        guard let state = reading.muted(channel), let control = reading.control(channel) else { continue }
                        if let prior = known[channel] {
                            guard prior.0 == control else { changed.insert(channel); stop = .controlChanged; break }
                            if prior.1 != state && pending[channel] != state {
                                changed.insert(channel); stop = .controlChanged; break
                            }
                        }
                        known[channel] = (control, state)
                    }
                    guard stop == nil else { break }
                    for channel in order {
                        let key = call + "|" + channel.rawValue
                        guard let state = reading.muted(channel), let control = reading.control(channel) else { continue }
                        if let witness = unresolvedChatAudio[key],
                           witness.control != control || witness.surface != reading.surfaceControl || witness.end != reading.endControl {
                            // A replacement control is not delivery proof, even if its label matches.
                            changed.insert(channel); stop = .controlChanged; break
                        }
                        if let expected = pending[channel] ?? unresolvedChatAudio[key]?.target {
                            pending[channel] = expected
                            guard state == expected else { continue } // Even an opposite matching request waits.
                            do { try persistence.resolve(call, channel, expected) }
                            catch { stop = .keyFailed; message = error.localizedDescription; break }
                            pending[channel] = nil; unresolvedChatAudio[key] = nil
                        }
                        guard state != target, !posted.contains(channel), !acted else { continue }
                        guard permission.permits(), transport.now() < deadline else { stop = .expired; break }
                        // Before ANY possible key, save exact channel uncertainty in the existing
                        // journal. A definite beforePost refusal clears only this reservation.
                        do { try persistence.record(call, channel, target) }
                        catch { stop = .keyFailed; message = error.localizedDescription; break }
                        pending[channel] = target
                        unresolvedChatAudio[key] = .init(target: target, control: control,
                            surface: reading.surfaceControl, end: reading.endControl)
                        let attempt = ChatAudioPostAttempt(), coherent = reading
                        do {
                            try await withTaskCancellationHandler(operation: {
                                try await guarded(channel.command, reading.pid!) {
                                    try cancellation.check(); try permission.check()
                                    guard clock() < deadline else { throw ChatAudioRefusal.expired }
                                    guard session() == .interactive else { throw ChatAudioRefusal.desktop }
                                    guard currentInput() == intent.input else { throw ChatAudioRefusal.input }
                                    let fresh = recheck(min(2, deadline - clock()))
                                    guard clock() < deadline else { throw ChatAudioRefusal.expired }
                                    guard fresh.sameCall(as: coherent) else { throw ChatAudioRefusal.callChanged }
                                    guard fresh.sameOwner(as: coherent) else { throw ChatAudioRefusal.stateChanged }
                                    // B3 (Fable audit, 8 December 2026): compare only the requested
                                    // channels. A speaker change during a mic-only key is not this
                                    // request's business and must not be reported as a microphone change.
                                    // Same call and same surface/End owner were checked above. Chat still
                                    // compares both, as before. — Claude Opus 5.5
                                    for priorChannel in order {
                                        if let priorState = coherent.muted(priorChannel), let priorControl = coherent.control(priorChannel) {
                                            guard fresh.muted(priorChannel) == priorState,
                                                  fresh.control(priorChannel) == priorControl else { throw ChatAudioRefusal.stateChanged }
                                        }
                                    }
                                    try cancellation.check(); try permission.check()
                                    guard session() == .interactive else { throw ChatAudioRefusal.desktop }
                                    guard currentInput() == intent.input else { throw ChatAudioRefusal.input }
                                    guard clock() < deadline else { throw ChatAudioRefusal.expired }
                                    attempt.markPassed()
                                }
                            }, onCancel: { cancellation.invalidate() })
                            // A sender returning without its promised guard is uncertain, never a retry.
                            posted.append(channel); acted = true
                        } catch {
                            if attempt.passed { posted.append(channel); acted = true }
                            else {
                                latest = nil // The event-edge read invalidated the earlier snapshot.
                                do { try persistence.resolve(call, channel, target) }
                                catch { message = error.localizedDescription; stop = .keyFailed }
                                pending[channel] = nil; unresolvedChatAudio[key] = nil
                                if stop == nil {
                                    switch error {
                                    case ChatAudioRefusal.stateChanged: changed.insert(channel); stop = .controlChanged
                                    case ChatAudioRefusal.callChanged: stop = .callChanged
                                    case ChatAudioRefusal.input: stop = .input
                                    case ChatAudioRefusal.desktop: stop = .desktopUnavailable
                                    case ChatAudioRefusal.expired: stop = .expired
                                    case is CancellationError: stop = .cancelled
                                    default: stop = .keyFailed; message = error.localizedDescription
                                    }
                                }
                            }
                        }
                        break // Always re-read BOTH channels after a possible post.
                    }
                }
            }
            let complete = latest.map { sample in order.allSatisfy {
                sample.muted($0) == target && sample.control($0) != nil && pending[$0] == nil && !changed.contains($0)
            } } == true
            if complete && !acted {
                // Journal reads/resolution can block. Re-read after that work, including the
                // no-key case, so a newer manual change cannot inherit a stale success.
                guard transport.now() < deadline else { stop = .expired; latest = nil; break }
                let final = await read(min(2, deadline - transport.now()))
                lastRead = final
                reads += 1
                latest = nil
                guard transport.now() < deadline else { stop = .expired; break }
                guard !Task.isCancelled, !detachedForQuit else { stop = .cancelled; break }
                guard permission.permits() else { stop = .cancelled; break }
                guard transport.physicalInput() == intent.input else { stop = .input; break }
                guard transport.startSession() == .interactive else { stop = .desktopUnavailable; break }
                guard final.identified, final.hasOwner else { stop = .unreadable; break }
                guard let owner, final.sameCall(as: owner) else { stop = .callChanged; break }
                guard final.sameOwner(as: owner) else { stop = .controlChanged; break }
                latest = final
                for channel in order {
                    guard final.muted(channel) != nil, final.control(channel) != nil else { stop = .unreadable; continue }
                    if let previous = known[channel], final.control(channel) != previous.0 {
                        changed.insert(channel); stop = .controlChanged
                    } else if final.muted(channel) != target { stop = .controlChanged }
                }
                break
            }
            let remaining = deadline - transport.now()
            guard stop == nil, remaining > 0 else { break }
            // One clock sample owns the wait. Preemption cannot make an unsigned sleep
            // duration negative. Found by GPT-6.2 Astra. Fixed by GPT-6.1 Sol.
            do { try await transport.wait(min(acted ? 0.01 : backoff[min(reads - 1, backoff.count - 1)], remaining)) }
            catch { stop = .cancelled; cancellation.invalidate() }
        }
        if transport.now() >= deadline { stop = stop ?? .expired; latest = nil }
        // Timely observations can describe a partial result in the past tense, never confirm
        // an expired request. Other refusal reasons retain no historical fallback.
        // Found by GPT-6.2 Astra. Fixed by GPT-6.1 Sol.
        let resultReading = latest ?? (stop == .expired ? lastTimely : nil)
        var results: [VoiceCallAudioChannel: Outcome.Channel] = [:]
        for channel in order {
            if changed.contains(channel) { results[channel] = .changedExternally }
            else if pending[channel] != nil { results[channel] = posted.contains(channel) ? .unconfirmed : .earlierUnconfirmed }
            else if let sample = resultReading, let state = sample.muted(channel), sample.control(channel) != nil {
                results[channel] = state == target ? (posted.contains(channel) ? .changed : .matched)
                    : (posted.contains(channel) ? .unconfirmed : .notSent)
            } else { results[channel] = .unreadable }
        }
        let confirmed = stop == nil && latest?.hasOwner == true && order.allSatisfy { results[$0] == .matched || results[$0] == .changed }
        let partial = results.values.contains { $0 == .matched || $0 == .changed || $0 == .earlierUnconfirmed }
        let phase: Outcome.Phase = confirmed ? .confirmed : ((!posted.isEmpty || partial) ? .unconfirmed : .notRun)
        let reason = confirmed ? nil : (stop ?? (bound == nil ? .noCall : .unreadable))
        diagnostics?.record("voice.chat_audio.finished", numbers: ["reads": Double(reads), "keys": Double(posted.count)],
            info: ["phase": phase.rawValue, "reason": reason?.rawValue ?? "none", "target": target ? "muted" : "unmuted",
                   // Preserve the failed native-read branch instead of losing it behind expiry.
                   // Metadata only; no extra read, retry, state write or relaxed guard. — GPT-6.1 Sol
                   "read_failure": String(lastRead.failure.prefix(160)),
                   "read_identified": String(lastRead.identified), "read_owner": String(lastRead.hasOwner),
                   "read_mic": String(lastRead.microphoneMuted != nil && lastRead.microphoneControl != nil),
                   "read_speakers": String(lastRead.speakersMuted != nil && lastRead.speakerControl != nil)])
        return Outcome(targetMuted: target, phase: phase, reason: reason, channels: results, posts: posted, message: message)
    }
    // One configured toggle per requested channel, no AX discovery/readback or
    // retry. Ethan explicitly chose direct dispatch over directional state reads.
    // The original occurrence, call/time/input and last key-edge permission remain. — GPT-6.1 Sol
    private func sendChatAudioShortcuts(_ intent: VoiceChatAudioIntent, permission: SpokenDispatchPermission?) async -> VoiceChatAudioOutcome {
        var result = VoiceChatAudioOutcome(targetMuted: intent.targetMuted, phase: .notRun, reason: nil)
        guard let read = transport.savedCallStatus, let post = transport.guardedShortcut,
              let permission else { result.reason = .unsupported; return result }
        let initial = read()
        guard initial.status == .active, let call = initial.call, let started = initial.startedAtMilliseconds else {
            result.reason = .noCall; return result
        }
        let identifier = (call.thread.uuidString + ":" + call.session.uuidString).lowercased()
        guard intent.call != nil else { result.reason = .noCall; return result }
        guard identifier == intent.call else { result.reason = .callChanged; return result }
        guard Double(started) <= intent.admittedAt.timeIntervalSince1970 * 1000 else { result.reason = .tooNew; return result }
        let order: [VoiceCallAudioChannel] = (intent.targetMuted ? [.microphone, .speakers] : [.speakers, .microphone]).filter(intent.channels.contains)
        let session = transport.startSession, input = transport.physicalInput, now = transport.now
        let deadline = permission.deadline ?? .infinity
        guard !order.isEmpty else { result.reason = .unsupported; return result }
        for channel in order {
            let attempt = ChatAudioPostAttempt()
            do {
                try checkStartAllowed()
                // A detached key preparation must lose its permission when the
                // owning audio task is cancelled. Found by Claude Opus 5.5;
                // fixed by GPT-6.1 Sol. — GPT-6.1 Sol
                try await withTaskCancellationHandler(operation: {
                try await post(channel.command, call.pid) {
                    try permission.check()
                    guard now() <= deadline else { throw ChatAudioRefusal.expired }
                    guard session() == .interactive else { throw ChatAudioRefusal.desktop }
                    guard input() == intent.input else { throw ChatAudioRefusal.input }
                    let fresh = read()
                    guard fresh.status == .active, fresh.call == call,
                          fresh.startedAtMilliseconds == started else { throw ChatAudioRefusal.callChanged }
                    guard now() <= deadline else { throw ChatAudioRefusal.expired }
                    guard session() == .interactive else { throw ChatAudioRefusal.desktop }
                    guard input() == intent.input else { throw ChatAudioRefusal.input }
                    try permission.claimDispatch()
                    attempt.markPassed()
                }
                }, onCancel: { permission.invalidate() })
                result.posts.append(channel); result.channels[channel] = .unconfirmed
            } catch {
                if attempt.passed { result.posts.append(channel); result.channels[channel] = .unconfirmed }
                result.phase = result.posts.isEmpty ? .notRun : .unconfirmed
                switch error {
                case is CancellationError: result.reason = now() > deadline ? .expired : .cancelled
                case ChatAudioRefusal.expired: result.reason = .expired
                case ChatAudioRefusal.input: result.reason = .input
                case ChatAudioRefusal.desktop: result.reason = .desktopUnavailable
                case ChatAudioRefusal.callChanged: result.reason = .callChanged
                default: result.reason = .keyFailed
                }
                result.message = error.localizedDescription
                return result
            }
        }
        result.phase = .sent
        diagnostics?.record("voice.chat_audio.finished", numbers: ["keys": Double(result.posts.count), "reads": 0],
                            info: ["phase": "sent", "target": intent.targetMuted ? "muted" : "unmuted", "effect": "unverified", "path": "direct_shortcut"])
        return result
    }

    func chatAudioIntent(targetMuted: Bool, call: String?, spokenAt: Double,
                         channels: Set<VoiceCallAudioChannel> = Set(VoiceCallAudioChannel.allCases)) -> VoiceChatAudioIntent {
        let saved = transport.savedCallStatus?()
        let frozen = saved?.status == .active ? saved?.call.map { ($0.thread.uuidString + ":" + $0.session.uuidString).lowercased() } : nil
        return VoiceChatAudioIntent(targetMuted: targetMuted, call: transport.savedCallStatus == nil ? call?.lowercased() : frozen,
                                   input: transport.physicalInput(), admittedAt: Date(timeIntervalSince1970: spokenAt), channels: channels)
    }

    // Normal H Chat Quit stops our control work, not the Codex conversation.
    // Set this before cancelling a pending start: its cancellation handler must
    // not interpret quitting as an explicit request to end a late-opened call.
    func detachForQuit() {
        detachedForQuit = true
        clearPendingOpening()
        connected = false
        lastError = nil
        ending?.cancel()
        ending = nil
        diagnostics?.record("voice.detached_for_quit")
    }
    func reattachAfterFailedUpdate() async -> MicrophoneState? {
        detachedForQuit = false
        return await refresh()
    }

    private func checkAttached() throws {
        try Task.checkCancellation()
        if detachedForQuit { throw CancellationError() }
    }

    private func checkStartAllowed() throws {
        try checkAttached()
        let session = transport.startSession()
        guard session == .interactive else {
            diagnostics?.record("voice.session.blocked", info: ["state": session.rawValue])
            throw BridgeError.desktopUnavailable(session)
        }
    }

    func stop() async {
        guard !detachedForQuit else { return }
        do { _ = try await end(); lastError = nil }
        catch { lastError = error.localizedDescription }
    }

    // Ethan's "24/7" reliability: failed confirmation must not tear down a
    // working native call. Explicit End/off still clean up owned late openings;
    // normal Quit detaches and preserves the conversation instead.
    func recoverFromStartFailure(_ error: Error, context: VoiceStartContext) async {
        guard !detachedForQuit else { return }
        // Direct dispatch never turns cancellation into an automatic End. An
        // explicitly requested End retains the pending identity and owns its
        // one late-opening send. Found by Claude Opus 5.5; fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        if transport.savedCallStatus != nil {
            if !explicitOpeningEndPending { clearPendingOpening(ownedBy: context.id) }
            diagnostics?.record("voice.open.unconfirmed_preserved")
            return
        }
        if context.preserveCallOnCancellation {
            clearPendingOpening(ownedBy: context.id)
            diagnostics?.record("voice.open.environment_pause_preserved")
            return
        }
        if error is CancellationError || Task.isCancelled { await stop() }
        else {
            clearPendingOpening(ownedBy: context.id)
            connected = false
            diagnostics?.record("voice.open.unconfirmed_preserved")
        }
    }

    // Called synchronously before the opening task is cancelled for an actual
    // explicit End, so cleanup cannot erase its pending send identity. — GPT-6.1 Sol
    func retainOpeningForExplicitEnd() {
        if pendingOpeningID != nil { explicitOpeningEndPending = true }
    }

    private func clearPendingOpening(ownedBy id: UUID? = nil) {
        if let id, pendingOpeningID != id { return }
        pendingUntil = nil; pendingOpeningID = nil; pendingOpeningSentAt = nil; pendingOpeningSend = nil; explicitOpeningEndPending = false
    }

    // Returns the Model Bar cancellation baseline after H Chat's own global Start
    // keypress: the pre-send reading plus exactly one keyDown.
    //
    // The window server may count the posted event a moment after post() returns,
    // so wait briefly (at most `ownShortcutSettle`) for any counter to move before
    // handing off; otherwise an early Model Bar check could still see the old
    // value. The wait ends as soon as something is counted, normally at once.
    // Outcomes are logged with fixed labels only:
    //  - "counted": the counters equal before + one keyDown, the expected case.
    //  - "extra_input": something beyond our own keypress was counted (the user
    //    typed or clicked). The adjusted baseline still differs from the current
    //    counters, so Model Bar correctly cancels for genuine interaction.
    //  - "not_counted": nothing moved within the settle window. The handoff is
    //    then the actual unchanged reading, not the hypothetical +1.
    //    BUG FIX (6 Dec 2026, Ethan's 16:16 H Chat-started call stayed on
    //    Standard): the own keyDown was never counted, the +1 baseline sat one
    //    key above the counters, Model Bar read that gap as typing and, with
    //    Codex not in front after a global-hotkey start, cancelled Ultrafast.
    //    Every later comparison stays strict. If the own key is counted after
    //    this window, that single increment cannot be told apart from a genuine
    //    key, so it takes the existing interruption/quiet-foreground path; it is
    //    never forgiven by counter shape. Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
    // Never throws: the call has already been started, so cancellation here must
    // not drop the Model Bar handoff for it.
    // Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
    static let ownShortcutSettle: TimeInterval = 0.25
    private func settleOwnShortcutInput(_ before: [UInt32]) async -> [UInt32] {
        let expected = CodexChatSpeed.includingOwnKeyDown(before)
        let deadline = transport.now() + Self.ownShortcutSettle
        var current = transport.physicalInput()
        while current == before, transport.now() < deadline, !Task.isCancelled {
            try? await transport.wait(0.01)
            current = transport.physicalInput()
        }
        let outcome = current == expected ? "counted" : current == before ? "not_counted" : "extra_input"
        diagnostics?.record("voice.shortcut.input_baseline", info: ["outcome": outcome,
            "changed": CodexChatSpeed.changedInputs(from: expected, to: current)])
        // Only the timed-out, nothing-counted case hands over the real reading;
        // "counted" and "extra_input" keep the own-keypress baseline as before.
        return outcome == "not_counted" ? current : expected
    }

    // Ethan's 2 Nov Refresh button: one fresh read so HelloChat's on/off state
    // follows a call opened or closed in Codex itself. A read that finds no
    // Voice controls counts as off, even when incomplete ("if it can't tell,
    // just let it start"), so the button then offers Start. Sends nothing.
    func refresh() async -> MicrophoneState? {
        let state = await snapshot()
        connected = state.voiceConnectionEvidence != nil
        diagnostics?.record("voice.refresh", info: ["connected": String(connected), "complete": String(state.controlsComplete)])
        return state.microphone
    }

    // The already-running native call observer has confirmed an End. This only
    // invalidates the display cache: no scan, shortcut, detach or pending-call cleanup.
    // GateModel defers it around its own Start/End and discards older observations.
    @discardableResult func acceptObservedEnd() -> Bool {
        guard !detachedForQuit, ending == nil else { return false }
        connected = false
        lastVoicePID = nil
        return true
    }

    // A spoken End can address a call opened directly in Codex. The live path
    // binds saved native call identity; only legacy injected ports read controls.
    //
    // Finding 7: `request` is a spoken End's occurrence ownership (nil for every manual End). The
    // returned Bool is true only when THIS call sent an End; false means it observed no call. A
    // spoken step that finds no call binds its occurrence to “no call”. — Claude Opus 5.5
    @discardableResult func endIfPresent(request: SpokenEndRequest? = nil) async throws -> Bool {
        guard !detachedForQuit else { return false }
        if transport.savedCallStatus != nil || (transport.requestEnd != nil && pendingUntil == nil) {
            return try await end(explicit: true, request: request)
        }
        let state = await snapshot()
        guard state.accessibilityAllowed else { throw BridgeError.message("Allow Accessibility for Hey Computer in System Settings.") }
        if state.microphone != nil || state.endControlAvailable { connected = true }
        guard connected || pendingUntil != nil else {
            guard !state.inputRunning else { throw BridgeError.message("Couldn't confirm Codex Voice. Finish dictation or check Voice in Codex.") }
            guard state.controlsComplete else { throw BridgeError.message("Couldn't confirm Codex Voice. Check Voice in Codex.") }
            request?.binding.observeAbsent()
            return false
        }
        return try await end(explicit: true, initial: state, request: request)
    }

    private func end(explicit: Bool = false, initial: VoiceSnapshot? = nil, request: SpokenEndRequest? = nil) async throws -> Bool {
        // GateModel never starts a spoken End while another End is in flight (manualMute's
        // endingVoice guard), so a joined End keeps its previous result. — Claude Opus 5.5
        if let ending { return try await ending.value }
        let task = Task { try await self.endOnce(explicit: explicit, initial: initial, request: request) }
        ending = task
        defer { ending = nil }
        if !explicit { return try await task.value }
        return try await withTaskCancellationHandler(operation: { try await task.value }, onCancel: { task.cancel() })
    }

    private func endOnce(explicit: Bool, initial: VoiceSnapshot?, request: SpokenEndRequest? = nil) async throws -> Bool {
        try checkAttached()
        endSentUnverified = false
        if transport.savedCallStatus != nil { return try await endDirect(explicit: explicit, request: request) }
        guard explicit || connected || pendingUntil != nil else { return false }
        let starting = Diagnostics.now
        diagnostics?.record("voice.end.requested")
        // Only an explicit spoken/button End can take the direct action path.
        // Recovery cleanup must refresh stale ownership first and must
        // never use Codex's start-capable toggle to dispose of a closed call.
        if explicit, pendingUntil == nil || transport.savedCallStatus != nil, let requestEnd = transport.requestEnd {
            let directEnd: () async throws -> Int32?
            if let request, let bound = transport.requestBoundEnd { directEnd = { try await bound(request) } }
            else { directEnd = requestEnd }
            guard let pid = try await directEnd() else {
                connected = false
                lastVoicePID = nil
                return false
            }
            connected = true
            diagnostics?.record("voice.end.sent", numbers: ["ms_since_request": (Diagnostics.now - starting) * 1000], info: ["path": "direct_native_end"])
            if transport.savedCallStatus != nil {
                endSentUnverified = true
                return true
            }
            try await confirmEnd(pid: pid, starting: starting, retryIfPresent: true, request: request)
            return true
        }
        // A cancelled native opening may finish late. Wait for its actual Voice
        // controls before sending dedicated End, so cancellation cannot start a call.
        var state: VoiceSnapshot
        if let initial { state = initial } else { state = await snapshot() }
        while state.microphone == nil, !state.endControlAvailable, let deadline = pendingUntil, Date() < deadline {
            try await Task.sleep(nanoseconds: 300_000_000)
            state = await snapshot()
        }
        clearPendingOpening()
        guard state.microphone != nil || state.endControlAvailable, let pid = state.pid else {
            if !state.inputRunning && state.controlsComplete {
                connected = false
                lastVoicePID = nil
                request?.binding.observeAbsent()
                return false
            }
            throw BridgeError.message("Couldn't confirm Codex Voice. End the call in Codex.")
        }
        try checkAttached()
        // Finding 7, snapshot path (an End while HelloChat's own opening is pending, or a transport
        // without the direct path): this path has no call identity, so a spoken occurrence binds
        // as “unidentified”: its first step may act, a later count never does. The permission is
        // checked before activation and claimed right before the End send. — Claude Opus 5.5
        if let request {
            guard request.binding.admit(nil) else { throw SpokenCallReplaced() }
            guard let permission = request.permission else { throw CancellationError() }
            try permission.check()
        }
        // End retains its app-scoped activation. Speaker recovery is separate.
        // An AXPress acknowledgement is not confirmation that the call ended.
        try transport.activate(pid)
        diagnostics?.record("voice.end.activation_requested")
        try await Task.sleep(nanoseconds: 200_000_000)
        try checkAttached()
        if let request {
            guard let permission = request.permission else { throw CancellationError() }
            try permission.claimDispatch()
        }
        if !explicit, let pressEnd = transport.retryEnd {
            try await pressEnd(pid)
        } else {
            try await transport.send(VoiceBridge.endCommand, pid)
        }
        diagnostics?.record("voice.end.sent", numbers: ["ms_since_request": (Diagnostics.now - starting) * 1000])
        try await confirmEnd(pid: pid, starting: starting)
        return true
    }

    // Explicit End has one task, including an opening still awaiting its saved
    // session. Cancellation cleanup preserves calls and cannot send End. No AX,
    // activation or retry; the pending identity is retired by the real send.
    // Found by Claude Opus 5.5; fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    private func endDirect(explicit: Bool, request: SpokenEndRequest?) async throws -> Bool {
        guard let read = transport.savedCallStatus, let post = transport.guardedShortcut else { return false }
        let openingID = pendingOpeningID
        let sentAt = pendingOpeningSend?.passed == true ? pendingOpeningSentAt : nil
        let pendingDeadline = pendingUntil
        guard explicit else { return false }
        var observed = read()
        while observed.status == .inactive, openingID != nil, sentAt != nil,
              pendingOpeningID == openingID, let deadline = pendingDeadline, Date() < deadline {
            try checkStartAllowed()
            try request?.permission?.check()
            try await transport.wait(0.1)
            observed = read()
        }
        if observed.status == .inactive {
            request?.binding.observeAbsent()
            if let openingID { clearPendingOpening(ownedBy: openingID) }
            connected = false; lastVoicePID = nil
            return false
        }
        guard observed.status == .active, let call = observed.call,
              let started = observed.startedAtMilliseconds else { throw BridgeError.unidentifiedVoiceCall }
        if let request {
            guard request.binding.admit(call.token) else { throw SpokenCallReplaced() }
            guard request.permission != nil else { throw CancellationError() }
        }
        let cancellation = SpokenDispatchPermission(expires: nil, clock: transport.now)
        let expectedInput = transport.physicalInput(), input = transport.physicalInput, session = transport.startSession
        let attempt = ChatAudioPostAttempt()
        do {
            try await withTaskCancellationHandler(operation: {
                try await post(VoiceBridge.endCommand, call.pid) {
                    try cancellation.check(); try request?.permission?.check()
                    guard session() == .interactive else { throw ChatAudioRefusal.desktop }
                    guard input() == expectedInput else { throw ChatAudioRefusal.input }
                    let fresh = read()
                    guard fresh.status == .active, fresh.call == call,
                          fresh.startedAtMilliseconds == started else { throw SpokenCallReplaced() }
                    guard input() == expectedInput else { throw ChatAudioRefusal.input }
                    try cancellation.check(); try request?.permission?.claimDispatch()
                    attempt.markPassed()
                }
            }, onCancel: { cancellation.invalidate() })
        } catch {
            if attempt.passed {
                if let openingID { clearPendingOpening(ownedBy: openingID) }
                endSentUnverified = true
                throw BridgeError.endUnconfirmed
            }
            throw error
        }
        if let openingID { clearPendingOpening(ownedBy: openingID) }
        endSentUnverified = true
        diagnostics?.record("voice.end.shortcut_sent", info: ["command": VoiceBridge.endCommand,
            "path": "direct_saved_call", "effect": "unverified", "owned_opening": String(openingID != nil)])
        return true
    }

    // `request` (finding 7 residual) is the spoken End's occurrence ownership; nil for a manual End.
    private func confirmEnd(pid: Int32, starting: Double, retryIfPresent: Bool = false, request: SpokenEndRequest? = nil) async throws {
        let deadline = Date().addingTimeInterval(endConfirmationTimeout)
        var absentWhileInputRunning = 0
        var canRetry = retryIfPresent
        let retryAfter = Date().addingTimeInterval(2)
        while Date() < deadline {
            try await Task.sleep(nanoseconds: 300_000_000)
            let fresh = await snapshot()
            let noVoiceControls = fresh.controlsComplete && fresh.microphone == nil && !fresh.endControlAvailable
            absentWhileInputRunning = noVoiceControls && fresh.inputRunning ? absentWhileInputRunning + 1 : 0
            // Codex can keep an unrelated input stream after Voice ends. Only
            // after our exact End action, accept two completed negative scans
            // instead of mistaking that process-wide input for this Voice call.
            // A temporarily missing app/AX root is not evidence of shutdown.
            if noVoiceControls && (!fresh.inputRunning || absentWhileInputRunning >= 2) {
                connected = false
                lastVoicePID = nil
                diagnostics?.record("voice.end.confirmed", numbers: ["ms_since_request": (Diagnostics.now - starting) * 1000], info: ["input_running": String(fresh.inputRunning)])
                return
            }
            // Let a normal slow teardown finish before a second End request,
            // and require a complete, still-active read.
            if canRetry, Date() >= retryAfter, fresh.controlsComplete,
               fresh.pid == pid, fresh.microphone != nil || fresh.endControlAvailable {
                canRetry = false
                diagnostics?.record("voice.end.fresh_control_retry")
                // Retrying the keyboard toggle could reopen a call whose UI
                // is slow to disappear. The exact End action is idempotent.
                if let request {
                    // Finding 7 residual: the original End already went to call A. If a replacement
                    // call B appeared in the same Codex process before A's absence was confirmed, the
                    // unbound retry used to press B's End. A spoken End now retries only through its
                    // own binding and permission. A refusal sends nothing and is NOT a pre-dispatch
                    // failure (the first End was really sent), so it is absorbed here and the loop
                    // keeps confirming: a later absence still confirms; otherwise the existing
                    // timeout reports “unknown”. — Claude Opus 5.5
                    if let retryBound = transport.retryBoundEnd {
                        do { try await retryBound(pid, request) }
                        catch let refusal where refusal is SpokenCallReplaced || refusal is CancellationError {
                            diagnostics?.record("voice.end.retry_refused",
                                                info: ["reason": refusal is SpokenCallReplaced ? "different_call" : "permission"])
                        }
                    } else {
                        diagnostics?.record("voice.end.retry_refused", info: ["reason": "no_bound_retry"])
                    }
                } else {
                    try await transport.retryEnd?(pid)
                }
            }
        }
        diagnostics?.record("voice.end.confirmation_timeout")
        // Stale controls or another audio stream can outlive a successful End.
        // A failed confirmation is unknown, not evidence that End failed.
        throw BridgeError.endUnconfirmed
    }

    // AX reads are bounded and run only during an explicit start/stop, away from
    // the UI thread. There is no background scan of Codex's conversation tree.
    private func snapshot() async -> VoiceSnapshot {
        let starting = Diagnostics.now
        let state = await transport.snapshot()
        diagnostics?.record("voice.controls.checked", numbers: ["ms": (Diagnostics.now - starting) * 1000, "nodes": Double(state.scanNodes), "timeouts": Double(state.scanTimeouts), "depth": Double(state.scanDepth)], info: ["pid": state.pid.map(String.init) ?? "unknown", "scan_failure": state.scanFailure, "complete": String(state.controlsComplete), "microphone": state.microphone?.rawValue ?? "unknown", "output_muted": state.outputMuted.map(String.init) ?? "unknown", "end_available": String(state.endControlAvailable), "input_running": String(state.inputRunning), "saved_voice_active": state.savedVoiceActive.map(String.init) ?? "unknown", "session": transport.startSession().rawValue])
        return state
    }
}

// MARK: OI-187 combined Mute Chat / Unmute Chat — Claude Opus 5.5

enum VoiceCallAudioChannel: String, CaseIterable {
    case microphone, speakers
    var command: String { self == .microphone ? VoiceBridge.muteCommand : VoiceBridge.outputMuteCommand }
    var name: String { self == .microphone ? "microphone" : "sound" }
}

// One passive read of the current call's two audio channels. `call` is the lowercased
// "thread:session" of the one active ledger call; nil fields are unknown, never a state.
struct VoiceCallAudioReading: Equatable {
    var call: String? = nil
    var pid: Int32? = nil
    var launch: Date? = nil
    var startedAtMilliseconds: Int64? = nil
    var microphoneMuted: Bool? = nil
    var speakersMuted: Bool? = nil
    var microphoneControl: AnyHashable? = nil
    var speakerControl: AnyHashable? = nil
    var surfaceControl: AnyHashable? = nil
    var endControl: AnyHashable? = nil
    var failure = ""
    func muted(_ channel: VoiceCallAudioChannel) -> Bool? { channel == .microphone ? microphoneMuted : speakersMuted }
    func control(_ channel: VoiceCallAudioChannel) -> AnyHashable? { channel == .microphone ? microphoneControl : speakerControl }
    var identified: Bool { call != nil && pid != nil && launch != nil && startedAtMilliseconds != nil }
    var hasOwner: Bool { surfaceControl != nil && endControl != nil }
    func sameCall(as other: Self) -> Bool {
        identified && other.identified && call == other.call && pid == other.pid && launch == other.launch
            && startedAtMilliseconds == other.startedAtMilliseconds
    }
    func sameOwner(as other: Self) -> Bool {
        sameCall(as: other) && hasOwner && other.hasOwner && surfaceControl == other.surfaceControl && endControl == other.endControl
    }

    // VoicePeerControl.localStatus's own rule (the same unique ledger call before and after one
    // control pass, in the same process), with that one pass supplying both channels, then the
    // same process lifetime again afterwards. Runs off the main actor. No host fallback.
    static func live(budget: TimeInterval) -> Self {
        var environment = VoicePeerControl.LocalStatusEnvironment()
        let lookup = environment.application
        var application: VoicePeerControl.LocalStatusEnvironment.Application?
        var audio = VoiceBridge.CallAudioState()
        environment.application = { application = lookup(); return application }
        environment.snapshot = {
            audio = VoiceBridge.callAudioState(application?.pid, budget: budget)
            return VoiceSnapshot(pid: application?.pid, inputRunning: false, recorderRunning: false,
                                 microphone: audio.microphoneMuted.map { $0 ? .muted : .listening },
                                 outputMuted: audio.speakersMuted, accessibilityAllowed: AXIsProcessTrusted(),
                                 endControlAvailable: audio.endAvailable, controlsComplete: audio.failure.isEmpty,
                                 scanFailure: audio.failure)
        }
        var localReason = "unknown"
        environment.trace = { reason, _, _, _ in localReason = reason.rawValue }
        let receipt = VoicePeerControl.localStatus(environment: environment)
        guard receipt.status == .active, let call = receipt.call, let application, call.pid == application.pid,
              let now = lookup(), now.pid == application.pid, now.launch == application.launch else {
            return Self(failure: receipt.status == .active ? "process_changed" : "call_" + localReason + (audio.failure.isEmpty ? "" : ":" + audio.failure))
        }
        return Self(call: (call.thread.uuidString + ":" + call.session.uuidString).lowercased(), pid: call.pid,
                    launch: application.launch, startedAtMilliseconds: receipt.startedAtMilliseconds,
                    microphoneMuted: audio.microphoneMuted, speakersMuted: audio.speakersMuted,
                    microphoneControl: audio.microphoneControl.map(AnyHashable.init),
                    speakerControl: audio.speakerControl.map(AnyHashable.init),
                    surfaceControl: audio.surfaceControl.map(AnyHashable.init), endControl: audio.endControl.map(AnyHashable.init), failure: audio.failure)
    }
}

// Frozen when the scheduler accepts the spoken request, before any Voice work. `channels` is
// the set the request may read, key and report: both for Chat, only .microphone for spoken mic.
struct VoiceChatAudioIntent: Equatable {
    let targetMuted: Bool
    let call: String?
    let input: [UInt32]
    let admittedAt: Date
    var channels: Set<VoiceCallAudioChannel> = Set(VoiceCallAudioChannel.allCases)
}

// The ONE directional spec for spoken Voice audio phrases (8 December 2026, Ethan: “Mute mic”
// means muted, and repeating it keeps it muted). Admission, the frozen intent, repeats, dispatch
// and the fallback claim check all ask this, so they cannot disagree. Chat sets both channels;
// spoken mic phrases set only the microphone; speaker-only phrases (“Shut up”, “Speak again”) stay
// raw single toggles for now (OI174 is decided separately). Manual shortcuts, App Shortcuts and
// Agent Control's shortcut.* actions never use this and remain raw toggles. It lives beside
// VoiceCallAudioChannel because some pure test programs compile GateCore without this file.
// — Claude Opus 5.5
struct VoiceAudioDirection: Equatable {
    let targetMuted: Bool
    let channels: Set<VoiceCallAudioChannel>
}
extension VoiceAudioPhrase {
    var direction: VoiceAudioDirection? {
        switch self {
        case .muteChat: return .init(targetMuted: true, channels: Set(VoiceCallAudioChannel.allCases))
        case .unmuteChat: return .init(targetMuted: false, channels: Set(VoiceCallAudioChannel.allCases))
        case .muteMicrophone: return .init(targetMuted: true, channels: [.microphone])
        case .unmuteMicrophone: return .init(targetMuted: false, channels: [.microphone])
        case .silenceSpeakers, .unsilenceSpeakers: return nil
        }
    }
}

struct VoiceChatAudioOutcome: Equatable {
    enum Phase: String { case confirmed, sent, unconfirmed, notRun }
    enum Channel: String { case matched, changed, unreadable, changedExternally, unconfirmed, earlierUnconfirmed, notSent }
    enum Reason: String {
        case cancelled, desktopUnavailable, unsupported, expired, noCall, callChanged, tooNew
        case input, keyFailed, unreadable, controlChanged
    }
    var targetMuted: Bool
    var phase: Phase
    var reason: Reason?
    var channels: [VoiceCallAudioChannel: Channel] = [:]
    var posts: [VoiceCallAudioChannel] = []
    var message: String? = nil
    // Last Command distinguishes final confirmation from the last timely partial observation.
    // — Claude Opus 5.5; GPT-6.1 Sol
    var detail: String? {
        var parts: [String] = []
        switch reason {
        case .desktopUnavailable: parts.append(ChatAudioRefusal.desktop.localizedDescription)
        case .unsupported: parts.append("Couldn’t read Voice controls in Codex.")
        case .expired: parts.append(ChatAudioRefusal.expired.localizedDescription)
        case .noCall: parts.append(BridgeError.unidentifiedVoiceCall.localizedDescription)
        case .callChanged: parts.append(ChatAudioRefusal.callChanged.localizedDescription)
        case .controlChanged: parts.append(ChatAudioRefusal.stateChanged.localizedDescription)
        case .tooNew: parts.append("That Voice call started after you spoke, so Hey Computer left it as it is.")
        case .input: parts.append(ChatAudioRefusal.input.localizedDescription)
        case .keyFailed: parts.append(message ?? "Couldn’t send the Voice shortcut.")
        case .cancelled, .unreadable, nil: break
        }
        for channel in VoiceCallAudioChannel.allCases {
            let name = channel.name
            switch channels[channel] {
            case .matched:
                parts.append(phase == .confirmed ? "The \(name) was already \(targetMuted ? "muted" : "on")."
                    : "The \(name) was \(targetMuted ? "muted" : "on") when last checked.")
            case .changed:
                parts.append(phase == .confirmed ? "The \(name) is now \(targetMuted ? "muted" : "on")."
                    : "The \(name) was \(targetMuted ? "muted" : "on") when last checked.")
            case .unreadable: parts.append("Couldn’t read the \(name) control.")
            case .changedExternally: parts.append("The \(name) changed in Codex, so Hey Computer left it as it is.")
            case .unconfirmed: parts.append(phase == .sent ? "Sent the \(name) shortcut. Its effect is unverified."
                    : "Sent the \(name) shortcut. Couldn’t confirm the change in Codex.")
            case .earlierUnconfirmed: parts.append("An earlier \(name) change is still unconfirmed, so Hey Computer didn’t send another.")
            case .notSent, nil: break
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
    }
}

// End and the audio controls share these final checks. A key event can
// also be posted by software, so don't assume the user caused it.
enum ChatAudioRefusal: LocalizedError {
    case expired, desktop, input, callChanged, stateChanged

    var errorDescription: String? {
        switch self {
        case .expired: return "The request expired."
        case .desktop: return "The Mac desktop wasn’t available."
        case .input: return "A key press or click interrupted the command."
        case .callChanged: return "The Voice call changed, so Hey Computer stopped."
        case .stateChanged: return "The Voice controls changed, so Hey Computer stopped."
        }
    }
}
private final class ChatAudioPostAttempt: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    func markPassed() { lock.lock(); value = true; lock.unlock() }
    var passed: Bool { lock.lock(); defer { lock.unlock() }; return value }
}

// These are narrow injected persistence ports, backed by SpokenCommandJournal in GateModel.
// No live/shared default exists; isolated fixtures supply inert functions. — GPT-6.1 Sol
struct VoiceChatAudioPersistence {
    var read: (String) throws -> [VoiceCallAudioChannel: Bool]
    var record: (String, VoiceCallAudioChannel, Bool) throws -> Void
    var resolve: (String, VoiceCallAudioChannel, Bool) throws -> Void
}
struct VoiceChatAudioPending {
    let target: Bool
    let control: AnyHashable
    let surface: AnyHashable?
    let end: AnyHashable?
}
