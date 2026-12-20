import Foundation

@main enum CustomScriptPhraseTests {
    @MainActor static func main() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let script = directory.appendingPathComponent("fixture.sh")
        try Data("printf '%s\\n' \"$1\" >> result.txt\n".utf8).write(to: script)
        let phrases = ["Fingerbot", "Fingerbots", "Fingerboard", "Fingerboards", "finger bought", "finger both", "finger but", "finger butt", "finger pot"]
        let entry: [String: Any] = [
            "name": "Fixture", "phrases": phrases, "executable": "/bin/sh",
            "arguments": [script.path, "one literal; argument"], "workingDirectory": directory.path
        ]
        let config = try CustomScriptPhrases(data: JSONSerialization.data(withJSONObject: [entry]))
        let helper = AppPaths.support.appendingPathComponent("Scripts/StartSkydive").path
        let directional = CustomScriptPhrases.Command(name: "Renamed", phrases: ["Stop Skydive", "End Skydive"],
            executable: helper, arguments: ["--stop"], workingDirectory: nil)
        let startOnly = CustomScriptPhrases.Command(name: "Stop Skydive", phrases: ["Start Skydive"],
            executable: helper, arguments: ["--start"], workingDirectory: nil)
        let alias = CustomScriptPhrases.Command(name: "Other", phrases: ["Other action"],
            executable: helper, arguments: ["--stop"], workingDirectory: nil)
        let registered = try CustomScriptPhrases(entries: [directional, startOnly])
        let ambiguous = try CustomScriptPhrases(entries: [directional, alias])
        let startConfig = try CustomScriptPhrases(entries: [startOnly])
        precondition(registered.skydiveStop == directional && ambiguous.skydiveStop == nil && startConfig.skydiveStop == nil)
        for phrase in directional.phrases { precondition(registered.command(for: phrase) == registered.skydiveStop) }
        // No actual Skydive helper, application, or menu is touched.
        func fixture(_ program: String, _ args: [String] = [], limit: Double = 1) async -> String {
            let command = CustomScriptPhrases.Command(name: "Fixture", phrases: ["Test"], executable: program,
                arguments: args, workingDirectory: nil)
            return await SkydiveStopAttempt().run(command, timeout: limit)
        }
        let success = await fixture("/usr/bin/true"), failure = await fixture("/usr/bin/false")
        let missing = await fixture(directory.appendingPathComponent("missing").path)
        let stalled = await fixture("/bin/sleep", ["5"], limit: 0.04)
        let cancelled = await fixture("/usr/bin/true", limit: 0)
        precondition(success == "idle_or_submitted" && failure == "exit_1" && missing == "launch_failed")
        precondition(stalled == "timeout" && cancelled == "cancelled")
        for form in ["Fingerbot", "Fingerbots", "finger bot", "finger bots.", "finger-bot", "finger-bots",
                     "fingerboard", "Finger board", "finger boards", "finger bought", "finger both", "finger but", "finger butt"] {
            precondition(config.command(for: form)?.name == "Fixture", form)
        }
        for mention in ["I said Finger bots", "Does fingerboard work?", "Finger bot is your command",
                        "don't finger bot", "Finger bot twice", "finger bot finger bot",
                        "Finger but I need a pause", "I said finger butt", "Use your finger both times"] {
            precondition(config.command(for: mention) == nil, mention)
        }
        do {
            _ = try CustomScriptPhrases(data: JSONSerialization.data(withJSONObject: [entry, entry]))
            preconditionFailure("Overlapping commands must not both claim one phrase")
        } catch CustomScriptPhrases.ConfigError.duplicatePhrase {}

        let file = directory.appendingPathComponent("CustomPhrases.json")
        try config.save(replacing: [], to: file)
        let loaded = try CustomScriptPhrases.load(from: file)
        precondition(loaded.entries == config.entries)
        let added = CustomScriptPhrases.Command(name: "Another", phrases: ["Local test"],
                                                executable: "/usr/bin/true", arguments: nil, workingDirectory: nil)
        let edited = try CustomScriptPhrases(entries: loaded.entries + [added])
        try edited.save(replacing: loaded.entries, to: file)
        let reloaded = try CustomScriptPhrases.load(from: file)
        precondition(reloaded.entries == edited.entries && reloaded.command(for: "finger bot") == loaded.entries.first)
        do {
            try config.save(replacing: loaded.entries, to: file)
            preconditionFailure("A stale editor must preserve newer changes")
        } catch CustomScriptPhrases.ConfigError.changed {}
        let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
        precondition(permissions?.intValue == 0o600)

