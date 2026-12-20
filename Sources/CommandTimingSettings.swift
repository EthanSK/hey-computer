import Foundation

struct CommandTimingSettings: Equatable {
    enum Mode: String, CaseIterable { case inherited, literal, timed, both }
    static let preferenceKey = "commandTimingModes"
    static let enabledPreferenceKey = "commandTimingEnabled"
    static let defaultEnabled = true
    private(set) var overrides: [String: String]
    let loadValid: Bool

    init(defaults: UserDefaults) {
        // Keep unrecognized saved entries verbatim when another command is edited.
        let raw = defaults.object(forKey: Self.preferenceKey)
        let decoded = raw as? [String: String]
        overrides = decoded ?? [:]
        loadValid = raw == nil || decoded != nil
    }
    init(overrides: [String: String] = [:]) { self.overrides = overrides; loadValid = true }
    func mode(for command: String) -> Mode {
        overrides[command].flatMap(Mode.init(rawValue:)) ?? .inherited
    }
    // Ethan’s “layers of sensitivity”. Keep an inherited recommendation
    // separate from an explicit choice, including when the app switch is off.
    // Open, Show and Switch all resolve through the same Home command. Ethan
    // heard "open code" in a video. Require the start gap even during playback.
    static let sensitive: Set<String> = [PhraseSlot.backPhrase.rawValue, PhraseSlot.zoomInPhrase.rawValue,
        PhraseSlot.switchAppPhrase.rawValue, PhraseSlot.leftHalfPhrase.rawValue]
    // "Speak" can be part of narration. Only this wording (including
    // "Speak again") needs the extra start gap in the restore command.
    func protectsSpeak(enabled: Bool) -> Bool {
        enabled && mode(for: PhraseSlot.unsilencePhrase.rawValue) == .inherited
    }
    static func inheritedMode(for command: String, enabled: Bool) -> Mode {
        enabled ? (sensitive.contains(command) ? .both : .timed) : .literal
    }
    func effectiveMode(for command: String, enabled: Bool = Self.defaultEnabled) -> Mode {
        let choice = mode(for: command)
        return choice == .inherited ? Self.inheritedMode(for: command, enabled: enabled) : choice
    }
    static func bypassesDuringPlayback(_ key: String, both: Bool) -> Bool {
        !both && key != PhraseSlot.backPhrase.rawValue
    }
    func usesTiming(_ command: String, enabled: Bool = Self.defaultEnabled, videoPlaying: Bool = false) -> Bool {
        let mode = effectiveMode(for: command, enabled: enabled)
        return mode != .literal && !(videoPlaying && Self.bypassesDuringPlayback(command, both: mode == .both))
    }
    @discardableResult mutating func set(_ mode: Mode, for command: String) -> Bool {
        guard loadValid, !command.isEmpty else { return false }
        if mode == .inherited { overrides[command] = nil }
        else { overrides[command] = mode.rawValue }
        return true
    }
    @discardableResult func save(to defaults: UserDefaults) -> Bool {
        guard loadValid else { return false }
        if overrides.isEmpty { defaults.removeObject(forKey: Self.preferenceKey) }
        else { defaults.set(overrides, forKey: Self.preferenceKey) }
        return true
    }
}

// Ethan's per-command “rejection words”: literal adjacent words, separate from
// sentence timing and speaker identity. One saved owner serves Home, MCP and all
// recognition paths. Explicit empty lists override shipped defaults. — GPT-6.1 Sol
struct CommandRejectionWords: Equatable {
    struct Entry: Equatable, Codable {
        var before: [String] = []
        var after: [String] = []
        var sentence = SentenceRule()
        var isEmpty: Bool { before.isEmpty && after.isEmpty && !sentence.isActive }
    }

    // Ethan's “best effort sentence detection” only recognises an ordered fragment
    // beside this command. Unknown phrasing is welcome. The original single-word
    // exclusions and speech timing stay independent, even in Trial. — GPT-6.3 Astra
    struct SentenceRule: Codable, Equatable {
        enum Mode: String, Codable, CaseIterable { case off, trial, on }
        var mode: Mode = .off
        var before: [String] = []
        var after: [String] = []
        var isActive: Bool { mode != .off && (!before.isEmpty || !after.isEmpty) }
        var fields: [String: Any] { ["mode": mode.rawValue, "before": before, "after": after] }

