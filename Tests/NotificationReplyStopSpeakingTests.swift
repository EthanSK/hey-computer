// Exercise Shut up with timed recognition only; no microphone, audio, app control or delivery. — GPT-6.1 Sol
import Foundation

@main struct NotificationReplyStopSpeakingTests {
    static var checks = 0
    static func check(_ value: @autoclosure () -> Bool, _ message: String) {
        checks += 1
        precondition(value(), message)
    }
    static func recognition(_ text: String, _ times: [Double], stable: Int? = nil, batch: UUID = UUID(), confirmed: Int = 0) -> NotificationReplyCore.Recognition {
        let words = text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        precondition(words.count == times.count)
        return .init(batch: batch, text: text, words: zip(words, times).map { .init(text: $0.0, start: $0.1, end: $0.1 + 0.1) }, stableWords: stable ?? words.count, confirmedStartWords: confirmed)
    }
    static func announcing(_ enabled: Bool = true, commands: NotificationReplyCore.Commands = .init()) -> NotificationReplyCore {
        var core = NotificationReplyCore(at: 0, commands: commands, manualFinish: true, stopSpeaking: enabled)
        core.audioStarted(at: 10)
        return core
    }
    static func typing() -> NotificationReplyCore {
        var value = announcing()
        value.audioEnded(at: 10.5, completed: true, now: 10.5)
        check(value.beginTyping(now: 11), "Typed fixture starts through the real admission")
        check(value.updateTypedText("Keep this typed draft"), "Typed fixture owns its separate draft")
        return value
    }
    static func assertNoStop(_ core: NotificationReplyCore, _ name: String) {
        check(core.reason != "user-stop-speaking" && !core.canDispatch, name)
    }
    static func main() {
        // A genuinely rejected pending Reply must retire its own confirmation timer,
        // preserving the remaining opportunity and a later independent Reply. Sol/Opus F3.
        var rejectedReply = announcing()
        rejectedReply.audioEnded(at: 10.5, completed: true, now: 10.5)
        let excludedBatch = UUID()
        rejectedReply.approveSpokenControl = { $0.control == .reply && $0.words[$0.range].first?.start == 11.1 ? .reject : .allow }
        rejectedReply.observe(recognition("okay reply", [11, 11.1], stable: 0, batch: excludedBatch), now: 11.2)
        check(rejectedReply.confirmingReply, "the first Reply is initially pending")
        rejectedReply.observe(recognition("okay reply", [11, 11.1], stable: 2, batch: excludedBatch), now: 11.3)
        rejectedReply.tick(now: 13)
        check(rejectedReply.phase == .waiting && !rejectedReply.confirmingReply, "rejection retires only its own pending Reply deadline")
        rejectedReply.observe(recognition("reply", [13.2]), now: 13.4)
        check(rejectedReply.phase == .composing, "a later genuine Reply still owns the original opportunity")
        var pending = NotificationReplyCore(at: 0, manualFinish: true, stopSpeaking: true)
        pending.dismiss()
        check(pending.reason == "user-stop-speaking" && pending.hasRequestedSpeechStop, "Shut up before playback latches the exact notification's pending speech stop")
        pending.audioStarted(at: 10)
        pending.audioEnded(at: 12, completed: true, now: 12)
        pending.cancel("client-cancelled", unavailable: true)
        pending.dismiss()
        check(pending.phase == .cancelled && pending.reason == "user-stop-speaking", "Late audio callbacks and cleanup cannot revive or erase a pending stop")
        check(pending.acceptedControls.isEmpty && !pending.canDispatch && pending.body == nil, "A pending stop neither invents a spoken command nor submits a reply")
        var nextNotification = NotificationReplyCore(at: 13, manualFinish: true, stopSpeaking: true)
        nextNotification.audioStarted(at: 14)
        check(nextNotification.phase == .announcing && !nextNotification.hasRequestedSpeechStop, "The next notification does not inherit another notification's silence")
        var pendingLegacy = NotificationReplyCore(at: 0, manualFinish: true, stopSpeaking: false)
        pendingLegacy.dismiss()
        check(pendingLegacy.reason == "user-dismissed" && !pendingLegacy.hasRequestedSpeechStop, "Unnegotiated speakers do not acquire a false stop promise")
        for beforeAudio in [true, false] {
            var restricted = NotificationReplyCore(at: 0, manualFinish: true, stopSpeaking: true)
            if !beforeAudio { restricted.audioStarted(at: 10) }
            check(restricted.restrictToSpeechDismissalOnly(), "A pending/playing negotiated speaker can retain dismissal after origin loss")
            check(!restricted.replyEnabled && restricted.interceptsSpeech && !restricted.canDispatch, "Dismissal ownership cannot restore stale reply permission")
            if beforeAudio { restricted.audioStarted(at: 10) }
            restricted.observe(recognition("Reply", [11]), now: 11.2)
            check(restricted.phase == .announcing && restricted.acceptedControls.isEmpty, "A restricted speaker ignores Reply")
            restricted.audioEnded(at: 12, completed: true, now: 12)
            check(!restricted.beginTyping(now: 12.1), "A stale origin cannot acquire a typed reply after audio ends")
            restricted.observe(recognition("Reply yes End reply", [13, 13.2, 13.4, 13.6]), now: 13.8)
            check(!restricted.canDispatch && !restricted.acceptedControls.contains(.reply), "Post-audio words cannot send to a stale origin")
            restricted.observe(recognition("Go away", [14, 14.2]), now: 14.4)
            check(restricted.reason == "user-dismissed" && !restricted.hasRequestedSpeechStop, "Dismissal after actual audio exit does not fake interruption")
        }
        var legacyOrigin = NotificationReplyCore(at: 0, manualFinish: true)
        check(!legacyOrigin.restrictToSpeechDismissalOnly(), "A legacy speaker cannot gain stop authority")
        var terminalOrigin = announcing(); terminalOrigin.cancel("owner-lost")
        check(!terminalOrigin.restrictToSpeechDismissalOnly() && terminalOrigin.reason == "owner-lost", "An existing terminal cancellation is never revived")
        var completedOrigin = announcing(); completedOrigin.audioEnded(at: 12, completed: true, now: 12)
        check(!completedOrigin.restrictToSpeechDismissalOnly(), "An origin lost after actual audio exit still follows normal reply cancellation")
        var noSpeechOrigin = NotificationReplyCore(at: 0, manualFinish: true, stopSpeaking: true, spokenInputAvailable: false)
        check(!noSpeechOrigin.restrictToSpeechDismissalOnly(), "A typed-only attempt never gains spoken dismissal capture")
        var dismissed = announcing()
        dismissed.dismiss()
        check(dismissed.reason == "user-stop-speaking" && dismissed.phase == .cancelled, "Panel dismissal stops its negotiated current announcement")
        check(dismissed.acceptedControls.isEmpty && !dismissed.canDispatch, "A click manufactures neither a spoken cue nor a reply")
        dismissed.cancel("client-cancelled", unavailable: true)
        dismissed.audioEnded(at: 12, completed: false, now: 12)
        dismissed.dismiss()
        check(dismissed.reason == "user-stop-speaking", "Cleanup and repeated dismissal retain the exact native stop request")
        for ended in [false, true] {
            var value = announcing(ended)
            if ended { value.audioEnded(at: 10.5, completed: true, now: 10.5) }
            value.dismiss()
            check(value.reason == "user-dismissed" && value.acceptedControls.isEmpty, "Legacy or completed audio never fabricates a stopped child")
        }
        var typed = typing(); typed.dismiss()
        check(typed.reason == "user-dismissed" && typed.draftText.isEmpty && !typed.canDispatch, "A panel click discards its unsent typed draft")
        navigationChecks()
        let command = recognition("Shut up", [11, 11.2])
        var core = announcing(); core.observe(command, now: 11.4)
        check(core.phase == .cancelled && core.reason == "user-stop-speaking", "Stable command stops the negotiated current announcement")
        check(core.releaseRequested && !core.canDispatch && core.body == nil && core.acceptedCount == 0, "Stopping releases unsent without manufacturing a Reply")
        check(core.finalizeThrough == nil && core.draftText.isEmpty, "Terminal stop retires recognition")
        core.audioEnded(at: 12, completed: false, now: 12); core.queued(); core.delivered()
        core.observe(recognition("Reply yes End reply", [13, 13.2, 14, 14.2]), now: 14.5)
        check(core.reason == "user-stop-speaking" && core.phase == .cancelled, "Late callbacks cannot reopen or submit the stopped attempt")

        for cleanup in ["client-cancelled", "app-closing", "voiceUnknown", "audio-end-stale"] {
            core.cancel(cleanup, unavailable: true)
            check(core.phase == .cancelled && core.reason == "user-stop-speaking", "Later cleanup preserves the negotiated native stop: \(cleanup)")
            check(core.releaseRequested && !core.canDispatch && core.body == nil, "Preserving stop never authorizes a reply")
        }
        var ordinary = announcing(); ordinary.cancel("client-cancelled"); ordinary.cancel("voiceUnknown", unavailable: true)
        check(ordinary.phase == .unavailable && ordinary.reason == "voiceUnknown", "An unrelated cancellation keeps its original update behavior")

        core = announcing(false); core.observe(command, now: 11.4)
        check(core.phase == .announcing && core.finalizeThrough == nil, "Legacy false cannot promise a speech stop")
        core.audioEnded(at: 12, completed: true, now: 12)
        check(core.phase == .waiting, "Legacy speech keeps its ordinary Reply window")
        core = NotificationReplyCore(at: 0, stopSpeaking: true)
        core.observe(command, now: 11.4)
        check(core.phase == .preparing && core.finalizeThrough == nil, "No audio admission means no stop")
        core = NotificationReplyCore(at: 0, stopSpeaking: true)
        core.audioStarted(at: 10); core.observe(command, now: 11.4)
        check(core.reason == "user-stop-speaking", "The pure opt-in is explicit rather than inferred from manual composition")
        core = NotificationReplyCore(at: 19, stopSpeaking: true)
        core.audioStarted(at: 20); core.observe(command, now: 21)
        assertNoStop(core, "Old timed words cannot stop the next announcement")

        for phrase in ["Shut up", "Go away"] {
            core = announcing(); core.audioEnded(at: 10.5, completed: true, now: 10.5)
            core.observe(recognition(phrase, [11, 11.2]), now: 11.4)
            check(core.phase == .cancelled && core.reason == "user-dismissed", "After audio exit the command dismisses without claiming a speech stop")
            check(core.acceptedControls == [.stop] && !core.canDispatch && core.body == nil, "Waiting dismissal never activates or submits Reply")
            core = announcing(); core.audioEnded(at: 10.5, completed: true, now: 10.5)
            core.observe(recognition("Reply my draft", [11, 11.2, 11.4]), now: 11.6)
            check(core.phase == .composing, "The normal reply still starts")
            core.observe(recognition(phrase, [12, 12.2]), now: 12.4)
            check(core.reason == "user-dismissed" && core.draftText.isEmpty && !core.canDispatch, "Composing dismissal discards the unsent draft")
        }

        // The requested natural pause is now valid through 2s. Keep this
        // rejection strictly beyond it, with both words still in the past.
        for times in [[9, 9.2], [9.9, 10.1], [10.1, 12.3], [12, 11], [15, 15.2]] {
            core = announcing(); core.observe(recognition("Shut up", times), now: 12.5)
            assertNoStop(core, "Pre-audio, discontinuous, reversed or future words cannot stop: \(times)")
        }
        core = announcing(); core.observe(recognition("Shut up", [10, 10.2]), now: 10.4)
        check(core.reason == "user-stop-speaking", "Actual audio-start boundary is admitted")

        let batch = UUID()
        core = announcing(); core.observe(recognition("Shut up", [11, 11.2], stable: 0, batch: batch, confirmed: 2), now: 11.4)
        check(core.phase == .announcing && core.finalizeThrough == 11.45, "A partial requests the existing native final immediately; START-only confirmation is insufficient")
        core.observe(recognition("Shut up", [11, 11.2], batch: batch), now: 11.5)
        check(core.reason == "user-stop-speaking", "Unchanged native stable control confirms the stop")
        core = announcing()
        core.observe(recognition("Shut", [11]), now: 11.2)
        check(core.phase == .announcing && core.finalizeThrough == nil, "An incomplete control word does not request a stop")
        core.observe(recognition("up", [11.2]), now: 11.4)
        check(core.reason == "user-stop-speaking", "A complete timed command may span recognition batches")

        core = announcing(); core.observe(recognition("Shut up", [11, 11.2], stable: 0, batch: batch), now: 11.4)
        core.observe(recognition("Shut down", [11, 11.2], stable: 0, batch: batch), now: 11.5)
        check(core.phase == .announcing && core.finalizeThrough == nil, "A changed-away control does not mute speech")
        core.observe(recognition("Shut up", [11, 11.2], batch: batch), now: 11.6)
        assertNoStop(core, "A late stable version cannot revive the rejected timed occurrence")
        core.observe(recognition("Shut up", [12, 12.2]), now: 12.4)
        check(core.reason == "user-stop-speaking", "A fresh later command still works")

        for changed in [recognition("Do not shut up", [10.5, 10.7, 11, 11.2], batch: batch), recognition("Shut up", [11.2, 11.4], batch: batch)] {
            core = announcing(); core.observe(recognition("Shut up", [11, 11.2], stable: 0, batch: batch), now: 11.4)
            core.observe(changed, now: 11.7)
            assertNoStop(core, "A changed native prefix or changed timed control is not confirmation")
        }
        core = announcing(); core.observe(recognition("Old words. Shut up", [2, 3, 11, 11.2], stable: 0, batch: batch), now: 11.4)
        core.observe(recognition("Revised earlier announcement words. Shut up", [1, 2, 3, 4, 11, 11.2], batch: batch), now: 11.6)
        check(core.reason == "user-stop-speaking", "Retokenized words wholly before actual audio do not invalidate the unchanged command")

        for text in ["no shut up", "do not shut up", "don't shut up", "never shut up", "say shut up", "say. Shut up", "said shut up", "the command shut up", "the phrase shut up", "\"Shut up\"", "‘Shut up’"] {
            let words = text.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            core = announcing(); core.observe(recognition(text, words.indices.map { 11 + Double($0) * 0.2 }), now: 14)
            check(core.reason == "user-stop-speaking", "Configured literal phrase is accepted in surrounding speech: \(text)")
            check(core.finalizeThrough == nil, "A stable literal command needs no extra finalization")
        }
        core = announcing(); core.observe(recognition("Say.", [11]), now: 11.2)
        core.observe(recognition("Shut up", [11.3, 11.5]), now: 11.7)
        check(core.reason == "user-stop-speaking", "An earlier mention word does not block a complete literal command")
        core = announcing(); core.observe(recognition("Do not shut up", [11, 11.2, 13, 13.2]), now: 13.5)
        check(core.reason == "user-stop-speaking", "Literal matching preserves the complete timed command after a pause")
        core = announcing(); core.observe(recognition("Do not", [11, 11.2]), now: 11.4)
        core.observe(recognition("Shut up", [13, 13.2]), now: 13.5)
        check(core.reason == "user-stop-speaking", "Surrounding words do not add a separate sentence-intent veto")
        for text in ["never ever shut up", "do not ever shut up", "don't ever shut up", "he said please shut up"] {
            let words = text.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
            core = announcing(); core.observe(recognition(text, words.indices.map { 11 + Double($0) * 0.2 }), now: 14)
            check(core.reason == "user-stop-speaking", "A modifier does not block a configured literal occurrence: \(text)")
        }
        core = announcing(); core.observe(recognition("Please shut up", [11, 11.2, 11.4]), now: 11.7)
        check(core.reason == "user-stop-speaking", "A polite prefix without negation or mention still permits the command")
        core = announcing(); core.observe(recognition("Shut up", [11, 11.2], stable: 0, batch: batch), now: 11.4)
        core.observe(recognition("Shut up is the phrase", [11, 11.2, 11.35, 11.55, 11.75], batch: batch), now: 12)
        check(core.reason == "user-stop-speaking", "Continuing speech does not block an unchanged natively confirmed literal command")
        core = announcing(); core.observe(recognition("Shut up", [11, 11.2], stable: 0, batch: batch), now: 11.4)
        core.observe(recognition("Shut up. Later room words", [11, 11.2, 11.6, 11.8, 12], batch: batch), now: 12.3)
        check(core.reason == "user-stop-speaking", "A confirmed canonical control survives later separate-sentence room speech")

        let aliases = NotificationReplyCore.Commands(stopSpeakingSpellings: ["Stop reading", "Enough for now"])
        for (text, times) in [("Stop reading", [11.0, 11.2]), ("Enough for now", [11, 11.2, 11.4]), ("Shut up", [11, 11.2])] {
            core = announcing(commands: aliases); core.observe(recognition(text, times), now: 12)
            check(core.reason == "user-stop-speaking", "Exact frozen configured form is honored: \(text)")
        }
        for forms in [NotificationReplyCore.Commands(stopSpeakingSpellings: []), NotificationReplyCore.Commands(stopSpeakingSpellings: ["Stop reading"], alternateSpellings: false)] {
            core = announcing(commands: forms); core.observe(recognition("Stop reading", [11, 11.2]), now: 11.5)
            assertNoStop(core, "Empty or globally disabled aliases are not reinserted")
        }
        core = announcing(commands: aliases)
        core.observe(recognition("Stop reading", [11, 11.2], stable: 0, batch: batch), now: 11.4)
        core.observe(recognition("Stop reading tomorrow", [11, 11.2, 11.4], batch: batch), now: 11.7)
        check(core.reason == "user-stop-speaking", "A configured complete alias is literal even with continuing speech")

        core = announcing(); core.observe(recognition("Shut up", [11, 11.2], stable: 0, batch: batch), now: 11.4)
        core.audioEnded(at: 11.45, completed: true, now: 11.45)
        check(core.phase == .waiting && core.finalizeThrough != nil, "Actual exit preserves only a pending control’s native final for ordinary dismissal")
        core.observe(recognition("Shut up", [11, 11.2], batch: batch), now: 11.6)
        check(core.phase == .cancelled && core.reason == "user-dismissed", "A pending control confirmed after exit dismisses without manufacturing a playback stop")
        core = announcing(); core.cancel("recognition-audio-gap"); core.observe(command, now: 12)
        check(core.reason == "recognition-audio-gap", "A real capture-loss cancellation is retained")
        core = announcing(); core.observe(recognition("Go away", [11, 11.2]), now: 11.4)
        check(core.reason == "user-stop-speaking", "Go away is a portable default for the existing stop control")
        for forms in [NotificationReplyCore.Commands(stopSpeakingSpellings: []), .init(stopSpeakingSpellings: ["Quiet please"]), .init(alternateSpellings: false)] {
            core = announcing(commands: forms); core.observe(recognition("Go away", [11, 11.2]), now: 11.4)
            assertNoStop(core, "Explicit empty/custom overrides and disabled spellings preserve their choices")
        }
        core = announcing(); core.audioEnded(at: 10.5, completed: true, now: 10.5)
        check(core.beginTyping(now: 11), "The existing manual typed reply can start")
        check(core.updateTypedText("Typed text stays owned"), "The typed draft is accepted")
        core.observe(recognition("room speech", [11.2, 11.4]), now: 11.6)
        check(core.draftText == "Typed text stays owned", "The shared listener cannot dictate into a typed draft")
        core.observe(recognition("Go away", [12, 12.2]), now: 12.4)
        check(core.reason == "user-dismissed" && core.draftText.isEmpty && !core.canDispatch, "Dismissal also works for the already-visible typed box without submitting")
        core = NotificationReplyCore(at: 0, manualFinish: true, stopSpeaking: true, replyEnabled: false)
        core.audioStarted(at: 10); core.audioEnded(at: 10.5, completed: true, now: 10.5)
        core.observe(recognition("Reply yes End reply", [11, 11.2, 11.4, 11.6]), now: 11.8)
        check(core.phase == .waiting && !core.canBeginTyping && !core.canDispatch && core.acceptedControls.isEmpty, "A dismissal-only session cannot acquire reply/send authority")
        core.observe(recognition("Shut up", [12, 12.2]), now: 12.4)
        check(core.reason == "user-dismissed" && core.acceptedControls == [.stop], "Dismissal-only keeps the exact same control")
        for forms in [NotificationReplyCore.Commands(endReplySpellings: ["Go away"]),
                      .init(endReplySpellings: ["Shut up and send"]),
                      .init(stopSpeakingSpellings: ["End"]), .init(stopSpeakingSpellings: ["Reply"]),
                      .init(stopSpeakingSpellings: ["Cancel reply please"])] {
            check(forms.hasConflictingFinishes, "Shared-phase control collisions are explicit, including prefixes")
            core = NotificationReplyCore(at: 0, commands: forms, manualFinish: true, stopSpeaking: true)
            check(core.phase == .unavailable && core.reason == "command-spellings-conflict" && !core.canDispatch && core.acceptedControls.isEmpty,
                  "A saved send/discard collision can neither send nor dismiss")
        }
        typedDismissalContextChecks()
        typedUncertainDismissalChecks()
        print("Notification speech stop: \(checks) pure checks passed; no microphone, audio, app or delivery.")
    }

