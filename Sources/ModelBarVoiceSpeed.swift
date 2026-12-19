// H Chat shows the exact new Voice chat, asks Model Bar to inspect its canonical
// model/speed, then applies and verifies that same call. No draft/defaults transaction. — GPT-6.1 Sol
import AppKit
import Foundation

enum ModelBarVoiceSpeed {
    enum Phase: String, Codable { case inspect, apply, verify }
    enum ModelPolicy: String, Codable { case preserve, configured, latestSupportedSol = "latest-supported-sol" }
    struct Request: Encodable {
        let requestId: UUID
        let callToken: String
        let expiresAtMs: Int64
        let chatTitle: String
        let phase: Phase
        let modelPolicy: ModelPolicy
        let speed: String
        let expectedModel: String?
        let expectedReasoning: String?
        let expectedSpeed: String?
        var targetModel: String? = nil
        var targetReasoning: String? = nil
        var modelAndReasoningOnly: Bool? = nil
    }
    struct Receipt: Codable {
        let requestId: UUID
        let callToken: String
        let expiresAtMs: Int64
        let phase: Phase
        let result: String
        let beforeModel: String?
        let beforeReasoning: String?
        let beforeSpeed: String?
        let afterModel: String?
        let afterReasoning: String?
        let selectedSpeed: String?
        let displaySpeed: String?
        let resolvedModel: String?
        let reason: String?
        let effectiveFirstTurn: String
        let nativeSpeedDefaultMayChange: Bool
        var modelAndReasoningOnly: Bool? = nil

        func matches(_ request: Request, at now: Date) -> Bool {
            requestId == request.requestId && VoicePeerCall(token: callToken) == VoicePeerCall(token: request.callToken)
                && expiresAtMs == request.expiresAtMs && expiresAtMs > Int64(now.timeIntervalSince1970 * 1000)
                && phase == request.phase && effectiveFirstTurn == "unverified"
        }
        var observedSpeed: CodexChatSpeed.Speed? {
            CodexSpeed.allCases.first { $0.relayValue == selectedSpeed }
        }
        func consistentSpeed(omitted: Bool) -> Bool {
            guard (modelAndReasoningOnly == true) == omitted else { return false }
            if omitted { return beforeSpeed == nil && selectedSpeed == nil && displaySpeed == nil && !nativeSpeedDefaultMayChange }
            return selectedSpeed == displaySpeed && observedSpeed != nil
        }
        func consistentObservation(omitted: Bool) -> Bool {
            beforeModel?.isEmpty == false && beforeReasoning?.isEmpty == false
                && beforeModel == afterModel && beforeReasoning == afterReasoning
                && beforeSpeed == selectedSpeed && consistentSpeed(omitted: omitted)
        }
    }

    @MainActor struct Environment {
        var available: () -> Bool = { endpoint() != nil }
        var current: () async -> VoicePeerReceipt = { await Task.detached { VoicePeerControl.localStatus() }.value }
        var title: (UUID) throws -> String = { try CodexChatSpeed.uniqueTitle(thread: $0, database: VoiceTimeline.databaseURL()) }
        var open: (VoicePeerCall) async -> Bool = { call in
            guard let url = URL(string: "codex://threads/" + call.thread.uuidString.lowercased()) else { return false }
            return await VoiceBridge.openChat(call.pid, url)
        }
        var input: () -> [UInt32] = CodexChatSpeed.physicalInputCounters
        var relay: (Request) async -> Receipt? = { request in await Task.detached { send(request) }.value }
        var now: () -> Date = Date.init
    }

