import Foundation

// Ethan's "Switch app Chrome", "Open Safari" and "Zoom in". Pure parsing, matching and planning
// live here so tests never touch running apps, the file system or the keyboard.

enum ZoomDirection: String, CaseIterable, Hashable {
    case zoomIn, zoomOut
    var slot: PhraseSlot { self == .zoomIn ? .zoomInPhrase : .zoomOutPhrase }
    var title: String { self == .zoomIn ? "zoom in" : "zoom out" }
}

enum AppCommandKind: String, Equatable {
    case switchApp, openApp
    var slot: PhraseSlot {
        switch self {
        case .switchApp: return .switchAppPhrase
        case .openApp: return .openAppPhrase
        }
    }
}

struct AppCommandCandidate: Equatable {
    let kind: AppCommandKind
    let name: String            // The spoken app name, as heard.
    let bare: Bool              // "Open Safari" without the "app" word: needs a confident match.
    var wordRange: Range<Int>? = nil
    var measuredNameWait = 0.0
    let alternateName: String?  // "Open app store" can also mean the App Store.
    // Eligibility for later count revisions belongs to this occurrence.
    // Found by Claude Opus 5.5. Fixed by GPT-6.2 Astra.
    var admittedImmediately = false

    // Exact installed names and saved aliases win: “Live 12” remains an app name.
    // Only a whole valid suffix after a confidently known app can become a repeat count. — GPT-6.1 Sol
    func separatingCount(among apps: [AppCandidate], spellings: AppNameSpellings) -> Self {
        switch AppResolver.resolve(name, among: apps, allowFuzzy: false, spellings: spellings) {
        case .match, .ambiguous: return self
        case .none: break
        }
        let words = PhraseMatcher.words(name)
        guard words.count > 1 else { return self }
        for end in 1..<words.count {
            guard case .value(_, let used) = CommandRepetition.count(in: words, after: end), end + used == words.count else { continue }
            let base = words.prefix(end).joined(separator: " ")
            guard case .match = AppResolver.resolve(base, among: apps, allowFuzzy: false, spellings: spellings) else { continue }
            let range = wordRange.map { $0.lowerBound..<($0.upperBound - used) }
            return Self(kind: kind, name: base, bare: bare, wordRange: range, measuredNameWait: measuredNameWait, alternateName: nil)
        }
        return self
    }

    // Timing locates an utterance for Voice's receipt. It isn't part of the app request.
    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.kind == rhs.kind && lhs.name == rhs.name && lhs.bare == rhs.bare && lhs.alternateName == rhs.alternateName
    }
}

// Known catalogue names complete immediately; unresolved names retain their existing settling
// clock. Written stops and sentence gaps never cut a configured prefix or its app-name argument.
// Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
struct AppCommandDetector {
    // Pre-upgrade custom prefixes retain their implicit short form. After migration, the
    // stock Open, Show and Show me rows can each be edited or deleted independently.
    var usesEditableShortForms = false
    static let finalizationSeconds = 0.8
    static let maximumNameWords = 4
    // LITERAL POLICY (Ethan, 6 December 2026): an app prefix counts where it is spoken. The
    // former opener lists (polite words, “again”, the narrower bare list), the quotation test,
    // the direct-address recheck and the discussion-word name test are removed. The catalogue,
    // exact known names, reserved ranges, name timing and finality still decide. A prefix plus
    // name inside a quotation, negation or played-back speech can now open or switch to an app
    // whose name resolves. Punctuation no longer cuts the prefix or app-name argument. — Claude Opus 5.5; GPT-6.1 Sol
    private var context: [String] = []

    // A revised count recheck relocates the same words; no surrounding word decides it.
    func permitsRepeat(in range: Range<Int>, original: AppCommandCandidate) -> Bool {
        range.lowerBound >= 0 && !range.isEmpty && range.upperBound <= context.count
    }
    private var wordTimings: [(word: String, start: Double, end: Double)]?
    private var quiet = 0.0
    private var audioTime: Double?
    private var heardSpeech = false
    private var consumedAudio: [ClosedRange<Double>] = []
    private var occurrenceClock = SpeechOccurrenceTimings()
    private var consumedCount = 0
    // Reserving a later speaker prefix must leave an earlier app request eligible.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    private var consumedUntimed: Set<Int> = []
    private var suppressedStarts: Set<Int> = []
    private var revision = 0
    private var checkedRevision = -1
    private var waiting = false
    private var awaitedCatalogPrefix: (words: [String], audio: ClosedRange<Double>)?
    private var pendingName: (range: Range<Int>, protectedEnd: Int?)?
    var pendingNameRange: Range<Int>? { pendingName?.range }

    init(usesEditableShortForms: Bool = false) { self.usesEditableShortForms = usesEditableShortForms }

    // Word-free evidence for diagnostics: why a prefix was or wasn't admitted.
    struct Evidence: Equatable {
        var leftWords = 0
        var nameWords = 0
        var timing = "none"      // model: real word spans; arrival: synthesized hypothesis times; mixed; none.
        var gapBefore: Double?   // Real gap before the prefix, when both words have model spans.
        var elapsed: Double?     // Pause after the name used for finalization.
    }

