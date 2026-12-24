import Foundation

// Ethan's "HUD" is the Live transcription view in the native window.
// Preserve the model's actual text, punctuation and case while colouring only
// complete matcher spans. The command owners still control activation separately.
//
// OI-196 (Ethan, 7 December 2026): “when the transcript recognizes command parameters, visibly
// highlight the full meaningful argument, including ‘plus ten’ or ‘minus ten,’ in a distinct light
// blue from the command phrase”, with one treatment for every command parameter. A Run's
// `argument` role is independent of the trigger colour. Every argument range
// comes from its owning parser or builder, never from text guessing here: typed values and Show Chat
// titles (`argumentSpans`, installed by GateModel from ValueArgumentEvidence and ShowChatPhrase),
// rewind amounts (the rewind grammar), Switch audio / named Switch input names (their builders), app
// names (the app detector's accepted name, as an accepted argument mark) and trailing repeat counts
// (the scheduler's count rule). A fixed or custom literal phrase never gains an argument merely
// because it contains a number. A refused, incomplete or malformed argument stays neutral. Colour
// indicates recognition. Only a proved refusal can change a trigger to orange. — Claude Opus 5.5
enum PhraseHighlights {
    enum Outcome: String { case sent, confirmed, failed, skipped }
    struct Accepted: Equatable {
        let range: Range<Int>
        fileprivate let prefix: [String]
        /// OI-196: the accepted words are a command's argument (an app name), not command words.
        let argument: Bool
        /// The owning command's reserveSpeech action, for the argument's trailing repeat count.
        let action: String?
        // An owned app name or custom literal can start before this visible document. Retain only
        // its proven hidden words; they own their logical range before clipping the display.
        // This presentation metadata never changes dispatch. Opus identified the custom case.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        private let leadingWords: [String]
        // The normalized words alone cannot distinguish “volume 10” from “volume +10”.
        // This exact fragment is held in memory only, and never grants playback or dispatch.
        fileprivate var occurrence: String?
        fileprivate var finalEnd = false
        fileprivate var outcome: Outcome?
        fileprivate var reason: String?
        func withOutcome(_ outcome: Outcome?, reason: String? = nil) -> Self {
            var copy = self
            copy.outcome = outcome
            copy.reason = reason
            return copy
        }
        func withSkipped(_ value: Bool) -> Self {
            withOutcome(value ? .skipped : nil)
        }
        init?(occurrence phrase: String, range: Range<Int>, in transcript: String, action: String,
              leadingWords: [String] = [], finalEnd: Bool = false, commandPrefix: String = "") {
            self.init(words: phrase, range: range, in: transcript, argument: false, action: action, leadingWords: leadingWords)
            let text = commandPrefix.isEmpty ? transcript : commandPrefix + " " + transcript
            let source = PhraseHighlights.tokenize(text)
            let offset = PhraseMatcher.words(commandPrefix).count
            let start = offset + range.lowerBound - leadingWords.count, end = offset + range.upperBound
            guard start >= 0, start < end, end <= source.ranges.count,
                  source.tokens[start..<end].elementsEqual(leadingWords + PhraseMatcher.words(phrase)) else { return nil }
            occurrence = String(text[source.ranges[start].lowerBound..<source.ranges[end - 1].upperBound])
            self.finalEnd = finalEnd
        }
        fileprivate var requiresTranslation: Bool { !leadingWords.isEmpty }

