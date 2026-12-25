import Foundation

// Real command owners supply complete ranges. Never dispatch or store an action. — GPT-6.2 Astra
extension PhrasePattern {
    var endKey: String {
        if let registeredSlot { return HomeCommand.containing(registeredSlot)?.id ?? registeredSlot.rawValue }
        if ownerKey.hasPrefix("input:") { return PhraseSlot.switchInputPhrase.rawValue }
        if ownerKey.hasPrefix("speaker:") { return HomeCommand.speakerOutput.id }
        return ownerKey
    }
}
struct CommandEnding {
    static let threshold = 0.300
    static func hasStartGap(_ gap: Double) -> Bool { gap.isFinite && gap + 1e-9 >= threshold }
    static let videoBackGap = 2 * threshold
    // Playback is evidence about the command itself. A count extends the
    // measured tail but is not part of the playback lookup. — GPT-6.3 Astra
    private func playing(_ candidate: CommandTimingCandidate, clock: SpeechOccurrenceTimings, at time: Int) -> Bool {
        playback?.permits(candidate.key, range: candidate.range, words: words, clock: clock, now: time) == true
    }
    func tailDelay(_ tail: CommandTimingCandidate, clock: SpeechOccurrenceTimings,
                   checkedAt: Int = Int(Date().timeIntervalSince1970 * 1000)) -> Double {
        guard tail.key == PhraseSlot.backPhrase.rawValue,
              let base = completed.first(where: { $0.key == tail.key && $0.range.lowerBound == tail.range.lowerBound }),
              playing(base, clock: clock, at: checkedAt) else { return destinationDelay(tail) }
        return Self.videoBackGap
    }
    // “Send Agent Flow … new chat” changes who receives the recording.
    // Always let Ethan finish the destination, including during playback.
    // A fragment, continuation or mention must never silently become Current.
    static let destinationWindow = 0.650
    func destinationDelay(_ candidate: CommandTimingCandidate) -> Double {
        guard candidate.key == PhraseSlot.sendAgentFlowPhrase.rawValue,
              candidate.range.upperBound <= words.count,
              !words[candidate.range].suffix(2).elementsEqual(["new", "chat"]) else { return Self.threshold }
        return Self.destinationWindow
    }
    var enabled = Set<String>()
    var bothGaps = Set<String>()
    var protectSpeak = false
    private func needsStart(_ candidate: CommandTimingCandidate) -> Bool {
        if bothGaps.contains(candidate.key) { return true }
        guard protectSpeak, candidate.key == PhraseSlot.unsilencePhrase.rawValue,
              candidate.range.lowerBound >= 0, candidate.range.upperBound <= words.count else { return false }
        return PhrasePattern.isSpeak(words[candidate.range])
    }
    var counts = Set<String>()
    var words = [String]()
    var starts = Set<Int>()
    var completed: [CommandTimingCandidate] = []
    var repeatBoundaries = Set<Int>()
    var invalidCounts = Set<Int>()
    var fullClock: SpeechOccurrenceTimings?
    // One measured tail is shared by the detectors for this recognition update.
    // Only the owning model can open it for a single synchronous admission pass.
    final class TailPause {
        let candidate: CommandTimingCandidate
        var elapsed = false
        init(_ candidate: CommandTimingCandidate) { self.candidate = candidate }
    }
    var tailPause: TailPause?
    var shortTarget: CommandTimingCandidate?
    var utteranceStart: Int?
    var utteranceStarts: Set<Int> = []
    var playback: CommandPlaybackEvidence?
    var rejectionWords: CommandRejectionWords?
    var finalized = false
    var sentenceBreaks = Set<Int>()