    mutating func reset() { self = AppCommandDetector(usesEditableShortForms: usesEditableShortForms) }
    mutating func recheckNames() { checkedRevision = -1 }
    func holdsPendingAppName(containing nested: Range<Int>) -> Bool {
        guard let pendingName, let end = pendingName.protectedEnd else { return false }
        return pendingName.range.lowerBound < nested.lowerBound && end >= nested.upperBound
    }
    private mutating func waitForName(_ range: Range<Int>, protectedEnd: Int?, bare: Bool) {
        let measuredEnd = protectedEnd.flatMap { end -> Int? in
            let request = range.lowerBound..<end
            return occurrenceClock.hasMeasuredWords(in: request)
                && PhraseMatcher.closeInTime(start: request.lowerBound, end: request.upperBound, tokens: context, timings: occurrenceClock.spans) ? end : nil
        }
        pendingName = (range, measuredEnd)
    }
    mutating func audio(level: Double, seconds: Double, at time: Double? = nil) {
        audioTime = time
        if level < 0.02 { quiet += seconds }
        else { heardSpeech = true; quiet = 0 }
    }
    mutating func update(_ text: String, at time: Double, timings: [(word: String, start: Double, end: Double)]? = nil, occurrenceTimings: SpeechOccurrenceTimings? = nil) {
        let words = PhraseMatcher.words(text)
        let timingChanged = timings?.count != wordTimings?.count || zip(timings ?? [], wordTimings ?? []).contains {
            $0.word != $1.word || $0.start != $1.start || $0.end != $1.end
        }
        occurrenceClock = (occurrenceTimings ?? .init(spans: timings ?? [])).aligned(with: words)
        wordTimings = timings
        guard words != context || timingChanged else { return }
        let common = zip(context, words).prefix { $0 == $1 }.count
        suppressedStarts = suppressedStarts.filter { $0 < common }
        context = words; revision += 1
    }
    // End wins over every app command heard so far in this transcript.
    mutating func consumeAll(switchPrefix: PhrasePattern, openPrefix: PhrasePattern) {
        consumeAll(switchPrefixes: [switchPrefix], openPrefixes: [openPrefix])
    }
    mutating func consumeAll(switchPrefixes: [PhrasePattern], openPrefixes: [PhrasePattern]) {
        let found = prefixes(switchPrefixes: switchPrefixes, openPrefixes: openPrefixes)
        for (index, prefix) in found.enumerated() { consume(index: index, start: prefix.start, end: prefix.end) }
        waiting = false; pendingName = nil; checkedRevision = revision
    }
    // A speaker command may start with the generic Switch app prefix. Consume only prefixes
    // inside that accepted command, leaving later app commands in the transcript eligible.
    mutating func consume(overlapping range: Range<Int>, switchPrefixes: [PhrasePattern], openPrefixes: [PhrasePattern]) {
        let found = prefixes(switchPrefixes: switchPrefixes, openPrefixes: openPrefixes)
        for (index, prefix) in found.enumerated() where (prefix.start..<prefix.end).overlaps(range) {
            if !occurrenceClock.hasMeasuredWords(in: prefix.start..<prefix.end) { consumedUntimed.insert(index) }
            if let audio = occurrenceClock.audioRange(in: prefix.start..<prefix.end) {
                if !consumedAudio.contains(where: { SpeechOccurrenceTimings.overlaps($0, audio) }) { consumedAudio.append(audio) }
            } else { suppressedStarts.insert(prefix.start) }
        }
        checkedRevision = -1
    }
    mutating func poll(switchPrefix: PhrasePattern, openPrefix: PhrasePattern,
                       onDecision: ((AppCommandKind, String) -> Void)? = nil) -> [AppCommandCandidate] {
        poll(switchPrefixes: [switchPrefix], openPrefixes: [openPrefix], onDecision: { kind, decision, _ in onDecision?(kind, decision) })
    }
    // Each listed phrase is a prefix for its own section. Only Open app phrases have the bare short
    // form ("Open Safari"); Switch app phrases never gain one.
    // `reserved` lists another command's own phrases (Show voice). Words that form one of them are
    // never an app request, whether or not that command itself was accepted, so "Show voice" can't
    // become "Show" followed by an app named Voice.
    mutating func poll(switchPrefixes: [PhrasePattern], openPrefixes: [PhrasePattern], reserved: [PhrasePattern] = [], reservedAppPrefixes: [PhrasePattern] = [], reservedSwitchPrefixes: [PhrasePattern] = [], nextCommandStart: (Int) -> Int? = { _ in nil }, immediateSwitchNames: @autoclosure () -> [String] = [], nameLookupPending: @autoclosure () -> Bool = false,
                       onDecision: ((AppCommandKind, String, Evidence) -> Void)? = nil,
                       timingControlsSettling: Bool = false,
                       allows: (AppCommandKind, Range<Int>) -> Bool = { _, _ in true }) -> [AppCommandCandidate] {
        guard heardSpeech, checkedRevision != revision || waiting else { return [] }
        checkedRevision = revision; waiting = false; pendingName = nil
        var result: [AppCommandCandidate] = []
        let alignedTimings = wordTimings.flatMap { $0.map(\.word) == context ? $0 : nil }
        let reservedRanges = reserved.flatMap { $0.matches(in: context, timings: wordTimings, forReservation: true) }.map { $0.start..<$0.end }
        let reservedAppStarts = Set(reservedAppPrefixes.flatMap { $0.matches(in: context, timings: wordTimings, forReservation: true) }.map(\.start))
        let reservedSwitchRanges = reservedSwitchPrefixes.flatMap { $0.matches(in: context, timings: wordTimings, forReservation: true) }.map { $0.start..<$0.end }
        let appPrefixes = prefixes(switchPrefixes: switchPrefixes, openPrefixes: openPrefixes)
        for (index, prefix) in appPrefixes.enumerated() {
            // The next prefix can be a word inside the previous unfinished app name.
            if holdsPendingAppName(containing: prefix.start..<prefix.end) { continue }
            if consumedUntimed.contains(index) { continue }
            if suppressedStarts.contains(prefix.start) { continue }
            if let range = occurrenceClock.audioRange(in: prefix.start..<prefix.end) {
                if consumedAudio.contains(where: { SpeechOccurrenceTimings.overlaps($0, range) }) { continue }
            } else if index < consumedCount { continue }
            // Ethan wants this for all apps automatically, with editable spelling overrides.
            // An exact catalog name completes a listed full app prefix without room silence.
            // Bare Open retains its exact-name resolution and existing settling clock.
            // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            // “Show chat” can own bare “Show”, but not the name in “Open app Show Chat”.
            let reservedAppPrefix = reservedAppStarts.contains(prefix.start)
            // Ethan's app-wide literal rule includes line breaks and punctuation inside a
            // prefix or app name. Only app-name grammar/catalogue ownership and the real word
            // clock can complete this argument; a sentence cut cannot discard it.
            // Found by GPT-6.1 Sol. Fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            let scanEnd = context.count
            let show = context[prefix.start] == "show"
            let alternateStart = prefix.kind == .openApp && !prefix.bare && prefix.start + 1 < prefix.end
                && context[prefix.end - 1] == "app" ? prefix.end - 1 : nil
            func alternateName(through end: Int) -> String? {
                guard let start = alternateStart, start < end, end - start <= Self.maximumNameWords + 1 else { return nil }
                let words = Self.trimmed(Array(context[start..<end]), kind: .openApp, show: show)
                return words.count <= Self.maximumNameWords ? words.joined(separator: " ") : nil
            }
            var nameStart = prefix.end
            if !prefix.bare, context[safe: nameStart] == "to" { nameStart += 1 }
            if !prefix.bare || context[prefix.start] != "show", context[safe: nameStart] == "the" { nameStart += 1 }
            // A pause before the required name is inside the command. Silence
            // after a completed name still settles it on the original 0.8s clock.
            var measuredNameWait = 0.0
            var knownNameEnd: Int?, knownAlternateEnd: Int?
            var unfinishedName = nameStart > prefix.end && nameStart == scanEnd
            if nameStart < scanEnd,
               PhraseMatcher.closeInTime(start: prefix.start, end: nameStart + 1, tokens: context, timings: alignedTimings) {
                let keys = Set(immediateSwitchNames().map(AppResolver.key))
                let longest = keys.lazy.map(\.count).max() ?? 0
                var heard = "", exactEnd: Int?
                for index in nameStart..<scanEnd {
                    heard += context[index]
                    if heard.count > longest { break }
                    if keys.contains(heard) { exactEnd = index + 1 }
                }
                unfinishedName = exactEnd == nil && keys.contains { $0 != heard && $0.hasPrefix(heard) }
                if exactEnd == nil, let alternateStart {
                    // “Open app store” can mean the App Store. The alternate keeps the
                    // ordinary name-settling clock, including when its name is already known.
                    let limit = min(scanEnd, alternateStart + Self.maximumNameWords)
                    if nameStart < limit {
                        for end in (nameStart + 1)...limit {
                            if let name = alternateName(through: end), keys.contains(AppResolver.key(name)),
                               PhraseMatcher.closeInTime(start: prefix.start, end: end, tokens: context, timings: alignedTimings) {
                                knownAlternateEnd = end
                            }
                        }
                    }
                    if knownAlternateEnd == nil, let name = alternateName(through: scanEnd) {
                        let key = AppResolver.key(name)
                        unfinishedName = unfinishedName || keys.contains { $0 != key && $0.hasPrefix(key) }
                    }
                }
                if let end = exactEnd {
                    let range = prefix.start..<end, name = context[nameStart..<end]
                    if PhraseMatcher.closeInTime(start: prefix.start, end: end, tokens: context, timings: alignedTimings) {
                        knownNameEnd = end
                        let reserved = reservedAppPrefix || reservedRanges.contains { $0.overlaps(range) } || reservedSwitchRanges.contains { $0.overlaps(prefix.start..<prefix.end) }
                        if (!prefix.bare || timingControlsSettling) && !reserved {
                            guard allows(prefix.kind, range) else { waiting = true; continue }
                            consume(index: index, start: prefix.start, end: end)
                            result.append(.init(kind: prefix.kind, name: name.joined(separator: " "), bare: false, wordRange: range, alternateName: nil, admittedImmediately: true))
                            onDecision?(prefix.kind, "accepted_known_app_without_pause", Self.evidence(prefix: prefix.start, end: end, timings: alignedTimings))
                            continue
                        }
                    }
                }
            }
            // A different configured command can close this name. Inspect the whole catalogue
            // first so command words inside an actual longer app name remain its argument.
            // Explicit app names containing Show Chat retain their existing protected ownership.
            // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            let nameMinimumEnd = max(nameStart + 1, knownNameEnd ?? 0)
            // The shared registry can include a protected title after this detector's clipped
            // text. Its next owner must never index outside the receiving argument buffer.
            // Found by GPT-6.2 Astra; fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            func nextComplete(after offset: Int) -> Int? {
                guard let start = nextCommandStart(offset), start >= offset, start < scanEnd else { return nil }
                return start
            }
            let nextAppStarts = appPrefixes.compactMap { next -> Int? in
                guard next.start >= nameMinimumEnd,
                      prefix.bare || !reservedAppStarts.contains(next.start) else { return nil }
                return next.start
            }
            let nextReservedStarts = (reservedRanges + reservedSwitchRanges).compactMap { range in
                range.lowerBound >= nameMinimumEnd ? range.lowerBound : nil
            }
            let nextCompletedStarts = nextComplete(after: nameMinimumEnd).map { [$0] } ?? []
            let unknownCatalogueName = nameLookupPending() && knownNameEnd == nil && knownAlternateEnd == nil
            let argumentEnd = unfinishedName || unknownCatalogueName ? scanEnd
                : (nextAppStarts + nextReservedStarts + nextCompletedStarts).min() ?? scanEnd
            if unfinishedName,
               PhraseMatcher.closeInTime(start: prefix.start, end: argumentEnd, tokens: context, timings: alignedTimings) {
                // A trailing filler or an incomplete catalog name still needs a name word.
                // Keep it on the physical name clock through a provider reset as well.
                let elapsed = alignedTimings?.last.flatMap { last in audioTime.map { $0 - last.end } } ?? quiet
                let range = prefix.start..<argumentEnd
                let audio = nameStart < argumentEnd && occurrenceClock.hasMeasuredWords(in: range)
                    ? occurrenceClock.audioRange(in: range) : nil
                if CommandPhraseTiming.acceptsContinuationGap(elapsed) {
                    waiting = true
                    let reserved = reservedAppPrefix || reservedRanges.contains { $0.overlaps(range) }
                        || (prefix.kind == .switchApp && reservedSwitchRanges.contains { $0.overlaps(prefix.start..<prefix.end) })
                    waitForName(range, protectedEnd: audio != nil && !reserved ? argumentEnd : nil, bare: prefix.bare)
                    if let audio { awaitedCatalogPrefix = (Array(context[range]), audio) }
                    continue
                }
                if let audio, let previous = awaitedCatalogPrefix, previous.audio == audio,
                   context[range].elementsEqual(previous.words) {
                    // Only the extra wait beyond the ordinary .8s name settle was
                    // introduced by the catalog continuation. Keep the frame deadline.
                    measuredNameWait = CommandPhraseTiming.maximumPhraseWordGap - Self.finalizationSeconds
                }
            }
            let elapsed: Double
            if let audioTime, let alignedTimings {
                let last = alignedTimings[argumentEnd - 1]
                // Background playback can keep RMS above the quiet threshold.
                // Real model spans still show that the spoken request ended.
                elapsed = last.end > last.start ? audioTime - last.end : min(quiet, audioTime - last.end)
            } else { elapsed = quiet }
            var evidence = Self.evidence(prefix: prefix.start, end: argumentEnd, timings: alignedTimings)
            evidence.elapsed = elapsed.isFinite ? elapsed : nil
            if reservedAppPrefix ||
               (prefix.kind == .switchApp && reservedSwitchRanges.contains(where: { $0.overlaps(prefix.start..<prefix.end) })) {
                consume(index: index, start: prefix.start, end: prefix.end)
                onDecision?(prefix.kind, "rejected_reserved", evidence)
                continue
            }
            let requestEnd = argumentEnd - (context[argumentEnd - 1] == "please" ? 1 : 0)
            var nameEnd = requestEnd
            if let knownNameEnd, case .value(_, let used) = CommandRepetition.count(in: context, after: knownNameEnd),
               knownNameEnd + used == requestEnd { nameEnd = knownNameEnd }
            // Bare Open requires an exact app name. A competing chat phrase can wait for
            // the installed-name lookup, then keep its own words if the app name is absent.
            let containsChatPrefix = reservedAppStarts.contains { nameStart <= $0 && $0 < nameEnd }
            let unresolvedBareName = prefix.bare && knownNameEnd != nameEnd && containsChatPrefix
            // A real installed-app lookup may finish after the audio does. Keep its candidate
            // eligible until that required work completes; do not consume it as an unknown name.
            // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            // Bare Open still settles on its ordinary clock while the optional
            // catalog refresh runs. A known unfinished name already waits above.
            let competingLookup = knownNameEnd == nil && reservedAppStarts.contains { nameStart <= $0 && $0 < argumentEnd }
            let followingCommandNeedsCatalog = knownNameEnd == nil && nextComplete(after: nameStart + 1) != nil
            if (!prefix.bare || unresolvedBareName || competingLookup || followingCommandNeedsCatalog) && nameLookupPending() {
                waiting = true
                var end = unresolvedBareName ? nameEnd : (knownNameEnd ?? argumentEnd)
                if competingLookup, nameStart < argumentEnd, occurrenceClock.spans.count == context.count {
                    // The name lookup has yet to tell us whether a pause was inside a name.
                    // A gap outside the phrase limit still ends a possible app-name continuation.
                    let physical = occurrenceClock.spans
                    end = ((nameStart + 1)..<argumentEnd).first { index in
                        !CommandPhraseTiming.acceptsContinuationGap(physical[index].start - physical[index - 1].end)
                    } ?? argumentEnd
                }
                if prefix.end < end {
                    waitForName(prefix.start..<argumentEnd, protectedEnd: end, bare: prefix.bare)
                }
                continue
            }
            if reservedRanges.contains(where: { $0.overlaps(prefix.start..<argumentEnd) }) {
                consume(index: index, start: prefix.start, end: prefix.end)
                onDecision?(prefix.kind, "rejected_reserved", evidence)
                continue
            }
            if unresolvedBareName {
                consume(index: index, start: prefix.start, end: prefix.end)
                onDecision?(prefix.kind, "rejected_unknown_app_name", evidence)
                continue
            }
            func fallback() -> (name: [String], permitsName: Bool) {
                // Only the name's own size (or a trailing repeat count) is grammar here; the
                // catalogue lookup decides whether it is a real app. — Claude Opus 5.5
                let name = Self.trimmed(Array(context[prefix.end..<argumentEnd]), kind: prefix.kind, show: show)
                let hasCount = name.indices.dropFirst().prefix(Self.maximumNameWords).contains { end in
                    if case .value(_, let used) = CommandRepetition.count(in: name, after: end) { return end + used == name.count }
                    return false
                }
                return (name, (1...Self.maximumNameWords).contains(name.count) || hasCount)
            }
            guard elapsed.isFinite, elapsed + 1e-9 >= Self.finalizationSeconds else {
                waiting = true
                if prefix.end < argumentEnd {
                    var protectedEnd = knownNameEnd ?? knownAlternateEnd
                    if protectedEnd == nil, !prefix.bare, containsChatPrefix, elapsed.isFinite, elapsed >= 0 {
                        if fallback().permitsName { protectedEnd = nameEnd }
                    }
                    waitForName(prefix.start..<argumentEnd, protectedEnd: protectedEnd, bare: prefix.bare)
                }
                break // Still speaking: keep this occurrence pending.
            }
            let candidate = fallback(), name = candidate.name
            evidence.nameWords = name.count
            // ASR can deliver the prefix first even after its audio clock has advanced. No name
            // at the current tail is not a rejected occurrence: a later text revision can supply
            // it. Leave it unconsumed without polling unchanged text or adding another wait.
            if name.isEmpty { continue }
            guard allows(prefix.kind, prefix.start..<requestEnd) else { waiting = true; continue }
            consume(index: index, start: prefix.start, end: prefix.end)
            guard candidate.permitsName else {
                onDecision?(prefix.kind, "rejected_name_length", evidence); continue
            }
            guard PhraseMatcher.closeInTime(start: prefix.start, end: nameEnd, tokens: context, timings: alignedTimings) else {
                onDecision?(prefix.kind, "rejected_name_timing", evidence); continue
            }
            let alternate = alternateName(through: argumentEnd)
            result.append(AppCommandCandidate(kind: prefix.kind, name: name.joined(separator: " "), bare: prefix.bare, wordRange: prefix.start..<requestEnd, measuredNameWait: measuredNameWait, alternateName: alternate))
            onDecision?(prefix.kind, "accepted", evidence)
        }
        return result
    }
    private static func evidence(prefix start: Int, end: Int, timings: [(word: String, start: Double, end: Double)]?) -> Evidence {
        var evidence = Evidence()
        guard let timings, start < end, end <= timings.count else { return evidence }
        let window = timings[max(0, start - 1)..<end]
        let real = window.filter { $0.end > $0.start }.count
        evidence.timing = real == window.count ? "model" : (real == 0 ? "arrival" : "mixed")
        if start > 0, timings[start - 1].end > timings[start - 1].start, timings[start].end > timings[start].start {
            evidence.gapBefore = timings[start].start - timings[start - 1].end
        }
        return evidence
    }
    // "Switch app to Chrome", "Open the App Store", "Open Safari please".
    // Show (Ethan, 20 November 2026: "Show me Codex", "Show Codex", "Show app Codex") keeps
    // "the" in the requested name: "show me the code" or "show the notes" is ordinary speech,
    // not a request for VS Code (whose bundle name is Code) or Notes.
    private static func trimmed(_ words: [String], kind: AppCommandKind, show: Bool = false) -> [String] {
        var name = words[...]
        if kind == .switchApp, name.first == "to" { name = name.dropFirst() }

        if !show, name.first == "the" { name = name.dropFirst() }
        if name.last == "please" { name = name.dropLast() }
        return Array(name)
    }
    private func prefixes(switchPrefixes: [PhrasePattern], openPrefixes: [PhrasePattern]) -> [(start: Int, end: Int, kind: AppCommandKind, bare: Bool)] {
        var found: [(start: Int, end: Int, kind: AppCommandKind, bare: Bool)] = []
        // The unified setting may list Open in either saved family. Its short form and Switch's
        // optional "to" follow the actual prefix; custom legacy prefixes retain their old family.
        let patterns = switchPrefixes.map { ($0, AppCommandKind.switchApp) } + openPrefixes.map { ($0, AppCommandKind.openApp) }
        let classified = patterns.map { pattern, fallback in
            let first = PhraseMatcher.words(pattern.text).first
            return (pattern, (first == "open" || first == "show") ? AppCommandKind.openApp : (first == "switch" ? .switchApp : fallback))
        }
        for (pattern, kind) in classified {
            let words = PhraseMatcher.words(pattern.text)
            let strict = kind == .openApp && (words == ["open"] || words == ["show"] || words == ["show", "me"])
            for match in pattern.matches(in: context, timings: wordTimings) { found.append((match.start, match.end, kind, strict)) }
        }
        let full = found
        for (pattern, kind) in classified where kind == .openApp {
            let words = PhraseMatcher.words(pattern.text)
            if words == ["show", "app"] || (usesEditableShortForms && words == ["open", "app"]) { continue }
            guard let bare = Self.barePrefix(for: pattern) else { continue }
            for match in bare.matches(in: context, timings: wordTimings) where !full.contains(where: { $0.start == match.start }) {
                found.append((match.start, match.end, .openApp, true))
            }
        }
        // Overlapping listed phrases ("switch app" and "switch app to") are one spoken occurrence.
        var kept: [(start: Int, end: Int, kind: AppCommandKind, bare: Bool)] = []
        for prefix in found.sorted(by: { $0.start != $1.start ? $0.start < $1.start : $0.end > $1.end })
        where kept.allSatisfy({ $0.end <= prefix.start || prefix.end <= $0.start }) { kept.append(prefix) }
        return kept
    }
    // "Open app" also listens for bare "open"; a custom "Launch app" listens for "launch".
    static func barePrefix(for pattern: PhrasePattern) -> PhrasePattern? {
        let words = PhraseMatcher.words(pattern.text)
        guard words.count >= 2, words.last == "app" else { return nil }
        return PhrasePattern(text: words.dropLast().joined(separator: " "), similar: false)
    }
    private mutating func consume(index: Int, start: Int, end: Int) {
        consumedCount = max(consumedCount, index + 1)
        if !occurrenceClock.hasMeasuredWords(in: start..<end) { consumedUntimed.insert(index) }
        if let range = occurrenceClock.audioRange(in: start..<end) {
            if !consumedAudio.contains(where: { SpeechOccurrenceTimings.overlaps($0, range) }) { consumedAudio.append(range) }
            if let previous = awaitedCatalogPrefix, SpeechOccurrenceTimings.overlaps(previous.audio, range) { awaitedCatalogPrefix = nil }
        }
    }
}

