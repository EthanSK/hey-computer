// The recognizer's editable hypothesis and displayed transcript restart together.
// Ethan's command can continue across those new lines. Keep a separate bounded
// command view on the capture clock, shared by every existing command owner.
import Foundation

struct CommandRecognitionContext {
    typealias Span = (word: String, start: Double, end: Double)
    struct Form {
        let words: [String]
        let takesArgument: Bool
        var preservesDevicePause = false
        var acceptsCommandWordsAsArgument = false
        var matchSpan: Int?
        // R9 (Astra finding 1): the owner's own argument grammar, when it has one. Given the words
        // after the complete trigger, true while they can still be (the start of) this command's
        // argument running to the end of the tail. A value prefix followed by words that can never
        // be its value (“Set volume nonsense. Show chat …”) is not an unfinished owner. Nil: any
        // words can be the argument (a title or app name). — Claude Opus 5.5
        var argument: ((ArraySlice<String>) -> Bool)?
        var slot: PhraseSlot? = nil
        var owner: String? = nil
        func relation(_ tokens: ArraySlice<String>) -> PhraseMatcher.LiteralPrefix {
            PhraseMatcher.literalPrefix(tokens, compact: words.joined(), maximumSpan: span)
        }
        private var span: Int {
            matchSpan ?? PhraseMatcher.maximumMatchSpan(expected: words, similar: false, ending: false, dictionaries: .init())
        }
        // Words consumed by the complete trigger, as literalPrefix counts them.
        func completeLength(_ tokens: ArraySlice<String>) -> Int? {
            let compact = words.joined()
            guard !compact.isEmpty else { return nil }
            var candidate = "", count = 0
            for word in tokens.prefix(span) {
                candidate += word; count += 1
                if candidate == compact { return count }
            }
            return nil
        }
        // Still an unfinished owner of this tail: a partial trigger, or a complete trigger whose
        // remaining words can still be its argument.
        func fits(_ tokens: ArraySlice<String>, checkingArgument: Bool) -> Bool {
            switch relation(tokens) {
            case .partial: return true
            case .different: return false
            case .complete:
                guard takesArgument else { return false }
                guard checkingArgument, let argument, let length = completeLength(tokens) else { return true }
                return argument(tokens.dropFirst(length))
            }
        }
    }
    private(set) var text = ""
    private(set) var spans: [Span] = []
    // The verifier needs the provider's original clock values, before matcher quiet credits or
    // host rebasing. Keep provenance with this same bounded context across lossless rollovers.
    // Arrival-only tracker estimates are never promoted to native audio timestamps. — GPT-6.1 Sol
    private(set) var nativeWordTimings: [(span: Span, clock: UUID)?] = []
    private var frozenWordTimings: [(span: Span, clock: UUID)?] = []
    private var nativeClock = UUID()
    private(set) var prefixCount = 0
    private(set) var needsFreshWords = false
    private var frozenText = ""
    private var frozenSpans: [Span] = []
    private var frozenHostEnds: [Double?] = []
    private var hostWordEnds: [Double?] = []
    private(set) var nativePointWords: Set<Int> = []
    private var frozenPointWords: Set<Int> = []
    private static func measured(_ span: Span, nativePoint: Bool) -> Bool {
        span.start.isFinite && span.end.isFinite && span.start >= 0
            && (span.end > span.start || nativePoint && span.end == span.start)
    }
    private func hasMeasuredTiming(_ index: Int) -> Bool {
        spans.indices.contains(index) && Self.measured(spans[index], nativePoint: nativePointWords.contains(index))
    }
    private var anchor: Double?
    // “Mute Chat” uses measured capture time to bind both shortcuts to a
    // call. The input clock counts samples, so after capture stalls it can
    // fall behind uptime even when no queued buffer was dropped. Keep the
    // original mapping for old words, including later decoder revisions.
    private var captureBreaks: [(after: Double, origin: Double)] = []
    private var lastFrame: (input: Double, host: Double)?
    private var credit = 0.0
    private var previousCredit = 0.0
    private var eligibleStart = 0
    private var previousLastHost: Double?
    // Only an unbroken capture can prove a start on the far side of a rotation. Found and fixed by GPT-6.3 Astra. — GPT-6.3 Astra
    private var rolloverPredecessor: (end: Double, quiet: Double)?
    private var boundaryQuiet = 0.0
    private var eligibleForms: [Form]?
    private var restartForms: [Form] = []
    private struct Claim {
        let words: Range<Int>
        let audio: ClosedRange<Double>?
        let action: String?
        var rejectionKey: String? = nil
        var rejectedWords: [String]? = nil
    }
    private var claims: [Claim] = []
    // Refusal evidence only: an unreliable registered media head cannot turn its
    // adjacent tail into a different volume target. These words are never joined
    // into text or promoted into measured clocks. — GPT-6.1 Sol
    private struct PartialOwner {
        let form: Form
        let words: [String]
        let range: Range<Int>
        let firstObservedAt: Double
        let audio: ClosedRange<Double>?
    }
    private struct ContestedOwner {
        let partial: PartialOwner
        let quiet: Double
        var active = false
        var group: UUID?
        var wordStart = 0
        var triggerEnd: Int?
        var firstFragmentAt: Double?
        var permitsUntimedInGroup = true
        var audio: ClosedRange<Double>?
    }
    private var observedPartialOwners: [PartialOwner] = []
    private var contestedOwners: [ContestedOwner] = []
    private var enabledVolumeOwners = Set<String>()
    private var retainedClaimLimit = 64
#if DEBUG
    var contestedVolumeOwnerCount: Int { contestedOwners.filter(\.active).count }
    var measuredContestedVolumeOwnerCount: Int { contestedOwners.filter { $0.audio != nil }.count }
#endif

