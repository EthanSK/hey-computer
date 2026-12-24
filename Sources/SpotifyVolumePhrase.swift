import Foundation

// Refactor of SpotifyVolumePhrase: share its existing occurrence/revision handling
// with typed spoken values. Value parsing stays with each command; no new silence
// or utterance-end gate is added. — GPT-6.1 Sol
struct SpokenValuePhrase<Value: Equatable> {
    struct Command {
        let id: UUID
        let value: Value
        let range: Range<Int>
        let pattern: PhrasePattern
        var count = 1
        var revised = false
        var invalid = false
        var countWords = 0
        // R9 (Astra finding 2): the parser's own trigger words, the registered owner of that
        // trigger (a dictionary spelling keeps its original slot) and whether the trigger is the
        // registered wording itself or an approximate spelling. — Claude Opus 5.5
        var trigger: Range<Int>?
        var owner = ""
        var exactTrigger = false
        var finalizationWait = 0.0
        // OI-196: the parser's own first meaningful argument word and validated written sign.
        var argumentStart: Int?
        var signUTF16: Int?
    }
    private struct Occurrence { let id = UUID(); var prefix: Range<Int>; var audio: ClosedRange<Double>?; var value: Value?; var count = 1; var range: Range<Int>?; var finalized = false; var incompleteFinalEnd: Double?; var cancelled = false; var pendingEnding = false }
    private var occurrenceClock = SpeechOccurrenceTimings()
    private var detector = StandaloneWake()
    private var text = ""
    private var words: [String] = []
    private var checkedText: String?
    private var waitingForEnding = false
    private var admitted: [Occurrence] = []
    private var timings: [(word: String, start: Double, end: Double)]?
    private var sequence: DirectCommandSequence?