    // A gap can split sentence fragments even if timing is off or a video is
    // playing. Only compare adjacent, measured words on the same clock. — GPT-6.3 Astra
    static func sentenceBreaks(in clock: SpeechOccurrenceTimings, words: [String]) -> Set<Int> {
        guard clock.spans.count == words.count, clock.spans.map(\.word) == words else { return [] }
        return Set(words.indices.dropFirst().filter { index in
            hasStartGap(clock.spans[index].start - clock.spans[index - 1].end) &&
                clock.hasMeasuredWords(in: (index - 1)..<(index + 1))
        })
    }
    // Ethan's 0.3 s boundary is a SPEECH boundary, not whole-room silence. The streaming
    // decoder reports `progress` only through audio it has fully decoded, and a later
    // word can only carry a later token time. Decoded progress 0.3 s past the last
    // measured word, with no newer word, therefore measures the same gap a following
    // word's start would. An asynchronous recognizer whose progress is merely audio fed
    // to it (Apple) can still return words for that audio, so it keeps the measured-quiet
    // requirement. Synthetic noisy-room cases reproduce a hold with the same delayed-then-expired
    // pattern as the live reports; those reports did not retain exact word frames or RMS values.
    // Normal decoded progress can win before the one-shot ending check. — Claude Opus 5.5; GPT-6.1 Sol
    var hasDecodedProgress = false
    var rejected: [String: [Range<Int>]] = [:]
    enum Decision: Equatable {
        case literal, nextCommand, chainedTail, measuredGap, quietTail, pending, continued, missingStart, rejectionWord
        var allows: Bool {
            switch self {
            case .literal, .nextCommand, .chainedTail, .measuredGap, .quietTail: return true
            case .pending, .continued, .missingStart, .rejectionWord: return false
            }
        }
    }
    func decision(_ key: String, range: Range<Int>, valueCountWords: Int?,
                  clock: SpeechOccurrenceTimings, logical: [SpeechOccurrenceTimings.Span]?,
                  progress: Double?, quiet: Double, checkedAt: Int = Int(Date().timeIntervalSince1970 * 1000)) -> Decision {
        if rejected[key]?.contains(range) == true { return .rejectionWord }
        let choosingRecipient = key == PhraseSlot.sendAgentFlowPhrase.rawValue
        guard choosingRecipient || enabled.contains(key) || rejectionWords != nil else { return .literal }
        guard range.lowerBound >= 0, !range.isEmpty, range.upperBound <= words.count else { return .pending }
        var end = range.upperBound
        if !choosingRecipient && counts.contains(key) {
            if let count = valueCountWords {
                guard count >= 0, count <= words.count - end else { return .pending }
                end += count
            } else if case .value(_, let used) = CommandRepetition.count(in: words, after: end, followedByCommand: starts.contains) {
                end += used
            }
        }
        guard end <= words.count else { return .pending }
        // Explicit rejection words apply even while video bypasses sentence timing.
        // Suffix words need the next real word or an observed speech ending; no
        // network classification, timer or action is created here. — GPT-6.1 Sol
        if let match = rejectionMatch(key, range: range, valueCountWords: valueCountWords),
           match.sentenceMode != .trial { return .rejectionWord }
        let elapsed = tailPause?.elapsed == true &&
            tailPause?.candidate == CommandTimingCandidate(key: key, range: range.lowerBound..<end)
        if rejectionWords?.needsFollowingContext(key, words: words, end: end, starts: utteranceStarts,
                                                 breaks: sentenceBreaks) == true, !finalized, !elapsed {
            guard trailingSpeechGap(after: words.count, logical: logical, progress: progress, quiet: quiet) else { return .pending }
        }
        if choosingRecipient {
            let measured = fullClock ?? clock
            guard measured.spans.map(\.word) == words, measured.hasMeasuredWords(in: range) else { return .pending }
            let start = range.lowerBound
            guard start == 0 || utteranceStarts.contains(start) || sentenceBreaks.contains(start) else { return .continued }
            guard end == words.count else { return .continued }
            let spans = measured.spans[range]
            guard zip(spans, spans.dropFirst()).allSatisfy({ $1.start - $0.end <= Self.destinationWindow }) else { return .continued }
            let delay = destinationDelay(.init(key: key, range: range))
            if elapsed { return .quietTail }
            guard let logical, logical.map(\.word) == words, let progress, progress.isFinite,
                  progress - logical[end - 1].end + 1e-9 >= delay,
                  hasDecodedProgress || (quiet.isFinite && quiet + 1e-9 >= delay) else { return .pending }
            return .quietTail
        }
        guard enabled.contains(key) else { return .literal }
        let clock = fullClock ?? clock
        let candidate = CommandTimingCandidate(key: key, range: range)
        // A pause after “as we zoom in” can never repair the missing
        // start. Check this before the video, chain and elapsed-tail paths.
        if let refusal = startRefusal(candidate, clock: clock) { return refusal }
        let video = playing(candidate, clock: clock, at: checkedAt)
        if video && CommandTimingSettings.bypassesDuringPlayback(key, both: needsStart(candidate)) { return .literal }
        let gap = video && key == PhraseSlot.backPhrase.rawValue ? Self.videoBackGap : Self.threshold
        if let chain = adjoiningChain(candidate, clock: clock) { return chain }
        guard clock.spans.map(\.word) == words, clock.hasMeasuredWords(in: (end - 1)..<end) else { return .pending }
        if end < words.count {
            guard clock.hasMeasuredWords(in: end..<(end + 1)) else { return .pending }
            let pause = clock.spans[end].start - clock.spans[end - 1].end
            return pause + 1e-9 >= gap ? .measuredGap : .continued
        }
        if elapsed { return .quietTail }
        guard trailingSpeechGap(after: end, logical: logical, progress: progress, quiet: quiet, delay: gap) else { return .pending }
        return .quietTail
    }