    // Typed text remains user-owned while the same listener checks dismissal.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    static func typedDismissalContextChecks() {
        for phrase in ["Shut up", "Go away"] {
            var core = typing()
            let typedRevision = core.textRevision
            for index in 0..<300 {
                let now = 12 + Double(index) * 3
                core.ownerSeen(at: now)
                core.observe(recognition("room speech", [now - 0.4, now - 0.2]), now: now)
            }
            check(core.phase == .composing && core.draftText == "Keep this typed draft", "Ordinary speech beyond 256 batches cannot erase a typed draft")
            check(core.textRevision == typedRevision, "Room speech cannot republish an unchanged typed editor")
            core.ownerSeen(at: 912)
            core.observe(recognition(phrase, [912.1, 912.3]), now: 912.5)
            check(core.reason == "user-dismissed" && core.draftText.isEmpty && !core.canDispatch, "A real dismissal still works after long typed ownership")
        }

        let ordinary = String(repeating: "room ", count: 7_000)
        var core = typing()
        let longPrefix = ordinary + "Go"
        let prefixTimes = (0..<7_001).map { 12 + Double($0) * 0.001 }
        core.ownerSeen(at: 20)
        core.observe(recognition(longPrefix, prefixTimes), now: 20)
        check(core.phase == .composing && core.draftText == "Keep this typed draft", "One ordinary recognition over 32 KiB cannot consume the typed-draft allowance")
        core.observe(recognition("away", [19.4]), now: 20.2)
        check(core.reason == "user-dismissed", "A dismissal prefix at the large-frame edge still joins the next batch")