        // A mark is validated against the live document. Translate its coordinates once when
        // rendering the joined recognition, retaining the original revision check.
        // Found and fixed by GPT-6.2 Astra. — GPT-6.2 Astra
        fileprivate init?(_ mark: Self, after words: [String]) {
            guard mark.leadingWords.count <= words.count,
                  words.suffix(mark.leadingWords.count).elementsEqual(mark.leadingWords) else { return nil }
            range = (words.count + mark.range.lowerBound - mark.leadingWords.count)..<(words.count + mark.range.upperBound)
            prefix = words + mark.prefix
            argument = mark.argument
            action = mark.action
            leadingWords = []
            occurrence = mark.occurrence
            finalEnd = mark.finalEnd
            outcome = mark.outcome
            reason = mark.reason
        }
        init?(phrase: String, range: Range<Int>, in transcript: String, leadingWords: [String] = []) {
            self.init(words: phrase, range: range, in: transcript, argument: false, action: nil, leadingWords: leadingWords)
        }
        // OI-196: the exact argument words their owning parser accepted for this occurrence.
        init?(argument: String, range: Range<Int>, in transcript: String, action: String, leadingWords: [String] = []) {
            self.init(words: argument, range: range, in: transcript, argument: true, action: action, leadingWords: leadingWords)
        }
        private init?(words phrase: String, range: Range<Int>, in transcript: String, argument: Bool, action: String?, leadingWords: [String] = []) {
            let words = PhraseMatcher.words(transcript)
            guard (!range.isEmpty || !leadingWords.isEmpty), range.lowerBound >= 0, range.upperBound <= words.count,
                  leadingWords.isEmpty || range.lowerBound == 0,
                  words[range].elementsEqual(PhraseMatcher.words(phrase)) else { return nil }
            self.range = range
            // A revision or a held scroll position must not color a different
            // occurrence that happens to occupy the same word indices.
            prefix = Array(words.prefix(range.upperBound))
            self.argument = argument
            self.action = action
            self.leadingWords = leadingWords
        }
    }

    struct Run: Equatable {
        var text: String
        var kind: PhraseMatcher.MatchKind?
        /// OI-196: words a parser or builder owns as the command's argument: a value with its sign
        /// and unit, a preset or speed, a rewind amount, a destination or app name, a chat title or
        /// a repeat count. `kind` stays nil; every argument shares one style.
        var argument = false
        var skipped = false
        var outcome: Outcome?
        var reason: String?
    }

    private struct Piece {
        let range: Range<Int>
        var signUTF16: Int? = nil
    }
    private struct Span {
        let start: Int
        var end: Int
        let kind: PhraseMatcher.MatchKind?
        // OI-196: the command words end here. Later words in the span are argument pieces or
        // neutral connectors (“to”, “for”, “the”) and refused amounts.
        var triggerEnd: Int
        var pieces: [Piece] = []
        // reserveSpeech's action for this command, which owns its trailing repeat count.
        var action: String? = nil
        var completeWithoutArgument = true
        var takesEvidence = false
        var checksRewindPunctuation = false
        var refusedArgument = false
        var outcome: Outcome?
        var reason: String?
        var accepted = false
        // Parser-owned data (value, title or app name): commands inside it are not shown as commands.
        var ownsArgument = false
        var priority: Int {
            guard let kind else { return 0 }
            return kind == .exact ? 0 : (kind == .dictionary ? 1 : 2)
        }
    }

    // OI-196: the typed value and title arguments of one recognition text, from their real parsers.
    // GateModel installs ValueArgumentEvidence + ShowChatPhrase (CommandArgumentPresentation); a
    // pure target without those parsers keeps none, so it never invents an argument.
    static var argumentSpans: (String, [PhrasePattern], [Range<Int>]) -> [CommandArgumentSpan] = { _, _, _ in [] }
    // The per-command repeat-count choice (missing means on), keyed like reserveSpeech.
    static var repeatCountsEnabled: (String) -> Bool = { CommandRepetition.enabled($0) }
    // Set zoom's amount comes from its own parser too (OI-178/OI-186). — Claude Opus 5.5
    private static let argumentEvidenceSlots: Set<PhraseSlot> = [.spotifyVolumePhrase, .outputVolumePhrase,
        .youtubeVolumePhrase, .lightBrightnessPhrase, .lightColourPhrase, .setSpeedPhrase, .setZoomPhrase, .showChatPhrase]

