import Foundation

// Ethan, 29 November 2026: “The volume rules should be like a reusable component that gets reused
// across all these different things that use volume.” This is the one editable owner of the spoken
// volume grammar shared by Spotify volume, Output volume and YouTube/Video volume: the 0–100
// absolute range, “to” before a value, percent units, plus/minus (and up/down) percentage points,
// the numeric-boundary guards and the trailing “times” rule. It has no device, player, receipt or
// persistence authority; each target keeps its own read/write and readback. Spotify adds its named
// presets on top. Extracted from SpotifyVolumePhrase's parseVolume/parseAdjustment without changing
// their accepted forms; up/down are new synonyms that still need an explicit amount. — Claude Opus 5.5
enum VolumeCommandGrammar {
    static let percentRange = VolumeAdjustment.percentRange
    static let raiseWords: Set<String> = ["plus", "up"]
    static let lowerWords: Set<String> = ["minus", "down"]
    // “Up to fifty” or “down to ten” could mean an absolute level or a change, so neither runs.
    // “Up two” stays +2, as “plus two” always has. A bare “up”/“down” has no amount; this grammar
    // never invents a step size.
    private static let ambiguousAfterDirection: Set<String> = ["to", "too"]
    private static let invalidUnits: Set<String> = ["hundred", "thousand", "point", "times", "percent", "per", "of", "second", "seconds", "sec", "secs", "minute", "minutes", "hour", "hours", "dollars", "pounds", "euros", "decibels", "db"]

    // Absolute or relative volume after a matched command prefix. `start` is the first word after it;
    // `prefixStart`, when the caller knows it, is the prefix's first word, so a written operator
    // inside the matched prefix (including an expanded “… to” spelling) is checked too.
    static func parse(_ text: String, _ words: [String], _ start: Int, prefixStart: Int? = nil) -> (value: VolumeAdjustment, end: Int)? {
        parseArgument(text, words, start, prefixStart: prefixStart).map { (value: $0.value, end: $0.end) }
    }

    // OI-196: the same parse, also reporting where its meaningful argument starts: the spoken
    // direction (“plus ten”, “up by ten”) or the amount after an optional “to”, plus the UTF-16
    // position of the one written sign this grammar validated (“+10”, “- 5”, “−5”). The transcript
    // colours exactly that span; admission keeps reading `parse`. — Claude Opus 5.5
    struct Argument: Equatable {
        let value: VolumeAdjustment
        let end: Int
        let start: Int
        var signUTF16: Int? = nil
    }
    static func parseArgument(_ text: String, _ words: [String], _ start: Int, prefixStart: Int? = nil) -> Argument? {
        var at = start
        // The original optional “to” before plus/minus (“Set volume to plus ten”).
        if ["to", "two", "too"].contains(words[safe: at] ?? ""), ["plus", "minus"].contains(words[safe: at + 1] ?? "") { at += 1 }
        if let direction = words[safe: at], raiseWords.contains(direction) || lowerWords.contains(direction) {
            var amountStart = at + 1
            let synonym = direction == "up" || direction == "down"
            // Plus/minus keep their exact original form; “up by ten” and “down by ten” read naturally.
            if synonym, words[safe: amountStart] == "by" { amountStart += 1 }
            guard !(synonym && ambiguousAfterDirection.contains(words[safe: amountStart] ?? "")),
                  CommandNumber.read(words, at: amountStart) != nil,
                  let parsed = absolute(text, words, amountStart),
                  // A spoken direction already gives the sign: any written operator anywhere in this
                  // command (“- plus ten”, “+ down by ten”) is a mixed sign and is refused.
                  writtenOperators(text, words, prefixStart: prefixStart ?? start, start: start,
                                   valueStart: amountStart, end: parsed.end, allowsSign: false) == 0 else { return nil }
            return Argument(value: .relative(lowerWords.contains(direction) ? -parsed.value : parsed.value), end: parsed.end, start: at)
        }
        // OI-186 / REGRESSION VOL-N5 (literal policy): a written sign is numeric grammar. One ASCII
        // “+”, hyphen-minus “-” or Unicode minus “−”, attached or spaced, directly before the amount
        // (after an optional “to”) is a relative change: “Set volume - 5” is −5, never absolute 5.
        // A doubled or mixed sign, or a sign before “to”, is malformed and refused: it never becomes
        // an absolute level or a bare default. Found by Gemini 4 Neon (R4, with Claude Opus 5.5);
        // fixed by Claude Opus 5.5. — Claude Opus 5.5
        let valueStart = ["to", "two", "too"].contains(words[safe: start] ?? "") && CommandNumber.read(words, at: start + 1) != nil ? start + 1 : start
        guard let sign = writtenSign(text, words, start: start, valueStart: valueStart) else { return nil }
        guard let parsed = absolute(text, words, start, signed: sign != 0),
              writtenOperators(text, words, prefixStart: prefixStart ?? start, start: start,
                               valueStart: valueStart, end: parsed.end, allowsSign: true) != nil else { return nil }
        return sign == 0 ? Argument(value: .absolute(parsed.value), end: parsed.end, start: valueStart)
            : Argument(value: .relative(sign * parsed.value), end: parsed.end, start: valueStart,
                       signUTF16: signLocation(text, before: valueStart))
    }
    // The one sign writtenSign accepted, located in that same gap before the amount.
    private static func signLocation(_ text: String, before index: Int) -> Int? {
        let spans = wordSpans(text)
        guard spans.indices.contains(index) else { return nil }
        let from = index > 0 ? NSMaxRange(spans[index - 1]) : 0
        let found = (text as NSString).rangeOfCharacter(from: CharacterSet(charactersIn: String(signs)),
            options: [], range: NSRange(location: from, length: spans[index].location - from))
        return found.location == NSNotFound ? nil : found.location
    }

