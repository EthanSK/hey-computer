// Exercise Model Bar's exact-call inspect/apply/verify contract with inert dependencies.
// No live Voice call, input, native menu or defaults/draft owner is used. — GPT-6.1 Sol
import AppKit
import Foundation

@MainActor private final class Fixture {
    let call = VoicePeerCall(token: "\(UUID()):\(UUID()):123")!
    var selected = CodexChatSpeed.Speed.standard
    var model = "gpt-6.1-sol", reasoning = "xhigh", latest = "gpt-6.2-sol"
    var current = true, openAllowed = true, barAvailable = true
    var input: [UInt32] = [1, 2, 3, 4]
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var title = "Exact test Voice", badReply = "", opens = 0, mutations = 0
    var onRequest: ((ModelBarVoiceSpeed.Request) -> Void)?
    var supportsIndependentEffort = false
    var requests: [ModelBarVoiceSpeed.Request] = []
    var environment: ModelBarVoiceSpeed.Environment {
        var e = ModelBarVoiceSpeed.Environment()
        e.available = { self.barAvailable }
        e.current = { self.current ? .init(status: .active, call: self.call) : .init(status: .inactive) }
        e.title = { _ in self.title }
        e.open = { _ in self.opens += 1; return self.openAllowed }
        e.input = { self.input }
        e.now = { self.now }
        e.relay = { r in
            self.requests.append(r); self.onRequest?(r)
            if self.badReply == "no-receipt" { return nil }
            let beforeModel = self.model, beforeReasoning = self.reasoning, beforeSpeed = self.selected.relayValue
            let separate = self.supportsIndependentEffort && r.modelAndReasoningOnly == true
            let resolved = r.targetModel ?? (r.modelPolicy == .preserve ? self.model : self.latest)
            var outcome = r.phase == .inspect ? "inspected" : "verified"
            if r.phase == .apply {
                guard r.expectedModel == self.model, r.expectedReasoning == self.reasoning,
                      r.expectedSpeed == (separate ? nil : self.selected.relayValue) else {
                    return .init(requestId: r.requestId, callToken: r.callToken, expiresAtMs: r.expiresAtMs,
                        phase: r.phase, result: "refused", beforeModel: self.model, beforeReasoning: self.reasoning,
                        beforeSpeed: beforeSpeed, afterModel: self.model, afterReasoning: self.reasoning,
                        selectedSpeed: beforeSpeed, displaySpeed: beforeSpeed, resolvedModel: resolved,
                        reason: "baseline-changed", effectiveFirstTurn: "unverified", nativeSpeedDefaultMayChange: false)
                }
                self.mutations += 1; self.model = resolved; self.reasoning = r.targetReasoning ?? self.reasoning
                if r.speed != "preserve" { self.selected = CodexSpeed.allCases.first { $0.relayValue == r.speed }! }
                outcome = "applied"
            }
            if self.badReply == "changed-call" { self.current = false }
            let corrupt = self.badReply.hasPrefix(r.phase.rawValue + ":") ? String(self.badReply.dropFirst(r.phase.rawValue.count + 1)) : self.badReply
            return .init(requestId: corrupt == "wrong-id" ? UUID() : r.requestId,
                callToken: corrupt == "wrong-call" ? "\(UUID()):\(UUID()):123" : r.callToken,
                expiresAtMs: corrupt == "wrong-expiry" ? r.expiresAtMs + 1 : r.expiresAtMs,
                phase: corrupt == "wrong-phase" ? .inspect : r.phase,
                result: corrupt == "refused" ? "refused" : outcome,
                beforeModel: corrupt == "missing-model" ? nil : beforeModel,
                beforeReasoning: corrupt == "missing-effort" ? nil : beforeReasoning,
                beforeSpeed: separate ? nil : beforeSpeed, afterModel: corrupt == "wrong-model" ? "another" : self.model,
                afterReasoning: corrupt == "wrong-effort" ? "low" : self.reasoning,
                selectedSpeed: separate ? nil : self.selected.relayValue,
                displaySpeed: corrupt == "wrong-display" ? "wrong" : (separate ? nil : self.selected.relayValue),
                resolvedModel: corrupt == "wrong-resolved" ? "another" : resolved, reason: nil,
                effectiveFirstTurn: corrupt == "claims-first-turn" ? "confirmed" : "unverified",
                nativeSpeedDefaultMayChange: r.phase == .apply && r.speed != "preserve",
                modelAndReasoningOnly: separate && corrupt != "drop-mode" ? true : nil)
        }
        return e
    }
}