        let batch = UUID(), text = ordinary + "Go away"
        let times = (0..<7_002).map { 12 + Double($0) * 0.001 }
        core = typing(); core.ownerSeen(at: 20)
        core.observe(recognition(text, times, stable: 7_000, batch: batch), now: 20)
        check(core.phase == .composing && core.finalizeThrough != nil, "A pending dismissal keeps native-final confirmation after old context is trimmed")
        core.observe(recognition(text, times, batch: batch), now: 20.2)
        check(core.reason == "user-dismissed", "The exact unchanged timed candidate confirms after trimming")

        core = typing(); core.ownerSeen(at: 20)
        core.observe(recognition(text, times, stable: 7_000, batch: batch), now: 20)
        core.observe(recognition(ordinary + "Go tomorrow", times, stable: 7_000, batch: batch), now: 20.2)
        check(core.phase == .composing && core.draftText == "Keep this typed draft", "A revised pending dismissal cannot discard the typed draft")
        core.observe(recognition(text, times, batch: batch), now: 20.3)
        check(core.phase == .composing, "A rejected old timed candidate cannot revive on a later callback")
        core.observe(recognition("Go away", [20.4, 20.6]), now: 20.8)
        check(core.reason == "user-dismissed", "A genuinely new timed dismissal remains available")