// An app the command may act on. Running apps carry a process id; installed apps a bundle URL.
struct AppCandidate: Equatable, Sendable {
    var id: String
    var names: [String]
    var url: URL?
    var pid: Int32?
    var displayName: String { names.first ?? id }
}

enum AppMatchConfidence: Equatable { case exact, alias, fuzzy }

enum AppResolution: Equatable {
    case match(AppCandidate, AppMatchConfidence)
    case ambiguous([String])
    case none
}

// Ethan's “Open Mic Light” and “Open Lights Action” address the same app.
// The bundle ID survives the rename. Punctuation does not change a spoken name.
enum LightsActionApp {
    static let identifier = "com.ethansk.LumaBeat"
    static let name = "Lights Action"
    static let micLight = "Mic Light"
    static let formerNames = ["Light Cue", micLight]
    static let spokenNames = [name] + formerNames
    static let bundleNames = [name, "Lights, Action"] + formerNames
}

// Ethan's "app-specific spellings" are names after the app prefix, not extra wake phrases.
// Bundle IDs keep them attached to the same app after a rename or move. Missing means built-in;
// an empty saved spelling list means app names only, except explicitly excluded names.
// Ethan's “word exemptions” use this same per-app owner. — GPT-6.1 Sol
struct AppNameSpellings: Equatable, Sendable {
    static let wandReceiverID = "com.ethansk.wand-receiver"
    static let defaultsKey = "appNameSpellings"
    static let exclusionsDefaultsKey = "appNameExclusions"
    // “Live” must not launch Ableton; “Ableton” and Show live transcription stay independent.
    // A saved empty list restores native names for this app only. Found by the Ableton incident
    // owner (model unverified); fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    static let defaultExclusions = ["com.ableton.live": ["Live"]]
    static let maximumSpellings = 100
    static let maximumLength = 120
    // The 15 November table followed by each later upgrade's additions, in the same order.
    private static let originalDefaults: [String: [String]] = [
        "com.google.Chrome": ["Chrome"],
        "com.openai.chat": ["Chat GPT"],
        "com.openai.codex": ["Codex", "Chat GPT", "Code X", "Code ex"],
        "com.microsoft.VSCode": ["VS Code", "BS Code", "VSC", "Vee Ess Code"],
        "com.ethansk.VoiceInkPlusPlus": ["Agent Flow", "Agent Flo", "Agent Floor"],
        "com.ethan.agentic-mouse": ["Agentic Mouse", "Agentic Mice"],
        "com.spotify.client": ["Spotify", "Spot if I"],
        "com.anthropic.claudefordesktop": ["Claude", "Claud", "Cloud"],
        "notion.id": ["Notion", "No shun"],
        "com.ethansk.obs-plus-plus": ["OBS", "OBS plus plus"],
        "com.ethansk.OBScene": ["OB Scene"],
        "com.pioneerdj.rekordboxdj": ["Record box", "Record books"],
    ]
    static let defaults = upgrades.reduce(into: originalDefaults) { result, upgrade in
        for (id, spellings) in upgrade.additions { result[id, default: []].append(contentsOf: spellings) }
    }
    // Ethan, 20 November 2026: "open app codecs ... codex needs to be a spelling of the app" and
    // "add a bunch of sensible ones" that speech recognition gets wrong. The archive heard
    // "codecs", then "switch app Kodaks" at 00:04 on 21 November; his saved list already had "Codec". Ableton's bundle name is only "Live".
    // A saved list replaces an app's built-ins, so these reach it only through this one-time
    // upgrade: it appends the batch's new spellings and nothing else. An older built-in absent
    // from the saved list stays deleted, an explicit empty list stays empty, a spelling another
    // app already uses is skipped, and the marker keeps a later deletion deleted.
    static let upgrades: [(marker: String, additions: [String: [String]])] = [
        ("appNameSpellingDefaults20261121", [
            "com.openai.chat": ["Chat GBT", "Chad GPT"],
            "com.openai.codex": ["Codec", "Codecs", "Kodaks", "Code decks", "Chat GBT", "Chad GPT"],
            "com.microsoft.VSCode": ["Visual Studio"],
            "com.ethansk.VoiceInkPlusPlus": ["Agents Flow", "Agent Flows"],
            "com.ethan.agentic-mouse": ["Agent Mouse", "A genetic mouse"],
            "com.anthropic.claudefordesktop": ["Clawed"],
            "notion.id": ["Notions"],
            "com.ethansk.obs-plus-plus": ["OBS plus"],
            "com.ethansk.OBScene": ["OB Seen"],
            "com.pioneerdj.rekordboxdj": ["Record boxes"],
            "com.ableton.live": ["Ableton", "Ableton Live", "Abelton"],
        ]),
        // Ethan's 4 December “Show Bamboo Studio” was heard but ignored: bare Show
        // correctly requires an exact name or saved alias. Keep that protection and
        // supply the verified app spelling instead of enabling fuzzy bare requests.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        ("appNameSpellingDefaults20261204", [
            "com.bambulab.bambu-studio": ["Bambu Studio", "Bamboo Studio"],
        ]),
        // Ethan, 7 December 2026: “switch app ... v-sync ... that needs to open my VE sync
        // app ... that needs to be recognized vocabulary for H Chat”, then “And V Sync without
        // the hyphen as well”. Recognition wrote it as “v-sync” and “vsync”. App keys drop case,
        // spaces and punctuation (AppResolver.key), so this one “V-sync” spelling also covers
        // “V Sync”, “vsync” and “V-Sync”; “VeSync”/“Ve Sync” already match the native name.
        // The bundle ID keeps it on the real VeSync app; VeSyncAppSpellingTests owns the
        // coverage. A fresh install gets both from `defaults`; an existing saved VeSync list
        // gets only missing spellings once. — Claude Opus 5.5
        ("appNameSpellingDefaults20261207", [
            "com.etekcity.vesyncPlatform": ["VeSync", "V-sync"],
        ]),
        // Ethan's “Open Magic Wand” is an app name, with the usual per-app opt-outs.
        ("appNameSpellingDefaults20261213", [
            wandReceiverID: ["Magic Wand"],
        ]),
        ("appNameSpellingDefaults20261219", [
            LightsActionApp.identifier: LightsActionApp.spokenNames,
        ]),
    ]
    var overrides: [String: [String]] = [:]
    var exclusionOverrides: [String: [String]] = [:]

    init(overrides: [String: [String]] = [:], exclusionOverrides: [String: [String]] = [:]) {
        self.overrides = overrides
        self.exclusionOverrides = exclusionOverrides
    }
    init(saved: Any?, savedExclusions: Any? = nil) {
        overrides = (saved as? [String: [String]] ?? [:]).mapValues { Self.cleaned($0) }
        exclusionOverrides = (savedExclusions as? [String: [String]] ?? [:]).mapValues { Self.cleaned($0) }
    }
    // The saved settings, after any upgrade not yet applied to them. Other saved apps, unknown
    // bundle IDs and the saved text of existing entries are written back unchanged.
    static func load(from defaults: UserDefaults = .standard) -> AppNameSpellings {
        var saved = defaults.object(forKey: defaultsKey)
        for upgrade in upgrades where !defaults.bool(forKey: upgrade.marker) {
            if let current = saved as? [String: [String]] {
                let next = upgraded(current, adding: upgrade.additions)
                if next != current { defaults.set(next, forKey: defaultsKey); saved = next }
            }
            defaults.set(true, forKey: upgrade.marker)
        }
        return AppNameSpellings(saved: saved, savedExclusions: defaults.object(forKey: exclusionsDefaultsKey))
    }
    static func upgraded(_ saved: [String: [String]], adding additions: [String: [String]]) -> [String: [String]] {
        var result = saved
        for id in saved.keys.sorted() {
            guard let new = additions[id], let values = saved[id], !cleaned(values).isEmpty else { continue }
            var list = values
            var keys = Set(cleaned(values).map(AppResolver.key))
            for spelling in new {
                let key = AppResolver.key(spelling)
                guard !key.isEmpty, cleaned(list).count < maximumSpellings, keys.insert(key).inserted else { continue }
                let others = (AppNameSpellings(overrides: result).aliases[key] ?? []).filter { $0 != id }
                guard others.isEmpty || isChatGPTFamily(key, ids: others + [id]) else { continue }
                list.append(spelling)
            }
            result[id] = list
        }
        return result
    }
    func spellings(for id: String) -> [String] {
        if let saved = overrides[id] { return Self.cleaned(saved) }
        let original = Set((Self.originalDefaults[id] ?? []).map(AppResolver.key))
        return Self.cleaned(Self.defaults[id] ?? []).filter { spelling in
            let key = AppResolver.key(spelling)
            if original.contains(key) { return true }
            // A newly suggested alias must not take a spelling a different app already owns.
            let owners = overrides.compactMap { owner, saved in
                saved.contains(where: { AppResolver.key($0) == key }) ? owner : nil
            }
            return owners.isEmpty || Self.isChatGPTFamily(key, ids: owners + [id])
        }
    }

    func excludedNames(for id: String) -> [String] {
        Self.cleaned(exclusionOverrides[id] ?? Self.defaultExclusions[id] ?? [])
    }

    var effectiveExclusions: [String: [String]] {
        Dictionary(uniqueKeysWithValues: Set(Self.defaultExclusions.keys).union(exclusionOverrides.keys).map {
            ($0, excludedNames(for: $0))
        })
    }

    func permitsSpokenName(_ name: String, for id: String) -> Bool {
        let target = AppResolver.key(name)
        return !excludedNames(for: id).contains { AppResolver.key($0) == target }
    }

    func acceptedNames(for app: AppCandidate) -> [String] {
        (app.names + spellings(for: app.id)).filter { permitsSpokenName($0, for: app.id) }
    }

    var aliases: [String: [String]] {
        var result: [String: [String]] = [:]
        // Preserve the existing ChatGPT preference, including its running-Codex fallback.
        let ids = Set(Self.defaults.keys).union(overrides.keys).sorted {
            func rank(_ id: String) -> Int { id == "com.openai.chat" ? 0 : (id == "com.openai.codex" ? 1 : 2) }
            return rank($0) == rank($1) ? $0 < $1 : rank($0) < rank($1)
        }
        for id in ids {
            for spelling in spellings(for: id) where permitsSpokenName(spelling, for: id) {
                let key = AppResolver.key(spelling)
                if !key.isEmpty, !(result[key] ?? []).contains(id) { result[key, default: []].append(id) }
            }
        }
        return result
    }
    func commandTarget(_ name: String) -> String {
        let key = AppResolver.key(name)
        let ids = aliases[key] ?? []
        return ids.count == 1 ? ids[0].lowercased() : key
    }
    static func cleaned(_ values: [String]) -> [String] {
        var seen: Set<String> = []
        return values.compactMap { value in
            let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
            let words = PhraseMatcher.words(text)
            guard !text.isEmpty, text.count <= maximumLength,
                  (1...AppCommandDetector.maximumNameWords).contains(words.count),
                  seen.insert(words.joined()).inserted else { return nil }
            return text
        }.prefix(maximumSpellings).map { $0 }
    }
    static func parse(_ text: String) throws -> [String] {
        let lines = text.components(separatedBy: .newlines).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
        guard lines.count <= maximumSpellings else { throw ValidationError.tooMany }
        guard lines.allSatisfy({ $0.count <= maximumLength && (1...AppCommandDetector.maximumNameWords).contains(PhraseMatcher.words($0).count) }) else {
            throw ValidationError.tooLong
        }
        return cleaned(lines)
    }
    enum ValidationError: LocalizedError {
        case tooMany, tooLong
        var errorDescription: String? {
            switch self {
            case .tooMany: return "Use at most 100 spellings."
            case .tooLong: return "Use 1–4 words per spelling, up to 120 characters."
            }
        }
    }
    // A custom collision cannot choose whichever app happens to be running. Compare the full
    // installed catalog first; the old ordered ChatGPT family is the sole deliberate exception.
    func needsCatalog(_ text: String) -> Bool {
        let key = AppResolver.key(text)
        let targets = aliases[key] ?? []
        guard !targets.isEmpty else { return false }
        // Keep the old six fast aliases' existing behavior. New/custom aliases must also compare
        // closed apps' real names, so "Safari" cannot be repurposed to a running music player.
        let custom = overrides.values.contains { $0.contains { AppResolver.key($0) == key } }
        return custom || !["chrome", "chatgpt", "codex", "vscode", "bscode", "vsc"].contains(key) ||
            (targets.count > 1 && !Self.isChatGPTFamily(key, ids: targets))
    }
    func conflicts(_ values: [String], for id: String, among apps: [AppCandidate]) -> [String] {
        let keys = Set(values.filter { permitsSpokenName($0, for: id) }.map(AppResolver.key))
        return apps.filter { app in
            guard app.id != id else { return false }
            let overlap = keys.intersection(acceptedNames(for: app).map(AppResolver.key))
            return overlap.contains {
                !Self.isChatGPTFamily($0, ids: [id, app.id]) && !(id == "com.google.Chrome" && $0 == "chrome")
            }
        }.map(\.displayName)
    }
    // The ChatGPT app and Codex's ChatGPT presentation share these names in a fixed order.
    static let chatGPTKeys: Set<String> = ["chatgpt", "chatgbt", "chadgpt"]
    static func isChatGPTFamily(_ key: String, ids: [String]) -> Bool {
        chatGPTKeys.contains(key) && Set(ids).isSubset(of: ["com.openai.chat", "com.openai.codex"])
    }
}