    // Ethan requested normal native controls on the existing Voice chat, with no empty
    // draft, other chat or extra window. Codex's native speed setter can also remember the
    // speed for future chats; do not pretend that file-only restoration repairs warm state.
    // Explicit Set speed preserves the model; new-call setup uses the saved Voice choices. — GPT-6.1 Sol
    @MainActor static func perform(call: VoicePeerCall, speed: CodexChatSpeed.Speed? = .ultrafast,
                                   modelPolicy: ModelPolicy = .preserve, target: NewVoiceDefaults? = nil, expiresAt: Date? = nil,
                                   expectedInput: [UInt32]? = nil, alreadyOpened: Bool = false, keepManualSpeed: Bool = false,
                                   expectedSpeed: CodexSpeed? = nil,
                                   didVerify: ((CodexSpeed, CodexSpeed) -> Void)? = nil,
                                   valid: @escaping () -> Bool = { true },
                                   environment: Environment? = nil) async -> CodexChatSpeed.Result {
        let e = environment ?? Environment()
        let configured = modelPolicy == .configured
        precondition(configured == (target != nil) && (!configured || speed == nil))
        let input = expectedInput ?? e.input()
        let expiry = min(expiresAt ?? e.now().addingTimeInterval(30), e.now().addingTimeInterval(30))
        let expiresAtMs = Int64(expiry.timeIntervalSince1970 * 1000)
        var ownershipFailure = "unavailable"
        func failed(_ status: String = "modelBarUnconfirmed") -> CodexChatSpeed.Result {
            .init(status: status, thread: call.thread, speed: nil, model: nil)
        }
        func current() async -> Bool {
            guard valid(), !Task.isCancelled, e.input() == input else { ownershipFailure = "interrupted"; return false }
            guard e.now() < expiry else { ownershipFailure = "modelBarUnconfirmed"; return false }
            let state = await e.current()
            guard valid(), !Task.isCancelled, e.input() == input else { ownershipFailure = "interrupted"; return false }
            guard e.now() < expiry else { ownershipFailure = "modelBarUnconfirmed"; return false }
            if let failure = CodexChatSpeed.ownershipFailure(state, expected: call) {
                ownershipFailure = failure; return false
            }
            return true
        }
        guard await current() else { return failed(ownershipFailure) }
        // Check the bar before native navigation. Found by Claude Opus 5.5;
        // fixed by GPT-6.1 Sol in the prior speed-only endpoint. — GPT-6.1 Sol
        guard e.available(), !configured || environment != nil || endpoint(minimum: 86) != nil else { return failed("modelBarUnavailable") }
        // Refuse ambiguous/missing catalogue ownership before borrowing focus, as the
        // existing chat-reuse preflight does. A title failure does not replace a call.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        let title: String
        do { title = try e.title(call.thread) }
        catch { return failed((error as? CodexChatSpeed.Failure)?.rawValue ?? "unavailable") }
        guard await current() else { return failed(ownershipFailure) }
        // The startup observer already opened the exact conversation. Opening it
        // again competed with the first navigation and could steal focus. — GPT-6.3 Astra
        if !alreadyOpened {
            guard await e.open(call) else { return failed("unavailable") }
        }
        guard await current() else { return failed(ownershipFailure) }
        // New Voice chats have a thread-scoped speed owner. An unreadable speed menu
        // used to prevent even the independent effort choice. Negotiate on inspect only.
        // A legacy receiver still has to prove the entire original speed contract.
        let independent = configured && !keepManualSpeed && expectedSpeed == nil
        var omitSpeed = independent
        func request(_ phase: Phase, model: String? = nil, reasoning: String? = nil, baselineSpeed: String? = nil) -> Request {
            .init(requestId: UUID(), callToken: call.token, expiresAtMs: expiresAtMs, chatTitle: title,
                  phase: phase, modelPolicy: modelPolicy, speed: speed?.relayValue ?? "preserve",
                  expectedModel: model, expectedReasoning: reasoning, expectedSpeed: baselineSpeed,
                  targetModel: target?.model, targetReasoning: target?.reasoning,
                  modelAndReasoningOnly: omitSpeed ? true : nil)
        }
        func send(_ request: Request) async -> Receipt? {
            guard await current(), e.available(), (try? e.title(call.thread)) == title else { return nil }
            let receipt = await e.relay(request)
            let outcomes: Set<String> = ["inspected", "applied", "already-selected", "verified", "refused"]
            let reason = receipt?.reason.flatMap { value in
                value.count <= 80 && value.unicodeScalars.allSatisfy { CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789-").contains($0) } ? value : nil
            } ?? "none"
            Diagnostics.shared.record("voice.model_bar.phase", info: ["phase": request.phase.rawValue,
                "outcome": receipt.map { outcomes.contains($0.result) ? $0.result : "invalid-receipt" } ?? "no-receipt",
                "reason": reason])
            guard await current(), (try? e.title(call.thread)) == title,
                  let receipt, receipt.matches(request, at: e.now()) else { return nil }
            return receipt
        }
        let inspection = request(.inspect)
        guard let before = await send(inspection), before.result == "inspected" else { return failed() }
        omitSpeed = independent && before.modelAndReasoningOnly == true
        guard before.consistentObservation(omitted: omitSpeed),
              let originalModel = before.beforeModel, let reasoning = before.beforeReasoning,
              let resolvedModel = before.resolvedModel, !resolvedModel.isEmpty,
              modelPolicy != .preserve || resolvedModel == originalModel,
              !configured || target?.model == resolvedModel else { return failed() }
        let originalSpeed = before.observedSpeed
        // Undo never writes over a manual change to the selected call.
        guard expectedSpeed == nil || expectedSpeed == originalSpeed else { return failed("speedChanged") }
        // keepManualSpeed is set only when the startup setup continued after
        // Ethan clicked during a slow Voice start (ModelBarStartupInputSettle).
        // A brand-new Voice chat opens on Standard, so any other speed here means
        // someone already picked one during that click: leave the chat untouched
        // (no model or speed apply) instead of overwriting their choice.
        // Choosing Standard by hand is indistinguishable from the default and is
        // the one case this cannot protect. Added by Claude Opus 5.5. — Claude Opus 5.5
        if keepManualSpeed, let originalSpeed, originalSpeed != .standard {
            Diagnostics.shared.record("voice.model_bar.manual_speed_kept", info: ["speed": originalSpeed.relayValue])
            return .init(status: "manualSpeedKept", thread: call.thread, speed: originalSpeed, model: originalModel)
        }
        let targetReasoning = target?.reasoning ?? reasoning
        var targetSpeed = speed ?? originalSpeed
        var applied = before
        if originalModel != resolvedModel || originalSpeed != targetSpeed || reasoning != targetReasoning {
            let mutation = request(.apply, model: originalModel, reasoning: reasoning, baselineSpeed: originalSpeed?.relayValue)
            guard let receipt = await send(mutation), ["applied", "already-selected"].contains(receipt.result),
                  receipt.beforeModel == originalModel, receipt.beforeReasoning == reasoning,
                  receipt.beforeSpeed == originalSpeed?.relayValue,
                  receipt.afterModel == resolvedModel, receipt.resolvedModel == resolvedModel,
                  receipt.afterReasoning == targetReasoning, receipt.consistentSpeed(omitted: omitSpeed),
                  configured ? !receipt.nativeSpeedDefaultMayChange : receipt.observedSpeed == targetSpeed else { return failed() }
            targetSpeed = receipt.observedSpeed
            applied = receipt
        }
        // Verification never repeats a mutation, including an unknown/partial apply. It
        // receives the confirmed after-state, not the obsolete pre-model baseline. — GPT-6.1 Sol
        let verification = request(.verify, model: resolvedModel, reasoning: targetReasoning, baselineSpeed: targetSpeed?.relayValue)
        guard let receipt = await send(verification), receipt.result == "verified", receipt.consistentObservation(omitted: omitSpeed),
              receipt.afterModel == resolvedModel, receipt.resolvedModel == resolvedModel,
              receipt.afterReasoning == targetReasoning, receipt.selectedSpeed == targetSpeed?.relayValue else { return failed() }
        Diagnostics.shared.record("voice.model_bar.setup", info: ["model_policy": modelPolicy.rawValue,
            "model": resolvedModel, "reasoning": targetReasoning, "selected": targetSpeed?.relayValue ?? "not-read",
            "native_speed_default_may_change": String(applied.nativeSpeedDefaultMayChange),
            "effective_first_turn": "unverified"])
        if let originalSpeed, let targetSpeed { didVerify?(originalSpeed, targetSpeed) }
        return .init(status: "confirmed", thread: call.thread, speed: targetSpeed, model: resolvedModel)
    }

    // The setup endpoint is a new capability. Old speed-only bars must not receive this
    // request or trigger navigation as an implicit fallback. — GPT-6.1 Sol
    static var configuredAvailable: Bool { endpoint(minimum: 86) != nil }
    private static func endpoint(minimum: Int = 62) -> (app: NSRunningApplication, executable: URL)? {
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: "com.ethansk.codex-model-bar")
            .filter { !$0.isTerminated }
        guard running.count == 1, let app = running.first, let bundleURL = app.bundleURL,
              let bundle = Bundle(url: bundleURL), bundle.bundleIdentifier == "com.ethansk.codex-model-bar",
              let version = bundle.object(forInfoDictionaryKey: "CFBundleVersion") as? String,
              let build = Int(version), build >= minimum,
              let executable = bundle.executableURL, sameExecutable(app.executableURL, expected: executable) else { return nil }
        return (app, executable)
    }