    private static func wordLimit(_ forms: [Form]) -> Int {
        max(64, (forms.map { $0.words.count }.max() ?? 0) + ShowChatPhrase.maximumTitleWords + 4)
    }
    // Called before the listener's ordinary boundary/reset. The caller restores only
    // this empty context if the same physical capture could not retain its words.
    func discardedBoundaryContext(forms: [Form], continuous: Bool, quiet: Double?, protectedTitle: Range<Int>? = nil, pendingAppName: Range<Int>? = nil) -> Self {
        var empty = Self()
        empty.retainedClaimLimit = Self.wordLimit(forms)
        empty.enabledVolumeOwners = enabledVolumeOwners
        let dataOwner = protectedTitle != nil || pendingAppName != nil
        empty.contestedOwners = dataOwner ? [] : contestedOwners
        let pending = observedPartialOwners.filter { candidate in
            !claimed(candidate.range)
                && !(protectedTitle.map { candidate.range.upperBound > $0.lowerBound } ?? false)
                && !(pendingAppName.map { candidate.range.overlaps($0) } ?? false)
        }
        if !pending.isEmpty {
            empty.contestedOwners = pending.map { .init(partial: $0, quiet: max(0, quiet ?? 0)) }
        }
        // After a quiet rotation, Nemotron can re-prime on the next onset
        // before it has emitted a single new word. Transfer only the measured
        // gap, and only through that same uninterrupted stretch of quiet. Found and fixed by GPT-6.3 Astra. — GPT-6.3 Astra
        if needsFreshWords, quietCompleted, !resumedBeforeWords, let quiet, quiet >= SpeechOnset.pauseSeconds,
           let prior = rolloverPredecessor {
            empty.rolloverPredecessor = (prior.end, quiet)
        }
        if continuous {
            empty.claims = Array(claims.filter { $0.audio != nil }.suffix(empty.retainedClaimLimit))
                .map { .init(words: 0..<0, audio: $0.audio, action: $0.action, rejectionKey: $0.rejectionKey, rejectedWords: $0.rejectedWords) }
        }
        return empty
    }
    mutating func retainBoundaryRefusals(from context: Self) {
        // This is an actual listener boundary, even when its measured prefix stays.
        // Reassess the first new group's audio/original arrival bound once. An internal
        // failed-join reset below must not impersonate this boundary. — GPT-6.1 Sol
        contestedOwners = context.contestedOwners.map { original in
            var candidate = original
            if candidate.active { candidate.group = nil }
            return candidate
        }
        retainedClaimLimit = context.retainedClaimLimit
    }
    private mutating func observePartialOwners(forms: [Form], capturedAt: Double?) {
        enabledVolumeOwners = Set(forms.filter { $0.slot == .outputVolumePhrase }.compactMap(\.owner))
        contestedOwners.removeAll { candidate in
            !forms.contains { $0.slot == candidate.partial.form.slot && $0.owner == candidate.partial.form.owner && $0.words == candidate.partial.form.words }
        }
        guard let capturedAt, capturedAt.isFinite else { observedPartialOwners = []; return }
        let words = PhraseMatcher.words(text), previous = observedPartialOwners
        observedPartialOwners = forms.compactMap { form in
            guard let slot = form.slot, [.spotifyVolumePhrase, .youtubeVolumePhrase].contains(slot), form.owner != nil,
                  !form.words.isEmpty, !words.isEmpty else { return nil }
            let first = max(0, words.count - (form.matchSpan ?? form.words.count))
            guard let start = (first..<words.count).first(where: { form.relation(words[$0...]) == .partial }) else { return nil }
            let range = start..<words.count, tail = Array(words[range])
            let measured = range.upperBound <= spans.count && spans[range].map(\.word) == tail ? audioRange(range) : nil
            let old = previous.first { item in
                guard item.form.slot == form.slot, item.form.words == form.words, item.range.lowerBound == start,
                      tail.starts(with: item.words) || item.words.starts(with: tail) else { return false }
                if let a = item.audio, let b = measured { return SpeechOccurrenceTimings.overlaps(a, b) }
                return true
            }
            return PartialOwner(form: form, words: tail, range: range,
                                firstObservedAt: old?.firstObservedAt ?? capturedAt, audio: measured)
        }
    }
    private mutating func observeContestedFragment(_ words: [String], capturedAt: Double?) {
        guard !words.isEmpty else { return }
        let firstAudio = prefixCount < spans.count ? audioRange(prefixCount..<(prefixCount + 1)) : nil
        contestedOwners = contestedOwners.compactMap { original in
            var candidate = original
            guard let owner = candidate.partial.form.owner, !enabledVolumeOwners.contains(owner) else { return nil }
            if candidate.active {
                if candidate.group != customGroup {
                    // Measured identity survives a cropped republication. Without it,
                    // only another related fragment inside the original gap is contested.
                    candidate.permitsUntimedInGroup = capturedAt.flatMap { at in candidate.firstFragmentAt.map { first in
                        at - first >= -0.05 && CommandPhraseTiming.acceptsContinuationGap(at - first, quiet: candidate.quiet)
                    } } == true && candidate.partial.form.relation((candidate.partial.words + words)[...]) != .different
                    if candidate.audio == nil && !candidate.permitsUntimedInGroup { return nil }
                    candidate.group = customGroup; candidate.wordStart = prefixCount
                }
                if let end = candidate.partial.form.completeLength((candidate.partial.words + words)[...]) {
                    candidate.triggerEnd = prefixCount + end - candidate.partial.words.count
                }
                return candidate
            }
            guard candidate.partial.form.relation((candidate.partial.words + words)[...]) != .different,
                  let capturedAt, capturedAt.isFinite else { return nil }
            let gap: Double
            if let old = candidate.partial.audio, let fresh = firstAudio { gap = fresh.lowerBound - old.upperBound }
            else { gap = capturedAt - candidate.partial.firstObservedAt }
            guard gap >= -0.05, CommandPhraseTiming.acceptsContinuationGap(gap, quiet: candidate.quiet) else { return nil }
            candidate.active = true; candidate.group = customGroup; candidate.wordStart = prefixCount
            candidate.firstFragmentAt = capturedAt
            if let end = candidate.partial.form.completeLength((candidate.partial.words + words)[...]) {
                candidate.triggerEnd = prefixCount + end - candidate.partial.words.count
            }
            return candidate
        }
    }
    // The ordinary typed parser supplies the actual Output span. The shared resolver
    // reports conflict before admission, receipt, cue or effect; no fabricated match.
    mutating func contestedVolumeArguments(_ arguments: [DirectCommandSequence.Argument]) -> [DirectCommandSequence.Argument] {
        arguments.filter { argument in
            guard enabledVolumeOwners.contains(argument.owner) else { return false }
            for index in contestedOwners.indices {
                var candidate = contestedOwners[index]
                guard candidate.active, candidate.partial.form.owner != argument.owner else { continue }
                if let old = candidate.audio, let fresh = audioRange(argument.trigger) {
                    if SpeechOccurrenceTimings.overlaps(old, fresh) { return true }
                    continue
                }
                if candidate.group == customGroup, candidate.permitsUntimedInGroup, argument.trigger.upperBound == candidate.triggerEnd,
                   argument.trigger.lowerBound >= candidate.wordStart {
                    if candidate.audio == nil { candidate.audio = audioRange(argument.trigger) }
                    contestedOwners[index] = candidate
                    return true
                }
            }
            return false
        }
    }
    private var pendingQuiet = 0.0
    private(set) var canCompleteFrozen = false
    private(set) var quietCompleted = false
    mutating func observePendingAudio(level: Double, seconds: Double, capturedAt: Double?) {
        guard needsFreshWords, let capturedAt, capturedAt.isFinite, let last = previousLastHost,
              capturedAt >= last, anchor != nil else { canCompleteFrozen = false; quietCompleted = false; return }
        if level < 0.02 {
            pendingQuiet += max(0, seconds)
        } else {
            pendingQuiet = 0
            resumedBeforeWords = true
        }
        canCompleteFrozen = level < 0.02 && !resumedBeforeWords
        quietCompleted = canCompleteFrozen && pendingQuiet + 1e-9 >= SpeechOnset.pauseSeconds
            && capturedAt - last + 1e-9 >= SpeechOnset.pauseSeconds
    }
    mutating func permitSettlement(before first: Span, capturedAt: Double?, inputTime: Double?, minimumGap: Double, nativePoints: Bool = false) -> Bool {
        guard needsFreshWords, Self.measured(first, nativePoint: nativePoints), let capturedAt, let inputTime, let last = previousLastHost,
              capturedAt - inputTime + first.start - last >= minimumGap else { return false }
        canCompleteFrozen = true
        return true
    }
    var occurrenceTimings: SpeechOccurrenceTimings {
        // Only matching clocks remove measured quiet. Use the physical clock
        // for the receipt owner's identity and the scheduler's count attachment.
        let hasOnlyDecoderClock = anchor == nil && !hasPrefix
        let physical = spans.indices.map { index -> Span in
            let span = spans[index]
            if let end = hostWordEnds[index] {
                return (span.word, end - (span.end - span.start), end)
            }
            // Recording fixtures can legitimately supply model-relative times
            // without a capture anchor. A malformed rebased duration cannot.
            if hasOnlyDecoderClock && Self.measured(span, nativePoint: nativePointWords.contains(index)) { return span }
            return (span.word, span.end, span.end)
        }
        return .init(spans: physical, nativePoints: nativePointWords)
    }
    func claimedByBuiltIn(in range: Range<Int>) -> Bool {
        claimed(range, builtInsOnly: true)
    }
    // R11 CUST-N1 (Astra r10p1): one recorded saved-phrase occurrence can arrive again through a
    // revised final, a timed group, a quiet fallback or a re-prime. Its earlier custom claim
    // (overlapping measured audio when both sides have it, otherwise the claimed words, exactly as
    // claimed() judges) admits it once. A truly later occurrence has its own words. — Claude Opus 5.5
    func claimedByCustom(in range: Range<Int>) -> Bool {
        let audio = audioRange(range)
        return claims.contains { claim in
            guard claim.action == "customScript" else { return false }
            if let old = claim.audio, let audio { return SpeechOccurrenceTimings.overlaps(old, audio) }
            return claim.words.overlaps(range)
        }
    }
    // R11 CUST-N1: the complete saved phrases inside one delivered custom utterance (a native
    // genuine final, a quiet completion or any whole completion), each with its exact context word
    // range, for the one existing admission and scheduler path. An utterance that is itself one
    // exact saved phrase is returned unchanged, so its existing join, finality and distorted-clock
    // rules stay as they were. A shorter phrase inside it needs the delivered words to be these
    // context words and the shared articulation rule on the shared matcher clock
    // (PhraseMatcher.closeInTime over `spans`, as every built-in owner uses); without that
    // alignment only the exact whole utterance can count. — Claude Opus 5.5
    func customOccurrences(in utterance: CustomCommandUtterance, registry: CustomScriptPhrases) -> [CustomCommandUtterance] {
        if registry.command(for: utterance.text) != nil { return [utterance] }
        let words = PhraseMatcher.words(utterance.text), range = utterance.wordRange
        guard !words.isEmpty, words.count == range.count, range.lowerBound >= 0, range.upperBound <= spans.count,
              spans[range].map(\.word) == words else { return [] }
        let tokens = spans.map(\.word), offset = range.lowerBound
        // R12 CUST-R12: no group-gap cut or adjacent collapse; two complete occurrences are two.
        return registry.occurrences(in: words,
            fits: { PhraseMatcher.closeInTime(start: offset + $0.lowerBound, end: offset + $0.upperBound, tokens: tokens, timings: spans) }
        ).map { CustomCommandUtterance(words[$0.range].joined(separator: " "),
                                       wordRange: (offset + $0.range.lowerBound)..<(offset + $0.range.upperBound)) }
    }
    func claimedByApp(in range: Range<Int>) -> Bool {
        let audio = audioRange(range)
        return claims.contains { claim in
            guard claim.action == "app" else { return false }
            switch (claim.audio, audio) {
            case let (old?, current?): return SpeechOccurrenceTimings.overlaps(old, current)
            case (nil, nil): return claim.words.overlaps(range)
            default: return false
            }
        }
    }
    // R9 (Astra finding 2 and the typed-value review): once words have been claimed by one owner,
    // a later revision of the same speech is never authority for a different owner's effect.
    // Value → fixed, fixed → value and fixed → fixed use the same occurrence evidence. A claim
    // is made at reservation, before
    // availability, deadline, journal and execution, so it is evidence of admission, not of a
    // completed write. Occurrence evidence is the same as claimed(): overlapping measured audio
    // when both sides have it, otherwise the claimed words (synthetic points are never promoted
    // to timing). The same owner keeps its own revision path; truly later words stay eligible.
    // Open-argument owners (custom scripts, apps, Show Chat titles) and the End/wake lifecycle
    // owners, which keep their own priority, are not judged here. F2 extends that established
    // claim to a shorter fixed command already committed before a longer different owner arrives;
    // holding a viable longer prefix cannot undo an earlier genuine completion.
    // Found by Claude Fable 5.2. Fixed by GPT-6.1 Sol. — Claude Opus 5.5; GPT-6.1 Sol
    static let unguardedActions: Set<String> = ["customScript", "app", "showChatPhrase", "sleepPhrase", "wakePhrase"]
    func claimedAcrossCommandOwner(_ range: Range<Int>, action: String) -> Bool {
        guard !Self.unguardedActions.contains(action) else { return false }
        let audio = audioRange(range)
        return claims.contains { claim in
            guard let owner = claim.action, owner != action, !Self.unguardedActions.contains(owner) else { return false }
            if let old = claim.audio, let audio { return SpeechOccurrenceTimings.overlaps(old, audio) }
            return claim.words.overlaps(range)
        }
    }
    mutating func claim(_ range: Range<Int>, action: String? = nil) {
        let timing = audioRange(range)
        claims.append(.init(words: range, audio: timing, action: action))
        // A proven completion resolves its own earlier uncertain head. It cannot
        // veto a genuinely new Output request after that completed media command.
        if let action { contestedOwners.removeAll { $0.partial.form.slot?.rawValue == action } }
    }
    // Reuse the physical occurrence claims for an intentional rejection. A revised
    // prefix must not turn the same recording into permission; another command or
    // a genuinely later recording remains independent. — GPT-6.1 Sol
    func rejected(_ range: Range<Int>, key: String) -> Bool {
        let audio = audioRange(range)
        let words = PhraseMatcher.words(text)
        return claims.contains { claim in
            guard claim.rejectionKey == key else { return false }
            if let old = claim.audio, let audio { return SpeechOccurrenceTimings.overlaps(old, audio) }
            if claim.words.overlaps(range) { return true }
            // Without a measured clock, a cropped old prefix cannot establish a
            // different recording. An appended second occurrence still keeps the
            // original rejected words at their old position and stays independent.
            guard let literal = claim.rejectedWords, range.lowerBound >= 0, range.upperBound <= words.count,
                  Array(words[range]) == literal else { return false }
            return claim.words.upperBound > words.count || claim.words.lowerBound < 0 || Array(words[claim.words]) != literal
        }
    }
    @discardableResult mutating func reject(_ range: Range<Int>, key: String) -> Bool {
        guard !rejected(range, key: key) else { return false }
        let words = PhraseMatcher.words(text)
        guard range.lowerBound >= 0, !range.isEmpty, range.upperBound <= words.count else { return false }
        claims.append(.init(words: range, audio: audioRange(range), action: nil, rejectionKey: key, rejectedWords: Array(words[range])))
        if claims.filter({ $0.rejectionKey != nil }).count > retainedClaimLimit,
           let first = claims.firstIndex(where: { $0.rejectionKey != nil }) { claims.remove(at: first) }
        return true
    }
    private func audioRange(_ range: Range<Int>) -> ClosedRange<Double>? {
        guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= spans.count,
              range.allSatisfy(hasMeasuredTiming), let firstEnd = hostWordEnds[range.lowerBound],
              let end = hostWordEnds[range.upperBound - 1] else { return nil }
        let first = spans[range.lowerBound]
        // Matcher clocks may subtract verified quiet. Receipts and claims use
        // the original capture clock, where two separate recordings stay separate.
        let start = firstEnd - (first.end - first.start)
        return start <= end ? start...end : nil
    }
    private func claimed(_ range: Range<Int>, builtInsOnly: Bool = false) -> Bool {
        let audio = audioRange(range)
        return claims.contains { claim in
            guard claim.rejectionKey == nil else { return false }
            if builtInsOnly && claim.action == "customScript" { return false }
            if let old = claim.audio, let audio { return SpeechOccurrenceTimings.overlaps(old, audio) }
            return claim.words.overlaps(range)
        }
    }
    private(set) var finalized = false
    private var genuineUtteranceStart: Int? = 0
    private var genuineStartAudio: ClosedRange<Double>?
    private var completedSentenceBeginnings: [ClosedRange<Double>] = []
    // A renumbered ASR prefix is not a new beginning. Keep the first measured physical
    // word through revisions and require the current first word to overlap it. — GPT-6.1 Sol
    var sentenceBeginning: Int? {
        guard let start = genuineUtteranceStart, let original = genuineStartAudio,
              occurrenceTimings.hasMeasuredWords(in: start..<(start + 1)),
              let current = occurrenceTimings.audioRange(in: start..<(start + 1)),
              SpeechOccurrenceTimings.overlaps(original, current) else { return nil }
        return start
    }
    var sentenceBeginnings: Set<Int> {
        let clock = occurrenceTimings
        let starts = completedSentenceBeginnings + (genuineStartAudio.map { [$0] } ?? [])
        return Set(spans.indices.filter { index in
            guard clock.hasMeasuredWords(in: index..<(index + 1)),
                  let audio = clock.audioRange(in: index..<(index + 1)) else { return false }
            return starts.contains { $0.lowerBound == audio.lowerBound && SpeechOccurrenceTimings.overlaps($0, audio) }
        })
    }
    private mutating func rememberSentenceBeginning(_ audio: ClosedRange<Double>) {
        guard !completedSentenceBeginnings.contains(audio) else { return }
        completedSentenceBeginnings.append(audio)
        if completedSentenceBeginnings.count > 64 { completedSentenceBeginnings.removeFirst() }
    }
    private var previousFinalTrivia = ""
    var beginsUtteranceAtEndpoint: Bool { genuineUtteranceStart == spans.count }