    // The final word's trailing boundary: progress on the same command clock as its word
    // span, plus measured quiet unless that progress is the decoder's own (see hasDecodedProgress).
    private func trailingSpeechGap(after end: Int, logical: [SpeechOccurrenceTimings.Span]?,
                                   progress: Double?, quiet: Double, delay: Double = Self.threshold) -> Bool {
        guard end > 0, end <= words.count, let logical, logical.map(\.word) == words, let progress,
              progress.isFinite, logical[end - 1].end.isFinite,
              progress - logical[end - 1].end + 1e-9 >= delay else { return false }
        return hasDecodedProgress || (quiet.isFinite && quiet + 1e-9 >= delay)
    }

    func rejectionMatch(_ key: String, range: Range<Int>, valueCountWords: Int? = nil) -> CommandRejectionWords.Match? {
        guard range.lowerBound >= 0, !range.isEmpty, range.upperBound <= words.count else { return nil }
        var end = range.upperBound
        if counts.contains(key) {
            if let count = valueCountWords, count >= 0, count <= words.count - end { end += count }
            else if case .value(_, let used) = CommandRepetition.count(in: words, after: end, followedByCommand: starts.contains) { end += used }
        }
        var beginnings = utteranceStarts
        if let utteranceStart { beginnings.insert(utteranceStart) }
        return rejectionWords?.match(key, words: words, range: range.lowerBound..<end, starts: beginnings, breaks: sentenceBreaks)
    }

    // A real utterance start has a measured identity retained across decoder
    // revisions. Position zero alone could be a clipped or renumbered prefix.
    // A completed command directly to the left still supplies a chain boundary.
    private func startRefusal(_ candidate: CommandTimingCandidate, clock: SpeechOccurrenceTimings) -> Decision? {
        guard enabled.contains(candidate.key), needsStart(candidate) else { return nil }
        guard clock.spans.map(\.word) == words else { return .pending }
        // Follow only attached, measured predecessors. A refused “as we zoom in”
        // must not itself grant permission to an immediately following “go back”.
        var cursor = candidate
        while needsStart(cursor) {
            let start = cursor.range.lowerBound
            guard start >= 0, start < words.count, clock.hasMeasuredWords(in: start..<(start + 1)) else { return .pending }
            if start == 0 { return utteranceStart == 0 || utteranceStarts.contains(0) ? nil : .missingStart }
            guard clock.hasMeasuredWords(in: (start - 1)..<(start + 1)) else { return .pending }
            if Self.hasStartGap(clock.spans[start].start - clock.spans[start - 1].end) { return nil }
            guard let prior = completed.last(where: { connected($0, to: cursor, clock: clock) }) else { return .missingStart }
            cursor = prior
        }
        return nil
    }