        core = typing(); core.ownerSeen(at: 20)
        core.observe(recognition(ordinary + "Go.", prefixTimes), now: 20)
        core.observe(recognition("away", [19.4]), now: 20.2)
        check(core.phase == .composing && core.draftText == "Keep this typed draft", "Trimming retains the real cross-batch sentence break")
        core.observe(recognition("Shut up", [20.4, 20.6]), now: 20.8)
        check(core.reason == "user-dismissed", "A later complete dismissal is unaffected by the earlier sentence")

        core = typing()
        check(!core.updateTypedText(String(repeating: "x", count: 32_769)) && core.draftText == "Keep this typed draft", "The separate typed size limit still rejects oversized edits without deleting the draft")
        core.tick(now: 21)
        check(core.reason == "owner-lost", "Actual owner expiry remains a cancellation")

        core = announcing(); core.audioEnded(at: 10.5, completed: true, now: 10.5)
        core.observe(recognition("Reply my draft", [11, 11.2, 11.4]), now: 11.6)
        for index in 0..<257 {
            let now = 12 + Double(index) * 0.2
            core.ownerSeen(at: now)
            core.observe(recognition("room speech", [now - 0.15, now - 0.03]), now: now)
        }
        check(core.reason == "reply-size-limit" && !core.canDispatch, "Spoken reply history retains its existing finite size limit")
    }

    // Refuse uncertain spoken dismissal without borrowing ownership of the
    // keyboard draft. Real app/owner cancellation remains separate.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    static func typedUncertainDismissalChecks() {
        let malformed = NotificationReplyCore.Recognition(batch: UUID(), text: "room speech",
            words: [.init(text: "room", start: 12, end: 12.1)], stableWords: 1)
        var core = typing()
        let typedRevision = core.textRevision
        core.observe(malformed, now: 12.5)
        check(core.phase == .composing && core.draftText == "Keep this typed draft", "Malformed microphone metadata cannot erase a keyboard draft")
        check(core.finalizeThrough == nil && core.textRevision == typedRevision && !core.canDispatch, "Uncertain dismissal grants no action or editor revision")
        core.observe(recognition("Shut up", [12, 12.2]), now: 12.7)
        check(core.phase == .composing, "A pre-refusal timed command cannot revive unknown context")
        core.observe(recognition("Shut up", [13, 13.2]), now: 13.4)
        check(core.reason == "user-dismissed", "Fresh confirmed dismissal still works after malformed metadata")

        let pending = UUID()
        core = typing()
        core.observe(recognition("Go away", [12, 12.2], stable: 0, batch: pending), now: 12.4)
        core.observe(malformed, now: 12.6)
        core.observe(recognition("Go away", [12, 12.2], batch: pending), now: 12.8)
        check(core.phase == .composing && core.finalizeThrough == nil && core.draftText == "Keep this typed draft", "A pending control retired on uncertainty cannot later discard the draft")
        core.observe(recognition("Go away", [13, 13.2]), now: 13.4)
        check(core.reason == "user-dismissed", "New words can confirm a genuinely later dismissal")

        let batch = UUID()
        core = typing()
        core.observe(recognition("room speech", [12, 12.2], batch: batch), now: 12.4)
        core.observe(recognition("other speech", [12, 12.2], batch: batch), now: 12.6)
        check(core.phase == .composing && core.draftText == "Keep this typed draft", "Changed stable room words retire only spoken control proof")
        core.observe(recognition("Go away", [13, 13.2]), now: 13.4)
        check(core.reason == "user-dismissed", "Native-proof refusal cannot disable later valid dismissal")

        core = typing()
        core.observe(.init(batch: UUID(), text: "room", words: [.init(text: "room", start: .nan, end: 12.1)], stableWords: 1), now: 12.5)
        check(core.phase == .composing && core.draftText == "Keep this typed draft", "Nonfinite native timing is refused without modifying typed ownership")
        core = typing(); core.observe(malformed, now: 21)
        check(core.reason == "owner-lost" && core.draftText.isEmpty, "Refusing a microphone result cannot bypass a genuinely expired owner")
        for reason in ["voiceActive", "originStale", "desktopUnavailable"] {
            core = typing(); core.cancel(reason); core.observe(malformed, now: 12.5)
            check(core.phase == .cancelled && core.reason == reason && core.draftText.isEmpty && !core.canDispatch, "Uncertainty cannot revive a real app cancellation: \(reason)")
        }

        core = announcing(); core.observe(malformed, now: 12.5)
        check(core.reason == "recognition-timing-unavailable", "The original non-typed malformed-recognition cancellation remains")
        core = announcing()
        core.observe(recognition("room speech", [12, 12.2], batch: batch), now: 12.4)
        core.observe(recognition("other speech", [12, 12.2], batch: batch), now: 12.6)
        check(core.reason == "finalized-recognition-changed", "The original non-typed stable-word guard remains")
    }
    static func navigationChecks() {
        for phrase in ["Show notification chat", "Show the notification chat", "Go to notification chat", "Go to the notification chat"] {
            var core = announcing()
            var approved = false, attempts = 0
            core.approveSpokenControl = { candidate in
                if candidate.control == .openChat { attempts += 1; return approved ? .allow : .pending }
                return .allow
            }
            let words = phrase.split(separator: " ")
            let update = recognition(phrase, words.indices.map { 11 + Double($0) * 0.15 })
            core.observe(update, now: 12)
            check(core.openChatRequests == 0 && core.phase == .announcing, "Pending verdict has no navigation effect")
            approved = true; core.tick(now: 12.1)
            check(core.openChatRequests == 1 && !core.canDispatch && core.phase == .announcing, "Approved navigation preserves the speaking owner")
            check(core.openChatDeadlines.first == update.words.last!.end + 5, "More time to reply does not extend a stale chat action")
            core.tick(now: 12.2)
            check(core.openChatRequests == 1 && attempts >= 2, "The same occurrence is not replayed after verification")
            core = typing(); core.observe(update, now: 12)
            check(core.openChatRequests == 1 && core.draftText == "Keep this typed draft" && core.phase == .composing, "Navigation leaves typed Reply open and unchanged")
        }
        let primary = NotificationReplyCore.Commands.openChatPhrase
        let spellings = ["Show the notification chat", "Go to notification chat", "Go to the notification chat", "Open chat"]
        let modes: [(NotificationReplyCore.Commands, [String])] = [
            (.init(), [primary] + spellings),
            (.init(alternateSpellings: false), [primary]),
            (.init(openChatSpellings: []), [primary]),
            (.init(openChatSpellings: ["Visit notice chat"]), [primary, "Visit notice chat"])
        ]
        for (commands, accepted) in modes {
            for phrase in [primary, "Visit notice chat"] + spellings {
                var core = announcing(commands: commands)
                let times = phrase.split(separator: " ").indices.map { 11 + Double($0) * 0.15 }
                core.observe(recognition(phrase, times), now: 12)
                check(core.openChatRequests == (accepted.contains(phrase) ? 1 : 0) && !core.canDispatch,
                      "Notification spelling honors the saved or exact-only choice: " + phrase)
            }
        }
        var core = announcing(); core.audioEnded(at: 10.5, completed: true, now: 10.5)
        core.observe(recognition("Reply Hello, WORLD! Show notification chat", [11,11.1,11.2,11.3,11.4,11.5]), now: 11.8)
        check(core.phase == .composing && core.openChatRequests == 1 && core.draftText == "Hello, WORLD!", "Spoken navigation removes only its own words, preserving draft case and punctuation")
        core = typing()
        core.observe(.init(batch: UUID(), text: "bad", words: [], stableWords: 0), now: 12)
        core.observe(recognition("Show notification chat", [11,11.2,11.4]), now: 12.5)
        check(core.openChatRequests == 0 && core.phase == .composing, "Uncertain typed context cannot revive an older navigation")
    }

}