@main enum ModelBarVoiceSpeedTests {
    @MainActor static func main() async {
        var checks = 0
        func check(_ condition: Bool, _ why: String) { precondition(condition, why); checks += 1 }
        typealias Defaults = NewVoiceDefaults
        let config = "voice-defaults-test-" + UUID().uuidString
        let store = UserDefaults(suiteName: config)!
        defer { store.removePersistentDomain(forName: config) }
        let initial = Defaults.read(store)
        check(initial.fields == ["model":"latest", "speed":"ultrafast", "reasoning":"high"], "Fresh settings")
        store.set(false, forKey: Defaults.legacyKey)
        check(Defaults.read(store).speed == "preserve", "Old explicit Off survives")
        let target = Defaults(model: "gpt-6.3-astra", speed: "fast", reasoning: "high")
        target.save(store)
        check(Defaults.read(store) == target, "Independent settings survive legacy state")
        func entry(_ id: String, _ tiers: [String], hidden: Bool = false) -> Defaults.Model {
            .init(id: id, displayName: id, supportedEfforts: ["medium","high"], speedTiers: tiers, hidden: hidden)
        }
        let catalog = [entry("gpt-6.9-sol", ["Fast", "Ultrafast"]), entry("gpt-6.10-astra", ["Fast"]), entry("gpt-7-astra", [], hidden: true)]
        check(initial.resolved(in: catalog) == Defaults(model: "gpt-6.10-astra", speed: "fast", reasoning: "high"), "Latest available, then lower tier")
        check(initial.resolved(in: [entry("gpt-6-sol", [])])?.speed == "standard", "Standard is available")
        check(initial.resolved(in: [catalog[0]])?.speed == "ultrafast", "Fastest available")
        check(target.resolved(in: [entry(target.model, ["Ultrafast","Fast"])]) == target, "Fast never promoted")
        check(target.resolved(in: [entry(target.model, ["Ultrafast"])])?.speed == "standard", "No Fast means Standard")
        check(target.resolved(in: catalog) == nil, "Do not replace absent explicit models")
        let user = Fixture()
        let configured = await ModelBarVoiceSpeed.perform(call: user.call, speed: nil, modelPolicy: .configured, target: target, environment: user.environment)
        check(configured.succeeded && user.model == target.model && user.reasoning == "high" && user.selected == .standard, "Set only the exact model and effort")
        check(user.requests.map(\.phase) == [.inspect,.apply,.verify] && user.requests.allSatisfy { $0.speed == "preserve" }, "Read back actual tier without touching shared defaults")
        // At 23:20 the closed button reported Extra High but the speed menu had
        // no readable choice. Only an explicit per-phase acknowledgement can omit it.
        let medium = Defaults(model: target.model, speed: "fast", reasoning: "medium")
        for error in ["", "inspect:drop-mode", "apply:drop-mode", "verify:drop-mode", "inspect:missing-effort", "apply:wrong-effort", "verify:wrong-effort", "verify:wrong-display"] {
            let f = Fixture()
            f.supportsIndependentEffort = true
            f.model = target.model
            f.badReply = error
            let result = await ModelBarVoiceSpeed.perform(call: f.call, speed: nil, modelPolicy: .configured,
                target: medium, alreadyOpened: true, environment: f.environment)
            check(f.opens == 0, "Do not open a second time after verified navigation")
            check(result.succeeded == error.isEmpty && result.speed == nil, "Independent verification " + error)
            check(f.mutations <= 1 && f.requests.allSatisfy { $0.expectedSpeed == nil && $0.modelAndReasoningOnly == true }, "No speed write or replay")
            var setup = VoiceDefaultsHandoff(call: f.call, input: f.input, deadline: f.now.addingTimeInterval(30), preferences: medium, target: medium)
            setup.finish(result)
            check(setup.take(for: f.call, input: f.input, at: f.now, preferences: medium) == (error.isEmpty ? ["speed":"fast"] : nil), "Hand off only speed after verified change")
            if error.isEmpty { check(f.reasoning == "medium" && f.mutations == 1 && f.requests.map(\.phase) == [.inspect,.apply,.verify], "One Medium apply") }
        }
        let edited = Fixture()
        edited.supportsIndependentEffort = true
        edited.onRequest = { [weak edited] request in if request.phase == .apply { edited?.reasoning = "low" } }
        let changed = await ModelBarVoiceSpeed.perform(call: edited.call, speed: nil, modelPolicy: .configured, target: medium, environment: edited.environment)
        check(!changed.succeeded && edited.reasoning == "low" && edited.mutations == 0, "Keep a newer manual effort")
        let handoff = VoiceDefaultsHandoff(call: user.call, input: user.input, deadline: user.now.addingTimeInterval(30), preferences: target, target: target)
        var pending = handoff
        func take(_ item: inout VoiceDefaultsHandoff) -> [String:String]? {
            item.take(for: user.call, input: user.input, at: user.now, preferences: target)
        }
        check(take(&pending) == nil, "No race during setup")
        pending.finish(configured)
        check(pending.take(for: Fixture().call, input: user.input, at: user.now, preferences: target) == nil, "Other call refused")
        check(pending.take(for: user.call, input: [], at: user.now, preferences: target) == nil, "Newer manual input wins")
        check(pending.take(for: user.call, input: user.input, at: pending.deadline, preferences: target) == nil, "Expiry")
        check(pending.take(for: user.call, input: user.input, at: user.now, preferences: initial) == nil, "Preferences changed")
        check(take(&pending) == ["speed":"fast"] && take(&pending) == nil, "Claim a single missing choice just once")
        var delegated = handoff
        delegated.delegateUnattempted()
        check(take(&delegated) == target.fields, "A missing bar allows safe scoped alternatives")
        var refused = handoff
        refused.finish(.init(status: "modelBarUnconfirmed", thread: user.call.thread, speed: nil, model: nil))
        check(take(&refused) == nil, "Never retry an ambiguous apply")
        var complete = handoff
        complete.finish(.init(status: "confirmed", thread: user.call.thread, speed: .fast, model: target.model))
        check(take(&complete) == nil, "No redundant writes")
        let folder = URL(fileURLWithPath: "/fixture/Model Bar.app/Contents/MacOS", isDirectory: true)
        let absolute = folder.appendingPathComponent("CodexModelBar")
        let relative = URL(string: "CodexModelBar", relativeTo: folder)!
        check(absolute != relative && absolute.absoluteURL == relative.absoluteURL, "Reproduce M5 URL-base distinction")
        check(ModelBarVoiceSpeed.sameExecutable(absolute, expected: relative), "Same absolute file is available")
        check(ModelBarVoiceSpeed.sameExecutable(relative, expected: absolute), "Comparison works both ways")
        check(!ModelBarVoiceSpeed.sameExecutable(nil, expected: absolute), "Missing executable unavailable")
        check(!ModelBarVoiceSpeed.sameExecutable(folder.appendingPathComponent("Other"), expected: absolute), "Another program refused")
        check(!ModelBarVoiceSpeed.sameExecutable(URL(fileURLWithPath: "/other/Model Bar.app/Contents/MacOS/CodexModelBar"), expected: absolute), "Another bundle refused")
        check(!ModelBarVoiceSpeed.sameExecutable(URL(string: "https://example.invalid/CodexModelBar"), expected: absolute), "Remote URL refused")
        let duplicate = Fixture()
        var duplicateEnvironment = duplicate.environment
        duplicateEnvironment.title = { _ in throw CodexChatSpeed.Failure.ambiguousChat }
        let duplicateResult = await ModelBarVoiceSpeed.perform(call: duplicate.call, environment: duplicateEnvironment)
        check(duplicateResult.status == "ambiguousChat" && duplicate.opens == 0 && duplicate.requests.isEmpty,
              "A duplicate title refuses before navigation and reports the actual binding failure")
        for status in [VoicePeerReceipt.Status.active, .inactive, .unknown, .changed, .resolved, .endRequested, .ended, .disabled] {
            let identity = Fixture()
            var e = identity.environment
            e.current = { .init(status: status) }
            let observed = await ModelBarVoiceSpeed.perform(call: identity.call, environment: e)
            let expected = status == .inactive || status == .ended ? "inactive" : status == .changed ? "changed" : "unavailable"
            check(observed.status == expected && identity.opens == 0 && identity.requests.isEmpty,
                  "Identity \(status) refuses without claiming a proved replacement or navigating")
        }
        let good = Fixture()
        let result = await ModelBarVoiceSpeed.perform(call: good.call, modelPolicy: .latestSupportedSol, environment: good.environment)
        check(result.succeeded && result.speed == .ultrafast && result.model == "gpt-6.2-sol", "6.1 upgrades to current catalogue Sol and Ultrafast")
        check(good.reasoning == "xhigh" && good.mutations == 1 && good.opens == 1, "One direct chat navigation and apply preserves effort")
        check(good.requests.map(\.phase) == [.inspect, .apply, .verify], "Inspect then one apply then read-only verification; no defaults/draft port exists")
        check(good.requests.allSatisfy { VoicePeerCall(token: $0.callToken) == good.call && $0.chatTitle == "Exact test Voice" }, "All phases bind same call and unique title")
        check(Set(good.requests.map(\.expiresAtMs)).count == 1 && Set(good.requests.map(\.requestId)).count == 3, "Fresh phase IDs share ONE immutable deadline")
        check(good.requests[0].expectedModel == nil && good.requests[1].expectedModel == "gpt-6.1-sol" && good.requests[2].expectedModel == "gpt-6.2-sol", "Canonical inspection supplies baseline; verify uses confirmed after-model")
        check(good.requests[1].expectedSpeed == "standard" && good.requests[2].expectedSpeed == "ultrafast", "Speed baseline remains frozen across phases")
        let json = try! JSONSerialization.jsonObject(with: JSONEncoder().encode(good.requests[1])) as! [String: Any]
        check(json["phase"] as? String == "apply" && json["modelPolicy"] as? String == "latest-supported-sol" && json["expectedSpeed"] as? String == "standard", "Actual wire names match Model Bar contract")
        let absent = Fixture(); absent.barAvailable = false
        let unavailable = await ModelBarVoiceSpeed.perform(call: absent.call, environment: absent.environment)
        check(unavailable.status == "modelBarUnavailable" && absent.opens == 0 && absent.requests.isEmpty, "Missing/old bar makes no navigation or request")
        let quits = Fixture(); quits.onRequest = { r in if r.phase == .inspect { quits.barAvailable = false } }
        check(!(await ModelBarVoiceSpeed.perform(call: quits.call, environment: quits.environment)).succeeded && quits.requests.count == 1 && quits.mutations == 0, "Bar exit after inspect prevents apply")
        for speed in CodexSpeed.allCases {
            let f = Fixture(); f.selected = speed == .standard ? .fast : .standard
            let r = await ModelBarVoiceSpeed.perform(call: f.call, speed: speed, environment: f.environment)
            check(r.succeeded && r.speed == speed && r.model == "gpt-6.1-sol", "Explicit speed preserves selected model")
            check(f.requests.allSatisfy { $0.speed == speed.relayValue && $0.modelPolicy == .preserve }, "Explicit operation carries preserve model throughout")
        }
        let onlyModel = Fixture(); onlyModel.selected = .fast
        let modelResult = await ModelBarVoiceSpeed.perform(call: onlyModel.call, speed: nil, modelPolicy: .latestSupportedSol, environment: onlyModel.environment)
        check(modelResult.succeeded && modelResult.model == "gpt-6.2-sol" && modelResult.speed == .fast, "Automatic Ultrafast OFF still updates model and preserves tier")
        check(onlyModel.requests.allSatisfy { $0.speed == "preserve" }, "Model-only flow never requests Ultrafast")
        let future = Fixture(); future.latest = "gpt-6.3-sol"
        check((await ModelBarVoiceSpeed.perform(call: future.call, modelPolicy: .latestSupportedSol, environment: future.environment)).model == "gpt-6.3-sol", "Catalogue resolution is not a permanent 6.2 pin")
        let already = Fixture(); already.model = already.latest; already.selected = .ultrafast
        check((await ModelBarVoiceSpeed.perform(call: already.call, modelPolicy: .latestSupportedSol, environment: already.environment)).succeeded && already.mutations == 0 && already.requests.map(\.phase) == [.inspect, .verify], "Already-selected model/tier are read-only")
        let explicitPick = Fixture(); explicitPick.model = "explicit-other-model"
        check((await ModelBarVoiceSpeed.perform(call: explicitPick.call, modelPolicy: .preserve, environment: explicitPick.environment)).model == "explicit-other-model", "Explicit per-call model policy is preserved")
        let invalidated = Fixture()
        check(!(await ModelBarVoiceSpeed.perform(call: invalidated.call, valid: { false }, environment: invalidated.environment)).succeeded && invalidated.requests.isEmpty, "Obsolete occurrence makes no request")
        let changedInput = Fixture()
        check(!(await ModelBarVoiceSpeed.perform(call: changedInput.call, expectedInput: [0, 0, 0, 0], environment: changedInput.environment)).succeeded && changedInput.opens == 0, "Manual input since Start prevents navigation or setup")
        // Regression, 3 Dec 2026: H Chat's own global Start keypress is counted as
        // one HID keyDown. With the pre-shortcut reading as baseline the setup
        // cancelled before any request (the live "physical-input-changed" logs).
        // With the own-keypress baseline it must reach and verify Ultrafast;
        // a further real keypress or click must still cancel before navigation.
        // Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
        let preShortcut: [UInt32] = [1, 2, 3, 4]
        let ownKeyOnly = Fixture(); ownKeyOnly.input = [2, 2, 3, 4]
        check(!(await ModelBarVoiceSpeed.perform(call: ownKeyOnly.call, expectedInput: preShortcut, environment: ownKeyOnly.environment)).succeeded
              && ownKeyOnly.requests.isEmpty, "Old pre-shortcut baseline reproduces the self-cancellation")
        let ownKey = Fixture(); ownKey.input = [2, 2, 3, 4]
        let ownKeyResult = await ModelBarVoiceSpeed.perform(call: ownKey.call, modelPolicy: .latestSupportedSol,
            expectedInput: CodexChatSpeed.includingOwnKeyDown(preShortcut), environment: ownKey.environment)
        check(ownKeyResult.succeeded && ownKeyResult.speed == .ultrafast
              && ownKey.requests.contains { $0.phase == .apply && $0.speed == CodexChatSpeed.Speed.ultrafast.relayValue },
              "Own Start keypress baseline lets the new call request and verify Ultrafast")
        for (label, after) in [("typed", [UInt32](arrayLiteral: 3, 2, 3, 4)), ("clicked", [UInt32](arrayLiteral: 2, 3, 3, 4))] {
            let f = Fixture(); f.input = after
            check(!(await ModelBarVoiceSpeed.perform(call: f.call, expectedInput: CodexChatSpeed.includingOwnKeyDown(preShortcut),
                environment: f.environment)).succeeded && f.opens == 0 && f.requests.isEmpty,
                  "Genuine \(label) input after Start still cancels before navigation")
        }
        check(CodexChatSpeed.includingOwnKeyDown([UInt32.max, 0, 0, 0]) == [0, 0, 0, 0], "Counter wrap never traps")
        // Regression, 6 Dec 2026 (16:16 call stayed Standard). NativeVoice now hands
        // over the actual unchanged reading when its own Start keyDown was never
        // counted. Once the speed step is admitted, every comparison stays strict:
        // a single new increment is input whether or not it might be a late own key.
        // Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
        let noCountHandoff = preShortcut
        let noCount = Fixture(); noCount.input = noCountHandoff
        let noCountResult = await ModelBarVoiceSpeed.perform(call: noCount.call, modelPolicy: .latestSupportedSol,
            expectedInput: noCountHandoff, environment: noCount.environment)
        check(noCountResult.succeeded && noCountResult.speed == .ultrafast
              && noCount.requests.contains { $0.phase == .apply && $0.speed == CodexChatSpeed.Speed.ultrafast.relayValue },
              "Startup with an uncounted own keyDown still requests and verifies Ultrafast")
        let keyDuringInspect = Fixture(); keyDuringInspect.input = noCountHandoff
        keyDuringInspect.onRequest = { r in if r.phase == .inspect { keyDuringInspect.input = CodexChatSpeed.includingOwnKeyDown(noCountHandoff) } }
        check(!(await ModelBarVoiceSpeed.perform(call: keyDuringInspect.call, modelPolicy: .latestSupportedSol,
            expectedInput: noCountHandoff, environment: keyDuringInspect.environment)).succeeded
              && keyDuringInspect.mutations == 0 && keyDuringInspect.opens <= 1
              && !keyDuringInspect.requests.contains { $0.phase == .apply },
              "A genuine single key during inspect never applies (navigation precedes inspect), even after an uncounted own keyDown")
        let clickDuringInspect = Fixture(); clickDuringInspect.input = noCountHandoff
        clickDuringInspect.onRequest = { r in if r.phase == .inspect { clickDuringInspect.input = [1, 3, 3, 4] } }
        check(!(await ModelBarVoiceSpeed.perform(call: clickDuringInspect.call, expectedInput: noCountHandoff,
            environment: clickDuringInspect.environment)).succeeded && clickDuringInspect.mutations == 0,
              "A click during inspect after an uncounted own keyDown never applies")
        // Reviewer's exact transition against the first private patch: a +1 baseline,
        // a first read one key short, then one genuine key during inspect. Counter
        // shape must not turn that key into a "late own key" and apply.
        let reviewerCase = Fixture(); reviewerCase.input = noCountHandoff
        reviewerCase.onRequest = { r in if r.phase == .inspect { reviewerCase.input = CodexChatSpeed.includingOwnKeyDown(noCountHandoff) } }
        check(!(await ModelBarVoiceSpeed.perform(call: reviewerCase.call, modelPolicy: .latestSupportedSol,
            expectedInput: CodexChatSpeed.includingOwnKeyDown(noCountHandoff), environment: reviewerCase.environment)).succeeded
              && reviewerCase.mutations == 0 && !reviewerCase.requests.contains { $0.phase == .apply },
              "A one-short first read then a genuine key during inspect never applies")
        // Counted/expected baselines admit no shortfall: strict equality only.
        let shortfall = Fixture(); shortfall.input = noCountHandoff
        check(!(await ModelBarVoiceSpeed.perform(call: shortfall.call, expectedInput: CodexChatSpeed.includingOwnKeyDown(noCountHandoff),
            environment: shortfall.environment)).succeeded && shortfall.opens == 0 && shortfall.requests.isEmpty,
              "A shortfall against a counted baseline is not forgiven by counter shape")
        // Reused-chat route: the raw pre-press baseline has no synthetic allowance.
        let reused = Fixture(); reused.input = [0, 2, 3, 4]
        check(!(await ModelBarVoiceSpeed.perform(call: reused.call, expectedInput: preShortcut,
            environment: reused.environment)).succeeded && reused.requests.isEmpty, "Reused-chat baseline stays strict (no one-key tolerance)")
        let reusedKey = Fixture(); reusedKey.onRequest = { r in if r.phase == .inspect { reusedKey.input[0] += 1 } }
        check(!(await ModelBarVoiceSpeed.perform(call: reusedKey.call, expectedInput: reusedKey.input,
            environment: reusedKey.environment)).succeeded && reusedKey.mutations == 0, "Reused-chat key during inspect never applies")
        // Manual/explicit route (no handoff baseline): its own first reading, strict.
        let manualKey = Fixture(); manualKey.onRequest = { r in if r.phase == .inspect { manualKey.input[0] += 1 } }
        check(!(await ModelBarVoiceSpeed.perform(call: manualKey.call, speed: .fast,
            environment: manualKey.environment)).succeeded && manualKey.mutations == 0, "Explicit speed route stays strict on a key during inspect")
        // Approved genuine-input flow: after the settle rebaseline, strict again.
        let settledClick = Fixture(); settledClick.input = [2, 3, 3, 4]
        settledClick.onRequest = { r in if r.phase == .inspect { settledClick.input[0] += 1 } }
        check(!(await ModelBarVoiceSpeed.perform(call: settledClick.call, modelPolicy: .latestSupportedSol, expectedInput: [2, 3, 3, 4],
            keepManualSpeed: true, environment: settledClick.environment)).succeeded && settledClick.mutations == 0,
              "After a settled click, a further key during inspect still cancels")
        let settledShort = Fixture(); settledShort.input = [1, 3, 3, 4]
        check(!(await ModelBarVoiceSpeed.perform(call: settledShort.call, expectedInput: [2, 3, 3, 4], keepManualSpeed: true,
            environment: settledShort.environment)).succeeded && settledShort.requests.isEmpty, "Post-settle baseline admits no shortfall")
        check(CodexChatSpeed.changedInputs(from: [2, 2, 3, 4], to: [2, 3, 3, 5]) == "left_mouse,other_mouse"
              && CodexChatSpeed.changedInputs(from: [1], to: [1]) == "none", "Diagnostics name only fixed counter kinds")
        for phase in [ModelBarVoiceSpeed.Phase.inspect, .apply] {
            let f = Fixture(); f.onRequest = { r in if r.phase == phase { f.input[0] += 1 } }
            check(!(await ModelBarVoiceSpeed.perform(call: f.call, environment: f.environment)).succeeded, "Physical input during \(phase) cancels next stage")
            check(f.requests.filter { $0.phase == .apply }.count <= 1, "No retry after user input")
        }
        for bad in ["wrong-id", "wrong-call", "wrong-expiry", "wrong-display", "missing-model", "missing-effort", "wrong-model", "wrong-effort", "claims-first-turn", "refused", "no-receipt", "changed-call"] {
            let f = Fixture(); f.badReply = bad
            check(!(await ModelBarVoiceSpeed.perform(call: f.call, environment: f.environment)).succeeded, "Refuse bad inspect \(bad)")
            check(f.mutations == 0, "Bad inspection cannot mutate")
        }
        for bad in ["wrong-id", "wrong-call", "wrong-expiry", "wrong-phase", "wrong-display", "wrong-model", "wrong-effort", "claims-first-turn", "wrong-resolved", "refused"] {
            let f = Fixture(); f.badReply = "apply:" + bad
            check(!(await ModelBarVoiceSpeed.perform(call: f.call, environment: f.environment)).succeeded, "Refuse bad apply \(bad)")
            check(f.mutations == 1 && f.requests.count == 2, "Uncertain apply never retries or claims verified")
        }
        for bad in ["wrong-id", "wrong-call", "wrong-expiry", "wrong-phase", "wrong-display", "wrong-model", "wrong-effort", "claims-first-turn", "refused"] {
            let f = Fixture(); f.badReply = "verify:" + bad
            check(!(await ModelBarVoiceSpeed.perform(call: f.call, environment: f.environment)).succeeded,
                  "Unconfirmed verification \(bad) cannot claim success")
            check(f.mutations == 1 && f.requests.count == 3, "Read-only failure cannot replay the applied mutation")
        }
        let speedChanged = Fixture(); speedChanged.onRequest = { r in if r.phase == .apply { speedChanged.selected = .fast } }
        check(!(await ModelBarVoiceSpeed.perform(call: speedChanged.call, environment: speedChanged.environment)).succeeded
              && speedChanged.mutations == 0, "A changed speed baseline refuses before overwrite")
        let effortChanged = Fixture(); effortChanged.onRequest = { r in if r.phase == .apply { effortChanged.reasoning = "low" } }
        check(!(await ModelBarVoiceSpeed.perform(call: effortChanged.call, environment: effortChanged.environment)).succeeded
              && effortChanged.mutations == 0, "A changed effort baseline refuses before overwrite")
        let altered = Fixture(); altered.onRequest = { r in if r.phase == .apply { altered.model = "user-picked" } }
        check(!(await ModelBarVoiceSpeed.perform(call: altered.call, environment: altered.environment)).succeeded && altered.mutations == 0, "Canonical baseline change before apply refuses instead of overwriting it")
        let renamed = Fixture(); renamed.onRequest = { r in if r.phase == .inspect { renamed.title = "Renamed" } }
        check(!(await ModelBarVoiceSpeed.perform(call: renamed.call, environment: renamed.environment)).succeeded && renamed.mutations == 0, "Rename invalidates unique-title binding")
        let shortControl = Fixture()
        let originalDeadline = shortControl.now.addingTimeInterval(3)
        check((await ModelBarVoiceSpeed.perform(call: shortControl.call, expiresAt: originalDeadline, environment: shortControl.environment)).succeeded,
              "A bounded original control deadline can complete normally")
        check(shortControl.requests.allSatisfy { $0.expiresAtMs == Int64(originalDeadline.timeIntervalSince1970 * 1000) },
              "Every delegated phase retains the original control expiry, never a fresh30s")
        let expired = Fixture()
        check(!(await ModelBarVoiceSpeed.perform(call: expired.call, expiresAt: expired.now.addingTimeInterval(-1), environment: expired.environment)).succeeded && expired.opens == 0, "Original launch expiry cannot be renewed")
        let slow = Fixture(); slow.onRequest = { _ in slow.now = slow.now.addingTimeInterval(11) }
        check(!(await ModelBarVoiceSpeed.perform(call: slow.call, expiresAt: slow.now.addingTimeInterval(20), environment: slow.environment)).succeeded && slow.requests.count == 2 && slow.mutations == 1, "Phase time consumes the same remaining window")
        let closed = Fixture(); closed.current = false
        check(!(await ModelBarVoiceSpeed.perform(call: closed.call, environment: closed.environment)).succeeded && closed.requests.isEmpty, "Ended call makes no request")
        let background = Fixture(); background.openAllowed = false
        check(!(await ModelBarVoiceSpeed.perform(call: background.call, environment: background.environment)).succeeded && background.requests.isEmpty, "Failed exact navigation cannot use foreground fallback")
        var launch = ModelBarVoiceLaunch()
        let now = Date(), other = VoicePeerCall(token: "\(UUID()):\(UUID()):999")!
        let state = VoicePeerReceipt(status: .active, call: good.call, startedAtMilliseconds: Int64(now.timeIntervalSince1970 * 1000) + 10)
        var ordered = ModelBarVoiceLaunch()
        ordered.arm(sent: now, pid: good.call.pid)
        check(ordered.takeNavigation(.init(status: .unknown), at: now) == nil, "No Show Voice before genuine identity")
        check(ordered.takeNavigation(state, at: now) == good.call, "Exact Show Voice is admitted before a unique title is required")
        check(ordered.takeNavigation(state, at: now) == nil && ordered.pending?.call == good.call, "No replay of navigation while title/composer is pending")
        check(ordered.take(state, at: now, composerReady: false) == nil, "Showing the correct chat alone does not authorize a speed read")
        check(ordered.take(state, at: now, composerReady: true) == good.call, "Only the same ready chat reaches the speed action")
        check(launch.take(state, at: now) == nil, "An unrelated native call cannot arm automatic speed")
        launch.arm(sent: now, pid: good.call.pid)
        check(launch.take(.init(status: .unknown), at: now) == nil && launch.pending != nil, "Unknown metadata waits for the existing observer")
        check(launch.take(.init(status: .active, call: other, startedAtMilliseconds: state.startedAtMilliseconds), at: now) == nil,
              "A different desktop PID cannot consume the pending call")
        check(launch.take(.init(status: .active, call: good.call, startedAtMilliseconds: state.startedAtMilliseconds! - 1000), at: now) == nil,
              "An old session cannot inherit a fresh launch request")
        check(launch.take(state, at: now, composerReady: false) == nil && launch.pending != nil,
              "An unresolved temporary title keeps the one handoff pending without a native mutation")
        check(launch.take(state, at: now, composerReady: true) == good.call && launch.take(state, at: now) == nil, "The exact new call is handed off once after its title is ready")
        launch.arm(sent: now, pid: good.call.pid)
        check(launch.take(state, at: now.addingTimeInterval(31)) == nil && launch.pending == nil, "An expired opening cannot make a late selection")
        launch.arm(sent: now, pid: good.call.pid); launch.cancel()
        check(launch.take(state, at: now) == nil, "Quit/cancellation retires the pending selection")
        launch.arm(sent: now, pid: good.call.pid)
        _ = launch.take(state, at: now, composerReady: false)
        let replacement = VoicePeerCall(token: "\(UUID()):\(UUID()):\(good.call.pid)")!
        let next = VoicePeerReceipt(status: .active, call: replacement, startedAtMilliseconds: state.startedAtMilliseconds! + 1000)
        check(launch.take(next, at: now.addingTimeInterval(2)) == nil && launch.pending == nil,
              "A replacement call cannot inherit a launch whose first identified call was waiting for its title")
        check(launch.readiness == .callReplaced, "Replacement is retained as the actual readiness decision")
        launch.arm(sent: now, pid: good.call.pid)
        _ = launch.take(state, at: now, composerReady: false)
        check(launch.pending?.call == good.call && launch.readiness == .titlePending, "The first genuine identity is bound before its title is available")
        check(launch.take(.init(status: .unknown), at: now) == nil && launch.pending?.call == good.call && launch.readiness == .identityUnconfirmed,
              "A temporary unknown read cannot discard or replace the bound call")
        check(launch.take(state, at: now) == good.call && launch.readiness == .ready, "The same call can recover and proceed exactly once")
        launch.arm(sent: now, pid: good.call.pid)
        _ = launch.take(state, at: now, composerReady: false)
        check(launch.take(.init(status: .inactive), at: now) == nil && launch.pending == nil && launch.readiness == .callEnded,
              "A proven End while the title is pending retires the request without a later expiry or relay")
        check(launch.take(next, at: now.addingTimeInterval(2)) == nil, "A call after the proven End cannot revive the old request")
        // Regression, 4 Dec 2026 (18:11 call on build 1211): Codex took 15.6 s to
        // open the call and one real left click in that wait cancelled the setup,
        // so the call never got Ultrafast. A click now settles (input quiet for
        // 1 s with Codex still in front) and continues; a click into another app,
        // input that never stops, or a retired launch still cancels.
        // Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
        @MainActor final class SettleClock {
            var now = Date(timeIntervalSince1970: 1_800_000_000)
            var input: [UInt32] = [2, 3, 3, 4]       // one click already counted
            var frontmost: Int32? = 4242
            var clicksUntil: Date?                   // keep clicking until this time
            var sleeps = 0
            var environment: ModelBarStartupInputSettle.Environment {
                var e = ModelBarStartupInputSettle.Environment()
                e.input = { self.input }
                e.frontmostPID = { self.frontmost }
                e.now = { self.now }
                e.sleep = { seconds in
                    self.sleeps += 1
                    self.now = self.now.addingTimeInterval(seconds)
                    if let until = self.clicksUntil, self.now < until { self.input[1] &+= 1 }
                    return true
                }
                return e
            }
        }
        let quiet = SettleClock()
        let settled = await ModelBarStartupInputSettle.wait(codexPID: 4242, deadline: quiet.now.addingTimeInterval(20),
            still: { true }, environment: quiet.environment)
        check(settled == .settled([2, 3, 3, 4]) && quiet.sleeps == 4, "One click then 1 s of quiet with Codex in front settles to the clicked baseline")
        let burst = SettleClock(); burst.clicksUntil = burst.now.addingTimeInterval(2)
        let burstOutcome = await ModelBarStartupInputSettle.wait(codexPID: 4242, deadline: burst.now.addingTimeInterval(20),
            still: { true }, environment: burst.environment)
        if case .settled(let reading) = burstOutcome {
            check(reading == burst.input && burst.now.timeIntervalSince1970 >= 1_800_000_002.75, "Each new click restarts the quiet second")
        } else { check(false, "A short click burst still settles") }
        let elsewhere = SettleClock(); elsewhere.frontmost = 99
        check(await ModelBarStartupInputSettle.wait(codexPID: 4242, deadline: elsewhere.now.addingTimeInterval(20),
            still: { true }, environment: elsewhere.environment) == .codexNotFrontmost,
              "A click that moved Ethan to another app still cancels: no focus stealing")
        let busy = SettleClock(); busy.clicksUntil = busy.now.addingTimeInterval(60)
        check(await ModelBarStartupInputSettle.wait(codexPID: 4242, deadline: busy.now.addingTimeInterval(5),
            still: { true }, environment: busy.environment) == .expired, "Input that never stops cancels at the original deadline")
        let late = SettleClock()
        check(await ModelBarStartupInputSettle.wait(codexPID: 4242, deadline: late.now.addingTimeInterval(0.5),
            still: { true }, environment: late.environment) == .expired, "Quiet reached after the deadline cannot extend the launch window")
        let retired = SettleClock()
        check(await ModelBarStartupInputSettle.wait(codexPID: 4242, deadline: retired.now.addingTimeInterval(20),
            still: { retired.sleeps < 2 }, environment: retired.environment) == .abandoned, "A retired launch stops waiting")
        var rebased = ModelBarVoiceLaunch()
        rebased.arm(sent: now, pid: good.call.pid, input: [1, 2, 3, 4])
        _ = rebased.take(state, at: now, composerReady: false)
        rebased.rebaseline([1, 3, 3, 4])
        check(rebased.pending?.input == [1, 3, 3, 4] && rebased.pending?.call == good.call && rebased.readiness == .titlePending,
              "Rebaseline replaces only the input baseline and keeps the bound call")
        // After a settled click the setup proceeds on the new baseline and still
        // requests and verifies Ultrafast on a Standard chat.
        let afterClick = Fixture(); afterClick.input = [2, 3, 3, 4]
        let afterClickResult = await ModelBarVoiceSpeed.perform(call: afterClick.call, modelPolicy: .latestSupportedSol,
            expectedInput: [2, 3, 3, 4], keepManualSpeed: true, environment: afterClick.environment)
        check(afterClickResult.succeeded && afterClickResult.speed == .ultrafast && afterClick.mutations == 1,
              "Settled click on a Standard chat still reaches verified Ultrafast")
        // A speed picked during the click is kept, with no apply at all.
        for picked in [CodexSpeed.fast, .ultrafast] {
            let manual = Fixture(); manual.selected = picked
            let kept = await ModelBarVoiceSpeed.perform(call: manual.call, modelPolicy: .latestSupportedSol,
                keepManualSpeed: true, environment: manual.environment)
            check(kept.status == "manualSpeedKept" && kept.speed == picked && manual.mutations == 0
                  && manual.requests.map(\.phase) == [.inspect], "A \(picked) speed chosen during the click is kept untouched")
        }
        let unflagged = Fixture(); unflagged.selected = .fast
        check((await ModelBarVoiceSpeed.perform(call: unflagged.call, modelPolicy: .latestSupportedSol,
            environment: unflagged.environment)).speed == .ultrafast, "Without a settled click the startup behaviour is unchanged")
        print("Passed \(checks) exact-call Model Bar handoff checks")
    }
}