    private var stableNativeWords: Range<Int>?
    private var frozenNativeWords: Range<Int>?
    private var resumedBeforeWords = false
    mutating func observeStableNativeWords(_ source: String?, count: Int?, timings: [Span]?) {
        guard let source else { return }
        let words = PhraseMatcher.words(source)
        guard !words.isEmpty, count == words.count, timings?.map(\.word) == words,
              Array(spans.dropFirst(prefixCount)).map(\.word) == words else {
            stableNativeWords = frozenNativeWords
            return
        }
        let start = frozenNativeWords?.upperBound == prefixCount ? frozenNativeWords?.lowerBound : nil
        stableNativeWords = (start ?? prefixCount)..<spans.count
    }
    var hasNativeQuietCompletion: Bool {
        guard needsFreshWords, quietCompleted, !resumedBeforeWords, let start = genuineUtteranceStart,
              let stableNativeWords else { return false }
        return stableNativeWords.lowerBound <= start && stableNativeWords.upperBound == spans.count
    }
    func pendingNativeCustom() -> CustomCommandUtterance? {
        guard hasNativeQuietCompletion, let start = genuineUtteranceStart,
              start < spans.count, permitsNewOccurrence(in: start..<spans.count),
              let entire = Self.afterGenuineFinal(text, at: start, previousTrivia: previousFinalTrivia) else { return nil }
        return .init(entire, wordRange: start..<spans.count)
    }
    mutating func genuineFinals(_ native: [CustomCommandUtterance]) -> [CustomCommandUtterance] {
        var finals: [CustomCommandUtterance] = []
        guard !needsFreshWords else { return finals }
        for segment in native {
            let logicalText = Self.softLines(segment.text)
            let start = prefixCount + segment.wordRange.lowerBound, end = prefixCount + segment.wordRange.upperBound
            guard start >= prefixCount, end <= spans.count, start < end, spans[start..<end].map(\.word) == PhraseMatcher.words(logicalText) else {
                genuineUtteranceStart = nil
                continue
            }
            let knownStart = segment.wordRange.lowerBound > 0 ? start : genuineUtteranceStart
            if let knownStart, knownStart < end {
                if let audio = occurrenceTimings.audioRange(in: knownStart..<(knownStart + 1)),
                   segment.wordRange.lowerBound > 0 || genuineStartAudio.map({ SpeechOccurrenceTimings.overlaps($0, audio) }) == true {
                    rememberSentenceBeginning(audio)
                }
                let finalText: String?
                if knownStart < prefixCount {
                    finalText = Self.afterGenuineFinal(frozenText, at: knownStart, previousTrivia: previousFinalTrivia)
                        .map { $0 + " " + logicalText }
                } else {
                    finalText = Self.afterGenuineFinal(logicalText, at: max(0, knownStart - start), previousTrivia: previousFinalTrivia)
                }
                if let finalText { finals.append(.init(finalText, wordRange: knownStart..<end)) }
            }
            genuineUtteranceStart = end
            genuineStartAudio = nil
            previousFinalTrivia = Self.trailingTrivia(logicalText)
        }
        return finals
    }