    // Text, words, the first argument word and the first word of the matched trigger. OI-196: the
    // result also reports where its meaningful argument starts (after an optional “to”) and the
    // UTF-16 position of a sign its grammar validated; only presentation reads those. — Claude Opus 5.5
    typealias Parsed = (value: Value, end: Int, start: Int, signUTF16: Int?)
    private let parse: (String, [String], Int, Int) -> Parsed?
    // Keep a complete but unreachable request available for an honest refusal, while its invalid
    // argument stays neutral in the transcript. This predicate changes presentation only.
    // Found and fixed by GPT-6.1 Sol.
    private let argumentIsPresentable: (Value) -> Bool
    init(parse: @escaping (String, [String], Int, Int) -> Parsed?, argumentIsPresentable: @escaping (Value) -> Bool = { _ in true }) {
        self.parse = parse; self.argumentIsPresentable = argumentIsPresentable
    }
    mutating func reset() { self = Self(parse: parse, argumentIsPresentable: argumentIsPresentable) }
    // R9 (Astra finding 1): this owner's continuation test for the words after a complete trigger,
    // from its own parser. True while the words can still become (or are) this value and nothing
    // but a count, unit or courtesy word follows it; false once a word that is not this grammar's
    // vocabulary appears where the value must be (“Set volume nonsense …”) or after a finished
    // value (“… ten. Show chat”). Never a sentence rule; it only marks a malformed or finished
    // value trigger as not unfinished, so a later real owner is searched. — Claude Opus 5.5
    func argumentMayContinue(_ tail: ArraySlice<String>, vocabulary: Set<String>, numbers: Bool = true) -> Bool {
        let words = Array(tail)
        guard !words.isEmpty else { return true }
        if words.count == 1, AdjustmentStep(rawValue: words[0]) != nil { return true }
        func lexical(from index: Int) -> Bool {
            (index..<words.count).allSatisfy { vocabulary.contains(words[$0]) || numbers && CommandNumber.read(words, at: $0) != nil }
        }
        if let parsed = parse(words.joined(separator: " "), words, 0, 0), parsed.end <= words.count {
            return lexical(from: parsed.end)
        }
        return lexical(from: 0)
    }
    static var volumeVocabulary: Set<String> {
        ["to", "two", "too", "plus", "minus", "up", "down", "by", "a", "percent", "per", "cent", "times", "please", "now"]
    }
    static var speedVocabulary: Set<String> { ["to", "two", "too", "standard", "fast", "ultrafast", "ultra"] }
    // OI-178/OI-186: Set zoom's words besides numbers: the optional “to”, the “a hundred and …”
    // parts of a spoken amount, its unit, a count's “times” and courtesy words. A bare “Zoom” prefix
    // followed by “in”/“out” is therefore never an unfinished Set zoom. — Claude Opus 5.5
    static var zoomVocabulary: Set<String> {
        ["to", "two", "too", "a", "hundred", "and", "percent", "per", "cent", "times", "please", "now"]
    }
    static var spotifyPresetVocabulary: Set<String> { ["normal", "lower", "lowered"] }
    mutating func audio(level: Double, seconds: Double, at time: Double) { detector.audio(level: level, seconds: seconds, at: time) }
    mutating func update(_ text: String, at time: Double, timings: [(word: String, start: Double, end: Double)]?,
                         commandSequence: DirectCommandSequence? = nil, occurrenceTimings: SpeechOccurrenceTimings? = nil) {
        let next = PhraseMatcher.words(text)
        let common = zip(words, next).prefix { $0 == $1 }.count
        var suffix = 0
        while suffix < min(words.count, next.count) - common,
              words[words.count - suffix - 1] == next[next.count - suffix - 1] { suffix += 1 }
        let suffixStart = words.count - suffix, shift = next.count - words.count
        occurrenceClock = (occurrenceTimings ?? .init(spans: timings ?? [])).aligned(with: next)
        let timed = occurrenceClock.spans.contains { $0.end > $0.start } || !occurrenceClock.nativePoints.isEmpty
        let ambiguousRemoval = next.count < words.count && admitted.filter({ !$0.cancelled && !$0.finalized }).count > 1 && !timed
        for index in admitted.indices {
            if ambiguousRemoval { admitted[index].cancelled = true; continue }
            if admitted[index].audio != nil, timed { continue }
            let prefix = admitted[index].prefix
            if prefix.upperBound <= common { continue }
            if prefix.lowerBound >= suffixStart {
                admitted[index].prefix = (prefix.lowerBound + shift)..<(prefix.upperBound + shift)
                admitted[index].range = nil
            } else { admitted[index].cancelled = true }
        }
        self.text = text; words = next; self.timings = timings; sequence = commandSequence
        detector.update(text, at: time, timings: timings, commandSequence: commandSequence, occurrenceTimings: occurrenceTimings)
    }
    mutating func endUtterance() {
        let last = words.count - 1
        // LITERAL POLICY: a written stop at an incomplete final no longer refuses a value that
        // a real later word completes; the measured recording endpoint still decides. — Claude Opus 5.5
        let measuredEnd = last >= 0
            && occurrenceClock.hasMeasuredWords(in: last..<(last + 1)) ? occurrenceClock.spans[last].end : nil
        for index in admitted.indices where !admitted[index].pendingEnding {
            admitted[index].finalized = true
            admitted[index].incompleteFinalEnd = admitted[index].value == nil ? measuredEnd : nil
        }
    }
    mutating func cancelPending(prefixes: [PhrasePattern], endPatterns: [PhrasePattern]) {
        let prefixes = recognitionPrefixes(prefixes)
        detector.cancelPending(patterns: prefixes, endPatterns: endPatterns)
        guard let end = endPatterns.flatMap({ $0.matches(in: words, timings: timings) }).map(\.end).max() else { return }
        for index in admitted.indices where admitted[index].prefix.upperBound <= end { admitted[index].cancelled = true }
    }
    mutating func poll(at time: Double, prefixes: [PhrasePattern], freshWordsFrom: Int = 0, utteranceEnded: Bool = false, onDecision: ((String) -> Void)? = nil) -> [Command] {
        // F2 may resolve on a real final or decoded progress without changing words. Re-poll
        // only an actual unfinished competing trigger; completed values remain revision-only.
        // Found by GPT-6.2 Astra; fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        guard checkedText != text || detector.hasPendingLongerPhrase || waitingForEnding else { return [] }
        waitingForEnding = false
        let owners = recognitionOwners(prefixes)
        let prefixes = owners.map(\.pattern)
        guard let first = prefixes.first else { return [] }
        checkedText = text
        let prefixesByPosition = ranges(prefixes)
        for index in admitted.indices where !admitted[index].cancelled {
            if let audio = admitted[index].audio, timings?.map(\.word) == words {
                let matches = prefixesByPosition.filter { prefixAudio($0).map { SpeechOccurrenceTimings.overlaps($0, audio) } == true }
                guard matches.count == 1 else { admitted[index].cancelled = true; continue }
                if admitted[index].prefix != matches[0] { admitted[index].range = nil }
                admitted[index].prefix = matches[0]
            }
            if let range = prefixesByPosition.first(where: { $0.lowerBound == admitted[index].prefix.lowerBound && $0.overlaps(admitted[index].prefix) }) {
                admitted[index].prefix = range
            }
        }
        if detector.poll(at: time, phrase: first.text, similar: first.similar,
                         patterns: prefixes, directOnly: true, collectOccurrences: true, utteranceEnded: utteranceEnded,
                         onDecision: { decision, _, _ in onDecision?("prefix_" + decision) }) {
            for occurrence in detector.occurrences {
                if let prefix = prefixesByPosition.first(where: { $0.overlaps(occurrence.words) }),
                   !admitted.contains(where: { !$0.cancelled && $0.prefix.overlaps(prefix) }) {
                    admitted.append(Occurrence(prefix: prefix, audio: prefixAudio(prefix)))
                }
            }
        }
        let candidates = commands(prefixes: owners)
        var result: [Command] = []
        for index in admitted.indices {
            var occurrence = admitted[index]
            guard !occurrence.cancelled, !occurrence.finalized || occurrence.incompleteFinalEnd != nil else { continue }
            // Surrounding words never veto the complete value (formerly a second context check).
            guard let candidate = candidates.first(where: { $0.range.lowerBound == occurrence.prefix.lowerBound }) else {
                onDecision?("no_valid_value")
                if let previous = occurrence.value, words.count > freshWordsFrom {
                    admitted[index].cancelled = true
                    result.append(Command(id: occurrence.id, value: previous, range: occurrence.prefix,
                        pattern: PhrasePattern(text: words[occurrence.prefix].joined(separator: " "), similar: false), revised: true, invalid: true))
                }
                continue
            }
            // R9 (Astra finding 2): the admitted prefix passed shared ownership when it was heard,
            // but a revision can complete a span that another action owns, for example “Set volume”
            // revised to “Set volume 40” when “Set volume 40” is also another command's registered
            // phrase. Recheck the complete span with the parser's own owner before any value is
            // applied. With no earlier admitted value, the losing value is withdrawn: no receipt and
            // no cue. After an admitted value (a reservation, not proof of a completed write), the
            // revised words are never authority for another effect: the earlier receipt is
            // invalidated rather than retargeted. Found by GPT-6.2 Astra; fixed by
            // Claude Opus 5.5. — Claude Opus 5.5
            if let sequence, !candidate.owner.isEmpty {
                let ownership = sequence.ownership(of: candidate.range, owner: candidate.owner)
                if ownership != .owned {
                    onDecision?(ownership == .conflict ? "rejected_conflict" : "rejected_owned")
                    admitted[index].cancelled = true
                    if let previous = occurrence.value {
                        result.append(Command(id: occurrence.id, value: previous, range: occurrence.range ?? occurrence.prefix,
                            pattern: candidate.pattern, revised: true, invalid: true))
                    }
                    continue
                }
            }
            if let end = occurrence.incompleteFinalEnd {
                // A model end can fall inside a natural pause. Only a formerly
                // unanswered prefix and an actual word after that exact recording
                // endpoint can complete it. Measure the full request on real audio.
                let physical = occurrenceClock.spans
                guard occurrenceClock.hasMeasuredWords(in: candidate.range),
                      let oldLast = candidate.range.last(where: { abs(physical[$0].end - end) <= 1e-9 }),
                      oldLast + 1 < candidate.range.upperBound, physical[oldLast + 1].start >= end,
                      PhraseMatcher.closeInTime(start: candidate.range.lowerBound, end: candidate.range.upperBound,
                                                tokens: words, timings: physical) else { continue }
                occurrence.finalized = false
                occurrence.incompleteFinalEnd = nil
            }
            if occurrence.value == nil, let origin = owners.first(where: { $0.origin.ownerKey == candidate.owner })?.origin,
               !detector.endingAllows(origin.endKey, range: candidate.range, valueCountWords: candidate.countWords) {
                waitingForEnding = true; admitted[index].pendingEnding = true; continue
            }
            occurrence.pendingEnding = false
            guard
                  occurrence.value != candidate.value || occurrence.count != candidate.count || occurrence.range != candidate.range else { continue }
            let revised = occurrence.value != nil
            occurrence.value = candidate.value; occurrence.count = candidate.count; occurrence.range = candidate.range; admitted[index] = occurrence
            onDecision?("accepted_value")
            // Count words can revise a root even when the value range is entirely
            // in the old generation. Only the detector's contributing fresh words
            // can authorize a revision after rotation.
            guard !revised || candidate.range.upperBound + candidate.countWords > freshWordsFrom else { continue }
            result.append(Command(id: occurrence.id, value: candidate.value, range: candidate.range, pattern: candidate.pattern, count: candidate.count, revised: revised,
                                  trigger: candidate.trigger, owner: candidate.owner, exactTrigger: candidate.exactTrigger,
                                  finalizationWait: detector.finalizationWait(over: occurrence.prefix)))
        }
        return result
    }