    // REGRESSION VOL-N6..N12 (R9, Astra finding 3): a written operator is part of this argument's
    // grammar, checked at the real parsed boundaries of the full command, not only in the gap before
    // the amount. Inside the matched prefix and its optional “to”, between a spoken direction and
    // its amount, inside the value and before its unit, no operator is allowed; only an exact “-”
    // joins two number words (“twenty-five”). The gap directly before the amount may carry one sign
    // only when no spoken direction was used (`allowsSign`). A sign after the value that dangles at
    // the end of the text or leads into another number (“ten +”, “ten + five”) is malformed. A sign
    // before a later non-numeric word belongs to that later speech and is never borrowed. Returns the
    // number of signs directly before the amount, or nil when any operator is malformed.
    // Found by GPT-6.2 Astra; fixed by Claude Opus 5.5. — Claude Opus 5.5
    private static func writtenOperators(_ text: String, _ words: [String], prefixStart: Int, start: Int,
                                         valueStart: Int, end: Int, allowsSign: Bool) -> Int? {
        let spans = wordSpans(text)
        guard spans.count == words.count, prefixStart >= 0, prefixStart <= start, start <= valueStart,
              valueStart < end, end <= words.count else { return nil }
        func operators(before index: Int) -> String { gap(text, before: index, spans: spans).filter(signs.contains).map(String.init).joined() }
        // The real numeric boundary: the gap after the trigger, the optional “to”, a spoken
        // direction and “by” never carry an operator. Joins inside the trigger's own words (an
        // edited “Studio-level volume”, an enabled “You-Tube volume”) are trigger spelling, not a
        // sign, and are not checked. When the matched spelling itself ends in the optional “to”
        // (“Set volume to”), the gap before that “to” is part of the numeric boundary and is
        // checked (Astra R9 operator-scope review). — Claude Opus 5.5
        let expandedTo = prefixStart < start && ["to", "two", "too"].contains(words[start - 1])
        let lower = expandedTo ? start - 1 : max(1, start)
        for index in lower..<(valueStart + 1) where index < valueStart || !allowsSign {
            if !operators(before: index).isEmpty { return nil }
        }
        let leading = operators(before: valueStart).count
        guard leading <= 1 else { return nil }
        // Inside the amount and before its unit: only the plain hyphen of a number word.
        let number = CommandNumber.read(words, at: valueStart)?.words ?? 1
        for index in (valueStart + 1)..<end {
            let between = gap(text, before: index, spans: spans)
            if index < valueStart + number, between == "-" { continue }
            if between.contains(where: signs.contains) { return nil }
        }
        // After the amount: a dangling sign, or one that leads into another number, is malformed.
        let source = text as NSString
        let afterValue = NSMaxRange(spans[end - 1])
        let trailing = end < words.count ? gap(text, before: end, spans: spans)
            : source.substring(from: afterValue)
        if trailing.contains(where: signs.contains), end == words.count || CommandNumber.read(words, at: end) != nil
            || spokenDirectionAmount(words, at: end) { return nil }
        return leading
    }