    // NSBundle can return a URL relative to its MacOS folder while the running
    // application reports an absolute URL. Raw URL equality rejects the SAME
    // installed file on the M5. Keep exact file identity; normalize only the base
    // representation, not another path or executable. — GPT-6.1 Sol
    static func sameExecutable(_ reported: URL?, expected: URL) -> Bool {
        reported?.isFileURL == true && expected.isFileURL && reported?.absoluteURL == expected.absoluteURL
    }

    // The bar CLI relays to its already-running signed process; a missing receipt never
    // launches a bar, retargets another chat or replays an uncertain apply. — GPT-6.1 Sol
    private static func send(_ request: Request) -> Receipt? {
        guard let (app, executable) = endpoint(),
              let data = try? JSONEncoder().encode(request), data.count <= 4096 else { return nil }
        let process = Process(), input = Pipe(), output = Pipe()
        let finished = DispatchSemaphore(value: 0)
        process.executableURL = executable; process.arguments = ["--voice-setup-v1"]
        process.standardInput = input; process.standardOutput = output; process.standardError = FileHandle.nullDevice
        process.terminationHandler = { _ in finished.signal() }
        do {
            try process.run(); try input.fileHandleForWriting.write(contentsOf: data); try input.fileHandleForWriting.close()
        } catch { if process.isRunning { process.terminate() }; return nil }
        let remaining = Double(request.expiresAtMs) / 1000 - Date().timeIntervalSince1970
        guard remaining > 0, finished.wait(timeout: .now() + min(31, remaining + 0.5)) == .success else {
            if process.isRunning { process.terminate() }; return nil
        }
        guard !Task.isCancelled, process.terminationStatus == 0, !app.isTerminated,
              let bytes = try? output.fileHandleForReading.read(upToCount: 4097), bytes.count <= 4096 else { return nil }
        return try? JSONDecoder().decode(Receipt.self, from: bytes)
    }
}

