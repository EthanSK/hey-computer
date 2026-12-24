// Extra phrases per section (Ethan, 14 November 2026): + rows and slash entry share one store, and
// every listed phrase reaches the same detector, occurrence count, sound section and startup capture.
// Pure inputs and a disposable defaults suite only: no microphone, Voice call or key event.
import Foundation

// Capture real write boundaries in this one UUID suite only. No host settings or crash needed.
private final class RecordingPhraseDefaults: UserDefaults {
    var observeWrite: (() -> Void)?
    override func set(_ value: Any?, forKey key: String) {
        super.set(value, forKey: key)
        observeWrite?()
    }
}

@main enum PhraseListTests {
    static func main() {
        var checks = 0
        func check(_ condition: Bool, _ message: String) { precondition(condition, message); checks += 1 }

        let suite = "HelloChat-PhraseDefaults-\(UUID().uuidString)"
        let savedDefaults = RecordingPhraseDefaults(suiteName: suite)!
        defer { savedDefaults.removePersistentDomain(forName: suite) }
        savedDefaults.set(["switchAppPhrase": ["Jump to"], "openAppPhrase": ["Launch app"], "futurePhrase": ["Keep me"]], forKey: PhraseList.defaultsKey)
        PhraseList.seedDefaults(in: savedDefaults)
        var seeded = PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))
        check(seeded[.wakePhrase] == ["Hey Chat", "Start chat"] && seeded[.sleepPhrase] == ["Goodbye Chat", "End chat"], "New default wake and End rows are editable saved rows")
        check(seeded[.switchAppPhrase] == ["Jump to", "Switch up", "Switch to", "Switch"] && seeded[.openAppPhrase] == ["Launch app", "Show app", "Show me", "Show", "Open"], "Both app families' saved custom rows survive; Show app follows them")
        for (slot, text) in [(PhraseSlot.wakePhrase, "Hey Chat"), (.sleepPhrase, "Goodbye Chat"), (.wakePhrase, "Start chat"), (.sleepPhrase, "End chat")] {
            let patterns = ([slot.defaultText] + (seeded[slot] ?? [])).map { PhrasePattern(slot: slot, text: $0, similar: false, dictionaries: .init()) }
            var detector = StandaloneWake()
            detector.audio(level: 0.2, seconds: 0.1); detector.update(text, at: 1)
            check(detector.poll(at: 1, phrase: slot.defaultText, similar: false, rejectNegated: true, ending: slot.ending, patterns: patterns), "New default row works even with alternate spellings off")
            check(!detector.poll(at: 2, phrase: slot.defaultText, similar: false, ending: slot.ending, patterns: patterns), "New default row cannot replay")
            detector.reset(); detector.audio(level: 0.2, seconds: 0.1); detector.update("I said " + text, at: 1)
            check(detector.poll(at: 1, phrase: slot.defaultText, similar: false, rejectNegated: true, ending: slot.ending, patterns: patterns), "A reported complete default row follows the literal rule")
        }
        check((savedDefaults.dictionary(forKey: PhraseList.defaultsKey)?["futurePhrase"] as? [String]) == ["Keep me"], "Future-build preferences survive seeding")
        // OI-187: Mute Chat is now its own combined command; the microphone row's stock text is Mute mic.
        check(seeded[.mutePhrase] == nil && savedDefaults.string(forKey: "mutePhrase") == "Mute mic"
              && savedDefaults.string(forKey: "muteChatPhrase") == "Mute Chat"
              && seeded[.silentPhrase] == ["Silent Chat", "Mute speakers", "Silent speakers", "Silent speaker", "Shush"], "New installs keep the mute aliases; Mute Chat has its own row")
        check(PhraseAction.allCases.filter { $0.settingsTitle.hasSuffix(" (Codex Voice)") } == [.muteMicrophone, .unmuteMicrophone, .setSpeed], "Microphone and speed keep their scope; the renamed Voice rows use Ethan's exact titles")
        let configuration = PhraseConfiguration(rows: Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map {
            ($0, [$0.savedValue(in: savedDefaults)] + (seeded[$0] ?? []))
        }))
        for (utterance, expected) in [("mute mic", VoiceAudioPhrase.muteMicrophone), ("mute speakers", .silenceSpeakers),
                                      ("Silent speakers", .silenceSpeakers), ("Silent speaker", .silenceSpeakers),
                                      ("Silence speakers", .silenceSpeakers), ("Silence speaker", .silenceSpeakers), ("Silence", .silenceSpeakers),
                                      ("Unsilent speakers", .unsilenceSpeakers), ("Unsilent speaker", .unsilenceSpeakers),
                                      ("Unsilence speakers", .unsilenceSpeakers), ("Unsilence speaker", .unsilenceSpeakers),
                                      ("mute chat", .muteChat), ("silent chat", .silenceSpeakers), ("silence chat", .silenceSpeakers)] {
            for similar in [false, true] {
                let actions = VoiceAudioPhrase.allCases.filter { action in
                    let patterns = action.slots.flatMap { slot in configuration.phrases(for: slot).map {
                        PhrasePattern(slot: slot, text: $0, similar: similar, dictionaries: .init())
                    } }
                    var detector = StandaloneWake()
                    detector.audio(level: 0.2, seconds: 0.1)
                    detector.update(utterance, at: 1)
                    return detector.poll(at: 1, phrase: patterns[0].text, similar: similar, rejectNegated: true, patterns: patterns)
                }
                check(actions == [expected], "Only the intended audio action accepts " + utterance)
            }
        }
        seeded[.unsilencePhrase]?.removeAll { $0 == "Unsilent speaker" }
        seeded[.silentPhrase] = nil
        check(seeded[.silencePhrase]?.filter { $0 == "Silence" }.count == 1,
              "Standalone Silence ships as one editable speaker phrase")
        seeded[.silencePhrase]?.removeAll { $0 == "Silence" }
        seeded[.wakePhrase] = nil
        savedDefaults.set(PhraseList.encode(seeded, preserving: savedDefaults.object(forKey: PhraseList.defaultsKey)), forKey: PhraseList.defaultsKey)
        PhraseList.seedDefaults(in: savedDefaults)
        check(PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))[.wakePhrase] == nil, "Removing a seeded row is respected on later launches")
        check(!(PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))[.unsilencePhrase] ?? []).contains("Unsilent speaker"), "Deleting one of the editable speaker phrases survives the next launch")
        func silenceRows() -> [String] {
            PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))[.silencePhrase] ?? []
        }
        check(!silenceRows().contains("Silence"), "The next launch preserves a deliberate deletion")
        for existing in [[], ["Silence"], ["My phrase"]] {
            savedDefaults.removePersistentDomain(forName: suite)
            savedDefaults.set(true, forKey: "speakerSpeakPhrase20261219")
            savedDefaults.set(["silencePhrase": existing], forKey: PhraseList.defaultsKey)
            PhraseList.seedDefaults(in: savedDefaults)
            check(silenceRows().filter { $0 == "Silence" }.count == 1 && silenceRows().starts(with: existing),
                  "Upgrade preserves existing rows and adds Silence exactly once")
        }
        savedDefaults.removePersistentDomain(forName: suite)
        PhraseList.seedDefaults(in: savedDefaults, customPhrases: nil)
        check(!silenceRows().contains("Silence"), "Unknown script ownership defers Silence")
        PhraseList.seedDefaults(in: savedDefaults, customPhrases: ["silence"])
        check(!silenceRows().contains("Silence"), "An existing script keeps Silence")
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set(["zoomInPhrase": ["Silence"]], forKey: "phraseDictionaries")
        PhraseList.seedDefaults(in: savedDefaults)
        check(!silenceRows().contains("Silence"), "Another command's saved spelling wins")

        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set(true, forKey: "phraseDefaults20261115")
        savedDefaults.set(["zoomInPhrase": ["Mute-mic"]], forKey: PhraseList.defaultsKey)
        PhraseList.seedDefaults(in: savedDefaults)
        let upgraded = PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))
        check(upgraded[.zoomInPhrase] == ["Mute-mic"] && upgraded[.silentPhrase] == ["Silent Chat", "Mute speakers", "Silent speakers", "Silent speaker", "Shush"] && upgraded[.wakePhrase] == ["Start chat"] && upgraded[.mutePhrase] == nil, "Upgrade respects existing ownership and deleted old defaults")
        check(savedDefaults.string(forKey: "mutePhrase") == "" && savedDefaults.string(forKey: "muteChatPhrase") == "Mute Chat",
              "The new microphone stock text never takes a phrase another command owns")
        savedDefaults.set(["zoomInPhrase": ["Mute-mic"]], forKey: PhraseList.defaultsKey)
        PhraseList.seedDefaults(in: savedDefaults)
        check(PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))[.silentPhrase] == nil, "Removed mute alias stays removed")
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set(["zoomOutPhrase": ["My smaller view"]], forKey: PhraseList.defaultsKey)
        savedDefaults.set(["zoomOutPhrase": ["Mute mic"], PhraseSlot.zoomOutPhrase.spellingKey(for: "My smaller view"): ["End chat"]], forKey: "phraseDictionaries")
        PhraseList.seedDefaults(in: savedDefaults) { $0.text == "Mute speakers" }
        let reserved = PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))
        check(!(reserved[.sleepPhrase] ?? []).contains("End chat"), "An existing alias spelling owns its words during migration")
        check(reserved[.mutePhrase] == nil && !(reserved[.silentPhrase] ?? []).contains("Mute speakers"), "Saved spellings and speaker destinations take precedence")
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set(["unmutePhrase": ["Unmute"], "unsilencePhrase": ["Restore Voice audio"]], forKey: PhraseList.defaultsKey)
        PhraseList.seedDefaults(in: savedDefaults)
        let speakerUpgrade = PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))
        check(speakerUpgrade[.unmutePhrase] == ["Unmute"], "Do not take over a saved microphone unmute alias")
        check(savedDefaults.string(forKey: "unmutePhrase") == "Unmute mic" && savedDefaults.string(forKey: "unmuteChatPhrase") == "Unmute Chat",
              "The old Unmute Chat spellings included Unmute mic, so the microphone keeps it as its row")
        check(speakerUpgrade[.unsilencePhrase]?.first == "Restore Voice audio"
              && speakerUpgrade[.unsilencePhrase]?.contains("Unmute") == false
              && speakerUpgrade[.unsilencePhrase]?.contains("Unmute speaker") == true,
              "Add unclaimed speaker aliases and retain saved custom rows")
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set("Quiet microphone", forKey: "mutePhrase")
        savedDefaults.set("Restore call audio", forKey: "unsilencePhrase")
        savedDefaults.set("Quiet sound", forKey: "silencePhrase")
        savedDefaults.set("Listen Lantern", forKey: "wakePhrase")
        savedDefaults.set("Goodnight Lantern", forKey: "sleepPhrase")
        savedDefaults.set("Jump to", forKey: "switchAppPhrase")
        PhraseList.seedDefaults(in: savedDefaults)
        let afterCustomization = PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))
        check([PhraseSlot.wakePhrase, .sleepPhrase, .switchAppPhrase, .mutePhrase, .silentPhrase, .silencePhrase, .unsilencePhrase].allSatisfy { afterCustomization[$0] == nil }, "Custom primary phrases don't silently gain the new defaults")
        check(savedDefaults.string(forKey: "wakePhrase") == "Listen Lantern" && savedDefaults.string(forKey: "switchAppPhrase") == "Jump to", "Custom main text is untouched")
        do {
            let name = "HelloChat.FlowUpgrade." + UUID().uuidString
            let saved = UserDefaults(suiteName: name)!
            defer { saved.removePersistentDomain(forName: name) }
            saved.set("Agent Flow", forKey: "agentFlowPhrase")
            saved.set(["agentFlowPhrase":["Agentflow","Record note"],"unrelated":["Agent Flow"]], forKey: PhraseList.defaultsKey)
            saved.set(["agentFlowPhrase":["Asian flow","Record dictation"],"unrelated":["Agent Flow"]], forKey:"phraseDictionaries")
            PhraseList.upgradeAgentFlow(in: saved)
            PhraseList.upgradeAgentFlow(in: saved)
            check(PhraseSlot.agentFlowPhrase.savedValue(in:saved) == "Start Agent Flow", "Bare Agent Flow becomes explicit Start")
            check(PhraseList.decode(saved.object(forKey: PhraseList.defaultsKey))[.agentFlowPhrase] == ["Record note"], "Keep independent aliases")
            check(saved.dictionary(forKey:"phraseDictionaries") as? [String:[String]] == ["agentFlowPhrase":["Record dictation"],"unrelated":["Agent Flow"]], "Keep unrelated spellings")
        }
        let groups = PhraseSlot.settingsGroups(PhraseSlot.desktopSlots)
        check(groups == [[.lightBrightnessPhrase], [.lightColourPhrase], [.outputVolumePhrase], [.switchAppPhrase, .openAppPhrase], [.switchInputPhrase], [.zoomInPhrase], [.zoomOutPhrase], [.setZoomPhrase], [.showVoicePhrase], [.backPhrase], [.forwardPhrase], [.setSpeedPhrase], [.showTranscriptionPhrase], [.codexWidthHalfPhrase, .codexWidePhrase], [.showChatPhrase], [.agentFlowPhrase], [.stopAgentFlowPhrase], [.sendAgentFlowPhrase], [.leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase]], "App switching, legacy width and window sizing each keep one panel")
        let settingsGroups = PhraseSlot.settingsGroups(PhraseSlot.allCases)
        check(Set(settingsGroups.flatMap { $0 }) == Set(PhraseSlot.allCases)
              && settingsGroups.flatMap { $0 }.count == PhraseSlot.allCases.count,
              "Command panels retain each saved phrase slot exactly once")
        check(settingsGroups.contains([.silentPhrase, .silencePhrase])
              && settingsGroups.contains([.pauseMusicPhrase]) && settingsGroups.contains([.playMusicPhrase])
              && settingsGroups.contains([.rewindVideoPhrase, .rewindFivePhrase, .rewindTenPhrase]),
              "Speaker silence and rewind share their own panels, while Play and Pause music have separate panels")

        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set("Dock on left half", forKey: PhraseSlot.leftHalfPhrase.rawValue)
        savedDefaults.set(["rightHalfPhrase": ["Side half"]], forKey: PhraseList.defaultsKey)
        PhraseList.seedDefaults(in: savedDefaults, customPhrases: ["Window top"])
        let updatedWindowRows = PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))
        check(updatedWindowRows[.leftHalfPhrase] == nil && updatedWindowRows[.topHalfPhrase] == nil
              && updatedWindowRows[.rightHalfPhrase] == ["Side half", "Window right"], "Window upgrade respects edited triggers and reserved phrases")
        savedDefaults.set(["rightHalfPhrase": ["Side half"]], forKey: PhraseList.defaultsKey)
        PhraseList.seedDefaults(in: savedDefaults)
        check(PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))[.rightHalfPhrase] == ["Side half"],
              "Removed window direction stays removed")

        // Chat audio split (OI-187): Mute Chat / Unmute Chat move to the combined command once,
        // before any other seed; microphone forms and unknown spellings stay. — Claude Opus 5.5
        func spellings() -> [String: [String]] { savedDefaults.dictionary(forKey: "phraseDictionaries") as? [String: [String]] ?? [:] }
        func domain() -> NSDictionary { NSDictionary(dictionary: savedDefaults.persistentDomain(forName: suite) ?? [:]) }
        savedDefaults.removePersistentDomain(forName: suite)
        check(PhraseList.seedDefaults(in: savedDefaults).isEmpty, "A fresh install has nothing to refuse")
        let fresh = PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))
        check(savedDefaults.string(forKey: "mutePhrase") == "Mute mic" && savedDefaults.string(forKey: "unmutePhrase") == "Unmute mic"
              && savedDefaults.string(forKey: "muteChatPhrase") == "Mute Chat" && savedDefaults.string(forKey: "unmuteChatPhrase") == "Unmute Chat"
              && [PhraseSlot.mutePhrase, .unmutePhrase, .muteChatPhrase, .unmuteChatPhrase].allSatisfy { fresh[$0] == nil }
              && !spellings().keys.contains { $0.hasPrefix("mute") || $0.hasPrefix("unmute") }
              && savedDefaults.bool(forKey: PhraseList.chatAudioMigrationKey),
              "Fresh install: mic rows for the microphone, Chat rows for the combined command, no duplicate rows or saved stock lists")
        check(fresh[.leftHalfPhrase] == ["Window left"] && fresh[.rightHalfPhrase] == ["Window right"]
              && fresh[.topHalfPhrase] == ["Window top"] && fresh[.bottomHalfPhrase] == ["Window bottom"]
              && fresh[.fullWindowPhrase]?.contains("Window full") == true, "Window directions share the original commands")
        let freshDomain = domain()
        check(PhraseList.seedDefaults(in: savedDefaults).isEmpty && domain() == freshDomain, "A fresh install's second launch changes nothing")

        // Match the effective rows rather than treating stored text as permission to run.
        func audioMatches(_ candidate: String, similar: Bool, slot: PhraseSlot) -> [PhraseMatcher.MatchKind] {
            let enabled = CommandAvailability.load(from: savedDefaults)
            guard enabled.isEnabled(slot) else { return [] }
            let aliases = PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))
            let rows = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map {
                ($0, [$0.savedValue(in: savedDefaults)] + (aliases[$0] ?? []))
            })
            let active = PhraseConfiguration(rows: rows)
            let dictionaries = PhraseDictionaries(savedByTrigger: spellings(), active: active,
                                                  plurals: CommandPlurals.load(from: savedDefaults))
            return active.phrases(for: slot).compactMap { text in
                PhrasePattern(slot: slot, text: text, similar: similar, dictionaries: dictionaries).kind(for: candidate)
            }
        }

        // An established 1240-style setup: stock Mute Chat with an added Mute mic row, and an
        // explicit Unmute Chat list that mixes Chat, mic and unknown spellings.
        savedDefaults.removePersistentDomain(forName: suite)
        for flag in ["phraseDefaults20261115", "voiceStartEndAliases20261122", "mutePhraseDefaults20261118"] { savedDefaults.set(true, forKey: flag) }
        savedDefaults.set(["mutePhrase": ["Mute mic"], "futurePhrase": ["Keep me"]], forKey: PhraseList.defaultsKey)
        savedDefaults.set(["unmutePhrase": ["Unmute Chatt", "Unmute mic", "Unmute Mike", "Unmute moot"], "futureKey": ["Keep"]], forKey: "phraseDictionaries")
        check(PhraseList.seedDefaults(in: savedDefaults) == ["unmuteChatPhrase"],
              "The unmute dictionary has no exact mic trigger to receive its spellings")
        let established = PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))
        check(savedDefaults.string(forKey: "mutePhrase") == "Mute mic" && established[.mutePhrase] == nil
              && savedDefaults.string(forKey: "muteChatPhrase") == "Mute Chat" && established[.muteChatPhrase] == nil,
              "Mute Chat moves; the existing Mute mic row becomes the microphone row, not a duplicate")
        check(savedDefaults.string(forKey: "unmutePhrase") == "Unmute Chat" && savedDefaults.string(forKey: "unmuteChatPhrase") == ""
              && spellings()["unmutePhrase:unmutechat"] == ["Unmute Chatt", "Unmute mic", "Unmute Mike", "Unmute moot"],
              "Dictionary-only Unmute mic cannot turn into an unconditional exact primary")
        check((savedDefaults.dictionary(forKey: PhraseList.defaultsKey)?["futurePhrase"] as? [String]) == ["Keep me"] && spellings()["futureKey"] == ["Keep"],
              "Unknown preference keys survive the split")
        check(audioMatches("Unmute mic", similar: false, slot: .unmutePhrase).isEmpty
              && audioMatches("Unmute mic", similar: true, slot: .unmutePhrase) == [.dictionary],
              "An explicitly dictionary-only mic form still obeys alternate spellings")
        let establishedDomain = domain()
        check(PhraseList.seedDefaults(in: savedDefaults).isEmpty && domain() == establishedDomain, "The split runs once; a second launch changes nothing")

        // Custom rows and explicit off choices.
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set("Quiet mic", forKey: "mutePhrase")
        savedDefaults.set(["mutePhrase": ["Mute Chat", "Mute chad", "Hush mic"]], forKey: PhraseList.defaultsKey)
        savedDefaults.set(["mutePhrase"], forKey: CommandAvailability.preferenceKey)
        savedDefaults.set(["mutePhrase"], forKey: CommandPlurals.preferenceKey)
        savedDefaults.set(false, forKey: CommandRepetition.preferencePrefix + "mutePhrase")
        savedDefaults.set("off", forKey: "commandSound.MicrophoneMuted")
        PhraseList.seedDefaults(in: savedDefaults)
        let custom = PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))
        check(savedDefaults.string(forKey: "mutePhrase") == "Quiet mic" && custom[.mutePhrase] == ["Hush mic"]
              && savedDefaults.string(forKey: "muteChatPhrase") == "Mute Chat" && custom[.muteChatPhrase] == ["Mute chad"],
              "A custom microphone row stays; only Chat forms move, in their order")
        check(Set(savedDefaults.stringArray(forKey: CommandAvailability.preferenceKey) ?? []) == ["mutePhrase", "muteChatPhrase"]
              && Set(savedDefaults.stringArray(forKey: CommandPlurals.preferenceKey) ?? []) == ["mutePhrase", "muteChatPhrase"]
              && savedDefaults.object(forKey: CommandRepetition.preferencePrefix + "muteChatPhrase") as? Bool == false
              && savedDefaults.string(forKey: "commandSound.ChatMuted") == "off"
              && savedDefaults.object(forKey: CommandRepetition.preferencePrefix + "unmuteChatPhrase") == nil
              && savedDefaults.object(forKey: "commandSound.ChatUnmuted") == nil,
              "Off choices carry to the command that receives the moved words; nothing else gains one")

        // A cleared microphone row: its deleted words are not recreated anywhere.
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set("", forKey: "mutePhrase")
        PhraseList.seedDefaults(in: savedDefaults)
        check(savedDefaults.string(forKey: "mutePhrase") == "" && savedDefaults.string(forKey: "muteChatPhrase") == ""
              && PhraseList.decode(savedDefaults.object(forKey: PhraseList.defaultsKey))[.muteChatPhrase] == nil,
              "An explicit empty microphone row stays empty, and Mute Chat starts empty")

        // A speaker destination would claim Mute Chat: refuse that pair and keep the old microphone words.
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set(true, forKey: "mutePhraseDefaults20261118")
        let refusedSplits = PhraseList.seedDefaults(in: savedDefaults, conflictsWithSpeaker: { $0.text == "Mute Chat" })
        check(refusedSplits == ["muteChatPhrase"] && savedDefaults.string(forKey: "mutePhrase") == "Mute Chat"
              && savedDefaults.string(forKey: "muteChatPhrase") == ""
              && spellings()["mutePhrase:mutechat"]?.contains("Mute Chatt") == true
              && savedDefaults.string(forKey: "unmuteChatPhrase") == "Unmute Chat",
              "A refused pair keeps the microphone's Mute Chat words and spellings; the other pair still splits")
        check(PhraseList.seedDefaults(in: savedDefaults).isEmpty, "A refused pair is reported once")

        // A later build already saved its own Chat row: that pair is left alone.
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set("Hush both", forKey: "muteChatPhrase")
        PhraseList.seedDefaults(in: savedDefaults)
        check(savedDefaults.string(forKey: "muteChatPhrase") == "Hush both" && savedDefaults.object(forKey: "mutePhrase") == nil
              && savedDefaults.string(forKey: "unmuteChatPhrase") == "Unmute Chat",
              "An existing Chat row skips its own pair only")

        // OI-187 restart contract. Cut after every observed write, including both primary
        // writes and the earlier shared dictionary write. Every restart must converge exactly.
        savedDefaults.removePersistentDomain(forName: suite)
        let aliasKey = PhraseList.defaultsKey, dictKey = "phraseDictionaries"
        let marker = PhraseList.chatAudioMigrationKey
        let before: [String: Any] = [
            "mutePhraseDefaults20261118": true, "mutePhrase": "Mute Chat",
            aliasKey: ["mutePhrase": ["Mute mic", "Mute chad", "Hush my mic"], "unmutePhrase": ["Unmute mic"], "futureRow": ["Future"]],
            dictKey: ["mutePhrase": ["Mute Chatt", "Mute extra"], "mutePhrase:mutemic": [String](),
                      "unmutePhrase": ["Unmute mic", "Unmute chad", "Unmute special"],
                      "unmutePhrase:unmutemic": ["Existing spelling"], "unknown": ["Other"]],
            CommandAvailability.preferenceKey: ["mutePhrase", "futureAction"], CommandPlurals.preferenceKey: ["unmutePhrase"],
            "repeatCount.mutePhrase": false, "repeatCount.unmutePhrase": false, "repeatCount.unmuteChatPhrase": true,
            "commandSound.MicrophoneMuted": "off", "commandSound.MicrophoneUnmuted": "off",
            "commandSound.ChatUnmuted": "chosen", "soundEffectsVolume": 0.37, "futureKey": 37
        ]
        savedDefaults.setPersistentDomain(before, forName: suite)
        var cuts: [[String: Any]] = []
        savedDefaults.observeWrite = { [weak savedDefaults] in
            guard let state = savedDefaults?.persistentDomain(forName: suite), state[marker] is [String: Any] else { return }
            cuts.append(state)
        }
        PhraseList.seedDefaults(in: savedDefaults)
        savedDefaults.observeWrite = nil
        let reference = domain()
        check(cuts.count >= 9 && cuts.first?["mutePhrase"] as? String == "Mute Chat"
              && cuts.last?["unmuteChatPhrase"] as? String == "Unmute Chat", "Real projected writes were observed through the last primary")
        check(spellings()["mutePhrase"] == [] && spellings()["muteChatPhrase"] == ["Mute Chatt"]
              && spellings()["unmutePhrase"] == ["Existing spelling", "Unmute special"] && spellings()["unmuteChatPhrase"] == ["Unmute chad"],
              "An empty microphone dictionary stays empty, and mixed explicit lists keep their owners")
        check(PhraseList.decode(savedDefaults.object(forKey: aliasKey))[.mutePhrase] == ["Hush my mic"]
              && spellings()["mutePhrase:hushmymic"] == ["Mute extra"]
              && savedDefaults.string(forKey: "commandSound.ChatUnmuted") == "chosen"
              && savedDefaults.bool(forKey: "repeatCount.unmuteChatPhrase")
              && savedDefaults.double(forKey: "soundEffectsVolume") == 0.37 && savedDefaults.integer(forKey: "futureKey") == 37,
              "Explicit Chat overrides, exact aliases, gain and unrelated settings survive")
        check(!CommandAvailability.load(from: savedDefaults).isEnabled(PhraseSlot.muteChatPhrase)
              && !CommandPlurals.load(from: savedDefaults).isEnabled(PhraseSlot.unmuteChatPhrase),
              "The first post-seed projection honors disabled and singular-only choices")
        for (index, cut) in cuts.enumerated() {
            savedDefaults.setPersistentDomain(cut, forName: suite)
            check(PhraseList.seedDefaults(in: savedDefaults).isEmpty && domain() == reference,
                  "An interruption after projected write \(index) converges to the exact same domain")
        }
        savedDefaults.setPersistentDomain(cuts.last!, forName: suite)
        savedDefaults.set("Quiet both", forKey: "muteChatPhrase")
        savedDefaults.set("newChoice", forKey: "commandSound.ChatMuted")
        var editedLists = spellings()
        editedLists["muteChatPhrase"] = []
        editedLists["futureEdit"] = ["Keep"]
        savedDefaults.set(editedLists, forKey: dictKey)
        PhraseList.seedDefaults(in: savedDefaults)
        check(savedDefaults.string(forKey: "muteChatPhrase") == "Quiet both" && spellings()["muteChatPhrase"] == []
              && spellings()["futureEdit"] == ["Keep"] && savedDefaults.string(forKey: "commandSound.ChatMuted") == "newChoice",
              "A later explicit primary, empty dictionary, sound and unrelated list survive resume")
        savedDefaults.setPersistentDomain(cuts.last!, forName: suite)
        check(PhraseList.seedDefaults(in: savedDefaults, customPhrases: ["Please mute chad now"]) == ["muteChatPhrase"]
              && savedDefaults.string(forKey: "muteChatPhrase") == "" && savedDefaults.string(forKey: "mutePhrase") == "Mute Chat",
              "Recompute against a new script owner after interruption, instead of finishing an unsafe projection")
        savedDefaults.setPersistentDomain(before, forName: suite)
        savedDefaults.set("Mute Chat", forKey: "muteChatPhrase")
        PhraseList.seedDefaults(in: savedDefaults)
        check(domain() == reference, "An unjournaled Chat primary alone cannot suppress companion writes")
        savedDefaults.setPersistentDomain(before, forName: suite)
        savedDefaults.set("Mute Chat", forKey: "muteChatPhrase")
        savedDefaults.set("Mute mic", forKey: "mutePhrase")
        savedDefaults.set(["mutePhrase": ["Mute mic"], "unmutePhrase": ["Unmute mic"]], forKey: aliasKey)
        check(PhraseList.seedDefaults(in: savedDefaults) == ["muteChatPhrase"]
              && savedDefaults.string(forKey: "mutePhrase") == "Mute Chat" && savedDefaults.string(forKey: "muteChatPhrase") == ""
              && spellings()["mutePhrase:mutechat"] == ["Mute Chatt", "Mute extra"] && spellings()["mutePhrase"] == []
              && PhraseList.decode(savedDefaults.object(forKey: aliasKey))[.mutePhrase] == ["Mute mic"],
              "Both unjournaled primary writes recover the former owner when the only mic list is explicitly empty")
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set(["zoomInPhrase": ["Mute Chatt"]], forKey: dictKey)
        check(PhraseList.seedDefaults(in: savedDefaults) == ["muteChatPhrase"]
              && savedDefaults.string(forKey: "muteChatPhrase") == "" && spellings()["zoomInPhrase"] == ["Mute Chatt"],
              "A competing spelling cannot lose to the new combined owner")
        savedDefaults.removePersistentDomain(forName: suite)
        check(PhraseList.seedDefaults(in: savedDefaults, customPhrases: ["mutechat", "Unmute mic"]).contains("muteChatPhrase")
              && savedDefaults.string(forKey: "unmutePhrase") == "", "Compact script names and microphone promotions keep their script owner")
        savedDefaults.removePersistentDomain(forName: suite)
        check(PhraseList.seedDefaults(in: savedDefaults, customPhrases: nil).count == 2
              && savedDefaults.string(forKey: "unmuteChatPhrase") == "", "Unreadable scripts never authorize a combined trigger")
        check(!savedDefaults.bool(forKey: marker), "Unknown registry ownership does not complete the migration")
        _ = PhraseList.seedDefaults(in: savedDefaults, customPhrases: [])
        check(savedDefaults.bool(forKey: marker) && savedDefaults.string(forKey: "unmuteChatPhrase") == "Unmute Chat",
              "A later validated registry completes only the retained projection, without mistaking it for a user deletion")
        savedDefaults.removePersistentDomain(forName: suite)
        check(PhraseList.seedDefaults(in: savedDefaults) { $0.text == "Unmute Chatt" } == ["unmuteChatPhrase"],
              "A speaker conflict with an effective spelling is checked before moving a trigger")

        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set("Mute Chat", forKey: "muteChatPhrase")
        savedDefaults.set("Mute mic", forKey: "mutePhrase")
        savedDefaults.set(["mutePhrase": [String](), "muteChatPhrase": ["Mute both please"]], forKey: dictKey)
        savedDefaults.set(["mutePhrase"], forKey: CommandAvailability.preferenceKey)
        PhraseList.seedDefaults(in: savedDefaults)
        check(spellings()["mutePhrase"] == [] && spellings()["muteChatPhrase"] == ["Mute both please"]
              && !CommandAvailability.load(from: savedDefaults).isEnabled(PhraseSlot.muteChatPhrase),
              "An interrupted legacy writer after dictionary commit keeps edited Chat and explicit empty mic lists and finishes opt-outs")
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set("Mute Chatt", forKey: "zoomInPhrase")
        check(PhraseList.seedDefaults(in: savedDefaults) == ["muteChatPhrase"]
              && savedDefaults.string(forKey: "zoomInPhrase") == "Mute Chatt", "Exact rows also own words withheld by projected spellings")
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set(["zoomOutPhrase": ["Mute Mike"]], forKey: dictKey)
        PhraseList.seedDefaults(in: savedDefaults)
        check(savedDefaults.string(forKey: "mutePhrase") == "Mute mic" && spellings()["mutePhrase"]?.contains("Mute Mike") == false
              && spellings()["zoomOutPhrase"] == ["Mute Mike"], "New mic stock spellings cannot steal another effective spelling")
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set("", forKey: "mutePhrase")
        savedDefaults.set(["mutePhrase": ["Mute Chat", "Mute mic"]], forKey: aliasKey)
        savedDefaults.set(["mutePhrase": [String](), "mutePhrase:mutemic": [String]()], forKey: dictKey)
        PhraseList.seedDefaults(in: savedDefaults)
        check(savedDefaults.string(forKey: "mutePhrase") == "" && spellings()["mutePhrase"] == []
              && spellings()["muteChatPhrase"] == [] && PhraseList.decode(savedDefaults.object(forKey: aliasKey))[.mutePhrase] == ["Mute mic"],
              "A cleared microphone primary stays blank even with a live mic alias, two explicit empty lists and a Chat alias")
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set(["muteChatPhrase": [String](), "mutePhrase": [String](), "futureEmpty": [String]()], forKey: aliasKey)
        savedDefaults.set("", forKey: "muteChatPhrase")
        savedDefaults.set(["mutePhrase"], forKey: CommandAvailability.preferenceKey)
        PhraseList.seedDefaults(in: savedDefaults)
        let savedArrays = savedDefaults.dictionary(forKey: aliasKey) as? [String: [String]]
        check(savedArrays?["muteChatPhrase"] == [] && savedArrays?["mutePhrase"] == [] && savedArrays?["futureEmpty"] == []
              && savedDefaults.string(forKey: "muteChatPhrase") == "" && !CommandAvailability.load(from: savedDefaults).isEnabled(PhraseSlot.muteChatPhrase),
              "Empty saved rows and unknown arrays survive later seed batches, and a saved Chat primary cannot skip an opt-out")
        savedDefaults.removePersistentDomain(forName: suite)
        savedDefaults.set(["mutePhrase": ["Mute Chad"]], forKey: aliasKey)
        savedDefaults.set("My normal microphone", forKey: "mutePhrase")
        savedDefaults.set(["mutePhrase:mutechad": ["Stop hearing me", "Mute Chatt"]], forKey: dictKey)
        PhraseList.seedDefaults(in: savedDefaults)
        check(savedDefaults.string(forKey: "mutePhrase") == "My normal microphone"
              && savedDefaults.string(forKey: "muteChatPhrase") == "Mute Chad"
              && spellings()["muteChatPhrase:mutechad"] == ["Mute Chatt"]
              && spellings()["mutePhrase:mynormalmicrophone"] == ["Stop hearing me"],
              "Moving a non-default Chat alias preserves the mic primary and re-keys only the matching spellings")

        // OI-187 review 8: “Quiet mic please” was a spelling, never an exact phrase.
        // Exercise the actual matcher before and after both launch passes. These profiles
        // leave the command enabled so a disabled row cannot mask an accidental promotion.
        let optionalWords = "Quiet mic please"
        for similar in [false, true] {
            let expected: [PhraseMatcher.MatchKind] = similar ? [.dictionary] : []
            let prior = PhraseMatcher.matchKind(optionalWords, to: "Mute Chat", similar: similar,
                dictionaries: PhraseDictionaries(["mutechat": [optionalWords]]))
            check(prior == expected.first, "Pre-split matching obeys the alternate-spellings choice")
            for mode in ["empty", "missing", "nonempty", "otherAlias", "script"] {
                var entries: [String: [String]] = ["mutePhrase": [optionalWords]]
                let extras = mode == "missing" ? [] : (mode == "otherAlias" ? ["Mute mic", "Hush me"] : ["Mute mic"])
                if mode == "empty" || mode == "otherAlias" { entries["mutePhrase:mutemic"] = [] }
                if mode == "nonempty" { entries["mutePhrase:mutemic"] = ["Personal pronunciation"] }
                let literals = mode == "script" ? [optionalWords] : []
                let canSplit = mode == "nonempty" || mode == "otherAlias"
                savedDefaults.setPersistentDomain([
                    "similarPhrases": similar, "mutePhraseDefaults20261118": true, "mutePhrase": "Mute Chat",
                    aliasKey: ["mutePhrase": extras], dictKey: entries
                ], forName: suite)
                for launch in 1...2 {
                    let refused = PhraseList.seedDefaults(in: savedDefaults, customPhrases: literals)
                    check(refused == (canSplit || launch == 2 ? [] : ["muteChatPhrase"]),
                          "Only a representable pair can move, with one report for an unresolved pair")
                    check(savedDefaults.bool(forKey: "similarPhrases") == similar
                          && audioMatches(optionalWords, similar: similar, slot: .mutePhrase) == expected
                          && audioMatches(optionalWords, similar: similar, slot: .muteChatPhrase).isEmpty,
                          "The spelling never becomes an exact trigger, changes channel or disappears")
                    check(audioMatches("Mute Chat", similar: false, slot: canSplit ? .muteChatPhrase : .mutePhrase) == [.exact]
                          && audioMatches("Mute Chat", similar: false, slot: canSplit ? .mutePhrase : .muteChatPhrase).isEmpty,
                          "Mute Chat retains exactly one owner")
                    if !extras.isEmpty {
                        check(audioMatches("Mute mic", similar: false, slot: .mutePhrase) == [.exact],
                              "The explicit mic alias still matches exactly once with alternatives disabled")
                    }
                    if mode == "empty" || mode == "otherAlias" {
                        check(spellings()["mutePhrase"] == [], "Never overwrite a deliberately empty mic dictionary")
                    }
                    if mode == "nonempty" {
                        check(spellings()["mutePhrase"] == ["Personal pronunciation", optionalWords],
                              "Append once to an existing nonempty dictionary and retain its original order")
                    }
                    if mode == "otherAlias" {
                        check(spellings()["mutePhrase:hushme"] == [optionalWords]
                              && audioMatches("Hush me", similar: false, slot: .mutePhrase) == [.exact],
                              "A second exact mic alias can host the spelling while the first list remains empty")
                    }
                }
            }
        }
        // Replay a pre-completion cut with the mic enabled and alternatives disabled.
        // The same source spelling must survive if a custom claim appears before recovery.
        for literals in [[String](), ["Mute extra"]] {
            savedDefaults.setPersistentDomain(cuts.last!, forName: suite)
            savedDefaults.set([String](), forKey: CommandAvailability.preferenceKey)
            savedDefaults.set(false, forKey: "similarPhrases")
            let refused = PhraseList.seedDefaults(in: savedDefaults, customPhrases: literals)
            check(refused == (literals.isEmpty ? [] : ["muteChatPhrase"])
                  && audioMatches("Mute extra", similar: false, slot: .mutePhrase).isEmpty
                  && audioMatches("Mute extra", similar: true, slot: .mutePhrase) == [.dictionary],
                  "Recovery rechecks custom ownership and never promotes a saved alternate spelling")
        }
        print("Checked \(cuts.count) interrupted Chat migration write boundaries")

        // Slash entry: trimmed pieces, empty pieces ignored, applied only at submit or focus loss.
        check(PhraseList.pieces("Open app / Switch app") == ["Open app", "Switch app"], "Typed example becomes two phrases")
        check(PhraseList.pieces(" / Zoom in //  Bigger /") == ["Zoom in", "Bigger"], "Spaces and empty pieces are ignored")
        check(PhraseList.commit("Hello Chat", others: []) == nil, "Ordinary editing is never rewritten")
        check(PhraseList.commit("Open app / Switch app", others: [])! == ("Open app", ["Switch app"]), "First piece stays in the row")
        check(PhraseList.commit("Hello chat / Hey Lantern / hello-chat / Bye Chat", others: ["hey lantern", "Bye Chat"])! == ("Hello chat", []),
              "Pieces already listed, or repeated, aren't added twice")
        check(PhraseList.commit("/ Switch app", others: [])! == ("Switch app", []) && PhraseList.commit("/", others: [])! == ("", []),
              "A leading or lone slash leaves no empty phrase")
        check(PhraseList.commit("Zoom in / !!! / Bigger", others: [])! == ("Zoom in", ["Bigger"]), "A piece without letters or numbers is ignored")

        // Rows: pieces land directly below the row they were typed in; existing rows keep their place and identity.
        let launch = PhraseRow("Launch app"), sized = PhraseRow("Bigger / Larger"), huge = PhraseRow("Huge")
        let fromMain = PhraseList.commit(main: "Open app / Switch app", rows: [launch], at: nil)
        check(fromMain.main == "Open app" && fromMain.rows.map(\.text) == ["Switch app", "Launch app"] && fromMain.rows[1].id == launch.id,
              "Main row: first piece stays, the rest go directly below it")
        let fromRow = PhraseList.commit(main: "Zoom in", rows: [sized, huge], at: 0)
        check(fromRow.main == "Zoom in" && fromRow.rows.map(\.text) == ["Bigger", "Larger", "Huge"] && fromRow.rows[0].id == sized.id
              && fromRow.rows[2].id == huge.id, "Extra row: first piece stays in that row, the rest follow it")
        let plain = PhraseList.commit(main: "Zoom in", rows: [huge], at: 0)
        check(plain.main == "Zoom in" && plain.rows == [huge], "Without a slash nothing changes")
        let repeated = PhraseList.commit(main: "Zoom in", rows: [PhraseRow("zoom in / Huge"), huge], at: 0)
        check(repeated.rows.map(\.text) == ["zoom in", "Huge"], "A typed repeat stays visible for its note; a listed piece isn't added again")
        let blank = PhraseRow(" "), symbols = PhraseRow("!!!"), slashOnly = PhraseRow(" / ")
        check(PhraseList.commit(main: "Zoom in", rows: [blank, huge], at: 0).rows == [huge]
              && PhraseList.commit(main: "Zoom in", rows: [symbols], at: 0).rows.isEmpty
              && PhraseList.commit(main: "Zoom in", rows: [slashOnly], at: 0).rows.isEmpty, "An extra row left without a phrase is removed")
        check(PhraseList.commit(main: "", rows: [huge], at: nil) == ("", [huge]) && PhraseList.commit(main: " / ", rows: [], at: nil) == ("", []),
              "The main row is never removed")

        // One store: blank rows aren't saved, another build's keys are kept, unknown sections are ignored.
        let saved: [String: [String]] = ["wakePhrase": ["Hey Lantern"], "futurePhrase": ["Keep me"]]
        check(PhraseList.decode(saved) == [.wakePhrase: ["Hey Lantern"]] && PhraseList.decode(nil).isEmpty
              && PhraseList.decode(["wakePhrase": 3]).isEmpty, "Saved rows load by section")
        let encoded = PhraseList.encode([.wakePhrase: ["Hey Lantern", " ", ""], .zoomInPhrase: [""], .openAppPhrase: ["Launch app"]], preserving: saved)
        check(encoded == ["wakePhrase": ["Hey Lantern"], "openAppPhrase": ["Launch app"], "futurePhrase": ["Keep me"]],
              "Blank rows stay out of the saved list")
        check(PhraseList.decode(encoded) == [.wakePhrase: ["Hey Lantern"], .openAppPhrase: ["Launch app"]], "Round trip")

        // Configuration: main phrases first, then extra rows, in section order.
        func rows(_ extra: [PhraseSlot: [String]] = [:], main: [PhraseSlot: String] = [:]) -> PhraseConfiguration {
            PhraseConfiguration(rows: Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map {
                ($0, [main[$0] ?? $0.defaultText] + (extra[$0] ?? []))
            }))
        }
        let defaults = rows()
        check(PhraseSlot.allCases.allSatisfy { defaults.phrases(for: $0) == [$0.defaultText] } && defaults.issues.isEmpty,
              "Defaults are unchanged and have no issues")
        check(defaults.allPhrases == PhraseSlot.allCases.map(\.defaultText), "Recognizer hints keep the earlier order")
        let extras = rows([.wakePhrase: ["Hey Lantern", ""], .zoomInPhrase: ["Bigger"]])
        check(extras.phrases(for: .wakePhrase) == ["Hello Chat", "Hey Lantern"] && extras.phrases(for: .zoomInPhrase) == ["Zoom in", "Bigger"],
              "Extra rows join their section; blank rows are ignored")
        let endTakesWake = rows([.sleepPhrase: ["hello-chat"]])
        check(endTakesWake.issue(.sleepPhrase, row: 1) == .conflict(.wakePhrase) && endTakesWake.phrases(for: .sleepPhrase) == ["Bye Chat"]
              && endTakesWake.phrases(for: .wakePhrase) == ["Hello Chat"], "A new End row can't take over the wake phrase")
        let wakeTakesEnd = rows([.wakePhrase: ["ByeChat"]])
        check(wakeTakesEnd.issue(.wakePhrase, row: 1) == .conflict(.sleepPhrase) && wakeTakesEnd.phrases(for: .sleepPhrase) == ["Bye Chat"],
              "An extra row never beats another section's main phrase, even earlier in the list")
        let samePrimary = rows(main: [.wakePhrase: "Bye Chat"])
        check(samePrimary.issue(.sleepPhrase, row: 0) == .conflict(.wakePhrase) && samePrimary.phrases(for: .sleepPhrase).isEmpty,
              "Matching main phrases keep the earlier rule: End is off until they differ")
        let extraClash = rows([.mutePhrase: ["Hush"], .unmutePhrase: ["hush"]])
        check(extraClash.issue(.unmutePhrase, row: 1) == .conflict(.mutePhrase) && extraClash.phrases(for: .unmutePhrase) == ["Unmute mic"],
              "Opposite commands never share a phrase")
        let shared = rows([.silencePhrase: [PhraseSlot.silentPhrase.defaultText], .switchAppPhrase: ["Open app"], .wakePhrase: ["Hello chat"]])
        check(shared.issue(.silencePhrase, row: 1) == .duplicate(.silentPhrase) && shared.issue(.switchAppPhrase, row: 1) == .duplicate(.openAppPhrase)
              && shared.issue(.wakePhrase, row: 1) == .duplicate(.wakePhrase), "A repeat for the same action is redundant, not a conflict")
        check(shared.phrases(for: .silencePhrase) == ["Silence Chat"] && shared.phrases(for: .openAppPhrase) == ["Open app"],
              "The first section keeps a shared phrase, and its sound")
        check(PhraseSlot.switchAppPhrase.action == .app && PhraseSlot.openAppPhrase.action == .app
              && PhraseAction.app.slots == [.switchAppPhrase, .openAppPhrase] && PhraseAction.silenceSpeakers.slots == [.silentPhrase, .silencePhrase],
              "Switch app and Open app are one action, as Silent and Silence are")

        // Routing: listed phrases share a detector and its occurrence count.
        let hello = PhrasePattern(slot: .wakePhrase, text: "Hello Chat", similar: true, dictionaries: .init())
        let lantern = PhrasePattern(slot: .wakePhrase, text: "Hey Lantern", similar: true, dictionaries: .init())
        check(!lantern.similar && hello.similar, "Only the default phrase uses alternate spellings")
        func wakes(_ text: String) -> Bool {
            var wake = StandaloneWake()
            wake.audio(level: 0.2, seconds: 0.1); wake.update(text, at: 1)
            return wake.poll(at: 1, phrase: hello.text, similar: true, patterns: [hello, lantern])
        }
        check(wakes("Hey Lantern") && wakes("Hello chat") && wakes("I said hey lantern") && !wakes("Hey lanterns"),
              "An extra wake phrase matches literally but keeps its exact configured words")
        var once = StandaloneWake()
        once.audio(level: 0.2, seconds: 0.1); once.update("Hey Lantern", at: 1)
        check(once.poll(at: 1, phrase: hello.text, similar: true, patterns: [hello, lantern]), "Extra wake acts")
        once.update("Hello chat", at: 2)
        check(!once.poll(at: 2, phrase: hello.text, similar: true, patterns: [hello, lantern]), "A revision to another wake phrase doesn't wake twice")

        let bye = PhrasePattern(slot: .sleepPhrase, text: "Bye Chat", similar: true, dictionaries: .init())
        let goodnight = PhrasePattern(slot: .sleepPhrase, text: "Goodnight Chat", similar: true, dictionaries: .init())
        func ends(_ text: String) -> Bool {
            var end = StandaloneWake()
            end.audio(level: 0.2, seconds: 0.1); end.update(text, at: 1)
            return end.poll(at: 1, phrase: bye.text, similar: true, rejectNegated: true, ending: true, patterns: [bye, goodnight])
        }
        check(goodnight.ending && ends("Goodnight chat") && ends("Don't goodnight chat") && ends("The goodnight chat phrase"),
              "A complete extra End phrase follows the same literal rule wherever heard")
        var consumed = StandaloneWake()
        consumed.audio(level: 0.2, seconds: 0.1); consumed.update("Hello chat. Goodnight chat.", at: 1)
        consumed.cancelPending(patterns: [hello, lantern], endPatterns: [bye, goodnight])
        check(!consumed.poll(at: 1, phrase: hello.text, similar: true, patterns: [hello, lantern]), "An extra End phrase consumes earlier wakes")

        // Audio actions: the matched pattern's index picks its section's sound.
        let silent = PhrasePattern(slot: .silentPhrase, text: "Silent Chat", similar: true, dictionaries: .init())
        let silence = PhrasePattern(slot: .silencePhrase, text: "Silence Chat", similar: true, dictionaries: .init())
        let hush = PhrasePattern(slot: .silencePhrase, text: "Hush Chat", similar: true, dictionaries: .init())
        var speakers = StandaloneWake()
        speakers.audio(level: 0.2, seconds: 0.1); speakers.update("Hush chat", at: 1)
        check(speakers.poll(at: 1, phrase: silent.text, similar: true, rejectNegated: true, patterns: [silent, silence, hush])
              && speakers.acceptedPatternIndex == 2, "An extra audio phrase identifies its own section")
        speakers.update("Silent chat", at: 2)
        check(!speakers.poll(at: 2, phrase: silent.text, similar: true, rejectNegated: true, patterns: [silent, silence, hush]),
              "One spoken occurrence toggles once across the action's phrases")

        // Startup capture anchors on any listed wake phrase, and repeats of either aren't the opening.
        var opening = StartupSpeechBuffer(id: UUID(), text: "Hey Lantern, what time is it?", wakeRange: 0..<2, patterns: [hello, lantern])
        check(opening.alignment == .wake && opening.text == "what time is it?" && opening.hasOpeningWords, "Extra wake anchors the opening")
        opening.observe("Hey Lantern. Hello chat.")
        check(!opening.hasOpeningWords, "Repeating mixed wake phrases is still only a wake")
        var mainOnly = StartupSpeechBuffer(id: UUID(), text: "Hello chat. Hey Lantern.", wakeRange: 0..<2, pattern: hello)
        check(mainOnly.hasOpeningWords, "Without the extra phrase, its words would count as the opening")
        mainOnly.observe("Hello chat.")
        check(!mainOnly.hasOpeningWords, "Main phrase behavior is unchanged")

        print("Passed \(checks) phrase list checks")
    }
}