    private func ranges(_ prefixes: [PhrasePattern]) -> [Range<Int>] {
        var unique: Set<Range<Int>> = []
        for prefix in prefixes {
            for match in prefix.matches(in: words, timings: timings) { unique.insert(match.start..<match.end) }
        }
        let matches: [Range<Int>] = unique.sorted {
            if $0.lowerBound == $1.lowerBound { return $0.upperBound > $1.upperBound }
            return $0.lowerBound < $1.lowerBound
        }
        var result: [Range<Int>] = []
        for range in matches where !result.contains(where: { $0.overlaps(range) }) { result.append(range) }
        return result
    }
    private func prefixAudio(_ range: Range<Int>) -> ClosedRange<Double>? {
        occurrenceClock.hasMeasuredWords(in: range) ? occurrenceClock.audioRange(in: range) : nil
    }
    // Match configured spelling forms individually. The general matcher prefers
    // an exact short prefix, which can otherwise hide its longer “… to” form.
    private func recognitionPrefixes(_ prefixes: [PhrasePattern]) -> [PhrasePattern] {
        recognitionOwners(prefixes).map(\.pattern)
    }
    // Each recognition form with the registered prefix it spells. A dictionary spelling keeps
    // that prefix's slot, so shared ownership never treats it as a different command. — Claude Opus 5.5
    // R9 (Astra typed-value review, exact first): a registered prefix is its own exact owner even
    // when an earlier prefix's dictionary already lists the same spelling (“Change volume” as a
    // spelling of “Set volume” and as an explicit alias). The explicit entry takes the spelling's
    // place, so the result no longer depends on enumeration order; positions are unchanged.
    // — Claude Opus 5.5
    private func recognitionOwners(_ prefixes: [PhrasePattern]) -> [(pattern: PhrasePattern, origin: PhrasePattern)] {
        var owners: [(pattern: PhrasePattern, origin: PhrasePattern, explicit: Bool)] = []
        var position: [String: Int] = [:]
        for prefix in prefixes {
            let variants = prefix.similar ? prefix.dictionaries[PhraseList.key(prefix.text)] ?? [] : []
            let forms: [(pattern: PhrasePattern, explicit: Bool)] = [(prefix, true)]
                + variants.map { (pattern: prefix.valuePrefixSpelling($0), explicit: false) }
            for form in forms {
                let key = PhraseList.key(form.pattern.text)
                if let at = position[key] {
                    if form.explicit && !owners[at].explicit { owners[at] = (form.pattern, prefix, true) }
                    continue
                }
                position[key] = owners.count
                owners.append((form.pattern, prefix, form.explicit))
            }
        }
        return owners.map { (pattern: $0.pattern, origin: $0.origin) }
    }