        var finals = CustomSpeechFinals()
        for (text, start, end) in [("I said finger bots", 0.0, 1.0), ("Finger bots", 1.5, 2.0),
                                   ("finger-bots", 1.5, 2.0), ("fingerboard", 1.501, 2.02)] {
            guard finals.accept(start: start, end: end), let command = config.command(for: text) else { continue }
            let process = try command.launch { _ in }
            process.waitUntilExit()
            precondition(process.terminationStatus == 0)
        }
        let result = try String(contentsOf: directory.appendingPathComponent("result.txt"), encoding: .utf8)
        precondition(result == "one literal; argument\n", "Exactly one script invocation with literal arguments")
        precondition(finals.accept(start: 2.5, end: 3.0), "A new utterance may run the command again")
        // Internal silence must not turn a saved multipart phrase into separate
        // groups. Existing quiet finality and first-complete ownership still apply.
        let multipart = try CustomScriptPhrases(entries: [.init(name: "Mixed pause fixture",
            phrases: ["Fixture green canvas"], executable: "/usr/bin/true", arguments: nil, workingDirectory: nil)])
        let matchesMultipart = { multipart.command(for: $0) != nil }
        for gap in [1.0, 1.5, 2.0, 2.1, 3.0] {
            var speech = TimedCustomSpeech()
            let words = ["ordinary", "fixture", "green", "canvas", "talk"]
            let starts = [0.1, 1.1, 1.2 + gap, 1.4 + gap, 2.4 + gap]
            let spans = zip(words, starts).map { (word: $0.0, start: $0.1, end: $0.1 + 0.1) }
            speech.update(words.joined(separator: " "), timings: spans, matches: matchesMultipart, registry: multipart)
            precondition(speech.completed(through: spans[3].end + 1.9, quietFinals: [], matches: matchesMultipart).isEmpty,
                "Internal matching does not bypass quiet finality")
            let emitted = speech.completed(through: spans.last!.end + 1.1, quietFinals: [], matches: matchesMultipart)
            precondition(emitted.map(\.text) == (gap <= 2 ? ["fixture green canvas"] : []), "Mixed literal gap \(gap)")
            precondition(speech.completed(through: 10, quietFinals: [], matches: matchesMultipart).isEmpty, "No repeated mixed command")
        }
        let separate = try CustomScriptPhrases(entries: [.init(name: "Complete aliases fixture",
            phrases: ["red", "green", "red green"], executable: "/usr/bin/true", arguments: nil, workingDirectory: nil)])
        // R12 CUST-R12 (Ethan: a longer complete command owns its shorter prefix; no 0.72 s cut):
        // a 0.9 s gap fits the articulation rule, so the longer saved phrase owns both words. Past
        // the rule (2.5 s) the two complete phrases stay separate. Formerly ["red", "green"] at
        // 0.9 s. UNRUN. — Claude Opus 5.5
        let distinctWords = ["ordinary", "red", "green", "talk"]
        let matchesSeparate = { separate.command(for: $0) != nil }
        for (gap, expected) in [(0.9, ["red green"]), (2.5, ["red", "green"])] {
            var distinct = TimedCustomSpeech()
            let distinctTimes = zip(distinctWords, [0.1, 1.1, 1.2 + gap, 2.2 + gap]).map { (word: $0.0, start: $0.1, end: $0.1 + 0.1) }
            distinct.update(distinctWords.joined(separator: " "), timings: distinctTimes, matches: matchesSeparate, registry: separate)
            precondition(distinct.completed(through: 10, quietFinals: [], matches: matchesSeparate).map(\.text) == expected,
                "The longer complete key owns its prefix only while its own words fit: \(gap)")
        }
        var timed = TimedCustomSpeech()
        let first = [("fingerbot", 0.5, 1.1)]
        timed.update("Fingerbot", timings: first)
        precondition(timed.completed(through: 2.9, quietFinals: []).isEmpty)
        precondition(timed.completed(through: 3.2, quietFinals: []) == [CustomCommandUtterance("fingerbot")])
        let both = first + [("finger", 4.0, 4.3), ("bot", 4.3, 4.65)]
        timed.update("Fingerbot. Finger bot.", timings: both)
        precondition(timed.completed(through: 7.0, quietFinals: []) == [CustomCommandUtterance("finger bot", wordRange: 1..<3)])
        precondition(timed.completed(through: 7.5, quietFinals: [CustomCommandUtterance("Fingerbot finger bot")]).isEmpty)
        for forms in [[("fingerbot", 1.4, 1.8)], [("finger", 1.4, 1.6), ("bot", 1.6, 1.8)]] {
            var between = TimedCustomSpeech()
            let words = [("test", 0.1, 0.5)] + forms + [("another", 2.7, 2.9), ("word", 2.9, 3.2)]
            let phrase = words.map { $0.0 }.joined(separator: " ")
            between.update(phrase, timings: words)
            let detections = between.completed(through: 4.0, quietFinals: []).filter { config.command(for: $0.text) != nil }
            precondition(detections.count == 1)
            precondition(detections.first?.wordRange == 1..<(1 + forms.count))
            between.update(phrase, timings: words)
            precondition(between.completed(through: 4.1, quietFinals: []).allSatisfy { config.command(for: $0.text) == nil })
        }
        // The recording's decoder placed a 640 ms gap between the two words
        // and the punctuation at the first following word's start time.
        var modelClock = TimedCustomSpeech()
        let decoded = [("test", 1.92, 2.0), ("finger", 3.52, 3.84), ("bot", 4.48, 4.64),
                       ("this", 4.64, 4.72), ("is", 4.80, 4.88), ("different", 5.12, 5.20)]
        modelClock.update("Test finger bot. This is different.", timings: decoded)
        let accepted = modelClock.completed(through: 8, quietFinals: []).filter { config.command(for: $0.text) != nil }
        precondition(accepted == [CustomCommandUtterance("finger bot", wordRange: 1..<3)])
        // LITERAL POLICY (R11, with the saved registry as production passes it): reported, negated
        // and quoted speech, a phrase followed by more words and a phrase before a pause each run
        // the saved command once, at its exact range. Formerly negatives. — Claude Opus 5.5
        let literalMatches: (String) -> Bool = { config.command(for: $0) != nil }
        for lead in ["I said", "Don't"] {
            var quoted = TimedCustomSpeech()
            let words = PhraseMatcher.words(lead)
            let spans = words.enumerated().map { i, word in (word, Double(i) * 0.2, Double(i + 1) * 0.2) }
            quoted.update(lead + ". Fingerbot.", timings: spans + [("fingerbot", 3.0, 3.6)], registry: config)
            precondition(quoted.completed(through: 6, quietFinals: [], matches: literalMatches)
                == [CustomCommandUtterance("fingerbot", wordRange: 2..<3)], lead)
        }
        var mentionedAcrossPause = TimedCustomSpeech()
        mentionedAcrossPause.update("Fingerbot was mentioned", timings: first + [("was", 1.95, 2.1), ("mentioned", 2.1, 2.5)], registry: config)
        precondition(mentionedAcrossPause.completed(through: 5, quietFinals: [], matches: literalMatches) == [CustomCommandUtterance("fingerbot")])
        var extended = TimedCustomSpeech()
        extended.update("Fingerbot", timings: first, registry: config)
        precondition(extended.completed(through: 2.0, quietFinals: [], matches: literalMatches).isEmpty)
        extended.update("Fingerbot works", timings: first + [("works", 1.25, 1.6)], registry: config)
        precondition(extended.completed(through: 4.0, quietFinals: [], matches: literalMatches) == [CustomCommandUtterance("fingerbot")])
        precondition(extended.completed(through: 6.0, quietFinals: [.init("Fingerbot works")], matches: literalMatches).isEmpty, "Once only")
        var unaligned = TimedCustomSpeech()
        unaligned.update("Fingerbot", timings: [("fingerbot", 0.5, 0.5)])
        precondition(unaligned.completed(through: 4.0, quietFinals: []).isEmpty)
        precondition(unaligned.completed(through: 4.0, quietFinals: [CustomCommandUtterance("Fingerbot")]) == [CustomCommandUtterance("Fingerbot")])
        let matches: (String) -> Bool = { config.command(for: $0) != nil }
        let split = [("finger", 1.2, 1.44), ("bot", 3.92, 4.0)]
        var distortedClock = TimedCustomSpeech()
        distortedClock.update("Finger bot", timings: split)
        precondition(distortedClock.completed(through: 3.8, quietFinals: [], matches: matches).isEmpty)
        let final = CustomCommandUtterance("Finger bot")
        precondition(distortedClock.completed(through: 4.7, quietFinals: [final], matches: matches) == [final])
        precondition(distortedClock.completed(through: 5, quietFinals: [final], matches: matches).isEmpty)
        var timedWhole = TimedCustomSpeech()
        timedWhole.update("Finger bot", timings: split, matches: matches)
        precondition(timedWhole.completed(through: 5, quietFinals: [], matches: matches).isEmpty)
        precondition(timedWhole.completed(through: 6.1, quietFinals: [], matches: matches) == [.init("finger bot")])
        timedWhole.update("Finger bot", timings: split, matches: matches)
        precondition(timedWhole.completed(through: 7, quietFinals: [], matches: matches).isEmpty)
        precondition(timedWhole.completed(through: 8, quietFinals: [final], matches: matches).isEmpty)
        // R12 CUST-R12: the removed repeated-attempt rule read each of these as ONE attempt (the last
        // alias). Every complete alias is now its own occurrence. UNRUN. — Claude Opus 5.5
        let merged = "Finger but finger bought"
        func scanned(_ text: String) -> [Range<Int>] { config.textOccurrences(in: .init(text)).map(\.wordRange) }
        precondition(scanned(merged) == [0..<2, 2..<4])
        precondition(scanned("Finger pot Fingerbot") == [0..<2, 2..<3])
        precondition(scanned("Finger pot. Finger board.") == [0..<2, 2..<4])
        precondition(scanned("I said finger but finger bought") == [2..<4, 4..<6])
        precondition(scanned("Finger pot hello chat") == [0..<2])
        let other = CustomScriptPhrases.Command(name: "Different", phrases: ["Blue lamp"], executable: "/usr/bin/true", arguments: nil, workingDirectory: nil)
        let multi = try CustomScriptPhrases(entries: config.entries + [other])
        precondition(multi.textOccurrences(in: .init("Finger pot blue lamp")).map(\.text) == ["finger pot", "blue lamp"])
        // Ethan's 4 December “Codex height full codex height tall”: the first command ran and the
        // second, later in the same recognition context, never did. — Claude Opus 5.5
        let multiMatches: (String) -> Bool = { multi.command(for: $0) != nil }
        let opening = [("finger", 0.1, 0.4), ("bot", 0.4, 0.7)]
        var sameContext = TimedCustomSpeech()
        sameContext.update("Finger bot", timings: opening, matches: multiMatches)
        precondition(sameContext.completed(through: 2.8, quietFinals: [], matches: multiMatches) == [.init("finger bot")])
        // A compressed token clock keeps the second command inside the first one's group.
        let joined = opening + [("blue", 1.0, 1.2), ("lamp", 1.2, 1.5)]
        sameContext.update("Finger bot blue lamp", timings: joined, matches: multiMatches)
        precondition(sameContext.completed(through: 3.0, quietFinals: [], matches: multiMatches).isEmpty)
        let joinedFinal = CustomCommandUtterance("Finger bot blue lamp")
        precondition(sameContext.completed(through: 3.6, quietFinals: [joinedFinal], matches: multiMatches) == [.init("blue lamp", wordRange: 2..<4)],
                     "The quiet final runs only the words after the command that already ran")
        precondition(sameContext.completed(through: 4.0, quietFinals: [joinedFinal], matches: multiMatches).isEmpty, "Neither command runs twice")
        var afterFallback = TimedCustomSpeech()
        afterFallback.update("Finger bot", timings: opening, matches: multiMatches)
        precondition(afterFallback.completed(through: 1.5, quietFinals: [.init("Finger bot")], matches: multiMatches) == [.init("Finger bot")])
        let later = opening + [("blue", 3.0, 3.2), ("lamp", 3.2, 3.5)]
        afterFallback.update("Finger bot blue lamp", timings: later, matches: multiMatches)
        precondition(afterFallback.completed(through: 5.6, quietFinals: [], matches: multiMatches) == [.init("blue lamp", wordRange: 2..<4)],
                     "A quiet-final command no longer silences the next one")
        precondition(afterFallback.completed(through: 6.0, quietFinals: [.init("Finger bot blue lamp")], matches: multiMatches).isEmpty)
        // LITERAL POLICY (R11): the later complete saved phrase runs at its exact range, whatever
        // words precede it; the earlier command never runs twice. Formerly negatives. — Claude Opus 5.5
        for extra in ["Finger bot I said blue lamp", "Finger bot don't blue lamp"] {
            var mention = TimedCustomSpeech()
            let words = PhraseMatcher.words(extra)
            let spans = words.enumerated().map { index, word in (word, 0.1 + Double(index) * 0.3, 0.35 + Double(index) * 0.3) }
            mention.update("Finger bot", timings: Array(spans.prefix(2)), matches: multiMatches, registry: multi)
            precondition(mention.completed(through: 3, quietFinals: [], matches: multiMatches, registry: multi).count == 1)
            mention.update(extra, timings: spans, matches: multiMatches, registry: multi)
            precondition(mention.completed(through: 4, quietFinals: [.init(extra)], matches: multiMatches, registry: multi)
                == [.init("blue lamp", wordRange: 4..<6)], "The later saved phrase runs once: " + extra)
            precondition(mention.completed(through: 5, quietFinals: [.init(extra)], matches: multiMatches, registry: multi).isEmpty, extra)
        }
        // R12 CUST-R12: “Finger but finger bought” in the production registry path is two runs, each
        // once; the republished quiet final replays neither. Formerly one (the last alias). UNRUN.
        var repeatFinal = TimedCustomSpeech()
        let spans = [("finger", 0.1, 0.4), ("but", 0.4, 0.8), ("finger", 1.0, 1.3), ("bought", 1.3, 1.7)]
        repeatFinal.update(merged, timings: spans, matches: matches, registry: config)
        let copied = [CustomCommandUtterance(merged)]
        precondition(repeatFinal.completed(through: 3.8, quietFinals: copied, matches: matches, registry: config)
            == [.init("finger but", wordRange: 0..<2), .init("finger bought", wordRange: 2..<4)])
        precondition(repeatFinal.completed(through: 4.2, quietFinals: copied, matches: matches, registry: config).isEmpty)
        var laterSpeech = TimedCustomSpeech()
        laterSpeech.update("Finger pot", timings: [("finger", 0.1, 0.5), ("pot", 0.5, 0.8)], matches: matches, registry: config)
        precondition(laterSpeech.completed(through: 3, quietFinals: [.init("Finger pot")], matches: matches, registry: config).count == 1)
        // R12: no sentence veto on the quiet-final clock exception. “Finger. Bot.” is the saved
        // phrase's words; it runs once at its final, alone (formerly refused) and inside speech.
        var separateSentences = TimedCustomSpeech()
        separateSentences.update("Finger. Bot.", timings: split)
        precondition(separateSentences.completed(through: 5, quietFinals: [.init("Finger. Bot.")], matches: matches) == [.init("Finger. Bot.")])
        precondition(separateSentences.completed(through: 6, quietFinals: [.init("Finger. Bot.")], matches: matches).isEmpty)
        var stopInside = TimedCustomSpeech()
        let stopSpans = [("so", 0.1, 0.3), ("finger", 0.4, 0.6), ("bot", 0.7, 0.9), ("please", 1.0, 1.2)]
        stopInside.update("So finger. Bot. Please", timings: stopSpans, matches: matches, registry: config)
        precondition(stopInside.completed(through: 4, quietFinals: [], matches: matches, registry: config) == [.init("finger bot", wordRange: 1..<3)])
        try ledgerRepairs()
        var alreadyEmitted = TimedCustomSpeech()
        alreadyEmitted.update("Fingerbot", timings: first)
        precondition(alreadyEmitted.completed(through: 4, quietFinals: [], matches: matches).count == 1)
        precondition(alreadyEmitted.completed(through: 5, quietFinals: [.init("Fingerbot")], matches: matches).isEmpty)
        // LITERAL POLICY (R11): a complete saved phrase followed by other words runs. Formerly a negative.
        var continuation = TimedCustomSpeech()
        let clause = [("finger", 0.2, 0.4), ("but", 0.4, 0.6), ("i", 1.5, 1.6), ("paused", 1.6, 1.9)]
        continuation.update("Finger but I paused", timings: clause, matches: matches, registry: config)
        precondition(continuation.completed(through: 5, quietFinals: [.init("Finger but I paused")], matches: matches, registry: config)
            == [.init("finger but", wordRange: 0..<2)])
        try literalOccurrences()
        try editorDrafts(in: directory)
        try scriptChecksAndLiteralLaunches(in: directory)
        print("Custom phrases: exact forms, mentions, collisions, duplicate finals, editor drafts, script checks and fixture processes passed")
    }

    // R11 CUST-N1 (Astra r10p1 custom occurrence acceptance): the complete saved phrases inside
    // longer speech, each at its exact range, through the registry scan and TimedCustomSpeech's
    // production registry path. Synthetic aliases only; no script runs. UNRUN. — Claude Opus 5.5
    static func literalOccurrences() throws {
        func command(_ name: String, _ phrases: [String]) -> CustomScriptPhrases.Command {
            .init(name: name, phrases: phrases, executable: "/usr/bin/true", arguments: nil, workingDirectory: nil)
        }
        let registry = try CustomScriptPhrases(entries: [command("Lamp", ["Fixture lamp"]),
            command("Bright", ["Fixture lamp bright"]), command("Fan", ["Fixture fan", "Fixture fans"])])
        func found(_ text: String, fits: @escaping (Range<Int>) -> Bool = { _ in true }) -> [String] {
            registry.occurrences(in: PhraseMatcher.words(text), fits: fits)
                .map { "\($0.range.lowerBound)..<\($0.range.upperBound) \($0.command.name)" }
        }
        // command(for:) keeps its exact whole-key meaning for settings and conflicts.
        precondition(registry.command(for: "Well fixture lamp please") == nil && registry.command(for: "fixture-lamp")?.name == "Lamp")
        precondition(found("Well fixture lamp please") == ["1..<3 Lamp"], "Leading and trailing words")
        precondition(found("Fixture lamp then fixture fan") == ["0..<2 Lamp", "3..<5 Fan"], "Two different commands, in order")
        precondition(found("Fixture lamp fixture fans") == ["0..<2 Lamp", "2..<4 Fan"], "Adjacent different commands")
        precondition(found("Now fixture lamp bright") == ["1..<4 Bright"], "The longest exact key owns its words")
        precondition(found("Now fixture lamp") == ["1..<3 Lamp"], "The shorter key when nothing longer follows")
        // R12 CUST-R12: only the longer key's own timing decides (formerly a 0.72 s group gap
        // after the shorter key gave it ownership even when the longer key fit). UNRUN.
        precondition(found("Now fixture lamp bright", fits: { $0 != 1..<4 }) == ["1..<3 Lamp"],
                     "A longer key whose own words do not fit leaves the shorter complete key")
        for partial in ["Fixture", "Well fixture", "Fixture lam please", "Fixturelamps please", "Lamp fixture", "Bright fixture"] {
            precondition(found(partial).isEmpty, "No guessed, clipped, partial or substring phrase: " + partial)
        }
        // R12 CUST-R12: two distinct adjacent occurrences are two, with or without a gap; two
        // aliases of one command likewise. Formerly one attempt over the whole run. UNRUN.
        precondition(found("So fixture lamp fixture lamp") == ["1..<3 Lamp", "3..<5 Lamp"],
                     "Two adjacent occurrences of one command are two")
        precondition(found("Fixture fan fixture fans") == ["0..<2 Fan", "2..<4 Fan"], "Two aliases of one command are two")
        precondition(found("Fixture lamp fixture lamp bright") == ["0..<2 Lamp", "2..<5 Bright"],
                     "A later longer command owns only its own words")
        let words = PhraseMatcher.words("Fixture lamp bright")
        precondition(registry.occurrences(in: words, fits: { $0 != 0..<3 }).map(\.range) == [0..<2],
                     "A longer key whose words do not fit the timing rule never owns them")
        precondition(registry.textOccurrences(in: .init("Well fixture lamp please", wordRange: 5..<9))
            == [.init("fixture lamp", wordRange: 6..<8)], "Text-only occurrences keep the delivered offset")

        let matches: (String) -> Bool = { registry.command(for: $0) != nil }
        // Timed, in longer speech; then the same recording revised and republished; then a
        // genuinely new occurrence later in the same context.
        var literal = TimedCustomSpeech()
        let opening = [("well", 0.1, 0.3), ("fixture", 0.4, 0.6), ("lamp", 0.7, 0.9), ("please", 1.0, 1.2)]
        literal.update("Well fixture lamp please", timings: opening, matches: matches, registry: registry)
        precondition(literal.completed(through: 2.8, quietFinals: [], matches: matches, registry: registry).isEmpty, "Quiet finality holds")
        precondition(literal.completed(through: 3.0, quietFinals: [], matches: matches, registry: registry)
            == [.init("fixture lamp", wordRange: 1..<3)])
        literal.update("Well, fixture lamp. Please", timings: opening, matches: matches, registry: registry)
        precondition(literal.completed(through: 3.5, quietFinals: [.init("Well, fixture lamp. Please")], matches: matches, registry: registry).isEmpty,
                     "The same revised recording is admitted once")
        let again = opening + [("fixture", 4.0, 4.2), ("lamp", 4.3, 4.5)]
        literal.update("Well fixture lamp please fixture lamp", timings: again, matches: matches, registry: registry)
        precondition(literal.completed(through: 6.6, quietFinals: [], matches: matches, registry: registry)
            == [.init("fixture lamp", wordRange: 4..<6)], "A genuinely new occurrence runs")
        // A partial prefix waits; the longer saved phrase owns it once it arrives.
        var longer = TimedCustomSpeech()
        let start = [("now", 0.1, 0.2), ("fixture", 0.3, 0.5), ("lamp", 0.6, 0.8)]
        longer.update("Now fixture lamp", timings: start, matches: matches, registry: registry)
        precondition(longer.completed(through: 2.0, quietFinals: [], matches: matches, registry: registry).isEmpty)
        longer.update("Now fixture lamp bright please", timings: start + [("bright", 1.0, 1.2), ("please", 1.3, 1.5)],
                      matches: matches, registry: registry)
        precondition(longer.completed(through: 3.3, quietFinals: [], matches: matches, registry: registry)
            == [.init("fixture lamp bright", wordRange: 1..<4)], "The shorter prefix command never runs")
        // Two different commands, and an adjacent repeated alias, in one timed context.
        var pair = TimedCustomSpeech()
        let both = [("fixture", 0.1, 0.3), ("lamp", 0.4, 0.6), ("fixture", 0.7, 0.9), ("lamp", 1.0, 1.2),
                    ("then", 1.3, 1.5), ("fixture", 1.6, 1.8), ("fans", 1.9, 2.1)]
        pair.update("Fixture lamp fixture lamp then fixture fans", timings: both, matches: matches, registry: registry)
        precondition(pair.completed(through: 4.2, quietFinals: [], matches: matches, registry: registry)
            == [.init("fixture lamp", wordRange: 0..<2), .init("fixture lamp", wordRange: 2..<4), .init("fixture fans", wordRange: 5..<7)],
            "R12: the adjacent repeat is its own run (formerly folded into one)")
        precondition(pair.completed(through: 9, quietFinals: [.init("Fixture lamp fixture lamp then fixture fans")],
                                    matches: matches, registry: registry).isEmpty, "Neither runs twice")
        // Measured 1.5 s inside the phrase counts; 2.5 s does not.
        let gapCases: [(Double, [CustomCommandUtterance])] = [(1.5, [.init("fixture lamp", wordRange: 1..<3)]), (2.5, [])]
        for (gap, expected) in gapCases {
            var paused = TimedCustomSpeech()
            let spans = [("well", 0.1, 0.3), ("fixture", 0.4, 0.6), ("lamp", 0.6 + gap, 0.8 + gap), ("please", 0.9 + gap, 1.1 + gap)]
            paused.update("Well fixture lamp please", timings: spans, matches: matches, registry: registry)
            precondition(paused.completed(through: 10, quietFinals: [], matches: matches, registry: registry) == expected, "Internal gap \(gap)")
        }
        // No aligned word clock: the quiet final's complete phrases count as text, once.
        var untimed = TimedCustomSpeech()
        untimed.update("Well fixture lamp please", timings: nil, matches: matches, registry: registry)
        let final = CustomCommandUtterance("Well fixture lamp please")
        precondition(untimed.completed(through: 1, quietFinals: [final], matches: matches, registry: registry)
            == [.init("fixture lamp", wordRange: 1..<3)])
        precondition(untimed.completed(through: 2, quietFinals: [final], matches: matches, registry: registry).isEmpty)
    }

    // REGRESSION CUST-R12 / CUST-LEDGER (R12; Ethan's literal policy, GPT-6.2 Astra r11 F3): two
    // distinct occurrences at any separation, identical replay, a written stop inside a whole
    // timed phrase, and the three ledger repairs (latest-clock hasTimings, no context-ending
    // fallback, the audio ledger across an edited prefix). Synthetic aliases only. UNRUN.
    // — Claude Opus 5.5
    static func ledgerRepairs() throws {
        let registry = try CustomScriptPhrases(entries: [
            .init(name: "Lamp", phrases: ["Fixture lamp"], executable: "/usr/bin/true", arguments: nil, workingDirectory: nil),
            .init(name: "Fan", phrases: ["Fixture fan"], executable: "/usr/bin/true", arguments: nil, workingDirectory: nil)])
        let matches: (String) -> Bool = { registry.command(for: $0) != nil }
        let lamp = CustomCommandUtterance("fixture lamp", wordRange: 0..<2), again = CustomCommandUtterance("fixture lamp", wordRange: 2..<4)
        for gap in [0, 0.71, 0.72, 1, 2] {
            var twice = TimedCustomSpeech()
            let spans = [("fixture", 0.1, 0.3), ("lamp", 0.4, 0.6), ("fixture", 0.6 + gap, 0.8 + gap), ("lamp", 0.9 + gap, 1.1 + gap)]
            twice.update("Fixture lamp fixture lamp", timings: spans, matches: matches, registry: registry)
            precondition(twice.completed(through: 10, quietFinals: [], matches: matches, registry: registry) == [lamp, again],
                         "Two distinct occurrences, \(gap) s apart, are two runs")
            twice.update("Fixture lamp, fixture lamp.", timings: spans, matches: matches, registry: registry)
            precondition(twice.completed(through: 11, quietFinals: [.init("Fixture lamp, fixture lamp.")], matches: matches,
                                         registry: registry).isEmpty, "The same recording republished replays neither: \(gap)")
        }
        // A written stop inside a whole timed saved phrase no longer splits it.
        var stopped = TimedCustomSpeech()
        stopped.update("Fixture. Lamp.", timings: [("fixture", 0.1, 0.3), ("lamp", 0.4, 0.6)], matches: matches, registry: registry)
        precondition(stopped.completed(through: 3, quietFinals: [], matches: matches, registry: registry) == [lamp])
        // A measured partial, then an unaligned surrounding final: the text path now runs it once.
        var unaligned = TimedCustomSpeech()
        unaligned.update("Well fixture lamp", timings: [("well", 0.1, 0.2), ("fixture", 0.3, 0.5), ("lamp", 0.6, 0.8)],
                         matches: matches, registry: registry)
        unaligned.update("Well fixture lamp please", timings: nil, matches: matches, registry: registry)
        let surrounding = CustomCommandUtterance("Well fixture lamp please")
        precondition(unaligned.completed(through: 5, quietFinals: [surrounding], matches: matches, registry: registry)
            == [.init("fixture lamp", wordRange: 1..<3)], "Formerly nothing ran")
        precondition(unaligned.completed(through: 6, quietFinals: [surrounding], matches: matches, registry: registry).isEmpty)
        // An untimed fallback no longer ends the context; an edited prefix without a clock stays refused.
        var untimed = TimedCustomSpeech()
        precondition(untimed.completed(through: 1, quietFinals: [.init("Fixture lamp")], matches: matches, registry: registry)
            == [.init("Fixture lamp")])
        precondition(untimed.completed(through: 2, quietFinals: [.init("Fixture lamp then fixture fan")], matches: matches, registry: registry)
            == [.init("fixture fan", wordRange: 3..<5)], "Formerly the first fallback ended the context")
        precondition(untimed.completed(through: 3, quietFinals: [.init("So fixture lamp then fixture fan")], matches: matches,
                                       registry: registry).isEmpty, "A shifted re-final without a clock is not a new occurrence")
        // A shrinking editable prefix: the audio ledger resumes after the audio already run.
        var shrinking = TimedCustomSpeech()
        shrinking.update("Um so fixture lamp", timings: [("um", 0.1, 0.2), ("so", 0.3, 0.4), ("fixture", 0.5, 0.7), ("lamp", 0.8, 1.0)],
                         matches: matches, registry: registry)
        precondition(shrinking.completed(through: 3.1, quietFinals: [], matches: matches, registry: registry)
            == [.init("fixture lamp", wordRange: 2..<4)])
        shrinking.update("So fixture lamp fixture fan", timings: [("so", 0.3, 0.4), ("fixture", 0.5, 0.7), ("lamp", 0.8, 1.0),
                                                                  ("fixture", 1.5, 1.7), ("fan", 1.8, 2.0)], matches: matches, registry: registry)
        precondition(shrinking.completed(through: 4.1, quietFinals: [], matches: matches, registry: registry)
            == [.init("fixture fan", wordRange: 3..<5)], "Formerly the old word index skipped it")
        precondition(shrinking.completed(through: 9, quietFinals: [.init("So fixture lamp fixture fan")], matches: matches,
                                         registry: registry).isEmpty, "Neither replays")
    }

    // Home's editor rows become the same saved schema. Untouched fields keep their exact saved
    // text, so the name/script sound identity and file bytes survive an open-and-save. — Claude Opus 5.5
    static func editorDrafts(in directory: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let saved = CustomScriptPhrases.Command(name: "Fingerbot ", phrases: ["Fingerbot", "finger bot"], executable: "/bin/sh",
                                                arguments: [], workingDirectory: nil)
        precondition(CustomCommandDraft(saved).command == saved, "An untouched command saves exactly as loaded")
        let reencoded = try encoder.encode(CustomCommandDraft(saved).command), original = try encoder.encode(saved)
        precondition(reencoded == original, "Including [] arguments and the saved name")
        var phrasesOnly = CustomCommandDraft(saved)
        phrasesOnly.phrases.append("  finger bots ")
        let withVariant = phrasesOnly.command
        precondition(withVariant.phrases == ["Fingerbot", "finger bot", "finger bots"], "Saved order; a same-speech repeat is kept")
        precondition(withVariant.name == "Fingerbot " && withVariant.arguments == [] && withVariant.workingDirectory == nil,
                     "A phrase edit leaves the name and script definition alone")
        let emptyArgument = CustomScriptPhrases.Command(name: "Blank", phrases: ["Blank value"], executable: "/bin/sh",
                                                        arguments: [""], workingDirectory: "/")
        precondition(CustomCommandDraft(emptyArgument).command == emptyArgument, "An untouched saved empty argument stays")

        var fresh = CustomCommandDraft(nil)
        precondition(fresh.phrases == [""] && fresh.command.name.isEmpty, "A new command starts with one empty main phrase")
        fresh.phrases = ["  Lamp on ", "", "lamp on!", "Lights on", "   "]
        fresh.executable = "  /bin/echo "
        fresh.arguments = ["--quick", "", "two words", " spaced ", "$HOME", "~", "'quoted'", "a;b"]
        fresh.workingDirectory = "   "
        let created = fresh.command
        precondition(created.name == "Lamp on", "An empty name uses the main phrase")
        precondition(created.phrases == ["Lamp on", "lamp on!", "Lights on"], "Main phrase first, then variants in order; only blank rows are dropped")
        precondition(created.executable == "/bin/echo" && created.workingDirectory == nil)
        precondition(created.arguments == ["--quick", "two words", " spaced ", "$HOME", "~", "'quoted'", "a;b"],
                     "Arguments stay literal and untrimmed; only blank rows are dropped")
        var renamed = CustomCommandDraft(saved)
        renamed.name = "Desk button"
        precondition(renamed.command.name == "Desk button" && renamed.command.executable == "/bin/sh")

        let blue = CustomScriptPhrases.Command(name: "Different", phrases: ["Blue lamp"], executable: "/usr/bin/true", arguments: nil, workingDirectory: nil)
        var issues = CustomCommandDraft(nil)
        issues.phrases = ["Lamp on", "lamp on.", "!!!", "Blue lamp", ""]
        let found = issues.phraseIssues(otherOwners: [PhraseList.key("Blue lamp"): blue.name])
        precondition(found == [1: .repeated, 2: .wordsNeeded, 3: .usedBy("Different")], "Row issues: repeat, punctuation only, another command's phrase")
        do {
            _ = try CustomScriptPhrases(entries: [created, .init(name: "Other", phrases: ["LIGHTS ON"], executable: "/bin/echo", arguments: nil, workingDirectory: nil)])
            preconditionFailure("Two commands cannot own one phrase")
        } catch CustomScriptPhrases.ConfigError.duplicatePhrase {}

        // The configured variants load from the one file and match only as whole utterances.
        let file = directory.appendingPathComponent("DraftPhrases.json")
        try CustomScriptPhrases(entries: [created, blue]).save(replacing: [], to: file)
        let loaded = try CustomScriptPhrases.load(from: file)
        precondition(loaded.entries == [created, blue], "Order and every saved field are retained")
        let handFormatted = Data(" \n".utf8) + (try Data(contentsOf: file)) + Data("\n ".utf8)
        try handFormatted.write(to: file)
        try loaded.save(replacing: loaded.entries, to: file)
        let unchangedBytes = try Data(contentsOf: file)
        precondition(unchangedBytes == handFormatted, "An untouched editor preserves hand formatting")
        for spoken in ["Lamp on", "lamp on.", "LIGHTS ON", "lights-on"] { precondition(loaded.command(for: spoken) == created, spoken) }
        for mention in ["turn the lights on", "lamp on please", "I said lamp on", "lights"] { precondition(loaded.command(for: mention) == nil, mention) }
        precondition(loaded.command(for: "blue lamp") == blue)
    }

    // The launcher's direct-exec rules, checked against task-owned fixtures only. — Claude Opus 5.5
    static func scriptChecksAndLiteralLaunches(in directory: URL) throws {
        let files = FileManager.default
        let folder = directory.appendingPathComponent("Script folder with spaces")
        let tools = directory.appendingPathComponent("fixture-tools")
        let spacedTools = directory.appendingPathComponent("fixture tools")
        for path in [folder, tools, spacedTools] { try files.createDirectory(at: path, withIntermediateDirectories: true) }
        func write(_ name: String, in parent: URL? = nil, _ text: String, mode: Int = 0o755) throws -> String {
            let url = (parent ?? folder).appendingPathComponent(name)
            try Data(text.utf8).write(to: url)
            try files.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
            return url.path
        }
        // Outputs are relative, so they land in the command's working folder.
        let bash = try write("run fixture.sh", "#!/bin/bash\nfor value in \"$@\"; do printf '[%s]\\n' \"$value\"; done >> arguments.txt\n")
        let envBash = try write("env bash.sh", "#!/usr/bin/env bash\nexit 0\n")
        _ = try write("hchat-fixture-tool", in: tools, "#!/bin/sh\nprintf 'tool\\n' >> tool.txt\n")
        let spacedTool = try write("hchat-fixture-tool", in: spacedTools, "#!/bin/sh\nexit 0\n")
        let envTool = try write("env tool.sh", "#!/usr/bin/env hchat-fixture-tool\n")
        // Darwin requires a native interpreter in #!; another shell script is
        // not a valid interpreter. Keep this PATH-independent fixture native. — GPT-6.1 Sol
        let absoluteTool = try write("absolute tool.sh", "#!/bin/sh\nprintf 'absolute\\n' >> tool.txt\n")
        let spacedInterpreter = try write("spaced interpreter.sh", "#!\(spacedTool)\n")
        let noFirstLine = try write("no first line.sh", "printf 'ran\\n' >> ran.txt\n")
        let empty = try write("empty.sh", "")
        let notExecutable = try write("not executable.sh", "#!/bin/bash\nexit 0\n", mode: 0o644)
        let missingInterpreter = try write("missing interpreter.sh", "#!/no/such/interpreter\n")
        let windows = try write("windows.sh", "#!/bin/bash\r\nexit 0\r\n")
        let app = folder.appendingPathComponent("Fixture.app")
        try files.createDirectory(at: app, withIntermediateDirectories: true)
        let guiPath = "/usr/bin:/bin:/usr/sbin:/sbin"
        func check(_ path: String, searchPath: String = guiPath) -> CustomScriptCheck { .script(path, searchPath: searchPath) }

        let fifo = folder.appendingPathComponent("not-a-program.fifo")
        precondition(mkfifo(fifo.path, 0o700) == 0)
        precondition(check(fifo.path).problem?.contains("script or program file") == true, "A FIFO must not wait for a writer")
        let linkedPipe = folder.appendingPathComponent("linked-fifo")
        try files.createSymbolicLink(at: linkedPipe, withDestinationURL: fifo)
        precondition(check(linkedPipe.path).problem != nil, "A link to a special file is also rejected")
        let linkedScript = folder.appendingPathComponent("linked-valid-script")
        try files.createSymbolicLink(atPath: linkedScript.path, withDestinationPath: bash)
        precondition(check(linkedScript.path).problem == nil, "A normal executable link stays valid")
        precondition(check("/" + String(repeating: "x ", count: Int(PATH_MAX))).problem?.contains("too long") == true)

        let problems: [(String, String)] = [
            ("", "Choose the script"), ("~/bin/run.sh", "~ isn’t expanded"), ("run fixture.sh", "doesn’t search PATH"),
            ("\"\(bash)\"", "Remove the quotes"), (bash.replacingOccurrences(of: " ", with: "\\ "), "Remove the quotes"),
            (folder.appendingPathComponent("missing.sh").path, "No file at this path."), ("/bin/sh -c true", "Add arguments below"),
            (folder.path, "not a folder"), (app.path, "/usr/bin/open"), (notExecutable, "chmod +x"),
            (noFirstLine, "#!/bin/bash"), (empty, "#!/bin/bash")]
        for (path, expected) in problems {
            let result = check(path)
            precondition(result.problem?.contains(expected) == true, "\(path): \(result)")
        }
        for (path, interpreter) in [(bash, "/bin/bash"), (envBash, "/usr/bin/env bash"), (absoluteTool, "/bin/sh")] {
            precondition(check(path) == .init(problem: nil, warning: nil, interpreter: interpreter), path)
        }
        precondition(check("/bin/sh") == .init(problem: nil, warning: nil, interpreter: nil), "A Mac program runs directly")
        precondition(check(envTool).warning?.contains("Hey Mac’s PATH doesn’t include hchat-fixture-tool") == true, "Finder-launched PATH lacks the tool")
        precondition(check(envTool, searchPath: guiPath + ":" + tools.path).warning == nil, "The same PATH lookup succeeds when H Chat's PATH has it")
        precondition(check(missingInterpreter).warning?.contains("/no/such/interpreter") == true)
        precondition(check(spacedInterpreter).warning?.contains("can’t use a path with spaces") == true, "#! splits at the first space")
        precondition(check(windows).warning?.contains("Unix line endings") == true)
        for (path, problem) in [("", nil), ("~/work", "~"), ("work", "starting with /"), (bash, "No folder"),
                                (folder.appendingPathComponent("missing").path, "No folder"), (folder.path, nil)] as [(String, String?)] {
            let result = CustomScriptCheck.folder(path)
            precondition(problem.map { result?.contains($0) == true } ?? (result == nil), path)
        }

        // One launch: spaces, quotes, $, ~, ; and * are each one literal value, never shell syntax.
        func run(_ executable: String, _ arguments: [String]?) throws -> Int32 {
            let command = CustomScriptPhrases.Command(name: "Fixture", phrases: ["Fixture"], executable: executable,
                                                      arguments: arguments, workingDirectory: folder.path)
            let process = try command.launch { _ in }
            process.waitUntilExit()
            return process.terminationStatus
        }
        let literal = ["--flag", "two words", "$HOME", "~", "'quoted'", "a;b", "*", ""]
        func output(_ name: String) throws -> String { try String(contentsOf: folder.appendingPathComponent(name), encoding: .utf8) }
        let literalStatus = try run(bash, literal)
        precondition(literalStatus == 0)
        let received = try output("arguments.txt")
        precondition(received == literal.map { "[\($0)]\n" }.joined(), "Exactly one run, each argument literal: \(received)")
        let viaBash = try run("/bin/bash", [bash, "via bash"])
        precondition(viaBash == 0, "/bin/bash plus the script as the first argument")
        let afterBash = try output("arguments.txt")
        precondition(afterBash == received + "[via bash]\n")

        // No shell runs a file without #!, and a file without execute permission can't start.
        for path in [noFirstLine, notExecutable] {
            if let status = try? run(path, nil) { precondition(status != 0, path) }
        }
        precondition(!files.fileExists(atPath: folder.appendingPathComponent("ran.txt").path), "A file without #! is never run by a shell")

        // The script inherits H Chat's PATH. A Finder-like PATH can't find the fixture tool; the
        // check above predicted that. Adding its folder to the same PATH makes env find it.
        let originalPath = ProcessInfo.processInfo.environment["PATH"]
        defer { if let originalPath { setenv("PATH", originalPath, 1) } else { unsetenv("PATH") } }
        setenv("PATH", guiPath, 1)
        let missingTool = try run(envTool, nil)
        precondition(missingTool != 0, "env can't find a tool outside H Chat's PATH")
        precondition(!files.fileExists(atPath: folder.appendingPathComponent("tool.txt").path))
        let fullPath = try run(absoluteTool, nil)
        precondition(fullPath == 0, "A full interpreter path doesn't depend on PATH")
        setenv("PATH", guiPath + ":" + tools.path, 1)
        let foundTool = try run(envTool, nil)
        precondition(foundTool == 0)
        let toolRuns = try output("tool.txt")
        precondition(toolRuns == "absolute\ntool\n", "Each launch ran once")
    }
}