    private var junctionCredit = 0.0
    private var independentFixedForms: [Form] = []
    var sequence: DirectCommandSequence?
    private(set) var customGroup = UUID()

    var hasPrefix: Bool { prefixCount > 0 }
    mutating func anchorClock(capturedAt: Double?, inputTime: Double?) {
        guard anchor == nil, let capturedAt, let inputTime, capturedAt.isFinite, inputTime.isFinite else { return }
        anchor = capturedAt - inputTime
    }
    mutating func observeCapture(capturedAt: Double?, inputTime: Double?, seconds: Double) {
        anchorClock(capturedAt: capturedAt, inputTime: inputTime)
        guard let host = capturedAt, let input = inputTime, let anchor,
              host.isFinite, input.isFinite, seconds.isFinite, seconds > 0 else {
            lastFrame = nil
            return
        }
        defer { lastFrame = (input, host) }
        guard let prior = lastFrame, host > prior.host, input > prior.input,
              abs(input - prior.input - seconds) < 0.002 else { return }
        // Only a discontinuity between actual audio buffers can start a
        // segment. Never use text arrival or a late polling callback. Leave
        // the straddling buffer on the older, conservative clock. Ignore
        // ordinary callback jitter and bound storage per decoder generation.
        let origin = host - input
        let previous = captureBreaks.last?.origin ?? anchor
        guard abs(origin - previous) > 0.25, (captureBreaks.count < 32),
              input > (captureBreaks.last?.after ?? 0) else { return }
        captureBreaks.append((input, origin))
    }
    func hostEnd(of range: Range<Int>) -> Double? {
        guard audioRange(range) != nil, hostWordEnds.indices.contains(range.upperBound - 1) else { return nil }
        return hostWordEnds[range.upperBound - 1]
    }
    func commandTime(_ decoderTime: Double) -> Double { decoderTime + (anchor ?? 0) - credit }