    private func commands(prefixes: [(pattern: PhrasePattern, origin: PhrasePattern)]) -> [Command] {
        // One candidate per complete range. R9 (exact first): when two spellings parse to the
        // same range, the registered wording's own trigger is kept, whatever the order. — Claude Opus 5.5
        var seen: [Range<Int>: Int] = [:], kept: [Command] = []
        let candidates = prefixes.filter { !$0.pattern.awaitsCustomArgumentContinuation(words) }.flatMap { owner in
            owner.pattern.matches(in: words, timings: timings).map { (match: $0, origin: owner.origin) }
        }.compactMap { item -> Command? in
            let match = item.match
            guard let parsed = parse(text, words, match.end, match.start), parsed.end > match.end, parsed.end <= words.count else { return nil }
            let range = match.start..<parsed.end
            guard PhraseMatcher.closeInTime(start: range.lowerBound, end: range.upperBound, tokens: words, timings: timings) else { return nil }
            let requested: Int, countWords: Int
            if case .value(let value, let used) = CommandRepetition.count(in: words, after: parsed.end), words[parsed.end + used - 1] == "times" { requested = value; countWords = used }
            else { requested = 1; countWords = 0 }
            let trigger = match.start..<match.end
            return Command(id: UUID(), value: parsed.value, range: range,
                           pattern: PhrasePattern(text: words[range].joined(separator: " "), similar: false), count: requested, countWords: countWords,
                           trigger: trigger, owner: item.origin.ownerKey,
                           exactTrigger: words[trigger].elementsEqual(PhraseMatcher.words(item.origin.text)),
                           argumentStart: parsed.start, signUTF16: parsed.signUTF16)
        }
        for command in candidates {
            if let at = seen[command.range] {
                if command.exactTrigger && !kept[at].exactTrigger { kept[at] = command }
                continue
            }
            seen[command.range] = kept.count
            kept.append(command)
        }
        // “Set light brightness” contains its shorter “Light brightness”
        // alias. The timer has to settle the same span the detector admits.
        // Keep unrelated commands and other owners in the conflict check.
        if prefixes.first?.origin.registeredSlot?.isHueControl == true, kept.count > 1 {
            return kept.filter { candidate in
                !kept.contains { other in
                    other.owner == candidate.owner && other.range.upperBound == candidate.range.upperBound
                        && other.range.lowerBound < candidate.range.lowerBound
                }
            }
        }
        return kept
    }
    // Reuse this command's actual argument parser when deriving shared boundaries;
    // an incomplete prefix cannot delimit another command. No admission/state change.
    // — GPT-6.1 Sol
    func completeArgumentRanges(in text: String, timings: [(word: String, start: Double, end: Double)]?,
                                prefixes: [PhrasePattern]) -> [Range<Int>] {
        completeArguments(in: text, timings: timings, prefixes: prefixes).map(\.range)
    }
    // R9 (Astra finding 2): the same parsed values with their real owner, originating trigger
    // and match kind, so the shared resolver never guesses an owner from an earlier trigger
    // that merely starts at the same word. — Claude Opus 5.5
    func completeArguments(in text: String, timings: [(word: String, start: Double, end: Double)]?,
                           prefixes: [PhrasePattern]) -> [DirectCommandSequence.Argument] {
        var frame = Self(parse: parse, argumentIsPresentable: argumentIsPresentable)
        frame.text = text; frame.words = PhraseMatcher.words(text); frame.timings = timings
        return frame.commands(prefixes: frame.recognitionOwners(prefixes)).compactMap { command in
            command.trigger.map { DirectCommandSequence.Argument(range: command.range, trigger: $0, owner: command.owner, exact: command.exactTrigger) }
        }
    }
    // OI-196: the same complete values, as their meaningful argument for the transcript: trigger,
    // value words from the parser's own start (“to” stays neutral) and its validated sign. A prefix
    // still awaiting its value, or a malformed one, has no command here and so no argument colour.
    // No timing is read, as for the existing highlight sequence. — Claude Opus 5.5
    func presentedArguments(in text: String, prefixes: [PhrasePattern]) -> [CommandArgumentSpan] {
        var frame = Self(parse: parse, argumentIsPresentable: argumentIsPresentable)
        frame.text = text; frame.words = PhraseMatcher.words(text); frame.timings = nil
        return frame.commands(prefixes: frame.recognitionOwners(prefixes)).compactMap { command in
            guard argumentIsPresentable(command.value), let trigger = command.trigger, let start = command.argumentStart,
                  trigger.upperBound <= start, start < command.range.upperBound else { return nil }
            return CommandArgumentSpan(trigger: trigger, argument: start..<command.range.upperBound,
                                       signUTF16: command.signUTF16, owner: command.owner)
        }
    }
}