enum AppResolver {
    static let fuzzyThreshold = 0.8
    static let fuzzyMargin = 0.1
    static let minimumFuzzyLength = 4

    static func key(_ text: String) -> String { PhraseMatcher.words(text).joined() }

    static func resolve(_ spoken: String, among candidates: [AppCandidate], allowFuzzy: Bool,
                        spellings: AppNameSpellings = .init()) -> AppResolution {
        let target = key(spoken)
        guard !target.isEmpty else { return .none }
        let eligible = candidates.filter { spellings.permitsSpokenName(spoken, for: $0.id) }
        let aliases = spellings.aliases
        let preferred = aliases[target] ?? []
        // “Chrome” names the real browser even when a local Automator wrapper has that display name.
        if target == "chrome", preferred.contains("com.google.Chrome") {
            let matches = eligible.filter { $0.id == "com.google.Chrome" }
            if !matches.isEmpty { return uniqueAlias(matches) }
        }
        let exact = eligible.filter { $0.names.contains { key($0) == target } }
        if exact.count == 1 { return .match(exact[0], .exact) }
        if exact.count > 1 {
            // Two apps with the same name are reported, unless both belong to one alias family.
            let ids = Set(exact.map(\.id))
            if ids.count > 1, AppNameSpellings.isChatGPTFamily(target, ids: Array(ids)),
               ids.isSubset(of: preferred), let id = preferred.first(where: ids.contains) {
                return uniqueAlias(exact.filter { $0.id == id })
            }
            return .ambiguous(exact.map(\.displayName))
        }
        let aliasMatches = eligible.filter { preferred.contains($0.id) }
        if !aliasMatches.isEmpty {
            if AppNameSpellings.isChatGPTFamily(target, ids: preferred),
               let id = preferred.first(where: { id in aliasMatches.contains { $0.id == id } }) {
                return uniqueAlias(aliasMatches.filter { $0.id == id })
            }
            return uniqueAlias(aliasMatches)
        }
        guard allowFuzzy, target.count >= minimumFuzzyLength else { return .none }
        let scored = eligible.map { app in
            let keys = spellings.acceptedNames(for: app).map(key)
            return (app: app, score: keys.map { similarity(target, $0) }.max() ?? 0)
        }
            .sorted { $0.score > $1.score }
        guard let best = scored.first, best.score >= fuzzyThreshold else { return .none }
        if scored.count > 1, best.score - scored[1].score < fuzzyMargin {
            return .ambiguous(scored.prefix(3).map { $0.app.displayName }) // Include close rivals just below the floor.
        }
        return .match(best.app, .fuzzy)
    }