    // Owners with an existing finalization path may start early only when real
    // adjacent commands prove the chain. Normal admission and deadlines still apply.
    func chainBoundary(_ candidate: CommandTimingCandidate, clock: SpeechOccurrenceTimings) -> Decision? {
        let clock = fullClock ?? clock
        guard startRefusal(candidate, clock: clock) == nil else { return nil }
        return adjoiningChain(candidate, clock: clock)
    }

    private func adjoiningChain(_ candidate: CommandTimingCandidate, clock: SpeechOccurrenceTimings) -> Decision? {
        guard clock.spans.map(\.word) == words, completed.contains(candidate),
              rejected[candidate.key]?.contains(candidate.range) != true else { return nil }
        if completed.contains(where: { connected(candidate, to: $0, clock: clock) }) { return .nextCommand }
        // Adjacency already validates the tail's entire attached argument or count.
        // Later ordinary words do not undo the complete chain in the same ASR frame.
        if completed.contains(where: { prior in
            connected(prior, to: candidate, clock: clock) && startRefusal(prior, clock: clock) == nil
        }) { return .chainedTail }
        return nil
    }

    // Include count/percentage words in the same measured tail. Never arm a
    // prefix with a missing argument, an unknown time or an invalid count.
    func measuredTail(clock: SpeechOccurrenceTimings) -> CommandTimingCandidate? {
        guard !words.isEmpty, !enabled.isEmpty, clock.spans.map(\.word) == words else { return nil }
        if let shortTarget, enabled.contains(shortTarget.key), shortTarget.range.upperBound == words.count,
           clock.hasMeasuredWords(in: shortTarget.range) { return shortTarget }
        for candidate in completed.reversed() where enabled.contains(candidate.key) {
            let range = candidate.range.lowerBound..<words.count
            if clock.hasMeasuredWords(in: range), attachedEnd(candidate, before: words.count, clock: clock) == words.count,
               adjoiningChain(candidate, clock: clock) == nil {
                return .init(key: candidate.key, range: range)
            }
        }
        return nil
    }

    func connected(_ prior: CommandTimingCandidate, to next: CommandTimingCandidate, clock: SpeechOccurrenceTimings) -> Bool {
        guard !prior.range.isEmpty, !next.range.isEmpty, prior.range.lowerBound >= 0,
              rejected[prior.key]?.contains(prior.range) != true, rejected[next.key]?.contains(next.range) != true,
              prior.range.upperBound <= next.range.lowerBound, next.range.upperBound <= words.count,
              clock.hasMeasuredWords(in: prior.range.lowerBound..<next.range.upperBound) else { return false }
        let afterNext = starts.filter { $0 >= next.range.upperBound }.min() ?? words.count
        guard attachedEnd(next, before: afterNext, clock: clock) != nil,
              let end = attachedEnd(prior, before: next.range.lowerBound, clock: clock),
              words[end..<next.range.lowerBound].allSatisfy(DirectCommandSequence.argumentJoiners.contains) else { return false }
        let spans = clock.spans[prior.range.lowerBound..<next.range.upperBound]
        guard zip(spans, spans.dropFirst()).allSatisfy({ $0.start <= $1.start && $0.end <= $1.end }) else { return false }
        let junction = clock.spans[next.range.lowerBound].start - clock.spans[end - 1].end
        return junction >= -0.05 && CommandPhraseTiming.acceptsContinuationGap(junction)
    }