typealias SpotifyVolumePhrase = SpokenValuePhrase<Int>

extension SpokenValuePhrase.Command where Value == Int {
    var volume: Int { value }
}

extension SpokenValuePhrase where Value == Int {
    // Extraction of the original Spotify numeric/unit/sign validation; existing
    // callers keep SpotifyVolumePhrase() and its volume result. — GPT-6.1 Sol
    init() { self.init(parse: Self.parseVolume) }
    // The grammar now lives in VolumeCommandGrammar; this keeps the legacy absolute-only entry.
    // It shares the full-command operator check and accepts only an unsigned absolute level,
    // exactly the values the former absolute-only parser accepted. — Claude Opus 5.5
    fileprivate static func parseVolume(_ text: String, _ words: [String], _ start: Int, _ prefixStart: Int) -> Parsed? {
        guard let parsed = VolumeCommandGrammar.parseArgument(text, words, start, prefixStart: prefixStart),
              case .absolute(let value) = parsed.value else { return nil }
        return (value, parsed.end, parsed.start, parsed.signUTF16)
    }
}


// Relative amounts share the existing occurrence and numeric-boundary guards.
// The legacy Int parser stays absolute for existing callers. — GPT-6.1 Sol
// Spotify, Output and YouTube/Video volume all use this one shared grammar. — Claude Opus 5.5
typealias VolumeCommandPhrase = SpokenValuePhrase<VolumeAdjustment>
typealias OutputCommandVolumePhrase = VolumeCommandPhrase
extension SpokenValuePhrase where Value == VolumeAdjustment {
    init() { self.init(parse: Self.parseAdjustment) }
    fileprivate static func parseAdjustment(_ text: String, _ words: [String], _ start: Int, _ prefixStart: Int) -> Parsed? {
        VolumeCommandGrammar.parseArgument(text, words, start, prefixStart: prefixStart).map { ($0.value, $0.end, $0.start, $0.signUTF16) }
    }
}


typealias ChatSpeedPhrase = SpokenValuePhrase<CodexSpeed>

extension SpokenValuePhrase where Value == CodexSpeed {
    // “Set speed” takes a named choice, never a model change or an implicit default.
    // Revisions share the original command receipt just like Spotify volume. — GPT-6.1 Sol
    init() { self.init { _, words, start, _ in
        var at = start
        if ["to", "two", "too"].contains(words[safe: at] ?? "") { at += 1 }
        let speed: CodexSpeed, end: Int
        switch words[safe: at] {
        case "standard": speed = .standard; end = at + 1
        case "fast": speed = .fast; end = at + 1
        case "ultrafast": speed = .ultrafast; end = at + 1
        case "ultra" where words[safe: at + 1] == "fast": speed = .ultrafast; end = at + 2
        default: return nil
        }
        return (speed, end, at, nil)
    } }
}

// OI-178/OI-186 (Chrome Zoom, Ethan's contract of 8 December 2026): absolute “Set zoom N” means
// “make the front app's zoom exactly N percent”. This is only the spoken grammar; GateModel's zoom
// owner (requestAbsoluteZoom / reviseAbsoluteZoom) decides the target app, refuses amounts Chrome
// can't show and refuses apps without a supported exact zoom. Its own value type (not a bare Int)
// keeps it apart from the legacy `SpokenValuePhrase<Int>` Spotify parser's `init()`. — Claude Opus 5.5
struct SpokenZoomPercent: Equatable {
    let percent: Int
}
typealias SetZoomPhrase = SpokenValuePhrase<SpokenZoomPercent>