    // OI-196: resolve the command once, including its measured pre-reset words, and return
    // just the new document. Clip the finished runs by UTF-16 so signed amounts keep the
    // parser's actual glyph and offset, even when a number or name straddles the reset.
    // Found and fixed by GPT-6.2 Astra. — GPT-6.2 Astra
    private static func visibleRuns(in text: String, after prefix: String, accepted: [Accepted],
                                    render: (String, [Accepted]) -> [Run]) -> [Run] {
        let lead = prefix + " ", words = PhraseMatcher.words(prefix)
        var hidden = lead.utf16.count
        return render(lead + text, accepted.compactMap { Accepted($0, after: words) }).compactMap { run in
            guard hidden > 0 else { return run }
            let count = run.text.utf16.count
            if count <= hidden { hidden -= count; return nil }
            var visible = run
            visible.text = String(decoding: run.text.utf16.dropFirst(hidden), as: UTF16.self)
            hidden = 0
            return visible
        }
    }
    static func runs(in text: String, phrase: String, endPhrase: String = "", similar: Bool, limit: Int? = nil,
                     controlPhrases: [String] = PhraseMatcher.controlPhrases, dictionaries: PhraseDictionaries = .init(),
                     patterns: [PhrasePattern]? = nil, accepted: [Accepted] = [], commandPrefix: String = "") -> [Run] {
        if !commandPrefix.isEmpty, limit.map({ $0 >= text.count }) ?? true {
            return visibleRuns(in: text, after: commandPrefix, accepted: accepted) { joined, shifted in
                runs(in: joined, phrase: phrase, endPhrase: endPhrase, similar: similar,
                     controlPhrases: controlPhrases, dictionaries: dictionaries, patterns: patterns, accepted: shifted)
            }
        }
        let phrases = patterns ?? configuredPatterns(phrase: phrase, endPhrase: endPhrase, similar: similar,
                                                    controlPhrases: controlPhrases, dictionaries: dictionaries)
        let source = tokenize(text)
        let context = Context(text: text, patterns: phrases)
        return render(text, source: source, candidates: phrases.flatMap { spans($0, in: source.tokens, context: context) },
                      accepted: accepted, context: context, limit: limit)
    }

    // The current recognition segment keeps matches separately from accepted
    // command marks. Append/rewrite scans include the matcher's own left context;
    // unchanged text and accepted-mark-only changes never rerun phrase matching.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    // OI-196: matches stay word-based and reusable; punctuation-dependent argument evidence (a
    // written sign, a refused amount) is derived per text in its Context, so a revision that only
    // changes punctuation (“ten” → “+ten”) is never shown with stale argument colour.
    final class Cache {
        private var text: String?
        private var source = Tokenized(tokens: [], ranges: [])
        private var patterns: [PhrasePattern] = []
        private var matches: [[Span]] = []
        private var context: Context?
        private(set) var scannedTokenCount = 0

        func runs(in text: String, patterns: [PhrasePattern], accepted: [Accepted] = [], commandPrefix: String = "") -> [Run] {
            if !commandPrefix.isEmpty {
                return PhraseHighlights.visibleRuns(in: text, after: commandPrefix, accepted: accepted) { joined, shifted in
                    self.runs(in: joined, patterns: patterns, accepted: shifted)
                }
            }
            scannedTokenCount = 0
            if self.patterns != patterns {
                self.text = nil; self.patterns = patterns; matches = []
            }
            if self.text != text {
                let next = tokenize(text)
                let context = Context(text: text, patterns: patterns)
                var common = 0
                while common < min(source.tokens.count, next.tokens.count),
                      source.tokens[common] == next.tokens[common] { common += 1 }
                for (index, pattern) in patterns.enumerated() {
                    var start = 0
                    var retained: [Span] = []
                    if self.text != nil, index < matches.count, let words = pattern.highlightContextWords {
                        if source.tokens == next.tokens { continue }
                        start = max(0, common - words)
                        // Resume before a greedy match crossing the context edge.
                        // Its earlier start must keep ownership over nested aliases.
                        if let crossing = matches[index].first(where: { $0.start < start && $0.end > start }) {
                            start = crossing.start
                        }
                        retained = matches[index].filter { $0.end <= start }
                    }
                    scannedTokenCount += next.tokens.count - start
                    let updated = retained + spans(pattern, in: next.tokens, startingAt: start, context: context)
                    if index < matches.count { matches[index] = updated } else { matches.append(updated) }
                }
                self.text = text; source = next; self.context = context
            }
            let context = self.context ?? Context(text: text, patterns: patterns)
            return render(text, source: source, candidates: matches.flatMap { $0 }, accepted: accepted, context: context, limit: nil)
        }
    }