// The existing call observer supplies the exact identity when native Voice opens before its
// saved thread exists. Only an H Chat-dispatched new call can arm this handoff. — GPT-6.1 Sol
struct ModelBarVoiceLaunch {
    enum Readiness: String {
        case notArmed, armed, waitingForCall, identityUnconfirmed, missingStart, wrongProcess, olderCall
        case titlePending, callEnded, callReplaced, expired, ready
    }
    private(set) var pending: (sent: Date, pid: Int32, call: VoicePeerCall?, input: [UInt32]?)?
    private(set) var readiness: Readiness = .notArmed
    private var navigationClaim: VoicePeerCall?
    mutating func arm(sent: Date, pid: Int32, input: [UInt32]? = nil) { pending = (sent, pid, nil, input); navigationClaim = nil; readiness = .armed }
    mutating func cancel() { pending = nil; navigationClaim = nil; readiness = .notArmed }
    // After a startup click has settled (ModelBarStartupInputSettle), the settled
    // counter reading becomes the new "no further input" baseline. Everything else
    // (sent time, pid, bound call, navigation claim, readiness) is kept as is.
    mutating func rebaseline(_ input: [UInt32]) {
        guard var pending else { return }
        pending.input = input
        self.pending = pending
    }
    // Identity comes before Show Voice; a title is only required for the later
    // native composer read. Never wait for a title before showing the new chat.
    // Each bound call gets one navigation admission, without replay on uncertainty. — GPT-6.1 Sol
    mutating func takeNavigation(_ state: VoicePeerReceipt, at now: Date) -> VoicePeerCall? {
        _ = take(state, at: now, composerReady: false)
        guard readiness == .titlePending, let call = pending?.call, navigationClaim != call else { return nil }
        navigationClaim = call
        return call
    }
    mutating func take(_ state: VoicePeerReceipt, at now: Date, composerReady: Bool = true) -> VoicePeerCall? {
        guard var pending else { readiness = .notArmed; return nil }
        guard (0...30).contains(now.timeIntervalSince(pending.sent)) else {
            self.pending = nil; readiness = .expired; return nil
        }
        if pending.call != nil, state.status == .inactive {
            self.pending = nil; readiness = .callEnded; return nil
        }
        guard state.status == .active, let call = state.call else {
            readiness = state.status == .inactive ? .waitingForCall : .identityUnconfirmed; return nil
        }
        // Bind before waiting for a title. Otherwise a later manual/replacement call could
        // consume the first call's request. Unknown reads retain the binding; a proven End
        // or another active identity retires it. Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        if let bound = pending.call, bound != call {
            self.pending = nil; readiness = .callReplaced; return nil
        }
        guard call.pid == pending.pid else { readiness = .wrongProcess; return nil }
        guard let started = state.startedAtMilliseconds else { readiness = .missingStart; return nil }
        guard Double(started) >= pending.sent.timeIntervalSince1970 * 1000 else { readiness = .olderCall; return nil }
        pending.call = call; self.pending = pending
        guard composerReady else { readiness = .titlePending; return nil }
        self.pending = nil
        readiness = .ready
        return call
    }
}