    // REGRESSION G6-sign (R12; Gemini 4 Neon, reproduced by GPT-6.2 Astra's R10 witness): “Set
    // volume 20 - minus 5” and “20 + plus 5” parsed as absolute 20, because the word after the
    // trailing sign is a spoken direction, not a number, so the sign looked borrowed by later
    // speech. A written sign followed by a spoken direction that is still pending (it ends the
    // words) or leads into an amount (directly, or after “by”/“to”) is one mixed signed amount:
    // malformed, for Spotify, Output and YouTube/Video volume alike, in every revision. Any other
    // following word (“ten - play video”) keeps its own command. Owning tests:
    // Tests/ValueOwnershipTests.swift G6-sign. — Claude Opus 5.5
    private static func spokenDirectionAmount(_ words: [String], at index: Int) -> Bool {
        guard let word = words[safe: index], raiseWords.contains(word) || lowerWords.contains(word) else { return false }
        var amount = index + 1
        if ["by", "to", "too", "two"].contains(words[safe: amount] ?? "") { amount += 1 }
        return amount >= words.count || CommandNumber.read(words, at: amount) != nil
    }

    // One tokenizer for every boundary check here (formerly rebuilt in each helper). Straight reuse;
    // no performance claim. — Claude Opus 5.5
    private static let wordExpression = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}]+")
    private static func wordSpans(_ text: String) -> [NSRange] {
        wordExpression.matches(in: text, range: NSRange(location: 0, length: (text as NSString).length)).map(\.range)
    }

    // REGRESSION VOL-N13 (Astra R9 signed-preset review): a one-word named choice after the trigger
    // (Spotify's Normal/Lowered presets) obeys the same written-operator boundary as an amount. A
    // sign before it (“Spotify volume + normal”, “− lowered”), or dangling after it (“normal +”),
    // never selects the saved absolute preset. A sign before a later independent word is left to
    // that word. Found by GPT-6.2 Astra; fixed by Claude Opus 5.5. — Claude Opus 5.5
    static func unsignedWord(_ text: String, _ words: [String], at start: Int, prefixStart: Int) -> Bool {
        guard words.indices.contains(start) else { return false }
        return writtenOperators(text, words, prefixStart: min(prefixStart, start), start: start,
                                valueStart: start, end: start + 1, allowsSign: false) == 0
    }

    private static let signs: Set<Character> = ["-", "−", "+"]
    private static func gap(_ text: String, before index: Int, spans: [NSRange]) -> String {
        let source = text as NSString
        let from = index > 0 ? NSMaxRange(spans[index - 1]) : 0
        return source.substring(with: NSRange(location: from, length: spans[index].location - from))
    }
    // 0 for no sign, +1 or −1 for one valid sign, nil for a malformed sign.
    private static func writtenSign(_ text: String, _ words: [String], start: Int, valueStart: Int) -> Int? {
        let spans = wordSpans(text)
        guard spans.count == words.count, words.indices.contains(valueStart) else { return 0 }
        if valueStart > start, gap(text, before: start, spans: spans).contains(where: signs.contains) { return nil }
        let found = gap(text, before: valueStart, spans: spans).filter(signs.contains)
        guard let first = found.first else { return 0 }
        guard found.count == 1 else { return nil }
        return first == "+" ? 1 : -1
    }

    // The original Spotify numeric/unit/sign validation. `signed` is set only by `parse` after it
    // has read exactly one valid written sign; every other caller still refuses a sign.
    static func absolute(_ text: String, _ words: [String], _ start: Int, signed: Bool = false) -> (value: Int, end: Int)? {
        let source = text as NSString
        let spans = wordSpans(text)
        guard spans.count == words.count else { return nil }
        var valueStart = start
        if ["to", "two", "too"].contains(words[safe: valueStart] ?? ""), CommandNumber.read(words, at: valueStart + 1) != nil { valueStart += 1 }
        guard let number = CommandNumber.read(words, at: valueStart), percentRange.contains(number.value) else { return nil }
        var end = valueStart + number.words
        // “Light brightness one hundred and twenty” is one out-of-range
        // amount. Never truncate it to 100, even with sentence timing off.
        // A real following command (“... one hundred and play music”) is separate.
        if words[end - 1] == "hundred", words[safe: end] == "and",
           CommandNumber.read(words, at: end + 1) != nil { return nil }
        // Minus signs are discarded by the shared word tokenizer; inspect
        // the original value boundary rather than accidentally setting +5.
        // REGRESSION VOL-N5: “Set volume - 5” put a space between the sign and the value, so
        // only the adjacent character was checked and it became absolute 5. Any sign in the gap
        // after the previous word refuses the value, for all three volume owners. Fixture VOL-N5
        // in Tests/Fixtures/CommandRegressions.json. Found by Gemini 4 Neon (R4, with Claude Opus 5.5);
        // fixed by Claude Opus 5.5. — Claude Opus 5.5
        let start = spans[valueStart].location
        let gapStart = valueStart > 0 ? NSMaxRange(spans[valueStart - 1]) : 0
        let gap = source.substring(with: NSRange(location: gapStart, length: start - gapStart))
        if !signed, gap.contains(where: { ["-", "−", "+"].contains($0) }) { return nil }
        var hasUnit = false
        if words[safe: end] == "percent" { end += 1; hasUnit = true }
        else if words[safe: end] == "per", words[safe: end + 1] == "cent" { end += 2; hasUnit = true }
        else if words[safe: end] == "per", end + 1 == words.count { end += 1 }
        if end < words.count {
            let repeated: Bool
            if case .value(_, let used) = CommandRepetition.count(in: words, after: end) {
                repeated = words[end + used - 1] == "times"
            } else { repeated = false }
            // Do not turn “forty point five”, “one hundred five”, a planned
            // action, or an unsupported unit into a different volume.
            let pendingCount = hasUnit && CommandNumber.read(words, at: end).map { end + $0.words == words.count } == true
            guard repeated || pendingCount || (CommandNumber.read(words, at: end) == nil && !invalidUnits.contains(words[end])) else { return nil }
        }
        return (number.value, end)
    }

    // Ethan, 4 December 2026: “why didn't it log an action if it heard the command? That's a bug.”
    // H Chat had actually heard “So yeah, I got volume plus fifteen”: a complete amount after the
    // configured prefix's keyword, but no configured prefix, so nothing was admitted or shown.
    // This only finds that near miss for feedback. It never runs a command, never guesses the
    // missing word and leaves every configured prefix and its context rules as the sole authority.
    // The amount must end the finalized words (an optional “N times” and please/now may follow),
    // and the keyword must not follow a determiner such as “the volume”, which is description.
    // Found and fixed by Claude Opus 5.5. — Claude Opus 5.5
    private static let describedVolume: Set<String> = ["the", "a", "an", "my", "your", "this", "that", "these",
        "those", "his", "her", "its", "our", "their", "what", "which", "whose", "of", "no", "any"]
    static func unclaimedAmount(_ text: String, _ words: [String], keywords: Set<String>,
                                claimed: [Range<Int>]) -> Range<Int>? {
        guard let index = words.indices.last(where: { keywords.contains(words[$0]) }),
              !claimed.contains(where: { $0.contains(index) }),
              index == 0 || !describedVolume.contains(words[index - 1]),
              let parsed = parse(text, words, index + 1), parsed.end > index + 1 else { return nil }
        var end = parsed.end
        if case .value(_, let used) = CommandRepetition.count(in: words, after: end), words[end + used - 1] == "times" { end += used }
        while end < words.count, words[end] == "please" || words[end] == "now" { end += 1 }
        return end == words.count ? index..<end : nil
    }
}