    private func attachedEnd(_ candidate: CommandTimingCandidate, before next: Int, clock: SpeechOccurrenceTimings) -> Int? {
        let end = candidate.range.upperBound
        let slot = PhraseSlot(rawValue: candidate.key)
        let takesPercentage = slot?.bareNumberIsArgument == true
        guard end < next, takesPercentage || counts.contains(candidate.key) else { return end }
        var limit = repeatBoundaries.filter { end <= $0 && $0 <= next }.min() ?? next
        for index in end..<limit where clock.hasMeasuredWords(in: (index - 1)..<(index + 1)) {
            if clock.spans[index].start - clock.spans[index - 1].end + 1e-9 >= DesktopSpeechBoundaries.commandGapSeconds {
                limit = index
                break
            }
        }
        if takesPercentage, let amount = ZoomPercent.argument(in: words, after: end, limit: limit, invalidCounts: invalidCounts),
           clock.hasMeasuredWords(in: end..<(end + amount.words)) { return end + amount.words }
        if takesPercentage, ZoomPercent.spoken(in: words, after: end, limit: limit, invalidCounts: invalidCounts) == .invalid { return nil }
        guard counts.contains(candidate.key) else { return end }
        switch CommandRepetition.scheduledCount(in: words, after: end, limit: limit,
            invalidCounts: invalidCounts, requiresTimes: slot?.repeatCountRequiresTimes == true,
            bareNumberIsArgument: takesPercentage) {
        case .absent: return end
        case .invalid: return nil
        case .value(_, let used): return clock.hasMeasuredWords(in: end..<(end + used)) ? end + used : nil
        }
    }
}

// A recognizer final can arrive before the configured ending. This retains
// proof of that final only. It is not a Voice intent, resolved target, dispatch or saved script.
// A caller rechecks the original owner and deadline at the actual admission edge. — GPT-6.2 Astra
struct FinalEndingProof {
    enum Owner: Equatable { case custom(UInt64), title, bareInput, finalEnd(UUID) }
    struct Scope: Equatable {
        var capture: UUID
        var document: UUID
        var owner: Owner
        var settings: UInt64
    }
    let scope: Scope
    let range: Range<Int>
    let deadline: Double
    private let measured: [SpeechOccurrenceTimings.Span]
    private let points: Set<Int>
    var audioIdentity: ClosedRange<Double>? {
        guard let first = measured.first, let last = measured.last else { return nil }
        return first.start...last.end
    }
    init?(scope: Scope, range: Range<Int>, clock: SpeechOccurrenceTimings, deadline: Double, now: Double) {
        guard now.isFinite, deadline.isFinite, deadline >= now, range.upperBound == clock.spans.count,
              clock.hasMeasuredWords(in: range) else { return nil }
        self.scope = scope; self.range = range; self.deadline = deadline
        measured = Array(clock.spans[range]); points = clock.nativePoints.filter { range.contains($0) }
    }
    static func consume(_ slot: inout Self?, scope: Scope, clock: SpeechOccurrenceTimings,
                        now: Double, owns: Bool, decision: CommandEnding.Decision) -> Range<Int>? {
        guard let proof = slot else { return nil }
        slot = nil
        guard owns, scope == proof.scope, now.isFinite, now <= proof.deadline,
              clock.hasMeasuredWords(in: proof.range),
              clock.nativePoints.filter({ proof.range.contains($0) }) == proof.points,
              zip(clock.spans[proof.range], proof.measured).allSatisfy({ $0 == $1 })
        else { return nil }
        switch decision {
        case .pending, .continued, .missingStart, .rejectionWord: slot = proof; return nil
        case .literal, .nextCommand, .chainedTail, .measuredGap, .quietTail: return proof.range
        }
    }
}