// BUG FIX (4 Dec 2026, Ethan: "it didn't set ultra-fast just now"). On build 1211
// the 18:11 voice-started call logged `voice.shortcut.input_baseline counted`
// (H Chat's own Start keypress was correctly absorbed), but Codex then took
// 15.6 s to open the call, and a real left click during that wait made the
// post-launch step cancel as `physical-input-changed changed left_mouse`. Any
// click before the speed step permanently cancelled it, so a slow Codex start
// plus one ordinary click lost Ultrafast for the whole call.
//
// Instead of cancelling on the first click, wait until input has been still for
// `quietSeconds`, then continue only if Codex is still the frontmost app. The
// speed step's chat navigation activates Codex, so requiring Codex to already be
// in front means a click that moved Ethan to another app still cancels (no focus
// stealing). The caller also passes keepManualSpeed so a speed Ethan picked
// during the click is kept. The launch's original 30 s deadline is never
// extended; input that keeps arriving until then still cancels.
// Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
enum ModelBarStartupInputSettle {
    enum Outcome: Equatable {
        case settled([UInt32])   // input went quiet and Codex is in front: new baseline
        case codexNotFrontmost   // quiet, but Ethan is in another app: do not steal focus
        case expired             // input never went quiet before the launch deadline
        case abandoned           // the launch was cancelled, replaced or H Chat is quitting

        // Fixed diagnostic label for the `settle` field of after_launch logs.
        var label: String {
            switch self {
            case .settled: return "settled"
            case .codexNotFrontmost: return "codex-not-frontmost"
            case .expired: return "expired"
            case .abandoned: return "abandoned"
            }
        }
    }
    // Injected so tests run without a real clock, mouse or frontmost app.
    struct Environment {
        var input: () -> [UInt32] = CodexChatSpeed.physicalInputCounters
        var frontmostPID: () -> Int32? = { NSWorkspace.shared.frontmostApplication?.processIdentifier }
        var now: () -> Date = Date.init
        // Returns false when the sleep was cancelled (task cancelled).
        var sleep: (TimeInterval) async -> Bool = { seconds in
            (try? await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))) != nil
        }
    }
    // One second covers a click or a short double-click burst, but is short
    // enough that a 15 s Codex start still leaves time inside the 30 s window.
    static let quietSeconds: TimeInterval = 1.0
    static let pollSeconds: TimeInterval = 0.25

    // `still` re-checks the caller's launch ownership after every suspension.
    @MainActor static func wait(codexPID: Int32, deadline: Date, still: () -> Bool,
                                environment e: Environment = Environment()) async -> Outcome {
        var last = e.input()
        var quietSince = e.now()
        while e.now().timeIntervalSince(quietSince) < quietSeconds {
            guard still() else { return .abandoned }
            guard e.now() < deadline else { return .expired }
            guard await e.sleep(pollSeconds), still() else { return .abandoned }
            let reading = e.input()
            // Any new key or click restarts the quiet period.
            if reading != last { last = reading; quietSince = e.now() }
        }
        guard still() else { return .abandoned }
        guard e.now() < deadline else { return .expired }
        guard e.frontmostPID() == codexPID else { return .codexNotFrontmost }
        return .settled(last)
    }
}