extension SpokenValuePhrase where Value == SpokenZoomPercent {
    init() { self.init(parse: Self.parseZoom, argumentIsPresentable: { ZoomAmount.supportedChromeFactors.contains(Double($0.percent) / 100) }) }
    // Accepted, after the trigger (“Set zoom”, or a spelling such as “Zoom” / “Set the zoom to”):
    //   - an optional “to” (or its mishearings “two”/“too”), skipped only when an amount follows it,
    //     exactly like the volume grammar, so “Set zoom two hundred” stays 200;
    //   - a positive whole number, as digits or words up to “nine hundred and ninety nine”
    //     (ZoomAmount.read). Zero has no meaning as a zoom and is no value at all;
    //   - an optional “percent” / “per cent”, which belongs to the argument (highlighted with it).
    // Refused (no value, so nothing runs and nothing is highlighted): a written sign before or
    // inside the amount (“Set zoom -5”, which the word tokenizer would otherwise read as 5), a
    // decimal or a second number straight after it (“12.5”, “150 200”), and a unit or word that
    // makes it a different request (“150 times” without a count, “150 seconds”). An amount outside
    // Chrome's 25–500% is still a value here: the zoom owner refuses it with the actual number,
    // rather than this parser silently dropping what was said. Literal policy (6 December 2026):
    // other speech may follow the complete amount (“Set zoom 150 and open Safari”).
    // Returns the value, the first word after the argument, the argument's first word (after any
    // “to”, so the connector stays neutral in the transcript) and no sign. — Claude Opus 5.5
    fileprivate static func parseZoom(_ text: String, _ words: [String], _ start: Int, _ prefixStart: Int) -> Parsed? {
        guard words.indices.contains(start) else { return nil }
        var valueStart = start
        if ["to", "two", "too"].contains(words[start]), ZoomAmount.read(words, at: start + 1) != nil { valueStart = start + 1 }
        guard let amount = ZoomAmount.read(words, at: valueStart), amount.value > 0 else { return nil }
        let amountEnd = valueStart + amount.words
        var end = amountEnd
        var hasUnit = false
        if words[safe: end] == "percent" { end += 1; hasUnit = true }
        else if words[safe: end] == "per", words[safe: end + 1] == "cent" { end += 2; hasUnit = true }
        // A final “per” is a “per cent” still being recognized (the volume grammar does the same),
        // so the value stays stable while the next word arrives.
        else if words[safe: end] == "per", end + 1 == words.count { end += 1 }
        if end < words.count {
            // A repeat count (“three times”) is the scheduler's; Set zoom needs the explicit
            // “times” (PhraseSlot.repeatCountRequiresTimes). After a unit, a final bare number may
            // still become “N times”, so it waits rather than refusing.
            var repeated = false
            if case .value(_, let used) = CommandRepetition.count(in: words, after: end) { repeated = words[end + used - 1] == "times" }
            let pendingCount = hasUnit && CommandNumber.read(words, at: end).map { end + $0.words == words.count } == true
            guard repeated || pendingCount
                    || (ZoomAmount.read(words, at: end) == nil && !refusedFollowers.contains(words[end])) else { return nil }
        }
        guard writtenSignsAbsent(text, words, from: start, valueStart: valueStart, amountEnd: amountEnd, end: end) else { return nil }
        return (SpokenZoomPercent(percent: amount.value), end, valueStart, nil)
    }
    // Words straight after the amount that turn it into something else. Same list as the volume
    // grammar's private `invalidUnits` (kept separate so neither grammar's changes move the other).
    private static var refusedFollowers: Set<String> {
        ["hundred", "thousand", "point", "times", "percent", "per", "of", "second", "seconds", "sec", "secs", "minute",
         "minutes", "hour", "hours", "dollars", "pounds", "euros", "decibels", "db"]
    }
    // The tokenizer drops “-” and “+”, so a sign is only visible in the original text between words.
    // No sign may sit before the optional “to” or the amount, inside the amount (except the plain
    // hyphen of “twenty-five”) or before its unit, and none may dangle after it or lead into another
    // number (“150 - 20”). False also when the text's words can't be lined up with `words`, which
    // refuses rather than guesses (the volume grammar does the same). — Claude Opus 5.5
    private static func writtenSignsAbsent(_ text: String, _ words: [String], from start: Int, valueStart: Int,
                                           amountEnd: Int, end: Int) -> Bool {
        let source = text as NSString
        let spans = zoomWordExpression.matches(in: text, range: NSRange(location: 0, length: source.length)).map(\.range)
        guard spans.count == words.count, start <= valueStart, valueStart < amountEnd, amountEnd <= end, end <= words.count else { return false }
        let signs: Set<Character> = ["-", "−", "+"]
        func gap(before index: Int) -> String {
            let from = index > 0 ? NSMaxRange(spans[index - 1]) : 0
            return source.substring(with: NSRange(location: from, length: spans[index].location - from))
        }
        for index in start...valueStart where gap(before: index).contains(where: signs.contains) { return false }
        for index in (valueStart + 1)..<end {
            let between = gap(before: index)
            if index < amountEnd, between == "-" { continue }
            if between.contains(where: signs.contains) { return false }
        }
        let trailing = end < words.count ? gap(before: end) : source.substring(from: NSMaxRange(spans[end - 1]))
        if trailing.contains(where: signs.contains), end == words.count || ZoomAmount.read(words, at: end) != nil { return false }
        return true
    }
}
// The same word pattern VolumeCommandGrammar uses to line text up with PhraseMatcher's words.
private let zoomWordExpression = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}]+")

// REGRESSION F6/G4 (R12; Claude Fable 5.2 F6 and Gemini 4 Neon G4, reproduced by GPT-6.2 Astra's R10
// witness): the one source of typed value arguments (the real Spotify, Output and YouTube/Video
// volume parsers and the named speed parser, each with its own owner, trigger and match kind).
// GateModel's shared command sequence and the transcript highlighter both read it, so “Rewind video
// twenty set volume fifty” closes the unitless rewind at the typed Set volume argument in admission
// and in both the cached and uncached highlight, instead of a second sequence without arguments. A
// highlighted span is still only “heard”; admission, its receipt and the effect stay separate.
// Owning tests: Tests/ValueOwnershipTests.swift F6/G4. — Claude Opus 5.5
// “Light brightness plus ten” and “light colour minus ten” both take
// signed amounts. Only colour also accepts a named shade. Keep the amount,
// ownership and transcript boundaries on the same path as spoken volume.
enum HueColour: String, CaseIterable {
    case red, orange, amber, yellow, lime, green, mint, turquoise, teal, cyan, blue, indigo, violet, purple, pink, magenta, white
    case warm = "warm white", cool = "cool white"