        static func parse(_ text: String) throws -> [String] {
            guard text.utf8.count <= 4096 else { throw Failure.invalidPhrases }
            var result: [String] = []
            for item in text.components(separatedBy: CharacterSet(charactersIn: ",\n\r")) {
                let words = item.split(whereSeparator: \.isWhitespace)
                guard !words.isEmpty else { continue }
                guard words.count <= 8 else { throw Failure.invalidPhrases }
                let phrase = try words.map { word -> String in
                    guard let normalized = try? CommandRejectionWords.parse(String(word)).first else {
                        throw Failure.invalidPhrases
                    }
                    return normalized
                }.joined(separator: " ")
                guard phrase.utf8.count <= 120 else { throw Failure.invalidPhrases }
                if !result.contains(phrase) { result.append(phrase) }
                guard result.count <= 32 else { throw Failure.invalidPhrases }
            }
            return result
        }
        var valid: Bool {
            (try? Self.parse(before.joined(separator: ","))) == before &&
            (try? Self.parse(after.joined(separator: ","))) == after
        }
    }
    enum Side: String { case before, after }
    struct Match: Equatable {
        let side: Side
        let word: String
        var sentenceMode: SentenceRule.Mode?
    }
    static let preferenceKey = "commandRejectionWords"
    static let sentencePreferenceKey = "commandSentenceRules"
    static let defaults: [String: Entry] = [PhraseSlot.backPhrase.rawValue: Entry(before: ["to"],
        sentence: .init(mode: .on, before: ["you can", "you can't", "you cannot", "you can not"]))]
    private(set) var overrides: [String: Entry]
    let loadValid: Bool
    init(overrides: [String: Entry] = [:]) { self.overrides = overrides; loadValid = true }
    init(defaults: UserDefaults) {
        let saved = defaults.object(forKey: Self.preferenceKey) ?? [String: [String: [String]]]()
        guard let raw = saved as? [String: [String: [String]]], raw.values.allSatisfy({ Set($0.keys) == ["before", "after"] }) else {
            overrides = [:]; loadValid = false; return
        }
        var decoded: [String: Entry] = [:]
        for (key, words) in raw {
            decoded[key] = Entry(before: words["before"]!, after: words["after"]!,
                                 sentence: Self.defaults[key]?.sentence ?? .init())
        }
        guard decoded.values.allSatisfy(Self.valid) else { overrides = [:]; loadValid = false; return }
        // Preserve the original preference shape and explicit empty lists across upgrades.
        if let value = defaults.object(forKey: Self.sentencePreferenceKey) {
            guard let data = value as? Data, let rules = try? JSONDecoder().decode([String: SentenceRule].self, from: data),
                  rules.values.allSatisfy(\.valid) else { overrides = decoded; loadValid = false; return }
            for (key, rule) in rules { decoded[key, default: Self.defaults[key] ?? Entry()].sentence = rule }
        }
        overrides = decoded; loadValid = true
    }
    func entry(for command: String) -> Entry { overrides[command] ?? Self.defaults[command] ?? Entry() }
    @discardableResult mutating func set(_ entry: Entry, for command: String) -> Bool {
        guard loadValid, !command.isEmpty, Self.valid(entry) else { return false }
        overrides[command] = entry
        return true
    }
    func save(to defaults: UserDefaults) {
        guard loadValid, let rules = try? JSONEncoder().encode(overrides.mapValues(\.sentence)) else { return }
        defaults.set(rules, forKey: Self.sentencePreferenceKey)
        defaults.set(overrides.mapValues { ["before": $0.before, "after": $0.after] }, forKey: Self.preferenceKey)
    }
    enum Failure: LocalizedError {
        case invalid, invalidPhrases
        var errorDescription: String? {
            switch self {
            case .invalid: return "Use up to 32 single words, separated by commas. Each can have up to 64 characters."
            case .invalidPhrases: return "Use up to 32 short phrases separated by commas. Each can have up to 8 words."
            }
        }
    }
    private static func valid(_ entry: Entry) -> Bool {
        entry.sentence.valid && (try? parse(entry.before.joined(separator: ","))) == entry.before
            && (try? parse(entry.after.joined(separator: ","))) == entry.after
    }
    static func parse(_ text: String) throws -> [String] {
        guard text.utf8.count <= 4096 else { throw Failure.invalid }
        var result: [String] = []
        for part in text.components(separatedBy: CharacterSet(charactersIn: ",\n\r")) {
            let trimmed = part.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty { continue }
            // One written word may have several recognizer tokens (don't → don, t).
            // Preserve its apostrophe, never accept whitespace-separated phrases. Opus F2.
            let word = trimmed.lowercased().replacingOccurrences(of: "’", with: "'")
                .trimmingCharacters(in: CharacterSet.punctuationCharacters.subtracting(CharacterSet(charactersIn: "'")))
            guard word.count <= 64,
                  word.range(of: #"^[\p{L}\p{N}]+(?:'[\p{L}\p{N}]+)*$"#, options: .regularExpression) != nil else { throw Failure.invalid }
            if !result.contains(word) { result.append(word) }
            guard result.count <= 32 else { throw Failure.invalid }
        }
        return result
    }
    func match(_ key: String, words: [String], range: Range<Int>, starts: Set<Int> = [],
               breaks: Set<Int> = []) -> Match? {
        guard range.lowerBound >= 0, !range.isEmpty, range.upperBound <= words.count else { return nil }
        let entry = entry(for: key)
        if let match = adjacent(entry.before, entry.after, words: words, range: range, starts: starts) { return match }
        let rule = entry.sentence
        guard rule.isActive, var match = adjacent(rule.before, rule.after, words: words, range: range,
                                                   starts: starts.union(breaks)) else { return nil }
        match.sentenceMode = rule.mode
        return match
    }
    private func adjacent(_ before: [String], _ after: [String], words: [String], range: Range<Int>,
                          starts: Set<Int>) -> Match? {
        for word in before {
            let tokens = PhraseMatcher.words(word), lower = range.lowerBound - tokens.count
            if lower >= 0, !tokens.isEmpty,
               !(lower + 1...range.lowerBound).contains(where: starts.contains),
               Array(words[lower..<range.lowerBound]) == tokens { return .init(side: .before, word: word) }
        }
        for word in after {
            let tokens = PhraseMatcher.words(word), upper = range.upperBound + tokens.count
            if upper <= words.count, !tokens.isEmpty,
               !(range.upperBound..<upper).contains(where: starts.contains),
               Array(words[range.upperBound..<upper]) == tokens { return .init(side: .after, word: word) }
        }
        return nil
    }
    // A recognizer may have only the first token of a contraction so far.
    func needsFollowingContext(_ key: String, words: [String], end: Int, starts: Set<Int> = [],
                               breaks: Set<Int> = []) -> Bool {
        guard end >= 0, end <= words.count else { return true }
        let entry = entry(for: key)
        let following = words.dropFirst(end)
        func unfinished(_ word: String) -> Bool {
            let tokens = PhraseMatcher.words(word)
            return following.count < tokens.count && tokens.starts(with: following)
        }
        guard !(end..<words.count).contains(where: starts.contains) else { return false }
        if entry.after.contains(where: unfinished) { return true }
        return entry.sentence.mode == .on && !entry.sentence.after.isEmpty &&
            !(end..<words.count).contains(where: breaks.contains) && entry.sentence.after.contains(where: unfinished)
    }

}

// Keep Ethan's “trial mode” separate from dispatch claims. Record the matching
// rule and position in memory only. Never retain audio or surrounding speech. — GPT-6.3 Astra
struct SentenceTrialHistory {
    struct Observation {
        let key: String
        let match: CommandRejectionWords.Match
        let document: UUID
        let range: Range<Int>
        let audio: ClosedRange<Double>?
        let date: Date
    }
    private(set) var recent: [Observation] = []
    mutating func observe(_ key: String, match: CommandRejectionWords.Match, document: UUID,
                          range: Range<Int>, audio: ClosedRange<Double>?) {
        guard match.sentenceMode == .trial, !recent.contains(where: { previous in
            guard previous.key == key, previous.document == document else { return false }
            if let old = previous.audio, let audio { return SpeechOccurrenceTimings.overlaps(old, audio) }
            return previous.range == range
        }) else { return }
        recent.append(.init(key: key, match: match, document: document, range: range, audio: audio, date: Date()))
        if recent.count > 64 { recent.removeFirst() }
    }
}