    static func configuredPatterns(phrase: String, endPhrase: String, similar: Bool,
                                   controlPhrases: [String], dictionaries: PhraseDictionaries = .init()) -> [PhrasePattern] {
        [PhrasePattern(text: phrase, similar: similar, dictionaries: dictionaries),
         PhrasePattern(text: endPhrase, similar: similar, ending: true, dictionaries: dictionaries)]
            + controlPhrases.map { PhrasePattern(text: $0, similar: similar, dictionaries: dictionaries) }
    }

    private struct Tokenized {
        let tokens: [String]
        let ranges: [Range<String.Index>]
    }
    // Extraction of runs' original tokenizer and source ranges. Preserve exact
    // punctuation/Unicode and the detector's normalization in both scan paths. — GPT-6.1 Sol
    private static func tokenize(_ text: String) -> Tokenized {
        var ranges: [Range<String.Index>] = []
        var tokens: [String] = []
        var cursor = text.startIndex
        while cursor < text.endIndex,
              let start = text.rangeOfCharacter(from: .alphanumerics, range: cursor..<text.endIndex)?.lowerBound {
            let end = text.rangeOfCharacter(from: .alphanumerics.inverted, range: start..<text.endIndex)?.lowerBound ?? text.endIndex
            // Use the detector's tokenizer, including its lowercase handling.
            for token in PhraseMatcher.words(String(text[start..<end])) {
                tokens.append(token); ranges.append(start..<end)
            }
            cursor = end
        }
        return Tokenized(tokens: tokens, ranges: ranges)
    }
    // Highlighting uses the detector's validated next-command closure for a rewind amount,
    // so “Rewind video twenty play video” is coloured exactly when it can be accepted.
    // Built only for rewind patterns on text changes. REGRESSION RW-02. — Claude Opus 5.5
    //
    // REGRESSION F6/G4 (R12): the sequence now carries the same typed value arguments as the
    // detectors (ValueArgumentEvidence, installed by GateModel), so a unitless rewind closed by a
    // complete typed argument (“Rewind video twenty set volume fifty”, each volume owner, named
    // speed) is coloured in both the cached and uncached render. Without an installed source (a
    // pure test target that does not compile the value parsers) it stays the untyped sequence, as
    // before. The highlight reads no audio timing, so a value split beyond the 2 s phrase limit can
    // still be coloured while admission refuses it: colour means heard, never accepted or run.
    // — Claude Opus 5.5
    static var valueArguments: (String, [PhrasePattern]) -> [DirectCommandSequence.Argument] = { _, _ in [] }
    // OI-196: one text's derived evidence (formerly Sequence), shared by the full and cached
    // renders. Each part is built only when a span needs it. — Claude Opus 5.5
    private final class Context {
        private let text: String, patterns: [PhrasePattern]
        private lazy var sequence = DirectCommandSequence(text: text, patterns: patterns,
            arguments: PhraseHighlights.valueArguments(text, patterns))
        private lazy var arguments = PhraseHighlights.argumentSpans(text, patterns, [])
        func arguments(excluding appNames: [Range<Int>]) -> [CommandArgumentSpan] {
            appNames.isEmpty ? arguments : PhraseHighlights.argumentSpans(text, patterns, appNames)
        }
        lazy var repetition = CommandRepetition.tokens(text)
        init(text: String, patterns: [PhrasePattern]) { self.text = text; self.patterns = patterns }
        func contains(_ range: Range<Int>) -> Bool { sequence.contains(range) }
        var repeatBoundaries: Set<Int> { sequence.repeatBoundaries }
        // The parser's own owner must still own the complete value, as admission rechecks it.
        func owns(_ argument: CommandArgumentSpan) -> Bool {
            argument.owner.isEmpty || sequence.ownership(of: argument.trigger.lowerBound..<argument.argument.upperBound,
                                                         owner: argument.owner) == .owned
        }
    }
    private static func spans(_ pattern: PhrasePattern, in tokens: [String], startingAt: Int = 0, context: Context? = nil) -> [Span] {
        let continuation: (Range<Int>) -> Bool = pattern.isRewindArgumentOwner ? { context?.contains($0) == true } : { _ in false }
        let slot = pattern.registeredSlot
        let action = slot?.rawValue ?? (pattern.ownerKey.hasPrefix("speaker:") ? HomeCommand.speakerOutput.id
            : (pattern.ownerKey.hasPrefix("input:") ? PhraseSlot.switchInputPhrase.rawValue : nil))
        return pattern.matches(in: tokens, commandContinuation: continuation, startingAt: startingAt).compactMap { match in
            guard let kind = pattern.highlightKind(in: tokens, start: match.start, end: match.end) else { return nil }
            var span = Span(start: match.start, end: match.end, kind: kind, triggerEnd: match.end, action: action)
            if let rewind = pattern.rewindAmount(in: tokens, start: match.start, end: match.end) {
                span.triggerEnd = rewind.triggerEnd
                span.pieces = [Piece(range: rewind.amount)]
                span.checksRewindPunctuation = true
            } else if let destination = pattern.destinationArgument(in: tokens, start: match.start, end: match.end) {
                span.triggerEnd = destination.triggerEnd
                span.pieces = [Piece(range: destination.argument)]
            }
            // A value, title or app prefix is unfinished until its argument arrives, so it
            // cannot own a count yet. A bare rewind is complete with its saved distance.
            span.completeWithoutArgument = slot.map { !$0.takesSpokenArgument || $0 == .rewindVideoPhrase } ?? true
            span.takesEvidence = slot.map(argumentEvidenceSlots.contains) ?? false
            return span
        }
    }
    // OI-196: a repeat count exactly as the shared scheduler reads it after this command: its
    // written boundaries and refused signed counts, the sequence's command-closed counts, the
    // command's explicit-“times” rule and its own repeat-count choice. No audio timing is read,
    // as for every highlight. A refused count stays neutral. — Claude Opus 5.5
    private static func repeatCount(after end: Int, action: String, tokens: [String], context: Context) -> Range<Int>? {
        guard end < tokens.count, CommandNumber.read(tokens, at: end) != nil else { return nil }
        let written = context.repetition
        guard written.words == tokens else { return nil }
        let boundaries = written.boundaries.union(context.repeatBoundaries)
        let limit = boundaries.filter { $0 >= end }.min() ?? tokens.count
        let slot = PhraseSlot(rawValue: action)
        // OI-178/OI-186: Zoom's own percentage (“Zoom in {20 percent}”) is coloured as its
        // argument, whatever the repeat-count choice. — Claude Opus 5.5
        if slot?.bareNumberIsArgument == true,
           let percent = ZoomPercent.argument(in: tokens, after: end, limit: limit, invalidCounts: written.invalidCounts) {
            return end..<(end + percent.words)
        }
        guard case .value(_, let used) = CommandRepetition.scheduledCount(in: tokens, after: end, limit: limit,
                  invalidCounts: written.invalidCounts, requiresTimes: slot?.repeatCountRequiresTimes == true,
                  bareNumberIsArgument: slot?.bareNumberIsArgument == true),
              repeatCountsEnabled(HomeCommand.forAction(action)?.id ?? action) else { return nil }
        return end..<(end + used)
    }
    private static func characterIndex(utf16 offset: Int, in text: String) -> String.Index? {
        guard offset >= 0, offset < text.utf16.count else { return nil }
        return text.utf16.index(text.utf16.startIndex, offsetBy: offset).samePosition(in: text)
    }
    // Extraction of the original overlap/colour policy. Full scans and reused
    // matches share rendering, while tests compare their independently found spans. — GPT-6.1 Sol
    private static func render(_ text: String, source: Tokenized, candidates spans: [Span], accepted: [Accepted],
                               context: Context, limit: Int?) -> [Run] {
        let visibleLimit = limit ?? text.count
        guard !text.isEmpty, visibleLimit > 0 else { return [] }
        let visibleStart = text.index(text.endIndex, offsetBy: -min(visibleLimit, text.count))
        let tokens = source.tokens, ranges = source.ranges
        var candidates = spans.filter { ranges[$0.start].lowerBound >= visibleStart }
        for mark in accepted where mark.occurrence == nil && !mark.requiresTranslation && tokens.prefix(mark.prefix.count).elementsEqual(mark.prefix) {
            let range = mark.range
            guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= ranges.count else { continue }
            guard ranges[range.lowerBound].lowerBound >= visibleStart else { continue }
            var span = mark.argument
                ? Span(start: range.lowerBound, end: range.upperBound, kind: nil, triggerEnd: range.lowerBound,
                       pieces: [Piece(range: range)], action: mark.action)
                : Span(start: range.lowerBound, end: range.upperBound, kind: .exact, triggerEnd: range.upperBound, action: "customScript")
            span.accepted = true
            span.ownsArgument = mark.argument
            candidates.insert(span, at: 0)
        }
        // A losing nested title must not suppress the independent command after the app.
        // Exclude the name before finding the first title, including on a cached mark-only update.
        // Found and fixed by GPT-6.2 Astra. — GPT-6.2 Astra
        let appNames = candidates.filter { $0.accepted && $0.ownsArgument }.map { $0.start..<$0.end }
        if !appNames.isEmpty {
            candidates.removeAll { span in
                !span.accepted && appNames.contains { $0.overlaps(span.start..<span.end) }
            }
        }
        // OI-196: extend a heard value or Show Chat trigger through the argument its parser
        // completed. The bare trigger stays a candidate, so a losing extension still shows it.
        if candidates.contains(where: \.takesEvidence) {
            for argument in context.arguments(excluding: appNames) where argument.argument.upperBound <= tokens.count
                && !appNames.contains(where: { $0.overlaps(argument.trigger.lowerBound..<argument.argument.upperBound) })
                && context.owns(argument) {
                guard let base = candidates.filter({ $0.takesEvidence && $0.pieces.isEmpty && !$0.ownsArgument
                        && $0.start == argument.trigger.lowerBound && $0.end <= argument.argument.lowerBound })
                        .max(by: { $0.end < $1.end }) else { continue }
                var span = base
                span.end = argument.argument.upperBound
                span.pieces = [Piece(range: argument.argument, signUTF16: argument.signUTF16)]
                span.ownsArgument = true
                candidates.append(span)
            }
        }
        // The rewind grammar refuses a signed or decimal amount (RW-N8): the command words stay
        // heard, the refused amount stays neutral and owns no count.
        for index in candidates.indices where candidates[index].checksRewindPunctuation {
            let span = candidates[index]
            if RewindDuration.invalidPunctuation(text, words: tokens, range: span.start..<span.end, amountStart: span.triggerEnd) {
                candidates[index].pieces = []
                candidates[index].refusedArgument = true
            }
        }
        // A value, title or app name is its owner's data: a phrase spoken inside it is not shown as
        // another command, matching admission's protected-title and app-name ownership.
        let owned = candidates.filter(\.ownsArgument).flatMap { $0.pieces.map(\.range) }
        if !owned.isEmpty {
            candidates.removeAll { candidate in
                !candidate.ownsArgument && !candidate.accepted
                    && owned.contains { $0.lowerBound <= candidate.start && candidate.end <= $0.upperBound }
            }
        }
        // Like admission, a complete configured spelling owns its shorter prefix: “Show life
        // transcription” beats bare “Show”, and “Unmute the Chat” beats bare “Unmute”.
        // Accepted app-name evidence above keeps its existing precedence.
        let completeLiterals = candidates.filter {
            $0.completeWithoutArgument && $0.pieces.isEmpty && $0.kind != .fuzzy
        }
        candidates.removeAll { candidate in
            !candidate.accepted && candidate.pieces.isEmpty
                && completeLiterals.contains { $0.start == candidate.start && $0.end > candidate.end }
        }
        candidates.sort {
            // A resolved app name is data even when a nested phrase crosses its end ("Rewind video
            // twenty"). Its accepted ownership wins before ranking remaining heard phrases.
            // Found and fixed by GPT-6.1 Sol; PhraseHighlightTests checks full and cached rendering.
            let leftOwner = $0.accepted && $0.ownsArgument
            let rightOwner = $1.accepted && $1.ownsArgument
            if leftOwner != rightOwner { return leftOwner }
            if $0.priority != $1.priority { return $0.priority < $1.priority }
            if $0.end - $0.start != $1.end - $1.start { return $0.end - $0.start > $1.end - $1.start }
            // An accepted occurrence first; then a fixed literal phrase before a parsed argument on the
            // same words (“Rewind video five seconds” stays one phrase, as admission ranks it).
            if $0.accepted != $1.accepted { return $0.accepted }
            if $0.pieces.isEmpty != $1.pieces.isEmpty { return $0.pieces.isEmpty }
            return $0.start < $1.start
        }
        var matches: [Span] = []
        for candidate in candidates where matches.allSatisfy({ $0.end <= candidate.start || candidate.end <= $0.start }) {
            matches.append(candidate)
        }
        matches.sort { $0.start < $1.start }
        // Bind the outcome before a repeat count extends its span. Neither a nested trigger
        // nor the same words with a different owner may inherit it. — GPT-6.2 Astra; GPT-6.3 Astra
        for mark in accepted where mark.occurrence != nil && !mark.requiresTranslation {
            let range = mark.range
            guard !range.isEmpty, range.lowerBound >= 0, range.upperBound <= ranges.count,
                  tokens.prefix(mark.prefix.count).elementsEqual(mark.prefix),
                  ranges[range.lowerBound].lowerBound >= visibleStart,
                  mark.occurrence == String(text[ranges[range.lowerBound].lowerBound..<ranges[range.upperBound - 1].upperBound]) else { continue }
            if let index = matches.firstIndex(where: { $0.action == mark.action && $0.start == range.lowerBound
                && $0.end == range.upperBound && !$0.refusedArgument && $0.triggerEnd > $0.start }) {
                matches[index].outcome = mark.outcome
                matches[index].reason = mark.reason
            } else if mark.finalEnd, mark.action == PhraseSlot.sleepPhrase.rawValue,
                      matches.allSatisfy({ $0.end <= range.lowerBound || range.upperBound <= $0.start }) {
                // The final-only End spelling is deliberately absent from normal phrase search.
                var end = Span(start: range.lowerBound, end: range.upperBound, kind: .dictionary, triggerEnd: range.upperBound)
                end.outcome = mark.outcome
                end.reason = mark.reason
                matches.insert(end, at: matches.firstIndex { $0.start > range.lowerBound } ?? matches.count)
            }
        }
        for index in matches.indices {
            let span = matches[index]
            guard let action = span.action, action != "customScript", !span.refusedArgument, span.completeWithoutArgument || !span.pieces.isEmpty,
                  let count = repeatCount(after: span.end, action: action, tokens: tokens, context: context),
                  index + 1 == matches.count || count.upperBound <= matches[index + 1].start else { continue }
            matches[index].pieces.append(Piece(range: count))
            matches[index].end = count.upperBound
        }
        var result: [Run] = [], cursor = visibleStart
        func emit(through end: String.Index, kind: PhraseMatcher.MatchKind? = nil, argument: Bool = false, outcome: Outcome? = nil, reason: String? = nil) {
            guard cursor < end else { return }
            let part = String(text[cursor..<end])
            if kind == nil, !argument, let last = result.last, last.kind == nil, !last.argument {
                result[result.count - 1].text += part
            } else { result.append(Run(text: part, kind: kind, argument: argument, skipped: outcome == .skipped, outcome: outcome, reason: reason)) }
            cursor = end
        }
        for match in matches {
            emit(through: ranges[match.start].lowerBound)
            if match.triggerEnd > match.start { emit(through: ranges[match.triggerEnd - 1].upperBound, kind: match.kind, outcome: match.outcome, reason: match.reason) }
            for piece in match.pieces.sorted(by: { $0.range.lowerBound < $1.range.lowerBound }) {
                var from = ranges[piece.range.lowerBound].lowerBound
                // The sign the grammar validated in the gap before the amount belongs to it.
                if let offset = piece.signUTF16, let sign = characterIndex(utf16: offset, in: text), cursor <= sign, sign < from {
                    from = sign
                }
                emit(through: from)
                emit(through: ranges[piece.range.upperBound - 1].upperBound, argument: true)
            }
            emit(through: ranges[match.end - 1].upperBound)
        }
        emit(through: text.endIndex)
        return result
    }
}