    var xy: [Double] {
        switch self {
        case .red: [0.69, 0.30]
        case .orange: [0.58, 0.40]
        case .amber: [0.53, 0.44]
        case .yellow: [0.44, 0.52]
        case .lime: [0.36, 0.58]
        case .green: [0.18, 0.70]
        case .mint: [0.24, 0.42]
        case .turquoise: [0.17, 0.39]
        case .teal: [0.19, 0.34]
        case .cyan: [0.16, 0.30]
        case .blue: [0.155, 0.065]
        case .indigo: [0.19, 0.08]
        case .violet: [0.25, 0.12]
        case .purple: [0.30, 0.14]
        case .pink: [0.42, 0.235]
        case .magenta: [0.38, 0.17]
        case .white: [0.3127, 0.329]
        case .warm: [0.459, 0.410]
        case .cool: [0.30, 0.31]
        }
    }
}

enum HueChange: Equatable {
    case level(VolumeAdjustment), shade(HueColour), rotate(Int), history(AdjustmentStep)
    var receipt: String {
        switch self {
        case .level(let value): value.receiptTarget
        case .shade(let shade): shade.rawValue
        case .rotate(let delta): VolumeAdjustment.relative(delta).receiptTarget
        case .history(let step): step.rawValue
        }
    }
    static func fromReceipt(_ value: String, slot: PhraseSlot) -> Self? {
        guard slot.isHueControl else { return nil }
        if let direction = AdjustmentStep(rawValue: value) { return .history(direction) }
        if slot == .lightColourPhrase, let name = HueColour(rawValue: value) { return .shade(name) }
        guard let amount = VolumeAdjustment.receipt(value), amount.amount != 0 else { return nil }
        if slot == .lightBrightnessPhrase { return .level(amount) }
        return amount.isRelative ? .rotate(amount.amount) : nil
    }
}

typealias HuePhrase = SpokenValuePhrase<HueChange>
extension SpokenValuePhrase where Value == HueChange {
    init(hue slot: PhraseSlot) {
        precondition(slot.isHueControl)
        self.init(parse: { text, words, start, prefix in
            guard words.indices.contains(start) else { return nil }
            if let step = AdjustmentStep(rawValue: words[start]),
               VolumeCommandGrammar.unsignedWord(text, words, at: start, prefixStart: prefix) {
                return (.history(step), start + 1, start, nil)
            }
            if slot == .lightColourPhrase {
                let first = start + (words[start] == "to" ? 1 : 0)
                if words.indices.contains(first) {
                    let end = first + (["warm", "cool"].contains(words[first]) ? 2 : 1)
                    if end <= words.count, let shade = HueColour(rawValue: words[first..<end].joined(separator: " ")),
                       (start..<end).allSatisfy({ VolumeCommandGrammar.unsignedWord(text, words, at: $0, prefixStart: prefix) }) {
                        return (.shade(shade), end, first, nil)
                    }
                }
            }
            guard let number = VolumeCommandGrammar.parseArgument(text, words, start, prefixStart: prefix),
                  let change = HueChange.fromReceipt(number.value.receiptTarget, slot: slot) else { return nil }
            return (change, number.end, number.start, number.signUTF16)
        })
    }
}

enum ValueArgumentEvidence {
    static func arguments(in text: String, timings: [(word: String, start: Double, end: Double)]? = nil,
                          patterns: [PhrasePattern]) -> [DirectCommandSequence.Argument] {
        func owned(_ slot: PhraseSlot) -> [PhrasePattern] { patterns.filter { $0.registeredSlot == slot } }
        let lighting = PhraseSlot.allCases.filter(\.isHueControl).flatMap { slot in
            HuePhrase(hue: slot).completeArguments(in: text, timings: timings, prefixes: owned(slot))
        }
        return lighting + SpotifyCommandVolumePhrase().includingHistory().completeArguments(in: text, timings: timings, prefixes: owned(.spotifyVolumePhrase))
            + OutputCommandVolumePhrase().includingHistory().completeArguments(in: text, timings: timings, prefixes: owned(.outputVolumePhrase))
            + VolumeCommandPhrase().includingHistory().completeArguments(in: text, timings: timings, prefixes: owned(.youtubeVolumePhrase))
            + ChatSpeedPhrase().includingHistory().completeArguments(in: text, timings: timings, prefixes: owned(.setSpeedPhrase))
            + SetZoomPhrase().includingHistory().completeArguments(in: text, timings: timings, prefixes: owned(.setZoomPhrase))
    }
    // OI-196: the same real parsers (Set zoom joined them for OI-178/OI-186), reporting each complete value's meaningful argument for
    // the transcript's shared argument colour. Presentation only. — Claude Opus 5.5
    static func presented(in text: String, patterns: [PhrasePattern]) -> [CommandArgumentSpan] {
        func owned(_ slot: PhraseSlot) -> [PhrasePattern] { patterns.filter { $0.registeredSlot == slot } }
        let lighting = PhraseSlot.allCases.filter(\.isHueControl).flatMap { slot in
            HuePhrase(hue: slot).presentedArguments(in: text, prefixes: owned(slot))
        }
        return lighting + SpotifyCommandVolumePhrase().includingHistory().presentedArguments(in: text, prefixes: owned(.spotifyVolumePhrase))
            + OutputCommandVolumePhrase().includingHistory().presentedArguments(in: text, prefixes: owned(.outputVolumePhrase))
            + VolumeCommandPhrase().includingHistory().presentedArguments(in: text, prefixes: owned(.youtubeVolumePhrase))
            + ChatSpeedPhrase().includingHistory().presentedArguments(in: text, prefixes: owned(.setSpeedPhrase))
            + SetZoomPhrase().includingHistory().presentedArguments(in: text, prefixes: owned(.setZoomPhrase))
    }
}

