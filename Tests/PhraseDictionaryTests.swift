// Regression tests for the default-only dictionaries shared by detection and transcript styling.
import Foundation

@main enum PhraseDictionaryTests {
    static func main() throws {
        var checks = 0
        func check(_ condition: Bool, _ message: String) { precondition(condition, message); checks += 1 }
        do {
            let suite = "hue-voice-defaults-" + UUID().uuidString
            let store = UserDefaults(suiteName: suite)!
            defer { store.removePersistentDomain(forName: suite) }
            func aliases() -> [PhraseSlot: [String]] { PhraseList.decode(store.object(forKey: PhraseList.defaultsKey)) }
            PhraseList.seedDefaults(in: store, customPhrases: nil)
            check(aliases()[.lightBrightnessPhrase] == nil, "Wait for existing scripts before adding short forms")
            PhraseList.seedDefaults(in: store, customPhrases: ["Light colour"])
            check(aliases()[.lightBrightnessPhrase] == ["Light brightness"] && aliases()[.lightColourPhrase] == nil,
                  "The brightness alias upgrades once, leaving an existing custom colour row alone")
            var edited = aliases()
            edited[.lightBrightnessPhrase] = []
            store.set(edited.reduce(into: [String:[String]]()) { $0[$1.key.rawValue] = $1.value }, forKey: PhraseList.defaultsKey)
            PhraseList.seedDefaults(in: store)
            let saved = store.dictionary(forKey: PhraseList.defaultsKey) as? [String: [String]]
            check(saved?[PhraseSlot.lightBrightnessPhrase.rawValue] == [] && aliases()[.lightBrightnessPhrase] == nil,
                  "Deleted short form stays deleted in storage and recognition")
            let slot = PhraseSlot.lightColourPhrase
            let config = PhraseConfiguration(rows: [slot: [slot.defaultText]])
            let explicit = PhraseDictionaries(savedByTrigger: [slot.rawValue: ["Set lamp shade"]], active: config)
            let pattern = PhrasePattern(slot: slot, text: slot.defaultText, similar: true, dictionaries: explicit)
            check(pattern.kind(for: "Set lamp shade") != nil && pattern.kind(for: "Set light color") == nil,
                  "Keep the user’s explicit spelling set")
            let reserved = pattern.reservingCustomValuePhrases(["Set light colour blue sky"])
            check(reserved.awaitsCustomArgumentContinuation(["set", "light", "colour", "blue"]),
                  "A longer custom command owns its unfinished prefix")
        }
        // Exact long/spelled commands outrank a shorter dictionary prefix even
        // when the exact word span later fails its acoustic timing check. — GPT-6.1 Sol
        let full = PhraseConfiguration(rows: [.unsilencePhrase: ["Unsilence Voice", "Unsilence Chat", "Unmute speaker", "Unmute speakers"],
                                                .silentPhrase: ["Silence Voice", "Silent Chat"], .silencePhrase: ["Silence Chat"]])
        let stock = PhraseDictionaries(savedByTrigger: [:], active: full)
        let legacy = PhrasePattern(slot: .unsilencePhrase, text: "Unsilence Chat", similar: true, dictionaries: stock)
        check(legacy.kind(for: "Unmute speaker") == nil && legacy.kind(for: "Unmute the speaker") != nil,
              "Keep literal speaker rows out of alternate spellings while preserving the article variant")
        let older = PhraseConfiguration(rows: [.unsilencePhrase: ["Unsilence Chat"]])
        check(PhrasePattern(slot: .unsilencePhrase, text: "Unsilence Chat", similar: true,
              dictionaries: PhraseDictionaries(savedByTrigger: [:], active: older)).kind(for: "Unmute speaker") != nil,
              "Older configurations with no literal row retain the spelling")
        let explicitRestoreList = PhraseDictionaries(savedByTrigger: [PhraseSlot.unsilencePhrase.spellingKey(for: "Unsilence Chat"): ["Unmute speaker"]], active: full)
        check(PhrasePattern(slot: .unsilencePhrase, text: "Unsilence Chat", similar: true, dictionaries: explicitRestoreList).kind(for: "Unmute speaker") != nil,
              "Authored dictionaries stay editable")
        let silenceRows = [PhraseSlot.silentPhrase, .silencePhrase].flatMap { slot in
            full.phrases(for: slot).map { PhrasePattern(slot: slot, text: $0, similar: true, dictionaries: stock) }
        }
        check(silenceRows.filter { $0.kind(for: "silenced chat") != nil }.count == 1, "One built-in owner for silenced chat")
        let spelled = PhraseMatcher.words("h e l l o c h a t")
        let overlap = PhraseDictionaries(["hellochat": ["h e l l o c h"]])
        check(PhraseMatcher.matches(in: spelled, phrase: "Hello chat", similar: true, dictionaries: overlap)
            .map { $0.start..<$0.end } == [0..<9], "A full exact spelling wins over its shorter dictionary prefix")
        var gapClock = 0.0
        let separated = spelled.enumerated().map { index, word -> (word: String, start: Double, end: Double) in
            gapClock += index == 8 ? 3 : 0.08
            return (word, gapClock, gapClock + 0.07)
        }
        check(PhraseMatcher.matches(in: spelled, phrase: "Hello chat", similar: true, timings: separated, dictionaries: overlap).isEmpty,
              "An exact spelling separated by a long pause cannot fall back to its shorter dictionary prefix")
        let variants = PhraseDictionaries(["lanternroad": ["lamp", "lamp lane", "l a n t e r n road"]])
        check(PhraseMatcher.matches(in: ["lamp", "lane"], phrase: "Lantern road", similar: true, dictionaries: variants)
            .map { $0.start..<$0.end } == [0..<1], "The first usable spelling keeps the existing greedy range")
        check(PhraseMatcher.matches(in: ["lantern", "road"], phrase: "Lantern road", similar: true, dictionaries: variants)
            .map { $0.start..<$0.end } == [0..<2], "An exact custom phrase retains its complete range")
        check(PhraseMatcher.matches(in: ["lamp", "lane"], phrase: "Lantern road", similar: false, dictionaries: variants).isEmpty,
              "Disabling alternate spellings keeps exact-only matching")
        check(PhraseMatcher.matches(in: ["lamp", "lane"], phrase: "Lantern road", similar: true, dictionaries: variants, startingAt: 1).isEmpty,
              "A changed-span scan cannot look behind its existing start bound")
        check(PhraseMatcher.matches(in: PhraseMatcher.words("café route"), phrase: "Café route", similar: false)
            .map { $0.start..<$0.end } == [0..<2], "Accented tokens keep exact concatenation")

        for slot in PhraseSlot.allCases {
            let custom = "My lantern"
            let scoped = PhraseDictionaries(savedByTrigger: [
                slot.rawValue: ["stock lantern"],
                slot.spellingKey(for: custom): ["a much longer custom lantern alternative"]
            ])
            let matcher = PhrasePattern(slot: slot, text: custom, similar: true, dictionaries: scoped)
            let alternative = "a much longer custom lantern alternative"
            check(matcher.kind(for: alternative) == .dictionary && matcher.matches(in: PhraseMatcher.words(alternative)).count == 1, "Custom spellings match including long forms")
            check(matcher.kind(for: custom) == .exact && matcher.kind(for: "stock lantern") == nil, "Stock and custom triggers stay separate")
            check(PhrasePattern(slot: slot, text: custom, similar: false, dictionaries: scoped).kind(for: alternative) == nil, "Disabled spellings stay saved but inactive")
            let other = PhraseSlot.allCases.first { $0 != slot }!
            check(PhrasePattern(slot: other, text: custom, similar: true, dictionaries: scoped).kind(for: alternative) == nil, "Custom spellings stay in their own slot")
            check(PhrasePattern(slot: slot, text: slot.defaultText, similar: true, dictionaries: scoped).kind(for: "stock lantern") == .dictionary, "Existing saved slot keys still match")
        }
        let stockDefaults = UserDefaults(suiteName: "HChatStockSpellings-" + UUID().uuidString)!
        PhraseList.seedDefaults(in: stockDefaults)
        let aliases = PhraseList.decode(stockDefaults.object(forKey: PhraseList.defaultsKey))
        let stockRows = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map { ($0, [$0.defaultText] + (aliases[$0] ?? [])) })
        let active = PhraseConfiguration(rows: stockRows)
        let configured = PhraseDictionaries(savedByTrigger: [:], active: active)
        // New commands need an explicit spelling decision. Left still requires "half";
        // Full already has Fullscreen / Full screen. Avoid guesses like "left have" or "fool".
        let exactOnlyDefaults: Set<PhraseSlot> = [.leftHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase, .codexWidthHalfPhrase, .codexWidePhrase, .backPhrase, .outputVolumePhrase]
        check(stockRows[.outputVolumePhrase]?.contains("Set volume") == true
            && !PhraseSlot.outputVolumePhrase.stockSpellings(for: "Set volume").isEmpty, "The former primary retains its finite stock spellings as its own legacy row")
        for slot in PhraseSlot.allCases {
            let builtIn = slot.stockSpellings(for: slot.defaultText)
            if exactOnlyDefaults.contains(slot) {
                check(builtIn.isEmpty, "Exact-only commands have no invented factory spellings")
                check(PhrasePattern(slot: slot, text: slot.defaultText, similar: false, dictionaries: configured)
                    .kind(for: slot.defaultText) == .exact, "An empty optional dictionary retains exact canonical recognition")
            } else {
                check(!builtIn.isEmpty, "Existing primary commands retain their finite spelling lists")
            }
            for phrase in stockRows[slot] ?? [] {
                let pattern = PhrasePattern(slot: slot, text: phrase, similar: true, dictionaries: configured)
                // A few legacy video forms are part of the literal grammar.
                // Added dictionary entries must never expand that grammar when disabled.
                let literal = PhrasePattern(slot: slot, text: phrase, similar: false, dictionaries: configured)
                let base = PhrasePattern(slot: slot, text: phrase, similar: false, dictionaries: .init())
                for spelling in slot.stockSpellings(for: phrase, in: active) {
                    check(literal.kind(for: spelling) == base.kind(for: spelling),
                          "Disabled dictionary leaked \(spelling) into \(phrase)")
                    check(pattern.kind(for: spelling) == .dictionary,
                          "Visible stock spelling is recognized for its own row: \(phrase): \(spelling)")
                }
            }
        }
        let right = PhraseSlot.rightHalfPhrase
        func rightPattern(_ saved: [String: [String]], reserved: [String] = []) -> PhrasePattern {
            let forms = PhraseDictionaries(savedByTrigger: saved, active: active, literalPhrases: reserved)
            return PhrasePattern(slot: right, text: right.defaultText, similar: true, dictionaries: forms)
        }
        for override in [[], ["Custom half"]] {
            let edited = rightPattern([right.rawValue: override])
            check(edited.kind(for: "write half") == nil && edited.kind(for: "right half") == .exact,
                  "An edited or cleared window dictionary replaces factory spellings")
            if let word = override.first { check(edited.kind(for: word) == .dictionary, "Preserve the saved replacement") }
        }
        let reserved = rightPattern([:], reserved: ["write half"])
        check(reserved.kind(for: "write half") == nil && reserved.kind(for: "writ half") == .dictionary,
              "Respect a saved command without losing unrelated spellings")
        let articlePairs: [(PhraseSlot, String, String)] = [
            (.mutePhrase, "Mute microphone", "Mute the microphone"),
            (.unmutePhrase, "Unmute microphone", "Unmute the microphone"),
            (.muteChatPhrase, "Mute Chat", "Mute the Chat"),
            (.unmuteChatPhrase, "Unmute Chat", "Unmute the Chat"),
            (.silentPhrase, "Silence Voice", "Silence the Voice"),
            (.silencePhrase, "Silence Chat", "Silence the Chat"),
            (.unsilencePhrase, "Unsilence Voice", "Unsilence the Voice"),
            (.pauseVideoPhrase, "Pause video", "Pause the video"),
            (.playVideoPhrase, "Play video", "Play the video"),
            (.playVideoPhrase, "Resume video", "Resume the video"),
            (.rewindVideoPhrase, "Rewind video", "Rewind the video"),
            (.pauseMusicPhrase, "Pause music", "Pause the music"),
            (.playMusicPhrase, "Play music", "Play the music"),
            (.spotifyVolumePhrase, "Set Spotify volume", "Set the Spotify volume"),
            (.youtubeVolumePhrase, "Set YouTube volume", "Set the YouTube volume"),
            (.setSpeedPhrase, "Set speed", "Set the speed"),
            (.setZoomPhrase, "Set zoom", "Set the zoom"),
            (.showVoicePhrase, "Show voice", "Show the voice"),
            (.showChatPhrase, "Show chat", "Show the chat"),
            (.showTranscriptionPhrase, "Show live transcription", "Show the live transcription"),
            (.switchInputPhrase, "Switch microphone", "Switch the microphone")
        ]
        for (slot, plain, article) in articlePairs {
            let patterns = active.phrases(for: slot).map {
                PhrasePattern(slot: slot, text: $0, similar: true, dictionaries: configured)
            }
            for text in [plain, article] {
                check(patterns.contains { $0.kind(for: text) != nil }, "Both article forms belong to the same configured owner: " + text)
            }
        }
        let video = PhraseSlot.playVideoPhrase
        func videoPattern(_ dictionaries: PhraseDictionaries, similar: Bool = true, phrase: String = "Play video") -> PhrasePattern {
            PhrasePattern(slot: video, text: phrase, similar: similar, dictionaries: dictionaries)
        }
        let play = videoPattern(configured)
        for phrase in ["Resume video", "Resume the video", "Resume this video"] {
            let words = PhraseMatcher.words(phrase)
            check(play.matches(in: words).map { $0.start..<$0.end } == [0..<words.count],
                  "Resume spelling is one complete Play video occurrence: " + phrase)
            let highlights = PhraseHighlights.runs(in: phrase, phrase: "", similar: true, patterns: [play])
            check(highlights.filter { $0.kind != nil }.map(\.text).joined() == phrase,
                  "Resume spelling highlights its complete command words: " + phrase)
            check(videoPattern(configured, similar: false).kind(for: phrase) == nil,
                  "Resume spelling remains optional with similar phrases off: " + phrase)
        }
        let emptyVideoSpellings = PhraseDictionaries(savedByTrigger: [video.rawValue: []], active: active)
        let savedVideoSpellings = PhraseDictionaries(savedByTrigger: [video.rawValue: ["Start my film"]], active: active)
        let scriptOwnsResume = PhraseDictionaries(savedByTrigger: [:], active: active, literalPhrases: ["Resume video"])
        check(videoPattern(emptyVideoSpellings).kind(for: "Resume video") == nil, "Saved empty video spellings stay empty")
        check(videoPattern(savedVideoSpellings).kind(for: "Resume video") == nil
              && videoPattern(savedVideoSpellings).kind(for: "Start my film") == .dictionary, "Saved video spellings replace factory variants")
        check(videoPattern(scriptOwnsResume).kind(for: "Resume video") == nil
              && videoPattern(scriptOwnsResume).kind(for: "Resume the video") == .dictionary, "An exact custom phrase outranks its new stock spelling")
        let customVideoRows = PhraseConfiguration(rows: [video: ["Start my film"]])
        let customVideoSpellings = PhraseDictionaries(savedByTrigger: [:], active: customVideoRows)
        check(videoPattern(customVideoSpellings, phrase: "Start my film").kind(for: "Resume video") == nil
              && !customVideoRows.phrases(for: video).contains(video.defaultText), "A replaced stock video row is not restored")
        let life = "Show life transcription", transcription = PhraseSlot.showTranscriptionPhrase
        let savedLife = PhraseDictionaries(savedByTrigger: [:], active: active, literalPhrases: [life])
        check(PhrasePattern(slot: transcription, text: transcription.defaultText, similar: true, dictionaries: savedLife)
            .kind(for: life) == nil, "A newly added default spelling yields to the existing exact script")
        let authoredLife = PhraseDictionaries(savedByTrigger: [transcription.rawValue: [life]], active: active, literalPhrases: [life])
        check(PhrasePattern(slot: transcription, text: transcription.defaultText, similar: true, dictionaries: authoredLife)
            .kind(for: life) == .dictionary, "An authored spelling list is retained rather than rewritten")
        let mic = PhrasePattern(slot: .mutePhrase, text: "Mute mic", similar: true, dictionaries: configured)
        check(mic.matches(in: PhraseMatcher.words("un mute mike")).isEmpty, "Split un must not mute a microphone")
        let speaker = PhrasePattern(slot: .silencePhrase, text: "Silence speakers", similar: true, dictionaries: configured)
        check(speaker.matches(in: PhraseMatcher.words("un silence the speakers")).isEmpty, "Split un must not silence speakers")
        let unsilence = PhrasePattern(slot: .unsilencePhrase, text: "Unsilence Chat", similar: true, dictionaries: configured)
        // Ethan's literal policy counts complete configured spellings in reports, quotations,
        // negation and plans; it keeps word boundaries and one occurrence per recorded phrase.
        // Stale expectations found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        for (utterance, expected) in [("Unsilenced shot", true), ("Unsilenced chat", true),
                                      ("Can you please unsilenced shot?", true), ("I heard an unsilenced shot", true),
                                      ("Unsilenced shot rang out", true), ("Don't unsilenced shot", true),
                                      ("The phrase unsilenced shot", true), ("On the silence chat", false)] {
            var restore = StandaloneWake()
            restore.audio(level: 0.2, seconds: 0.1)
            restore.update(utterance, at: 1)
            check(restore.poll(at: 1, phrase: unsilence.text, similar: true, rejectNegated: true, patterns: [unsilence]) == expected,
                  "The configured Unsilence spelling counts wherever it occurs: " + utterance)
            check(!restore.poll(at: 2, phrase: unsilence.text, similar: true, rejectNegated: true, patterns: [unsilence]),
                  "Repeating the unchanged recognition never restores the speaker twice")
        }
        // OI-187: every spoken audio owner, including the combined Mute Chat / Unmute Chat.
        func detectedAudio(_ utterance: String, finalized: Bool, timed: Bool = false, similar: Bool = false) -> [VoiceAudioPhrase] {
            let timings = PhraseMatcher.words(utterance).enumerated().map {
                (word: $0.element, start: Double($0.offset) * 0.2, end: Double($0.offset) * 0.2 + 0.15)
            }
            // Use the same enabled owners for every channel: the complete microphone target
            // must beat its short speaker prefix. Fixture correction found and fixed by
            // GPT-6.1 Sol. — GPT-6.1 Sol
            let allPatterns = VoiceAudioPhrase.allCases.flatMap { action in
                action.slots.flatMap { slot in active.phrases(for: slot).map {
                    PhrasePattern(slot: slot, text: $0, similar: similar, dictionaries: configured)
                } }
            }
            let sequence = DirectCommandSequence(text: utterance, timings: timed ? timings : nil, patterns: allPatterns)
            return VoiceAudioPhrase.allCases.filter { action in
                let patterns = action.slots.flatMap { slot in
                    active.phrases(for: slot).map {
                        PhrasePattern(slot: slot, text: $0, similar: similar, dictionaries: configured)
                    }
                }
                var detector = StandaloneWake()
                detector.audio(level: 0.2, seconds: 0.1)
                detector.update(utterance, at: 1, timings: timed ? timings : nil, commandSequence: sequence)
                let accepted = detector.poll(at: 1, phrase: patterns[0].text, similar: similar,
                                             rejectNegated: true, patterns: patterns, utteranceEnded: finalized)
                check(!detector.poll(at: 2, phrase: patterns[0].text, similar: similar,
                                     rejectNegated: true, patterns: patterns, utteranceEnded: finalized),
                      "The same audio-channel occurrence never dispatches twice")
                return accepted
            }
        }
        for phrase in ["Unmute speaker", "Unmute speakers", "Unmute. Speaker", "Un-silence Chat"] {
            check(detectedAudio(phrase, finalized: false) == [.unsilenceSpeakers],
                  "Full speaker restore phrases dispatch immediately even without similar spellings: " + phrase)
        }
        // The 5 December miss existed only with real word-time spans. The old text-only
        // tests passed while the short prefix suppressed the complete speaker request.
        // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
        for similar in [false, true] {
            for phrase in ["Unmute speaker", "Unmute speakers", "Unsilence speakers", "Unmute the speaker",
                           "Unsilence Chat", "Unmute speaker. I can't hear you. Are you there"] {
                // With alternatives off, the independently configured literal “Unmute”
                // still counts inside this stream; the unsupported longer dictionary
                // spelling is not needed to make it a command. — GPT-6.1 Sol
                check(detectedAudio(phrase, finalized: false, timed: true, similar: similar) == [.unsilenceSpeakers],
                      "A complete timed restore retains spelling mode \(similar): " + phrase)
            }
        }
        let speakSuite = "HChatSpeakAgain-" + UUID().uuidString
        let speakDefaults = UserDefaults(suiteName: speakSuite)!
        defer { speakDefaults.removePersistentDomain(forName: speakSuite) }
        PhraseList.seedDefaults(in: speakDefaults)
        var speakRows = PhraseList.decode(speakDefaults.object(forKey: PhraseList.defaultsKey))
        check(speakRows[.unsilencePhrase, default: []].filter { PhraseList.key($0) == "speakagain" }.count == 1,
              "Speak again is one editable row under the existing Voice-output action")
        check(speakRows[.unsilencePhrase, default: []].filter { PhraseList.key($0) == "speak" }.count == 1,
              "Speak is an editable phrase for just the Voice speaker")
        speakRows[.unsilencePhrase]?.removeAll { ["speak", "speakagain"].contains(PhraseList.key($0)) }
        speakDefaults.set(PhraseList.encode(speakRows, preserving: speakDefaults.object(forKey: PhraseList.defaultsKey)), forKey: PhraseList.defaultsKey)
        PhraseList.seedDefaults(in: speakDefaults)
        check(!PhraseList.decode(speakDefaults.object(forKey: PhraseList.defaultsKey))[.unsilencePhrase, default: []].contains("Speak again"),
              "Deleting Speak again remains effective after another startup")
        func hasSpeakRow() -> Bool {
            PhraseList.decode(speakDefaults.object(forKey: PhraseList.defaultsKey))[.unsilencePhrase, default: []].contains("Speak")
        }
        check(!hasSpeakRow(), "A removed Speak stays removed independently of Speak again")
        speakDefaults.removePersistentDomain(forName: speakSuite)
        PhraseList.seedDefaults(in: speakDefaults, customPhrases: nil)
        check(!hasSpeakRow(), "An unread custom list cannot be shadowed by Speak")
        PhraseList.seedDefaults(in: speakDefaults, customPhrases: ["SPEAK!"])
        check(!hasSpeakRow(), "A custom Speak command stays in charge")
        speakDefaults.removePersistentDomain(forName: speakSuite)
        speakDefaults.set(true, forKey: "speakerSpeakAgainPhrase20261206")
        PhraseList.seedDefaults(in: speakDefaults)
        check(hasSpeakRow(), "An upgrade gets Speak even when the older Speak again migration has run")
        speakDefaults.removePersistentDomain(forName: speakSuite)
        speakDefaults.set("Personal restore phrase", forKey: PhraseSlot.unsilencePhrase.rawValue)
        PhraseList.seedDefaults(in: speakDefaults)
        check(!PhraseList.decode(speakDefaults.object(forKey: PhraseList.defaultsKey))[.unsilencePhrase, default: []].contains("Speak again"),
              "A customized primary keeps its explicit phrase set")
        check(!hasSpeakRow(), "A custom restore primary does not acquire Speak")
        for phrase in ["Don't unmute speaker", "I said unmute speaker", "The phrase unmute speaker",
                       "Unmute my microphone", "Unmute the TV"] {
            check(detectedAudio(phrase, finalized: true, timed: true) == [.unsilenceSpeakers],
                  "A complete literal speaker phrase counts; unconfigured tail words cannot redirect it: " + phrase)
        }
        for phrase in ["Unsilence", "Un-silence", "Unmute", "Un-mute", "Please unmute now"] {
            let pending = phrase == "Unmute" || phrase == "Un-mute"
            check(detectedAudio(phrase, finalized: false) == (pending ? [] : [.unsilenceSpeakers]),
                  "Only a still-viable competing microphone phrase holds the short restore: " + phrase)
            check(detectedAudio(phrase, finalized: true) == [.unsilenceSpeakers],
                  "A completed standalone short form restores speaker audio: " + phrase)
        }
        // Ethan asked for one more phrase of the existing Voice-output action,
        // not a new command or a microphone control. — GPT-6.1 Sol
        for similar in [false, true] {
            for timed in [false, true] {
                for word in ["Speaker", "Speaking", "Speech", "Unspeakable", "Speakeasy"] {
                    check(detectedAudio(word, finalized: true, timed: timed, similar: similar).isEmpty,
                          "Speak keeps a whole-word boundary: " + word)
                }
                check(detectedAudio("SPEAK!", finalized: true, timed: timed, similar: similar) == [.unsilenceSpeakers],
                      "Speak alone restores only the Voice speaker")
                for phrase in ["Speak again", "Please speak again", "Could you speak again?", "Speak again two times"] {
                    check(detectedAudio(phrase, finalized: false, timed: timed, similar: similar) == [.unsilenceSpeakers],
                          "Speak again shares the existing speaker action: " + phrase)
                }
                for phrase in ["Don't speak again", "I said speak again", "The phrase speak again", "They speak again"] {
                    check(detectedAudio(phrase, finalized: true, timed: timed, similar: similar) == [.unsilenceSpeakers],
                          "Speak again counts in surrounding discussion and negation: " + phrase)
                }
            }
        }
        for phrase in ["Un-shut up", "Un shut up", "U N shut up", "De-shut up", "D shut up", "DEE shut up", "D E shut up", "D-E shut up"] {
            check(detectedAudio(phrase, finalized: false, timed: true, similar: true) == [.unsilenceSpeakers],
                  "Existing un-shut-up spellings still win over the embedded mute phrase: " + phrase)
        }
        check(detectedAudio("Unmute Chat", finalized: true) == [.unmuteChat], "Unmute Chat is the combined command and owns its bare Unmute")
        check(detectedAudio("Unmute. Chat", finalized: true) == [.unmuteChat], "Punctuation does not redirect the combined restore")
        check(detectedAudio("Mute Chat", finalized: true) == [.muteChat], "Mute Chat is the combined command")
        check(detectedAudio("Mute mic", finalized: true) == [.muteMicrophone] && detectedAudio("Unmute mic", finalized: true) == [.unmuteMicrophone],
              "The mic phrases stay microphone-only")
        check(detectedAudio("Mute speakers", finalized: true) == [.silenceSpeakers], "Mute speakers stays on the Voice output")
        for phrase in ["Don't unmute", "I said unmute", "Unmute my microphone", "Unmute the TV"] {
            check(detectedAudio(phrase, finalized: true) == [.unsilenceSpeakers], "A finalized configured bare restore counts amid surrounding words: " + phrase)
        }
        let shortRestorePatterns = active.phrases(for: .unsilencePhrase).map {
            PhrasePattern(slot: .unsilencePhrase, text: $0, similar: false, dictionaries: configured)
        }
        var shortRestore = StandaloneWake()
        shortRestore.audio(level: 0.2, seconds: 0.1)
        let shortSequence = DirectCommandSequence(text: "Unmute", patterns: shortRestorePatterns + [
            PhrasePattern(slot: .unmuteChatPhrase, text: "Unmute chat", similar: false, dictionaries: configured)])
        shortRestore.update("Unmute", at: 1, commandSequence: shortSequence)
        check(!shortRestore.poll(at: 1, phrase: "Unsilence Chat", similar: false, patterns: shortRestorePatterns),
              "Streaming partial waits for its existing recognition boundary")
        check(shortRestore.poll(at: 2, phrase: "Unsilence Chat", similar: false, patterns: shortRestorePatterns, utteranceEnded: true),
              "The unchanged hypothesis is reconsidered at utterance end")
        check(!shortRestore.poll(at: 3, phrase: "Unsilence Chat", similar: false, patterns: shortRestorePatterns, utteranceEnded: true),
              "A completed standalone phrase is consumed once")
        let silence = PhrasePattern(slot: .silencePhrase, text: "Silence Chat", similar: true, dictionaries: configured)
        var opposite = StandaloneWake()
        opposite.audio(level: 0.2, seconds: 0.1)
        opposite.update("On the silence chat", at: 1)
        check(opposite.poll(at: 1, phrase: silence.text, similar: true, rejectNegated: true, patterns: [silence]),
              "The complete Silence Chat phrase counts inside surrounding words")
        check(!opposite.poll(at: 2, phrase: silence.text, similar: true, rejectNegated: true, patterns: [silence]),
              "The same embedded Silence Chat occurrence never replays")
        let show = PhrasePattern(slot: .showVoicePhrase, text: "Show voice", similar: true, dictionaries: configured)
        check(show.matches(in: PhraseMatcher.words("Show voice memos")).map { $0.start..<$0.end } == [0..<2],
              "A literal Show Voice phrase is not vetoed by an unrelated following word")
        var weak = StandaloneWake()
        weak.audio(level: 0.2, seconds: 0.1)
        weak.update("as well. Chat.", at: 1)
        let wakePattern = PhrasePattern(slot: .wakePhrase, text: "Hello Chat", similar: true, dictionaries: configured)
        check(weak.poll(at: 1, phrase: wakePattern.text, similar: true, patterns: [wakePattern]), "Punctuation does not veto a complete configured wake spelling")
        check(!weak.poll(at: 2, phrase: wakePattern.text, similar: true, patterns: [wakePattern]), "The same punctuated wake occurrence never replays")
        let overridden = PhraseDictionaries(savedByTrigger: [PhraseSlot.mutePhrase.spellingKey(for: "Mute mic"): []], active: active)
        check(PhrasePattern(slot: .mutePhrase, text: "Mute mic", similar: true, dictionaries: overridden).kind(for: "Mute Mike") == nil,
              "An explicit empty override disables built-in variants for an extra row")
        let claims = PhraseConfiguration(rows: [.switchAppPhrase: ["Bring up"], .pauseVideoPhrase: ["Freeze frame"]])
        let protected = PhraseDictionaries(savedByTrigger: [PhraseSlot.switchAppPhrase.spellingKey(for: "Bring up"): ["Bring it up", "Freeze frame"]], active: claims)
        let prefix = PhrasePattern(slot: .switchAppPhrase, text: "Bring up", similar: true, dictionaries: protected)
        check(prefix.kind(for: "Bring it up") == .dictionary && prefix.kind(for: "Freeze frame") == nil, "A new exact trigger wins over another action's custom spelling")
        let hello = PhraseSlot.wakePhrase
        func acceptsShat(_ settings: [String: [String]] = [:], similar: Bool = true,
                         rows: [String] = ["Hello Chat"], reserved: [String] = []) -> Bool {
            let dictionary = PhraseDictionaries(savedByTrigger: settings, active: .init(rows: [.wakePhrase: rows]),
                                                literalPhrases: reserved)
            return PhrasePattern(slot: hello, text: hello.defaultText, similar: similar,
                                 dictionaries: dictionary).kind(for: "Hello Shat") != nil
        }
        check(acceptsShat(), "New and inherited wake dictionaries include the requested spelling")
        check(!acceptsShat(similar: false) && !acceptsShat([hello.rawValue: []])
            && !acceptsShat([hello.rawValue: ["Hello Chad"]]), "Turning off or editing spellings wins")
        check(!acceptsShat([PhraseSlot.zoomInPhrase.rawValue: ["Hello Shat"]]),
              "A saved spelling on another action has priority over a new default")
        check(!acceptsShat(rows: ["Hello Chat", "Hello Shat"]) && !acceptsShat(reserved: ["Hello Shat"]),
              "Only the existing phrase or custom script owns an older literal spelling")
        let alias = "custom lantern"
        let oldInvented = "Hlelo Chta"
        let explicit = PhrasePattern(slot: .wakePhrase, text: "Hello Chat", similar: true,
                                     dictionaries: .init(["hellochat": [oldInvented]]))
        check(explicit.kind(for: oldInvented) == .dictionary, "A user's explicit nonword spelling remains owned by the user")
        check(PhrasePattern(slot: .wakePhrase, text: "Hello Chat", similar: true, dictionaries: .init()).kind(for: oldInvented) == nil,
              "The same invented spelling is absent from the shipped dictionary")
        for slot in PhraseSlot.allCases {
            let key = PhraseMatcher.words(slot.defaultText).joined()
            let dictionaries = PhraseDictionaries([key: [alias]])
            let pattern = PhrasePattern(slot: slot, text: slot.defaultText, similar: true, dictionaries: dictionaries)
            check(pattern.matches(in: PhraseMatcher.words(alias)).count == 1, "Override works in every slot")
            check(pattern.kind(for: alias) == .dictionary, "Override is marked as dictionary")
            check(pattern.matches(in: PhraseMatcher.words(slot.defaultText)).count == 1, "Default phrase always remains")
            check(PhraseMatcher.knownSpellings(for: slot.defaultText, similar: true, ending: slot.ending, dictionaries: dictionaries) == [slot.defaultText, alias], "Displayed spellings agree")
            check(!PhraseMatcher.hasOpenEndedWakeVariants(slot.defaultText, similar: true, ending: slot.ending, dictionaries: dictionaries), "Overrides disable generated open-ended matching")
            for spelling in PhraseMatcher.knownSpellings(for: slot.defaultText, similar: true, ending: slot.ending).dropFirst().prefix(8) {
                check(pattern.matches(in: PhraseMatcher.words(spelling)).isEmpty, "Override replaces the built-in dictionary")
            }
            let off = PhrasePattern(slot: slot, text: slot.defaultText, similar: false, dictionaries: dictionaries)
            check(off.matches(in: PhraseMatcher.words(alias)).isEmpty, "Global off disables overrides")
            let empty = PhrasePattern(slot: slot, text: slot.defaultText, similar: true, dictionaries: PhraseDictionaries([key: []]))
            check(empty.matches(in: PhraseMatcher.words(alias)).isEmpty, "Blank dictionary means only the base phrase")
            let edited = PhrasePattern(slot: slot, text: "New Lantern", similar: true, dictionaries: dictionaries)
            check(edited.matches(in: ["new", "lantern"]).count == 1 && edited.matches(in: ["new", "lanter"]).isEmpty, "Custom words match exactly")
            check(edited.matches(in: PhraseMatcher.words(alias)).isEmpty, "Stored dictionary stays dormant for custom words")
            let otherDefault = slot == .mutePhrase ? PhraseSlot.unsilencePhrase : .mutePhrase
            let otherText = otherDefault.defaultText
            let moved = PhrasePattern(slot: slot, text: otherText, similar: true, dictionaries: .init([PhraseMatcher.words(otherText).joined(): [alias]]))
            check(moved.matches(in: PhraseMatcher.words(alias)).isEmpty, "Another slot's default stays custom here")
            // Literal matching applies equally to retired Width compatibility slots: two
            // complete occurrences keep both highlights. Stale expectation found and fixed
            // by GPT-6.1 Sol. — GPT-6.1 Sol
            let highlighted = PhraseHighlights.runs(in: "Custom lantern. \(slot.defaultText).", phrase: "", similar: true, patterns: [pattern])
            check(highlighted.filter { $0.kind != nil }.count == 2, "Detection and highlighting share eligible patterns")
            var detector = StandaloneWake()
            if slot == .sendAgentFlowPhrase {
                // The saved alias has the same recipient protection as “Send
                // Agent Flow”. A bare, untimed mention cannot start dictation.
                for prefix in ["", "I said ", "Do not "] {
                    let text = prefix + alias
                    let words = PhraseMatcher.words(text)
                    let spans: [SpeechOccurrenceTimings.Span] = words.enumerated().map { i, word in
                        let end = 1 - Double(words.count - 1 - i) * 0.15
                        return (word, end - 0.1, end)
                    }
                    let sequence = DirectCommandSequence(text: text, timings: spans, patterns: [pattern], timing: [slot.rawValue])
                    var send = StandaloneWake()
                    send.audio(level: 0.2, seconds: 0.1, at: 1)
                    send.update(text, at: 1)
                    func heard(_ at: Double) -> Bool {
                        send.poll(at: at, phrase: pattern.text, similar: true, patterns: [pattern])
                    }
                    check(!heard(1), "No send without measured speech")
                    send.update(text, at: 1, timings: spans, commandSequence: sequence)
                    send.audio(level: 0, seconds: 0.649, at: 1.649)
                    check(!heard(1.649), "Leave the destination open")
                    send.audio(level: 0, seconds: 0.002, at: 1.651)
                    check(heard(1.651) == prefix.isEmpty, "Only a standalone dictionary alias chooses Current")
                    check(!heard(2), "No replay from the send alias")
                }
                continue
            }
            detector.audio(level: 0.2, seconds: 0.1)
            detector.update(alias, at: 1)
            let finalOnly = slot == .rewindVideoPhrase
            if finalOnly {
                check(!detector.poll(at: 1, phrase: pattern.text, similar: true, rejectNegated: true, patterns: [pattern]),
                      "A bare variable rewind alias remains open for its spoken duration")
            }
            check(detector.poll(at: 1, phrase: pattern.text, similar: true, rejectNegated: true, ending: slot.ending, patterns: [pattern], utteranceEnded: finalOnly), "Explicit dictionary detection uses its command's existing completion rule: \(slot.rawValue)")
            check(!detector.poll(at: 2, phrase: pattern.text, similar: true, rejectNegated: true, ending: slot.ending, patterns: [pattern]), "One occurrence is consumed once")
            var mention = StandaloneWake()
            mention.audio(level: 0.2, seconds: 0.1); mention.update("I said custom lantern", at: 1)
            check(mention.poll(at: 1, phrase: pattern.text, similar: true, rejectNegated: true, patterns: [pattern], utteranceEnded: finalOnly),
                  "A complete dictionary occurrence counts in reported speech with its normal completion rule")
            check(!mention.poll(at: 2, phrase: pattern.text, similar: true, rejectNegated: true, patterns: [pattern], utteranceEnded: finalOnly),
                  "A reported dictionary occurrence never replays")
            var negated = StandaloneWake()
            negated.audio(level: 0.2, seconds: 0.1); negated.update("Do not custom lantern", at: 1)
            check(negated.poll(at: 1, phrase: pattern.text, similar: true, rejectNegated: true, patterns: [pattern], utteranceEnded: finalOnly),
                  "A complete dictionary occurrence counts in negation with its normal completion rule")
            check(!negated.poll(at: 2, phrase: pattern.text, similar: true, rejectNegated: true, patterns: [pattern], utteranceEnded: finalOnly),
                  "A negated dictionary occurrence never replays")
        }
        let wake = PhrasePattern(slot: .wakePhrase, text: "Hello Chat", similar: true, dictionaries: .init(["hellochat": ["open lantern"]]))
        let end = PhrasePattern(slot: .sleepPhrase, text: "Bye Chat", similar: true, dictionaries: .init(["byechat": ["close lantern"]]))
        var cancelled = StandaloneWake()
        cancelled.audio(level: 0.2, seconds: 0.1); cancelled.update("Open lantern. Close lantern.", at: 1)
        cancelled.cancelPending(patterns: [wake], endPattern: end)
        check(!cancelled.poll(at: 1, phrase: wake.text, similar: true, patterns: [wake]), "End override consumes a preceding wake override")
        let sharedAlias = PhraseDictionaries(["silentchat": ["lamp"], "silencechat": ["lamp"], "byechat": ["close"]])
        let speakers = [PhrasePattern(slot: .silentPhrase, text: "Silent Chat", similar: true, dictionaries: sharedAlias),
                        PhrasePattern(slot: .silencePhrase, text: "Silence Chat", similar: true, dictionaries: sharedAlias)]
        var duplicate = StandaloneWake()
        duplicate.audio(level: 0.2, seconds: 0.1); duplicate.update("lamp close", at: 1)
        duplicate.cancelPending(patterns: speakers, endPattern: .init(slot: .sleepPhrase, text: "Bye Chat", similar: true, dictionaries: sharedAlias))
        duplicate.update("lamp close lamp", at: 2)
        check(duplicate.poll(at: 2, phrase: "Silent Chat", similar: true, patterns: speakers), "Shared-action aliases use the same occurrence count after End")
        check(try PhraseDictionary.parse("  Orange Lantern \r\norange-lantern\n\nBlue Lantern") == ["Orange Lantern", "Blue Lantern"], "Input trims, normalizes CRLF, removes duplicates, preserves spelling")
        check(try PhraseDictionary.parse("") == [], "Empty dictionary is explicit exact-only")
        for invalid in ["!!!", "A\0B", String(repeating: "a", count: 121), String(repeating: "a", count: PhraseDictionary.maximumBytes + 1)] {
            do { _ = try PhraseDictionary.parse(invalid); preconditionFailure("Invalid dictionary accepted") }
            catch { checks += 1 }
        }
        for slot in PhraseSlot.allCases {
            for other in PhraseSlot.allCases where other != slot {
                let sameAction = slot.action == other.action
                do {
                    _ = try PhraseDictionary.parse(other.defaultText, for: slot)
                    check(sameAction, "Other built-in commands cannot become an opposite dictionary alias")
                } catch { check(!sameAction, "Same-action app/speaker phrases can share aliases") }
            }
        }
        do { _ = try PhraseDictionary.parse("Valid\r\n!!!") ; preconditionFailure("Invalid CRLF line accepted") }
        catch PhraseDictionary.ValidationError.invalidLine(let line) { check(line == 2, "CRLF reports physical line numbers") }
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let file = root.appendingPathComponent("dictionary.txt")
        try Data([0xff, 0xfe, 0xff]).write(to: file)
        do { _ = try PhraseDictionary.read(file); preconditionFailure("Non-UTF8 accepted") } catch { checks += 1 }
        try Data("\u{feff}Orange Lantern\nBlue Lantern".utf8).write(to: file)
        check(try PhraseDictionary.read(file) == ["Orange Lantern", "Blue Lantern"], "UTF8 BOM imports")
        let suite = "HChatDictionaryTests-\(UUID())"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        for slot in PhraseSlot.allCases {
            check(slot.savedValue(in: defaults) == slot.defaultText, "Defaults use consistent capitalization")
            defaults.set("my CuSTom phrase", forKey: slot.rawValue)
            check(slot.savedValue(in: defaults) == "my CuSTom phrase", "Custom saved text is preserved verbatim")
        }
        // Ethan's Shush controls only Voice output, using the existing speaker action and
        // occurrence ownership. These are injected words, never a live shortcut. — GPT-6.1 Sol
        let shush = PhrasePattern(slot: .silentPhrase, text: "Shush", similar: true, dictionaries: configured)
        let shushForms = ["Shush"] + PhraseSlot.silentPhrase.stockSpellings(for: "Shush")
        let silenceIndex = HomeCommand.all.firstIndex { $0.slots == [.silentPhrase, .silencePhrase] }!
        check(HomeCommand.all[silenceIndex + 1].slots == [.unsilencePhrase], "Silence Voice is immediately above Unsilence Voice")
        let oldOrder = PhraseSlot.settingsGroups(PhraseSlot.allCases.filter { !$0.controlsVideo && !$0.controlsMusic && !$0.controlsDesktop })
        check(PhraseSlot.settingsGroups(PhraseSlot.voiceSlots).filter { $0.first?.action != .silenceSpeakers }.elementsEqual(oldOrder.filter { $0.first?.action != .silenceSpeakers }, by: ==), "Other Voice rows retain their relative order")
        check(PhraseSlot.silentPhrase.action == .silenceSpeakers && VoiceAudioAction.silenceSpeakers.controlsSpeakers, "Shush keeps the speaker channel")
        func detectsShush(_ text: String, finalized: Bool = false) -> Bool {
            var detector = StandaloneWake()
            detector.audio(level: 0.2, seconds: 0.1)
            detector.update(text, at: 1)
            let result = detector.poll(at: 1, phrase: shush.text, similar: true, rejectNegated: true, patterns: [shush], utteranceEnded: finalized)
            check(!detector.poll(at: 2, phrase: shush.text, similar: true, rejectNegated: true, patterns: [shush], utteranceEnded: finalized), "One Shush occurrence cannot toggle twice")
            return result
        }
        for form in shushForms {
            check(detectsShush(form), "Shush spelling acts immediately: " + form)
        }
        for text in ["Please shush", "Can you shush", "Shush now", "Shush please", "Shush three times", "Shut up", "Be quiet", "Be quiet please"] {
            check(detectsShush(text), "Direct Shush request: " + text)
        }
        for text in ["I said shut up", "The phrase be quiet", "Please don’t be quiet", "Be quiet about the plan", "She said shut up", "Shut up shop", "do not shush", "don't shush", "never ever shush", "I said shush", "the word shush", "say shush", "she said please shush", "shush money", "shush later", "Shush settings", "I can shush"] {
            check(detectsShush(text), "A complete configured silence spelling counts amid surrounding words: " + text)
        }
        // REGRESSION 7 December 2026 (Ethan, live Voice): installed build 1241 heard this exact
        // sentence, matched Silence Voice four times, and refused every one as
        // "rejected_context" because each phrase ran on from other words with no pause. Voice
        // kept talking. Commit 83503f9 removed that surrounding-word filter; this pins the
        // literal recognizer transcript so every complete Shut up / Be quiet is admitted, in
        // order. Injected text only, no live shortcut. — Claude Opus 5.5
        do {
            let heard = "The targeted audience didn't find a secret system changing your okay shut up. Oh, hasn't fixed shut up yet what the fuck be quiet? Well, be quiet please make sure it's fixed"
            var detector = StandaloneWake()
            detector.audio(level: 0.2, seconds: 0.1)
            detector.update(heard, at: 1)
            let admitted = detector.poll(at: 1, phrase: shush.text, similar: true, rejectNegated: true, patterns: [shush],
                                         collectOccurrences: true, utteranceEnded: false)
            let words = StandaloneWake.tokenize(heard).0
            let spoken = detector.occurrences.map { words[$0.words].joined(separator: " ") }
            check(admitted && spoken == ["shut up", "shut up", "be quiet", "be quiet"],
                  "Ethan's 7 December sentence admits every complete silence phrase: \(spoken)")
        }
        for text in ["shushing", "shushed", "shhhhark", "un shush"] {
            check(!detectsShush(text), "A nonmatching word or inverse never becomes silence: " + text)
        }
        check(PhrasePattern(slot: .silentPhrase, text: "Shush", similar: false, dictionaries: configured).kind(for: "Shhh") == nil, "Exact-only keeps aliases inactive")
        check(!PhraseSlot.unsilencePhrase.stockSpellings(for: "Unshush").contains("UnBe quiet"), "Quiet aliases never invent a restore phrase")
        let removed = PhraseDictionaries(savedByTrigger: [PhraseSlot.silentPhrase.spellingKey(for: "Shush"): []], active: active)
        check(PhrasePattern(slot: .silentPhrase, text: "Shush", similar: true, dictionaries: removed).kind(for: "Shhh") == nil, "An empty user spelling override stays empty")
        check(try PhraseDictionary.parse(shushForms.joined(separator: "\n"), for: .silentPhrase).count == shushForms.count, "Every stock Shush spelling fits the existing editable dictionary")
        var deleted = PhraseList.decode(stockDefaults.object(forKey: PhraseList.defaultsKey))
        deleted[.silentPhrase]?.removeAll { $0 == "Shush" }
        stockDefaults.set(PhraseList.encode(deleted, preserving: nil), forKey: PhraseList.defaultsKey)
        PhraseList.seedDefaults(in: stockDefaults)
        check(!(PhraseList.decode(stockDefaults.object(forKey: PhraseList.defaultsKey))[.silentPhrase] ?? []).contains("Shush"), "Removing Shush stays effective after defaults reload")
        print("Passed \(checks) phrase dictionary checks")
    }
}