    mutating func endUtterance() { finalized = true }
    mutating func lostUtteranceStart() { genuineUtteranceStart = nil; genuineStartAudio = nil }

    private static let token = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}]+")
    // Preserve quotation marks that belong to the next utterance. Strip only
    // the trailing characters that the preceding native final actually reported.
    private static func afterGenuineFinal(_ text: String, at word: Int, previousTrivia: String) -> String? {
        guard word > 0 else { return text }
        let source = text as NSString
        let tokens = token.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard tokens.indices.contains(word - 1) else { return nil }
        let suffix = source.substring(from: NSMaxRange(tokens[word - 1].range))
        guard suffix.hasPrefix(previousTrivia) else { return nil }
        return String(suffix.dropFirst(previousTrivia.count))
    }
    private static func trailingTrivia(_ text: String) -> String {
        let source = text as NSString
        let words = token.matches(in: text, range: NSRange(location: 0, length: source.length))
        return words.last.map { source.substring(from: NSMaxRange($0.range)) } ?? ""
    }
    private static func suffix(_ text: String, startingAt index: Int) -> String {
        guard index > 0 else { return text }
        let source = text as NSString
        let ranges = token.matches(in: text, range: NSRange(location: 0, length: source.length))
        return ranges.indices.contains(index) ? source.substring(from: ranges[index].range.location) : ""
    }
    static func prefix(_ text: String, wordCount: Int) -> String {
        let source = text as NSString
        let ranges = token.matches(in: text, range: NSRange(location: 0, length: source.length))
        guard ranges.indices.contains(wordCount) else { return text }
        return source.substring(to: ranges[wordCount].range.location).trimmingCharacters(in: .whitespacesAndNewlines)
    }
    static func softLines(_ text: String) -> String {
        guard text.contains(where: \.isNewline) else { return text }
        return String(text.map { $0.isNewline ? Character(" ") : $0 })
    }
    func startupText(with raw: String) -> String {
        hasPrefix ? frozenText + " " + raw : raw
    }
    // OI-196: only a measured, unfinished command can supply the hidden lead for the next
    // transcript. Never colour fresh words from unrelated history or a pending, unaligned join.
    // Found and fixed by GPT-6.2 Astra. — GPT-6.2 Astra
    var transcriptCommandPrefix: String {
        guard hasPrefix, !needsFreshWords, eligibleForms != nil else { return "" }
        return Self.suffix(frozenText, startingAt: eligibleStart)
    }
    func currentRange(_ command: Range<Int>) -> Range<Int> {
        max(0, command.lowerBound - prefixCount)..<max(0, command.upperBound - prefixCount)
    }

    // Only the continuation decision uses configured forms. Actual values, names,
    // repeats and finality remain exclusively with their command detectors.
    // LITERAL POLICY: an unfinished configured form counts wherever it occurs in the
    // bounded tail. No written sentence start bounds the search and no direct-address
    // prefix test filters the installer handoff; protecting any eligible unfinished
    // form is the conservative choice. The timing and claim checks below and every
    // quiet/expiry guard in protectsHandoff are unchanged. — Claude Opus 5.5
    //
    // REGRESSION CTX-R9 (Astra finding 1): the search used to return the FIRST fitting start and
    // the boundary then filtered it away, so a stale malformed value prefix (“Set volume nonsense.
    // Show chat …”) displaced the real later title, device or unfinished owner and the whole
    // continuation was discarded. Candidates are now enumerated oldest first and the eligible
    // actual owner is selected during the search; an invalid earlier candidate is skipped and the
    // search continues. Claims, measured timing and the bounded window are unchanged.
    // Found by GPT-6.2 Astra; fixed by Claude Opus 5.5. — Claude Opus 5.5
    private func firstUnfinished(_ forms: [Form], checkingArgument: Bool,
                                 where accept: (Int, [Form]) -> Bool) -> (start: Int, forms: [Form])? {
        let words = spans.map(\.word)
        guard !words.isEmpty else { return nil }
        let first = max(0, words.count - max(1, (forms.map { $0.words.count }.max() ?? 0) + ShowChatPhrase.maximumTitleWords))
        for start in first..<words.count {
            let tail = words[start...]
            let fitting = forms.filter { $0.fits(tail, checkingArgument: checkingArgument) }
            let range = start..<words.count
            guard !fitting.isEmpty, !claimed(range), range.allSatisfy(hasMeasuredTiming) else { continue }
            // Not eligible: keep searching later starts instead of stopping here.
            if accept(start, fitting) { return (start, fitting) }
        }
        return nil
    }
    private func unfinished(_ forms: [Form], eligible: (Int) -> Bool = { _ in true }) -> (start: Int, forms: [Form])? {
        firstUnfinished(forms, checkingArgument: true) { start, _ in eligible(start) }
    }
    // R9: ANY fitting candidate keeps the handoff deferral, not only the oldest. An older candidate
    // (valid or not) can therefore never erase a later device suffix's or title's required
    // deferral. Argument grammar is deliberately not applied here, so this is never less
    // protective than before. The quiet, gap and duration formulas are unchanged. — Claude Opus 5.5
    func protectsHandoff(at time: Double, forms: [Form], pause: Double) -> Bool {
        guard time.isFinite, let last = spans.last, anchor != nil || needsFreshWords else { return false }
        let earliest = max(time - credit, last.end)
        let quiet = min(max(0, earliest - last.end), max(0, pause))
        let gap = earliest - last.end
        return firstUnfinished(forms, checkingArgument: false) { start, fitting in
            let length = spans.count - start
            let prefix = spans[start...]
            let silence = zip(prefix, prefix.dropFirst()).reduce(CommandPhraseTiming.silenceAllowance(for: gap, quiet: quiet)) {
                $0 + CommandPhraseTiming.silenceAllowance(for: $1.1.start - $1.0.end)
            }
            return fitting.contains { form in
                let count = max(form.words.count, length + 1)
                return (form.preservesDevicePause && quiet > 0 || CommandPhraseTiming.acceptsContinuationGap(gap, quiet: quiet))
                    && earliest - spans[start].start - silence <= PhraseMatcher.maximumDuration(for: count) + 1e-9
            }
        } != nil
    }

    // Carry only the bounded evidence and occurrence owners that apply to this
    // model boundary. Every other reset discards the command view.
    mutating func boundary(rollover: Bool, quiet: Double?, forms: [Form], titlePrefix: Range<Int>? = nil,
                           pendingAppName: Bool = false, sharedPrefixForms: (([String]) -> [Form])? = nil) -> Bool {
        guard (rollover || quiet != nil), (!needsFreshWords || rollover), let last = spans.last, (anchor != nil || (rollover && needsFreshWords)),
              hasMeasuredTiming(spans.count - 1) else { self = Self(); return false }
        let overlongTitle = titlePrefix.map { spans.count - $0.upperBound > ShowChatPhrase.maximumTitleWords } ?? false
        // A wake/device/value literal inside a protected title is title data. R9: the title rule is
        // applied DURING the search, so an older invalid prefix before the title start is passed
        // over and the real title owner is found; it is not chosen first and then discarded.
        let unfinished = overlongTitle ? nil : unfinished(forms) { start in
            titlePrefix == nil || titlePrefix?.lowerBound == start
        }
        if let unfinished {
            let tail = spans[unfinished.start...].map(\.word)
            restartForms = unfinished.forms.filter { $0.relation(tail[...]) == .partial }
        } else { restartForms = [] }
        independentFixedForms = forms.filter { !$0.takesArgument }
        let previousWords = spans.count
        if !needsFreshWords {
            rolloverPredecessor = nil
            if rollover, let end = hostEnd(of: (previousWords - 1)..<previousWords) {
                rolloverPredecessor = (end, max(0, quiet ?? 0))
            }
        }
        let trim: Int
        var retainedEnd = previousWords
        if (!rollover || finalized) && unfinished == nil { self = Self(); return false }
        // Include the longest configured command, the supported 32-word title
        // and nearby contextual words. Trim only older context at a provider rollover.
        let bound = max(64, (forms.map { $0.words.count }.max() ?? 0) + ShowChatPhrase.maximumTitleWords + 4)
        let minimum = max(0, previousWords - bound)
        if minimum > 0, let titlePrefix {
            // This owner has already established the real title prefix. If
            // the title is too long, keep its first disqualifying word too.
            // That preserves title ownership and its existing 32-word limit.
            trim = titlePrefix.lowerBound
            retainedEnd = min(previousWords, titlePrefix.upperBound + ShowChatPhrase.maximumTitleWords + 1)
        } else {
            // Retain the actual nearby words for argument, count and timing owners.
            // No retained word decides intent under the literal policy.
            trim = minimum
        }
        eligibleForms = unfinished?.forms
        // A saved phrase can begin with the same words as a running app. On a
        // continuous model rollover keep both possible completions. This only
        // affects the join, never a real endpoint, a restart or the action owner.
        if rollover, !finalized, titlePrefix == nil, !pendingAppName, let unfinished,
           !restartForms.isEmpty, let sharedPrefixForms {
            eligibleForms?.append(contentsOf: sharedPrefixForms(spans[unfinished.start...].map(\.word)))
        }
        let atGenuineStart = trim > 0 && trim == genuineUtteranceStart
        let retainedRaw = atGenuineStart ? Self.afterGenuineFinal(text, at: trim, previousTrivia: previousFinalTrivia) : Self.suffix(text, startingAt: trim)
        if let start = genuineUtteranceStart {
            genuineUtteranceStart = retainedRaw != nil && start >= trim && retainedEnd == previousWords ? start - trim : nil
        }
        eligibleStart = max(0, (unfinished?.start ?? trim) - trim)
        previousCredit = credit
        let suffix = retainedRaw ?? Self.suffix(text, startingAt: trim)
        frozenText = retainedEnd == previousWords ? suffix : Self.prefix(suffix, wordCount: retainedEnd - trim)
        frozenSpans = Array(spans[trim..<retainedEnd])
        frozenWordTimings = Array(nativeWordTimings[trim..<retainedEnd])
        frozenHostEnds = Array(hostWordEnds[trim..<retainedEnd])
        frozenPointWords = Set(nativePointWords.filter { $0 >= trim && $0 < retainedEnd }.map { $0 - trim })
        guard !frozenSpans.isEmpty, (trim..<retainedEnd).allSatisfy(hasMeasuredTiming),
              frozenHostEnds.allSatisfy({ $0 != nil }), zip(frozenSpans, frozenSpans.dropFirst()).allSatisfy({ $0.start <= $1.start && $0.end <= $1.end }) else {
            self = Self(); return false
        }
        let retainedWords = trim..<retainedEnd
        let retainedRecording = audioRange(retainedWords)
        claims = claims.compactMap { claim in
            if let old = claim.audio, let retainedRecording {
                guard SpeechOccurrenceTimings.overlaps(old, retainedRecording) else { return nil }
                // Editable words may have moved before this trim. Retain the
                // recording even if its original words are temporarily absent.
                let covered = retainedWords.filter { index in
                    audioRange(index..<(index + 1)).map { SpeechOccurrenceTimings.overlaps(old, $0) } == true
                }
                let words = covered.first.map { ($0 - trim)..<((covered.last ?? $0) + 1 - trim) } ?? 0..<0
                return .init(words: words, audio: old, action: claim.action, rejectionKey: claim.rejectionKey, rejectedWords: claim.rejectedWords)
            }
            guard claim.words.overlaps(retainedWords) else { return nil }
            return .init(words: (max(trim, claim.words.lowerBound) - trim)..<(min(retainedEnd, claim.words.upperBound) - trim),
                         audio: claim.audio, action: claim.action, rejectionKey: claim.rejectionKey, rejectedWords: claim.rejectedWords)
        }
        frozenNativeWords = stableNativeWords.flatMap { proven in
            let retained = proven.clamped(to: retainedWords)
            return retained.isEmpty ? nil : (retained.lowerBound - trim)..<(retained.upperBound - trim)
        }
        stableNativeWords = frozenNativeWords
        if !needsFreshWords { resumedBeforeWords = false }
        if trim > 0 { customGroup = UUID() }
        text = frozenText; spans = frozenSpans; hostWordEnds = frozenHostEnds; nativePointWords = frozenPointWords
        nativeWordTimings = frozenWordTimings
        nativeClock = UUID()
        // A second lossless rotation can precede the first new words. Keep the
        // original physical endpoint, including words beyond an overlong title's retained prefix.
        if !needsFreshWords { previousLastHost = last.end + credit }
        // Only an unfinished direct command earns its measured junction credit.
        // A complete root must keep the real repeat-count attachment gap.
        boundaryQuiet = eligibleForms == nil || pendingAppName ? 0 : max(0, min(quiet ?? 0, SpeechOnset.pauseSeconds))
        if !needsFreshWords { pendingQuiet = max(0, quiet ?? 0) }
        canCompleteFrozen = false; quietCompleted = false
        anchor = nil; lastFrame = nil; captureBreaks.removeAll(keepingCapacity: true)
        needsFreshWords = true; finalized = false; prefixCount = spans.count
        return true
    }

    // Ordinary revisions replace the new suffix. Until it arrives, no action can
    // be admitted from frozen old words alone. Return false if continuity failed.
    mutating func update(_ raw: String, timings: [Span], capturedAt: Double?, inputTime: Double?, nativePoints: Bool = false,
                         forms: [Form]? = nil, nativeTimings: [Span]? = nil) -> Bool {
        anchorClock(capturedAt: capturedAt, inputTime: inputTime)
        let fresh = Self.softLines(raw), words = PhraseMatcher.words(fresh)
        var kept = true
        let aligned = (needsFreshWords || hasPrefix || rolloverPredecessor != nil)
            && words == timings.map(\.word) && timings.allSatisfy { Self.measured($0, nativePoint: nativePoints) }
            && zip(timings, timings.dropFirst()).allSatisfy { $0.start <= $1.start && $0.end <= $1.end }
        // A long pause can correctly break a phrase join and still prove
        // the start of a new sentence. Require both recorded audio and
        // physical separation. A late callback or position zero cannot do it. Found and fixed by GPT-6.3 Astra. — GPT-6.3 Astra
        var recoveredStart: Double?
        if let prior = rolloverPredecessor, aligned, let first = timings.first,
           let inputTime, inputTime.isFinite, first.end <= inputTime,
           let anchor, let capturedAt, capturedAt.isFinite, captureBreaks.isEmpty,
           CommandEnding.hasStartGap(min(anchor, capturedAt - inputTime) + first.start - prior.end),
           CommandEnding.hasStartGap(prior.quiet + first.start) {
            recoveredStart = anchor
        }
        if needsFreshWords || hasPrefix {
            guard !words.isEmpty else { needsFreshWords = true; return true }
            // A provider can first publish the right words without reliable spans.
            // Preserve the pending join for a later timed revision of this fragment.
            if !aligned, let at = capturedAt, let last = previousLastHost, CommandPhraseTiming.acceptsContinuationGap(at - last, quiet: boundaryQuiet) {
                // Bind only the first related arrival for refusal. No text, measured span
                // or positive join is created while waiting for native alignment.
                observeContestedFragment(words, capturedAt: at)
                rolloverPredecessor = nil
                needsFreshWords = true; return true
            }
            let gap = timings.first.flatMap { first in anchor.flatMap { origin in previousLastHost.map { origin + first.start - $0 } } }
            let eligible = eligibleForms.map { forms in
                let prefix = frozenSpans.dropFirst(eligibleStart).map(\.word), joined = prefix + words
                return forms.contains { form in
                    // Either half can still be streaming. The fresh fragment must
                    // agree with the remaining literal words of a fixed command.
                    form.relation(joined[...]) != .different
                }
            } ?? true
            let devicePause = eligibleForms?.contains(where: \.preservesDevicePause) == true && boundaryQuiet > 0
            let gapAllowed = gap.map {
                devicePause ? $0 <= boundaryQuiet + PhraseMatcher.maximumDuration(for: eligibleForms?.map { $0.words.count }.max() ?? frozenSpans.count + 1)
                    : CommandPhraseTiming.acceptsContinuationGap($0, quiet: boundaryQuiet)
            } ?? false
            let restarted = restartForms.contains { $0.relation(words[...]) == .complete }
            let freshCommand = independentFixedForms.contains { $0.relation(words[...]) == .complete }
            let abandonedArgument = freshCommand && eligibleForms?.allSatisfy { form in
                form.takesArgument && !form.acceptsCommandWordsAsArgument
                    && form.relation(frozenSpans.dropFirst(eligibleStart).map(\.word)[...]) == .complete
            } == true
            if aligned, eligible, !restarted, !abandonedArgument, let gap, gap >= -0.05, gapAllowed {
                junctionCredit = devicePause ? max(0, gap) : min(max(0, gap), boundaryQuiet)
                // Only one measured junction is removed from detector clocks. The
                // real total-duration and ordering policy is checked again on admission.
                credit = previousCredit + junctionCredit
                if devicePause {
                    frozenText = frozenText.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".!?;")))
                }
            } else {
                let startsKnownUtterance = genuineUtteranceStart == prefixCount
                let originalBeginning = genuineStartAudio
                let completedBeginnings = completedSentenceBeginnings
                let refused = contestedOwners, oldGroup = customGroup, droppedPrefix = prefixCount, ownerKeys = enabledVolumeOwners, limit = retainedClaimLimit
                let recorded = Array(claims.compactMap { claim -> Claim? in
                    if let audio = claim.audio { return Claim(words: 0..<0, audio: audio, action: claim.action, rejectionKey: claim.rejectionKey, rejectedWords: claim.rejectedWords) }
                    guard claim.rejectionKey != nil, claim.words.lowerBound >= droppedPrefix else { return nil }
                    return Claim(words: (claim.words.lowerBound - droppedPrefix)..<(claim.words.upperBound - droppedPrefix),
                                 audio: nil, action: nil, rejectionKey: claim.rejectionKey, rejectedWords: claim.rejectedWords)
                }.suffix(limit))
                self = Self()
                // The provider is revising the SAME fresh hypothesis. Keep its refusal
                // identity when this internal reset drops unjoinable old words; only a
                // real listener boundary may start a new refusal group. — GPT-6.1 Sol
                contestedOwners = refused.map { original in
                    var candidate = original
                    if candidate.group == oldGroup {
                        candidate.group = customGroup
                        candidate.wordStart = max(0, candidate.wordStart - droppedPrefix)
                        candidate.triggerEnd = candidate.triggerEnd.map { max(0, $0 - droppedPrefix) }
                    }
                    return candidate
                }
                enabledVolumeOwners = ownerKeys; retainedClaimLimit = limit; claims = recorded
                if !startsKnownUtterance { lostUtteranceStart() }
                else { genuineStartAudio = originalBeginning }
                completedSentenceBeginnings = completedBeginnings
                anchor = recoveredStart
                anchorClock(capturedAt: capturedAt, inputTime: inputTime); kept = false
            }
            needsFreshWords = false; canCompleteFrozen = false; quietCompleted = false
        }
        let freshSpans = timings.map { (word: $0.word, start: commandTime($0.start), end: commandTime($0.end)) }
        let joined = frozenText.isEmpty ? fresh : frozenText + " " + fresh
        if text != joined { finalized = false; stableNativeWords = frozenNativeWords }
        text = joined
        prefixCount = frozenSpans.count
        spans = frozenSpans + freshSpans
        let original = nativeTimings?.map(\.word) == words ? nativeTimings : nil
        nativeWordTimings = frozenWordTimings + freshSpans.indices.map { index in
            guard let original, original.indices.contains(index), Self.measured(original[index], nativePoint: true) else { return nil }
            return (original[index], nativeClock)
        }
        nativePointWords = frozenPointWords
        if nativePoints, timings.map(\.word) == words {
            nativePointWords.formUnion(timings.indices.filter { timings[$0].start == timings[$0].end && Self.measured(timings[$0], nativePoint: true) }.map { prefixCount + $0 })
        }
        hostWordEnds = frozenHostEnds + timings.map { span in
            guard Self.measured(span, nativePoint: nativePoints) else { return nil }
            if let segment = captureBreaks.last(where: { span.start >= $0.after }) {
                return segment.origin + span.end
            }
            return anchor.map { $0 + span.end }
        }
        // Bind the gap to this exact recording, without manufacturing a
        // provider final for wake, reply, or whole-utterance custom commands. Found and fixed by GPT-6.3 Astra. — GPT-6.3 Astra
        rolloverPredecessor = nil
        if recoveredStart != nil, !hasPrefix, let audio = occurrenceTimings.audioRange(in: 0..<1) {
            rememberSentenceBeginning(audio)
        }
        if genuineStartAudio == nil, let start = genuineUtteranceStart,
           occurrenceTimings.hasMeasuredWords(in: start..<(start + 1)) {
            genuineStartAudio = occurrenceTimings.audioRange(in: start..<(start + 1))
        }
        if let forms { observePartialOwners(forms: forms, capturedAt: capturedAt) }
        observeContestedFragment(words, capturedAt: capturedAt)
        return kept
    }

    func permitsNewOccurrence(in range: Range<Int>, allowsFreshCount: Bool = false) -> Bool {
        // Empty lexical ranges are detached measured claims from a completed
        // continuous context. They suppress replay for the same owner too.
        if let audio = audioRange(range), claims.contains(where: { $0.rejectionKey == nil && $0.words.isEmpty && $0.audio.map { SpeechOccurrenceTimings.overlaps($0, audio) } == true }) { return false }
        if needsFreshWords {
            return canCompleteFrozen && range.upperBound <= prefixCount && audioRange(range) != nil && !claimed(range)
        }
        if range.upperBound <= prefixCount {
            // Some owners (including bare Rewind) wait for an explicit count.
            // A new suffix can qualify their unclaimed old root just as it does
            // in one editable batch. Scheduling still measures the actual gap.
            guard allowsFreshCount, !claimed(range), hostEnd(of: range) != nil else { return false }
            let current = CommandRepetition.tokens(text)
            guard case .value(_, let used) = CommandRepetition.count(in: current.words, after: range.upperBound) else { return false }
            let end = range.upperBound + used
            return end > prefixCount && end <= spans.count
                && (range.upperBound..<end).allSatisfy { hostWordEnds[$0] != nil }
                && !current.boundaries.contains { $0 >= range.upperBound && $0 < end }
        }
        guard range.lowerBound < prefixCount else { return true }
        // A phrase joined across the reset counts literally: written stops and quote marks
        // inside or before it no longer refuse it. Claims and real timing still do. — Claude Opus 5.5
        guard !claimed(range), range.upperBound <= spans.count else { return false }
        if boundaryQuiet == 0 {
            return PhraseMatcher.closeInTime(start: range.lowerBound, end: range.upperBound, tokens: spans.map(\.word), timings: spans)
        }
        let real = spans.enumerated().map { index, span in
            let restore = index >= prefixCount ? junctionCredit : 0
            return (word: span.word, start: span.start + restore, end: span.end + restore)
        }
        return PhraseMatcher.closeInTime(start: range.lowerBound, end: range.upperBound, tokens: real.map(\.word),
            timings: real, pauseJunction: .init(index: prefixCount, quietSeconds: boundaryQuiet))
    }

    func nativeFinal(_ utterance: CustomCommandUtterance, registry: CustomScriptPhrases? = nil,
                     earlierCustoms: [Range<Int>] = [], matches: (String) -> Bool) -> CustomCommandUtterance? {
        guard !needsFreshWords else { return nil }
        let fresh = Self.softLines(utterance.text)
        let range = (prefixCount + utterance.wordRange.lowerBound)..<(prefixCount + utterance.wordRange.upperBound)
        // REGRESSION CUST-NATIVE (R12; GPT-6.2 Astra r11 F3 native boundaries). A nonzero final was
        // dropped wholesale when ANY claim touched it (“pause music fixture lamp” after the music
        // claim), and a join needed the WHOLE new final as the saved phrase's suffix (“fixture” then
        // “lamp please” never joined). Claims are now judged per exact occurrence downstream (the
        // custom/built-in claim checks at admission) and per joined candidate here; a join may end
        // at any word inside the new final, bounded by the registry's longest key, and the shared
        // scan reads the rest of that final. Pre-flush counts, genuine-final authority, real span
        // alignment, measured words and the articulation limit are unchanged. — Claude Opus 5.5
        if utterance.wordRange.lowerBound > 0, let registry, registry.longestKey > 0 {
            let freshWords = PhraseMatcher.words(fresh)
            guard range.upperBound <= spans.count, spans[range].map(\.word) == freshWords,
                  !earlierCustoms.contains(where: { $0.overlaps(range) }) else { return nil }
            if let joined = continuedNativeCustom(range: range, registry: registry, earlierCustoms: earlierCustoms) {
                return joined
            }
        }
        guard hasPrefix, utterance.wordRange.lowerBound == 0 else { return .init(fresh, wordRange: range) }
        // Literal native delivery: the retained words before a joined final no longer
        // decide whether it counts. The match, claims and real timing still do. — Claude Opus 5.5
        for start in 0..<prefixCount {
            let joined = Self.suffix(frozenText, startingAt: start) + " " + fresh
            let full = start..<range.upperBound
            if matches(joined), permitsNewOccurrence(in: full) {
                return .init(joined, wordRange: full)
            }
        }
        // R12 CUST-NATIVE: a retained rollover also joins a saved phrase ending INSIDE the new final.
        if let registry, registry.longestKey > 0, range.count > 1, range.upperBound <= spans.count,
           spans[range].map(\.word) == PhraseMatcher.words(fresh) {
            let words = spans.map(\.word)
            var first = prefixCount, retained = 0
            while first > 0, retained + words[first - 1].count < registry.longestKey { first -= 1; retained += words[first].count }
            for start in first..<prefixCount {
                for end in stride(from: range.upperBound - 1, to: range.lowerBound, by: -1) {
                    let full = start..<end
                    guard matches(words[full].joined(separator: " ")), permitsNewOccurrence(in: full) else { continue }
                    return joinedTail(full, through: range.upperBound, registry: registry)
                }
            }
        }
        return .init(fresh, wordRange: range)
    }

    // The validated joined phrase plus the rest of its new final, when the shared occurrence scan
    // reads that same phrase first; otherwise the validated phrase alone, so the scan can never
    // substitute a longer, unvalidated key. — Claude Opus 5.5
    private func joinedTail(_ joined: Range<Int>, through end: Int, registry: CustomScriptPhrases) -> CustomCommandUtterance {
        let words = spans.map(\.word)
        let tail = CustomCommandUtterance(words[joined.lowerBound..<end].joined(separator: " "), wordRange: joined.lowerBound..<end)
        if joined.upperBound == end || customOccurrences(in: tail, registry: registry).first?.wordRange == joined { return tail }
        return .init(words[joined].joined(separator: " "), wordRange: joined)
    }

    // Apple may finalize a required word before the rest of a saved literal.
    // Prefer the eligible whole request, even if the latest segment is an alias
    // on its own. An earlier completed occurrence keeps its original recording.
    // R12 CUST-NATIVE: every end inside the new final, not only its whole text; earliest join
    // start, then the longest validated end. — Claude Opus 5.5
    private func continuedNativeCustom(range: Range<Int>, registry: CustomScriptPhrases,
                                       earlierCustoms: [Range<Int>]) -> CustomCommandUtterance? {
        let words = spans.map(\.word), physical = occurrenceTimings
        var best: Range<Int>?
        var suffix = ""
        // The exact saved key, its claims, measured words and the 1–2 s articulation limit
        // decide the joined span. Written stops and quote marks no longer do. — Claude Opus 5.5
        for end in range {
            suffix += words[end]
            if suffix.count >= registry.longestKey { break }
            var prefix = "", length = suffix.count
            for start in stride(from: range.lowerBound - 1, through: 0, by: -1) {
                length += words[start].count
                if length > registry.longestKey { break }
                prefix = words[start] + prefix
                let full = start..<(end + 1)
                guard registry.containsCompactKey(prefix + suffix), !claimed(full),
                      !earlierCustoms.contains(where: { $0.overlaps(full) }),
                      physical.hasMeasuredWords(in: full),
                      PhraseMatcher.closeInTime(start: start, end: end + 1, tokens: words, timings: physical.spans) else { continue }
                if best.map({ start < $0.lowerBound || (start == $0.lowerBound && full.upperBound > $0.upperBound) }) ?? true {
                    best = full
                }
            }
        }
        return best.map { joinedTail($0, through: range.upperBound, registry: registry) }
    }
}