// R9 (Astra finding 1): each value owner's continuation grammar, built from its real parser and
// shared by GateModel's continuation forms and their tests. Nil: the slot's argument accepts any
// words (a title, app name or rewind duration). — Claude Opus 5.5
enum ValueArgumentContinuation {
    static func predicate(for slot: PhraseSlot) -> ((ArraySlice<String>) -> Bool)? {
        switch slot {
        case .lightBrightnessPhrase, .lightColourPhrase:
            let phrase = HuePhrase(hue: slot)
            var words = HuePhrase.volumeVocabulary
            if slot == .lightColourPhrase {
                words.formUnion(HueColour.allCases.flatMap { PhraseMatcher.words($0.rawValue) })
            }
            return { phrase.argumentMayContinue($0, vocabulary: words) }
        case .outputVolumePhrase, .youtubeVolumePhrase:
            let volume = VolumeCommandPhrase()
            return { volume.argumentMayContinue($0, vocabulary: VolumeCommandPhrase.volumeVocabulary) }
        case .spotifyVolumePhrase:
            let spotify = SpotifyCommandVolumePhrase()
            let vocabulary = VolumeCommandPhrase.volumeVocabulary.union(VolumeCommandPhrase.spotifyPresetVocabulary)
            return { spotify.argumentMayContinue($0, vocabulary: vocabulary) }
        case .setSpeedPhrase:
            let speed = ChatSpeedPhrase()
            return { speed.argumentMayContinue($0, vocabulary: VolumeCommandPhrase.speedVocabulary, numbers: false) }
        // OI-178/OI-186: Set zoom's own amount grammar, with spoken and written numbers. — Claude Opus 5.5
        case .setZoomPhrase:
            let zoom = SetZoomPhrase()
            return { zoom.argumentMayContinue($0, vocabulary: VolumeCommandPhrase.zoomVocabulary) }
        default: return nil
        }
    }
}

// The presets and percentages share the same admitted occurrence, revisions and receipt.
// “Normal” is a saved pre-Voice level, never a factory percentage. — GPT-6.1 Sol
enum SpotifyVolumeChoice: Equatable {
    case percent(Int), relative(Int), preset(SpotifyVolumePreset)
    var isRelative: Bool { if case .relative = self { return true }; return false }
    var receiptTarget: String {
        switch self { case .percent(let value): return String(value); case .relative(let value): return VolumeAdjustment.relative(value).receiptTarget; case .preset(let preset): return preset.rawValue }
    }
}
typealias SpotifyCommandVolumePhrase = SpokenValuePhrase<SpotifyVolumeChoice>
extension SpokenValuePhrase where Value == SpotifyVolumeChoice {
    init() { self.init { text, words, start, prefixStart in
        if let parsed = VolumeCommandGrammar.parseArgument(text, words, start, prefixStart: prefixStart) {
            switch parsed.value {
            case .absolute(let value): return (.percent(value), parsed.end, parsed.start, parsed.signUTF16)
            case .relative(let value): return (.relative(value), parsed.end, parsed.start, parsed.signUTF16)
            }
        }
        guard words.indices.contains(start),
              VolumeCommandGrammar.unsignedWord(text, words, at: start, prefixStart: prefixStart) else { return nil }
        switch words[start] {
        case "normal": return (.preset(.normal), start + 1, start, nil)
        case "lower", "lowered": return (.preset(.lowered), start + 1, start, nil)
        default: return nil
        }
    } }
}

// Keep the suffix inside the value parser so the prefix, complete span,
// revision, command timing and highlight all refer to the same occurrence.
enum SpokenAdjustment<Value: Equatable>: Equatable {
    case value(Value)
    case step(AdjustmentStep)
}

extension SpokenValuePhrase {
    func includingHistory() -> SpokenValuePhrase<SpokenAdjustment<Value>> {
        let parseValue = parse
        let present = argumentIsPresentable
        return .init(parse: { text, words, start, prefix in
            if words.indices.contains(start), let step = AdjustmentStep(rawValue: words[start]),
               VolumeCommandGrammar.unsignedWord(text, words, at: start, prefixStart: prefix) {
                return (.step(step), start + 1, start, nil)
            }
            guard let normal = parseValue(text, words, start, prefix) else { return nil }
            return (.value(normal.value), normal.end, normal.start, normal.signUTF16)
        }, argumentIsPresentable: { input in
            if case .value(let value) = input { return present(value) }
            return true
        })
    }
}