    private static func uniqueAlias(_ apps: [AppCandidate]) -> AppResolution {
        apps.count == 1 ? .match(apps[0], .alias) : .ambiguous(apps.map(\.displayName))
    }

    static func similarity(_ a: String, _ b: String) -> Double {
        let x = Array(a), y = Array(b)
        guard !x.isEmpty, !y.isEmpty else { return 0 }
        var previous = Array(0...y.count)
        var beforePrevious = previous
        for i in 1...x.count {
            var current = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count {
                current[j] = min(previous[j] + 1, current[j - 1] + 1, previous[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1))
                if i >= 2, j >= 2, x[i - 1] == y[j - 2], x[i - 2] == y[j - 1] {
                    current[j] = min(current[j], beforePrevious[j - 2] + 1)
                }
            }
            beforePrevious = previous
            previous = current
        }
        return 1 - Double(previous[y.count]) / Double(max(x.count, y.count))
    }
}

enum AppCommandDecision: Equatable {
    case activate(AppCandidate)
    case open(AppCandidate)
    case ignore            // Bare "open" without a confident app match is ordinary speech.
    case failure(String)
}

// Switch app and Open app are interchangeable (Ethan, 14 November 2026): both bring an open app
// forward and open an installed app that isn't running. This supersedes the earlier running-only
// Switch app. Only the bare "Open Safari" form stays stricter: it needs an exact name or alias.
enum AppCommandPlanner {
    // An exact name or alias of a running app wins without reading the installed catalog.
    static func decideRunning(_ candidate: AppCommandCandidate, running: [AppCandidate], spellings: AppNameSpellings = .init()) -> AppCommandDecision? {
        guard !spellings.needsCatalog(candidate.name), !(candidate.alternateName.map(spellings.needsCatalog) ?? false) else { return nil }
        switch AppResolver.resolve(candidate.name, among: running, allowFuzzy: false, spellings: spellings) {
        case .match(let app, _): return .activate(app)
        case .ambiguous(let names): return candidate.bare ? .ignore : .failure(ambiguity(candidate.name, names))
        case .none: break
        }
        if let alternate = candidate.alternateName,
           case .match(let app, _) = AppResolver.resolve(alternate, among: running, allowFuzzy: false, spellings: spellings) { return .activate(app) }
        return nil
    }
    // Everything else compares running and verified installed apps together, so a close spelling of
    // a running app can't beat the exact name of an installed one. A running copy is preferred.
    static func decide(_ candidate: AppCommandCandidate, running: [AppCandidate], installed: [AppCandidate], spellings: AppNameSpellings = .init()) -> AppCommandDecision {
        if let decision = decideRunning(candidate, running: running, spellings: spellings) { return decision }
        let apps = merged(running: running, installed: installed)
        let exact = AppResolver.resolve(candidate.name, among: apps, allowFuzzy: false, spellings: spellings)
        if case .none = exact, let alternate = candidate.alternateName,
           case .match(let app, _) = AppResolver.resolve(alternate, among: apps, allowFuzzy: false, spellings: spellings) {
            return target(app)
        }
        let resolution = exact == .none && !candidate.bare
            ? AppResolver.resolve(candidate.name, among: apps, allowFuzzy: true, spellings: spellings) : exact
        switch resolution {
        case .match(let app, _): return target(app)
        case .ambiguous(let names): return candidate.bare ? .ignore : .failure(ambiguity(candidate.name, names))
        case .none: return candidate.bare ? .ignore : .failure("No app matches “\(candidate.name)”.")
        }
    }
    // A running app absorbs its installed copies' names; installed apps that aren't running follow.
    static func merged(running: [AppCandidate], installed: [AppCandidate]) -> [AppCandidate] {
        let runningIDs = Set(running.map(\.id))
        let open = running.map { app -> AppCandidate in
            var app = app
            for copy in installed where copy.id == app.id {
                for name in copy.names where !app.names.contains(name) { app.names.append(name) }
            }
            return app
        }
        return open + installed.filter { !runningIDs.contains($0.id) }
    }
    private static func target(_ app: AppCandidate) -> AppCommandDecision { app.pid == nil ? .open(app) : .activate(app) }
    private static func ambiguity(_ name: String, _ names: [String]) -> String {
        "“\(name)” matches \(names.joined(separator: " and ")). Say the full app name."
    }
}

// Installed apps for Open: only the standard application folders and one level of ordinary
// subfolders such as Utilities. Never looks inside an app bundle, follows URLs or runs anything.
struct InstalledAppCatalog {
    struct Root: Equatable { let url: URL; let nested: Bool }
    struct BundleInfo: Equatable { let id: String; let packageType: String?; let names: [String] }
    static let maximumApps = 1_500
    static let maximumEntriesPerFolder = 1_000

    static func roots(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [Root] {
        [Root(url: URL(fileURLWithPath: "/Applications", isDirectory: true), nested: true),
         Root(url: URL(fileURLWithPath: "/System/Applications", isDirectory: true), nested: true),
         Root(url: home.appendingPathComponent("Applications", isDirectory: true), nested: true)]
    }

    // Installers, uninstallers and rollback copies are never Open targets.
    static func isExcluded(_ name: String) -> Bool {
        let words = Set(PhraseMatcher.words(name))
        return name.hasPrefix(".") || name.lowercased().hasSuffix(".noindex") ||
            !words.isDisjoint(with: ["install", "installer", "uninstall", "uninstaller", "rollback", "rollbacks", "staging", "backups", "backup"])
    }

    static func scan(roots: [Root], list: (URL) -> [URL], read: (URL) -> BundleInfo?) -> [AppCandidate] {
        var result: [AppCandidate] = [], seen: Set<URL> = []
        func add(_ url: URL) {
            let canonical = url.resolvingSymlinksInPath()
            guard result.count < maximumApps, isInstalledLocation(url, roots: roots),
                  let info = read(url), !info.id.isEmpty,
                  info.packageType == nil || info.packageType == "APPL",
                  !seen.contains(canonical) else { return }
            let fileName = url.deletingPathExtension().lastPathComponent
            var names: [String] = []
            for name in info.names + [fileName] where !name.isEmpty && !names.contains(name) { names.append(name) }
            guard !names.contains(where: isExcluded) else { return }
            seen.insert(canonical)
            result.append(AppCandidate(id: info.id, names: names, url: url))
        }
        for root in roots {
            let entries = list(root.url).prefix(maximumEntriesPerFolder).filter { !isExcluded($0.lastPathComponent) }
            for entry in entries where entry.pathExtension.lowercased() == "app" { add(entry) }
            for folder in entries where root.nested && folder.pathExtension.lowercased() != "app" {
                for nested in list(folder).prefix(maximumEntriesPerFolder)
                where nested.pathExtension.lowercased() == "app" && !isExcluded(nested.lastPathComponent) { add(nested) }
            }
        }
        return result
    }

    static func isInstalledLocation(_ url: URL, roots: [Root]) -> Bool {
        let canonical = url.resolvingSymlinksInPath()
        if roots.contains(where: { root in
            let prefix = root.url.resolvingSymlinksInPath().path + "/"
            guard canonical.path.hasPrefix(prefix) else { return false }
            let components = canonical.path.dropFirst(prefix.count).split(separator: "/")
            return (1...(root.nested ? 2 : 1)).contains(components.count) &&
                !components.contains { isExcluded(String($0)) }
        }) { return true }
        // Safari is a system-supplied link from /Applications into a signed macOS Cryptex.
        guard url.path == "/Applications/Safari.app" else { return false }
        return ["/System/Cryptexes/App/System/Applications/Safari.app",
                "/System/Volumes/Preboot/Cryptexes/App/System/Applications/Safari.app"].contains(canonical.path)
    }

    // The system's registered copy breaks ties only between copies already found in the catalog.
    static func preferRegisteredCopies(_ apps: [AppCandidate], registered: (String) -> URL?) -> [AppCandidate] {
        let groups = Dictionary(grouping: apps, by: \.id)
        var seen: Set<String> = []
        return apps.flatMap { app -> [AppCandidate] in
            guard seen.insert(app.id).inserted, let copies = groups[app.id] else { return [] }
            guard copies.count > 1, let selected = registered(app.id)?.resolvingSymlinksInPath(),
                  var preferred = copies.first(where: { $0.url?.resolvingSymlinksInPath() == selected }) else { return copies }
            for name in copies.flatMap(\.names) where !preferred.names.contains(name) { preferred.names.append(name) }
            return [preferred]
        }
    }

    // Lists a folder's immediate children only; app bundles are packages and are never entered here.
    // System apps such as Safari can be symlinked .app entries, so those are kept, but a symlinked
    // ordinary folder is never followed into.
    static func listDirectory(_ url: URL) -> [URL] {
        guard url.pathExtension.lowercased() != "app" else { return [] }
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .isPackageKey, .isHiddenKey]
        guard let entries = try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys,
            options: [.skipsPackageDescendants]) else { return [] }
        return entries.filter { entry in
            // Safari's supported /Applications link can carry Finder's hidden flag.
            // The catalog still excludes dotfiles and staging/rollback names.
            guard !entry.lastPathComponent.hasPrefix(".") else { return false }
            let values = try? entry.resourceValues(forKeys: Set(keys))
            guard values?.isHidden != true || entry.path == "/Applications/Safari.app" else { return false }
            if entry.pathExtension.lowercased() == "app" { return values?.isDirectory == true || values?.isSymbolicLink == true }
            return values?.isDirectory == true && values?.isSymbolicLink != true && values?.isPackage != true
        }.sorted { $0.lastPathComponent < $1.lastPathComponent }
    }

    // Native bundle metadata plus the Finder's localized name. Reads Info.plist only.
    static func readBundle(_ url: URL) -> BundleInfo? {
        guard let info = (NSDictionary(contentsOf: url.appendingPathComponent("Contents/Info.plist"))
                          ?? wrappedInfo(url)) as? [String: Any],
              let id = info["CFBundleIdentifier"] as? String else { return nil }
        let localized = FileManager.default.displayName(atPath: url.path)
        let names = [localized.hasSuffix(".app") ? String(localized.dropLast(4)) : localized,
                     info["CFBundleDisplayName"] as? String, info["CFBundleName"] as? String].compactMap { $0 }
        return BundleInfo(id: id, packageType: info["CFBundlePackageType"] as? String, names: names)
    }
    // iPhone and iPad apps installed on a Mac (Ethan's VeSync, 7 December 2026) have no
    // Contents/Info.plist. Their outer .app holds `WrappedBundle`, a link to Wrapper/<Name>.app
    // whose Info.plist sits at its top level. Without this, a closed VeSync was missing from the
    // installed catalog, so “Switch app VeSync” could only reach it while it was already running.
    // Read-only: the link must stay inside the outer bundle, and Open still launches the outer
    // .app through NSWorkspace like any other app. — Claude Opus 5.5
    static func wrappedInfo(_ url: URL) -> NSDictionary? {
        let outer = url.resolvingSymlinksInPath().path + "/"
        let inner = url.appendingPathComponent("WrappedBundle").resolvingSymlinksInPath()
        guard inner.path.hasPrefix(outer), inner.pathExtension.lowercased() == "app" else { return nil }
        return NSDictionary(contentsOf: inner.appendingPathComponent("Info.plist"))
    }
}
