// Agent Bridge edits the same in-memory settings, phrase rows and validated spellings as H Chat's settings window.
import AppKit
import CryptoKit
import Foundation

extension HAgentControl {
    func addSettings(to operations: inout [String: Operation]) {
        func add(_ name: String, _ kind: String = "read", _ fields: Fields = [:], _ run: @escaping (HControlRequest) async throws -> HControlOutcome) {
            operations[name] = Operation(kind: kind, fields: fields, run: run)
        }
        add("settings.read") { [unowned self] _ in .init(.confirmed, try self.settingsSnapshot()) }
        operations["commands.list"] = Operation(kind: "read", fields: [:], optionalFields: [
            "profile": .oneOf(CommandInventory.Profile.allCases.map(\.rawValue)),
            "view": .oneOf(CommandInventory.View.allCases.map(\.rawValue)), "cursor": .text
        ]) { [unowned self] request in
            guard let profile = CommandInventory.Profile(rawValue: request.arguments["profile"] as? String ?? "local-private"),
                  let view = CommandInventory.View(rawValue: request.arguments["view"] as? String ?? "json"),
                  profile == .local || view == .json else { throw HControlFailure.invalid("Invalid profile or view.") }
            let revision = profile == .local ? try self.settingsSnapshot()["revision"] as? String : nil
            let snapshot = model.commandInventory(settingsRevision: revision ?? "")
            do {
                let result = try snapshot.result(profile: profile, view: view, cursor: request.arguments["cursor"] as? String)
                try request.checkExpiry()
                return .init(.confirmed, result)
            } catch CommandInventory.Failure.invalidPage { throw HControlFailure.invalid("Invalid or stale cursor.") }
            catch CommandInventory.Failure.size { throw HControlFailure.unavailable("The result exceeds the control response limit.") }
        }
        func write(_ name: String, _ fields: Fields, _ change: @escaping @MainActor (HControlRequest) throws -> Void) {
            var arguments = fields
            arguments["revision"] = .text
            add(name, "settings", arguments) { [unowned self] request in
                try self.requireRevision(request)
                try change(request)
                let revision = try self.settingsSnapshot()["revision"]
                return .init(.confirmed, ["revision": revision ?? NSNull()])
            }
        }
        var bools: [String: ReferenceWritableKeyPath<GateModel, Bool>] = [
            "commandPluralsEnabled": \.commandPluralsEnabled,
            "commandTimingEnabled": \.commandTimingEnabled, "wordHintsEnabled": \.wordHintsEnabled,
            "includeOtherPhrases": \.includeOtherPhrases,
            "soundEffects": \.soundEffects, "lowerSpotifyDuringChat": \.lowerSpotifyDuringChat, "saveTranscripts": \.saveTranscripts,
            "darkTheme": \.darkTheme,
            "automaticListening": \.automaticListening, "similarPhrases": \.similarPhrases, "bringHomeForward": \.bringHomeForward,
            "stopSkydiveBeforeVoice": \.stopSkydiveBeforeVoice,
            PauseVideoDuringVoice.preference: \.pauseVideoDuringVoice,
            PauseVideoDuringVoice.repliesPreference: \.pauseVideoDuringCodexReplies,
            PauseVideoDuringVoice.reductionPreference: \.reduceMacAudioDuringVoice,
            "commandLightPulse": \.commandLightPulse,
            "showChatPinnedOnly": \.showChatPinnedOnly, "restoreVideoMusicState": \.restoreVideoMusicState,
            "switchInputUseCommandMicrophone": \.switchInputUseCommandMicrophone
        ]
        write("settings.notificationSpellings", ["control": .oneOf(NotificationReplyControl.allCases.map(\.rawValue)), "text": .text]) { [model] request in
            guard let control = NotificationReplyControl(rawValue: request.string("control")) else { throw HControlFailure.invalid("Unknown notification command.") }
            let entries = try PhraseDictionary.parse(request.string("text"))
            let candidate = NotificationReplyCore.Commands(
                replySpellings: control == .reply ? entries : model.phraseDictionaries[NotificationReplyCore.Commands.replySpellingKey],
                endReplySpellings: control == .end ? entries : model.phraseDictionaries[NotificationReplyCore.Commands.endReplySpellingKey],
                cancelReplySpellings: control == .cancel ? entries : model.phraseDictionaries[NotificationReplyCore.Commands.cancelReplySpellingKey],
                stopSpeakingSpellings: control == .stop ? entries : model.phraseDictionaries[NotificationReplyCore.Commands.stopSpeakingSpellingKey],
                openChatSpellings: control == .openChat ? entries : model.phraseDictionaries[NotificationReplyCore.Commands.openChatSpellingKey])
            guard !candidate.hasConflictingFinishes else { throw HControlFailure.conflict("Notification command spellings overlap.") }
            model.phraseDictionaries[control.spellingKey] = entries
        }
        add("notification.read") { [model] _ in
            var state = model.notificationReplies.presentedControlState
            state["readiness"] = model.notificationReplies.readiness.rawValue
            return .init(.confirmed, state)
        }
        add("notification.dismiss", "action", ["event": .uuid]) { [model] request in
            guard let event = UUID(uuidString: request.string("event")), model.notificationReplies.presentedChatEvent == event else {
                throw HControlFailure.unavailable("That notification is no longer shown.")
            }
            return .init(.confirmed, try model.notificationReplies.dismissPresented(event: event), message: "Notification dismissed.")
        }
        add("notification.openChat", "action", ["event": .text]) { [model] request in
            guard let event = UUID(uuidString: request.string("event")), model.notificationReplies.presentedChatEvent == event else {
                throw HControlFailure.unavailable("That notification is no longer shown.")
            }
            let opened = await model.notificationReplies.openPresentedOrigin(event: event)
            return .init(opened ? .confirmed : .unknown, ["opened": opened, "replySent": false])
        }
        if InputNoiseReductionAvailability.isAvailable { bools["inputNoiseReductionEnabled"] = \.inputNoiseReductionEnabled }
        for (name, key) in bools {
            write("settings." + name, ["value": .bool]) { [model] request in
                if let value = request.arguments["value"] as? Bool, model[keyPath: key] != value { model[keyPath: key] = value }
            }
        }
        write("settings.ultrafastForNewVoiceChats", ["value": .bool]) { [model] request in
            if let value = request.arguments["value"] as? Bool { model.newVoiceDefaults.speed = value ? "ultrafast" : "preserve" }
        }
        write("settings.voiceDefaults", ["model": .text, "speed": .oneOf(["preserve", "standard", "fast", "ultrafast"]), "reasoning": .text]) { [model] request in
            let choice = NewVoiceDefaults(model: request.string("model"), speed: request.string("speed"), reasoning: request.string("reasoning"))
            guard choice.resolved(in: NewVoiceDefaults.catalog()) != nil else {
                throw HControlFailure.invalid("Choose an available Voice model and a reasoning level it supports.")
            }
            model.newVoiceDefaults = choice
        }
        write("settings.voiceStartupActions", ["applyDefaults": .bool, "commandID": .text]) { [model] request in
            let id = request.string("commandID")
            guard id.isEmpty || model.startupChoices.contains(where: { $0.id == id }) else {
                throw HControlFailure.invalid("Choose a saved custom command, or clear the startup command.")
            }
            model.voiceStartupActions = VoiceStartupActions(applyDefaults: request.arguments["applyDefaults"] as? Bool == true,
                                                            commandID: id)
        }
        // A control client can select only the script already approved in the local editor.
        write("settings.listeningRule", ["condition": .oneOf(ListeningRule.Condition.allCases.map(\.rawValue)),
                                         "delaySeconds": .integer(0...600)]) { [model] request in
            var rule = model.listeningRule
            guard let condition = ListeningRule.Condition(rawValue: request.string("condition")) else {
                throw HControlFailure.invalid("Choose a listening condition.")
            }
            rule.condition = condition
            rule.delay = request.integer("delaySeconds")
            guard model.setListeningRule(rule) else {
                throw HControlFailure.invalid("Save an executable script in Listening settings first.")
            }
        }
        write("settings.soundEffectsVolume", ["value": .number(0...1)]) { [model] request in
            if let value = (request.arguments["value"] as? NSNumber)?.doubleValue { model.soundEffectsVolume = value }
        }
        write("settings.spotifyVolumeLimit", ["value": .integer(0...100)]) { [model] request in model.spotifyVolumeLimit = request.integer("value") }
        write("settings.notificationRepliesEnabled", ["value": .bool]) { [model] request in
            if let value = request.arguments["value"] as? Bool { model.notificationReplies.settings.enabled = value }
        }
        write("settings.notificationReplyIdleSeconds", ["value": .integer(10...180)]) { [model] request in model.notificationReplies.settings.idleSeconds = request.integer("value") }
        write("settings.notificationReplySeconds", ["value": .integer(10...180)]) { [model] request in model.notificationReplies.settings.replySeconds = request.integer("value") }
        write("settings." + PauseVideoDuringVoice.quietPreference, ["value": .integer(VideoSpeechDetector.quietRange)]) { [model] request in
            model.videoResumeQuietMilliseconds = request.integer("value")
        }
        write("settings." + AgentFlowRecording.intervalKey, ["value": .integer(AgentFlowRecording.intervalRange)]) { [model] request in
            model.agentFlowRecordingIntervalMilliseconds = request.integer("value")
        }
        write("settings.rewindVideoSeconds", ["value": .integer(VideoCommand.durationRange)]) { [model] request in model.rewindVideoSeconds = request.integer("value") }
        write("settings.nemotronEnglish", ["value": .oneOf(NemotronEnglish.allCases.map(\.rawValue))]) { [model] request in
            guard let english = NemotronEnglish(rawValue: request.string("value")) else { throw HControlFailure.invalid("Unknown English variant.") }
            model.nemotronEnglish = english
        }
        write("settings.speechModel", ["value": .oneOf(SpeechModel.allCases.map(\.rawValue))]) { [model] request in
            guard let selected = SpeechModel(rawValue: request.string("value")) else { throw HControlFailure.invalid("Unknown speech model.") }
            if let reason = model.speechModels.status(selected).unavailableReason { throw HControlFailure.unavailable(reason) }
            // Agents choose among usable models. A download starts only from the user's own request in H Chat.
            guard model.requestSpeechModel(selected) != .needsDownload else {
                throw HControlFailure.unavailable("\(selected.title) isn't downloaded. Download it in Hey Computer Settings first.")
            }
        }
        write("settings.microphone", ["uid": .text]) { [model] request in
            let uid = request.string("uid")
            guard uid.isEmpty || model.inputs.devices.contains(where: { $0.uid == uid }) else { throw HControlFailure.unavailable("Unknown microphone.") }
            model.inputs.selectSingle(uid: uid)
        }
        write("settings.inputMicrophone", ["uid": .text]) { [model] request in
            let uid = request.string("uid")
            model.switchInputMicrophones.refresh()
            guard uid.isEmpty || model.switchInputMicrophones.devices.contains(where: { $0.uid == uid }) else {
                throw HControlFailure.unavailable("Unknown microphone.")
            }
            model.switchInputMicrophones.selectSingle(uid: uid)
            model.switchInputUseCommandMicrophone = false
        }
        write("settings.display", ["id": .text]) { request in
            let id = request.string("id")
            guard id.isEmpty || NSScreen.screens.contains(where: { WindowDisplay.identifier($0) == id }) else { throw HControlFailure.unavailable("Unknown display.") }
            UserDefaults.standard.set(id, forKey: WindowDisplay.preferenceKey)
        }
        // This preference belongs to H Chat and can be set before enabling
        // Sparkle's automatic checks or downloads. — GPT-6.3 Astra
        write("settings.update.automaticRestarts", ["value": .bool]) { [updater] request in
            guard let value = request.arguments["value"] as? Bool else { throw HControlFailure.invalid("Expected a boolean.") }
            updater.automaticRestarts = value
        }
        for name in ["automaticChecks", "automaticDownloads"] {
            write("settings.update." + name, ["value": .bool]) { [updater] request in
                guard updater.configured, let value = request.arguments["value"] as? Bool else { throw HControlFailure.unavailable("Updater settings are unavailable.") }
                if name == "automaticChecks" { updater.automaticChecks = value }
                else {
                    guard updater.automaticChecks else { throw HControlFailure.unavailable("Enable automatic update checks first.") }
                    updater.automaticDownloads = value
                }
            }
        }
        let slots = HControlField.oneOf(PhraseSlot.allCases.map(\.rawValue))
        let repeats = repeatKeys
        write("settings.commandRejectionWords", ["command": .text, "before": .text, "after": .text]) { [model] request in
            let key = request.string("command")
            guard model.commandRejectionKeys.contains(key) else { throw HControlFailure.invalid("Unknown command.") }
            guard model.commandRejectionWords.loadValid else { throw HControlFailure.conflict("Rejection words couldn’t be read. Saved words have been kept.") }
            do {
                let entry = try CommandRejectionWords.Entry(before: CommandRejectionWords.parse(request.string("before")),
                    after: CommandRejectionWords.parse(request.string("after")), sentence: model.commandRejectionWords.entry(for: key).sentence)
                model.setCommandRejectionWords(entry, key: key)
            } catch { throw HControlFailure.invalid(error.localizedDescription) }
        }
        write("settings.commandSentenceDetection", ["command": .text, "before": .text, "after": .text,
              "mode": .oneOf(CommandRejectionWords.SentenceRule.Mode.allCases.map(\.rawValue))]) { [model] request in
            let key = request.string("command")
            guard model.commandRejectionKeys.contains(key),
                  let mode = CommandRejectionWords.SentenceRule.Mode(rawValue: request.string("mode")) else {
                throw HControlFailure.invalid("Unknown command or sentence detection mode.")
            }
            guard model.commandRejectionWords.loadValid else { throw HControlFailure.conflict("Saved rules couldn’t be read.") }
            var entry = model.commandRejectionWords.entry(for: key)
            do {
                entry.sentence = try .init(mode: mode, before: CommandRejectionWords.SentenceRule.parse(request.string("before")),
                    after: CommandRejectionWords.SentenceRule.parse(request.string("after")))
            } catch { throw HControlFailure.invalid(error.localizedDescription) }
            model.setCommandRejectionWords(entry, key: key)
        }
        add("commands.sentenceTrials") { [model] _ in
            .init(.confirmed, ["matches": model.sentenceTrials.recent.map { record -> [String: Any] in
                ["command": record.key, "side": record.match.side.rawValue, "phrase": record.match.word,
                 "at": record.date.timeIntervalSince1970]
            }])
        }
        write("settings.commandTiming", ["command": .text, "mode": .oneOf(CommandTimingSettings.Mode.allCases.map(\.rawValue))]) { [model] request in
            let key = request.string("command")
            guard model.commandTimingKeys.contains(key), let mode = CommandTimingSettings.Mode(rawValue: request.string("mode")) else {
                throw HControlFailure.invalid("Unknown command timing setting.")
            }
            guard model.commandTiming.loadValid else { throw HControlFailure.conflict("Command timing settings couldn’t be read.") }
            model.setCommandTimingMode(mode, key: key)
        }
        write("settings.commandEnabled", ["command": .oneOf(CommandSection.allBuiltIns.map(\.id)), "enabled": .bool]) { [model] request in
            guard let item = CommandSection.allBuiltIns.first(where: { $0.id == request.string("command") }),
                  let enabled = request.arguments["enabled"] as? Bool else { throw HControlFailure.invalid("Choose a command and whether it is enabled.") }
            if let command = HomeCommand.all.first(where: { $0.id == item.id }) {
                model.setCommandEnabled(enabled, command: command)
            } else {
                model.setBuiltIn(item, enabled: enabled)
            }
        }
        write("settings.repeat", ["command": .oneOf(repeats), "enabled": .bool]) { request in
            if let enabled = request.arguments["enabled"] as? Bool { CommandRepetition.setEnabled(enabled, command: request.string("command")) }
        }
        // The same default-on Plurals choice as each command's gear. Start and End Voice Phrase
        // never take plurals, so they are not offered. — Claude Opus 5.5
        write("settings.commandPlurals", ["command": .oneOf(CommandPlurals.eligible.map(\.id)), "enabled": .bool]) { [model] request in
            guard let command = CommandPlurals.eligible.first(where: { $0.id == request.string("command") }),
                  let enabled = request.arguments["enabled"] as? Bool else { throw HControlFailure.invalid("Choose a command and whether plurals are on.") }
            model.setCommandPlurals(enabled, command: command)
        }
        write("settings.inheritCommandPlurals", ["command": .oneOf(CommandPlurals.eligible.map(\.id))]) { [model] request in
            guard let command = CommandPlurals.eligible.first(where: { $0.id == request.string("command") }) else {
                throw HControlFailure.invalid("Choose a command.")
            }
            model.setCommandPlurals(nil, command: command)
        }
        // A complete Switch input device phrase pairing list: each entry's spoken names, one
        // chosen microphone and its ordered fallbacks. The owner, validation and save are the
        // gear's own; nothing is selected. Rules: SwitchInputNamedMicrophones.agentEdit.
        // — Claude Opus 5.5
        write("settings.namedMicrophones", ["microphones": .namedMicrophones]) { [model] request in
            guard let rows = request.arguments["microphones"] as? [[String: Any]] else { throw HControlFailure.invalid("Supply the microphones list.") }
            model.switchInputMicrophones.refresh()
            let proposed: SwitchInputNamedMicrophones
            switch SwitchInputNamedMicrophones.agentEdit(rows: rows, saved: model.switchInputNamedMicrophones,
                                                         devices: model.switchInputMicrophones.devices) {
            case .success(let edited): proposed = edited
            case .failure(.invalid(let message)): throw HControlFailure.invalid(message)
            case .failure(.unavailable(let message)): throw HControlFailure.unavailable(message)
            }
            if let issue = model.switchInputNamedIssue(for: proposed) { throw HControlFailure.conflict(issue) }
            if proposed != model.switchInputNamedMicrophones { model.switchInputNamedMicrophones = proposed }
        }
        let cues = FeedbackSounds.Cue.allCases.map(\.rawValue)
        write("settings.sound", ["control": .oneOf(cues + ["speakerOutput"]), "choice": .oneOf(cues + ["default","off"])]) { request in
            UserDefaults.standard.set(request.string("choice"), forKey: FeedbackSounds.preferenceKey(request.string("control")))
        }
        write("settings.phrase.write", ["slot": slots, "row": .text, "text": .text]) { [model] request in
            let slot = try request.phraseSlot()
            let row = request.string("row")
            let new = request.string("text")
            let adding = row == "new"
            let id = try Self.rowID(row, slot: slot, model: model, allowNew: true)
            let old = try Self.rowText(id, slot: slot, model: model)
            let pieces = PhraseList.pieces(new)
            for piece in pieces {
                if let problem = model.spellingConflict([piece], for: slot, phrase: piece) { throw HControlFailure.conflict(problem) }
            }
            if adding && pieces.isEmpty { throw HControlFailure.invalid("Supply a phrase for the new row.") }
            let selected = adding ? model.addPhraseRow(slot) : id
            model.renamePhrase(slot, id: selected, old: adding ? "" : old, new: new)
            model.commitPhraseRow(slot, id: selected)
        }
        write("settings.phrase.restore", ["slot": slots]) { [model] request in
            let slot = try request.phraseSlot()
            let old = model[keyPath: model.phraseKeyPath(for: slot)]
            model.renamePhrase(slot, id: nil, old: old, new: slot.defaultText)
            model.commitPhraseRow(slot, id: nil)
        }
        write("settings.phrase.remove", ["slot": slots, "row": .text]) { [model] request in
            let slot = try request.phraseSlot()
            guard let id = try Self.rowID(request.string("row"), slot: slot, model: model, allowNew: false) else {
                throw HControlFailure.invalid("Use phrase.write with an empty value to clear the main row.")
            }
            model.removePhraseRow(slot, id: id)
        }
        write("settings.spellings.import", ["slot": slots, "row": .text, "text": .text]) { [model] request in
            let slot = try request.phraseSlot()
            let id = try Self.rowID(request.string("row"), slot: slot, model: model, allowNew: false)
            let phrase = try Self.rowText(id, slot: slot, model: model)
            guard !PhraseList.key(phrase).isEmpty else { throw HControlFailure.invalid("Choose a nonempty phrase.") }
            let entries: [String]
            do { entries = try PhraseDictionary.parse(request.string("text"), for: slot) }
            catch { throw HControlFailure.invalid(error.localizedDescription) }
            if let conflict = model.spellingConflict(entries, for: slot, phrase: phrase) { throw HControlFailure.conflict(conflict) }
            let stock = slot.stockSpellings(for: phrase, in: model.phraseConfiguration)
            model.phraseDictionaries[slot.spellingKey(for: phrase)] = entries.map(PhraseList.key) == stock.map(PhraseList.key) ? nil : entries
        }
        write("settings.spellings.restore", ["slot": slots, "row": .text]) { [model] request in
            let slot = try request.phraseSlot()
            let id = try Self.rowID(request.string("row"), slot: slot, model: model, allowNew: false)
            let phrase = try Self.rowText(id, slot: slot, model: model)
            model.phraseDictionaries[slot.spellingKey(for: phrase)] = nil
        }
        add("settings.appSpellings", "settings", ["revision": .text, "bundleId": .text, "text": .text]) { [unowned self] request in
            let apps = await self.model.appSpellingChoices()
            try self.requireRevision(request)
            let id = request.string("bundleId")
            guard apps.contains(where: { $0.id == id }) else { throw HControlFailure.unavailable("Choose an installed app.") }
            let entries: [String]
            do { entries = try AppNameSpellings.parse(request.string("text")) }
            catch { throw HControlFailure.invalid(error.localizedDescription) }
            let collisions = self.model.appNameSpellings.conflicts(entries, for: id, among: apps)
            guard collisions.isEmpty else { throw HControlFailure.conflict("Already used by " + collisions.joined(separator: ", ") + ".") }
            self.model.appNameSpellings.overrides[id] = entries
            return .init(.confirmed, ["revision": try self.settingsSnapshot()["revision"] ?? NSNull()])
        }
        write("settings.appSpellings.restore", ["bundleId": .text]) { [model] request in
            let id = request.string("bundleId")
            guard !id.isEmpty, model.appNameSpellings.overrides[id] != nil || AppNameSpellings.defaults[id] != nil else {
                throw HControlFailure.unavailable("No app spelling override or built-in list for this ID.")
            }
            model.appNameSpellings.overrides[id] = nil
        }
        add("settings.appNameExclusions", "settings", ["revision": .text, "bundleId": .text, "text": .text]) { [unowned self] request in
            let apps = await self.model.appSpellingChoices()
            try self.requireRevision(request)
            let id = request.string("bundleId")
            guard apps.contains(where: { $0.id == id }) else { throw HControlFailure.unavailable("Choose an installed app.") }
            let entries: [String]
            do { entries = try AppNameSpellings.parse(request.string("text")) }
            catch { throw HControlFailure.invalid(error.localizedDescription) }
            self.model.appNameSpellings.exclusionOverrides[id] = entries
            return .init(.confirmed, ["revision": try self.settingsSnapshot()["revision"] ?? NSNull()])
        }
        write("settings.appNameExclusions.restore", ["bundleId": .text]) { [model] request in
            let id = request.string("bundleId")
            guard !id.isEmpty, model.appNameSpellings.exclusionOverrides[id] != nil || AppNameSpellings.defaultExclusions[id] != nil else {
                throw HControlFailure.unavailable("No excluded names")
            }
            model.appNameSpellings.exclusionOverrides[id] = nil
        }
        write("settings.speakerPrefixes.restore", [:]) { [model] _ in
            var settings = model.speakerOutputSettings
            settings.prefixes = SpeakerOutputSettings.defaultPrefixes
            try Self.saveSpeakerSettings(settings, model: model)
        }
        write("settings.speakerPrefixSpellings.restore", ["prefix": .text]) { [model] request in
            var settings = model.speakerOutputSettings
            let key = PhraseList.key(request.string("prefix"))
            guard SpeakerOutputSettings.lines(settings.prefixes).contains(where: { PhraseList.key($0) == key }) else {
                throw HControlFailure.conflict("The speaker prefix changed.")
            }
            settings.prefixSpellings?[key] = nil
            try Self.saveSpeakerSettings(settings, model: model)
        }
        write("settings.speakerDestinations", ["settings": .speakerSettings]) { [model] request in
            guard let object = request.arguments["settings"] else { throw HControlFailure.invalid("Supply the speaker settings.") }
            let settings: SpeakerOutputSettings
            do { settings = try JSONDecoder().decode(SpeakerOutputSettings.self, from: JSONSerialization.data(withJSONObject: object)) }
            catch { throw HControlFailure.invalid("Invalid speaker settings.") }
            try Self.saveSpeakerSettings(settings, model: model)
        }
    }

    private static func saveSpeakerSettings(_ settings: SpeakerOutputSettings, model: GateModel) throws {
        guard Set(settings.destinations.map(\.id)).count == settings.destinations.count, model.saveSpeakerOutputSettings(settings) else {
            throw HControlFailure.conflict("The speaker names or spellings conflict.")
        }
    }

    private var repeatKeys: [String] {
        HomeCommand.all.map(\.id).filter { $0 != PhraseSlot.sendAgentFlowPhrase.rawValue }.sorted()
    }

    private func settingsSnapshot() throws -> [String: Any] {
        let phrases = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map { slot in
            let main = model[keyPath: model.phraseKeyPath(for: slot)]
            @MainActor func row(_ id: String, _ text: String) -> [String: Any] {
                let key = slot.spellingKey(for: text)
                return ["id": id, "text": text, "spellings": model.phraseDictionaries[key] ?? slot.stockSpellings(for: text, in: model.phraseConfiguration)]
            }
            let rows = [row("main", main)] + (model.phraseAliases[slot] ?? []).map { row($0.id.uuidString, $0.text) }
            return (slot.rawValue, rows)
        })
        let speaker = model.speakerOutputSettings
        let speakerSpellings = Dictionary(uniqueKeysWithValues: Set(SpeakerOutputSettings.lines(speaker.prefixes).map(PhraseList.key)).map { key in
            (key, speaker.prefixSpellings?[key] ?? SpeakerOutputSettings.builtInSpellings(for: key))
        })
        let soundKeys = FeedbackSounds.Cue.allCases.map(\.rawValue) + ["speakerOutput"]
        let settings: [String: Any] = ["soundEffects": model.soundEffects, "soundEffectsVolume": model.soundEffectsVolume,
            "lowerSpotifyDuringChat": model.lowerSpotifyDuringChat, "spotifyVolumeLimit": model.spotifyVolumeLimit,
            "saveTranscripts": model.saveTranscripts, "automaticListening": model.automaticListening, "similarPhrases": model.similarPhrases,
            "darkTheme": model.darkTheme,
            "bringHomeForward": model.bringHomeForward, "showChatPinnedOnly": model.showChatPinnedOnly,
            "commandLightPulse": model.commandLightPulse,
            "stopSkydiveBeforeVoice": model.stopSkydiveBeforeVoice, "skydiveStopConfigured": model.skydiveStopConfigured,
            PauseVideoDuringVoice.preference: model.pauseVideoDuringVoice,
            PauseVideoDuringVoice.repliesPreference: model.pauseVideoDuringCodexReplies,
            PauseVideoDuringVoice.quietPreference: model.videoResumeQuietMilliseconds,
            PauseVideoDuringVoice.reductionPreference: model.reduceMacAudioDuringVoice,
            "restoreVideoMusicState": model.restoreVideoMusicState,
            "switchInputUseCommandMicrophone": model.switchInputUseCommandMicrophone,
            "switchInputMicrophone": model.switchInputMicrophones.selectedUID,
            "switchInputPriority": model.switchInputMicrophones.priority.saved,
            // Entry ID (for settings.namedMicrophones and input.selectConfigured), names, chosen
            // UID ("" = command microphone; absent = not chosen yet), last known device name and
            // ordered fallbacks with their last known names. — Claude Opus 5.5
            "switchInputNamedMicrophones": model.switchInputNamedMicrophones.microphones.map { entry -> [String: Any] in
                var item: [String: Any] = ["id": entry.id.uuidString.lowercased(), "names": entry.spokenNames, "deviceName": entry.deviceName,
                                           "complete": entry.isComplete,
                                           "fallbacks": entry.fallbacks.map { ["uid": $0.uid, "name": $0.name] }]
                if let uid = entry.uid { item["uid"] = uid }
                return item
            },
            "switchInputNamedIssue": model.switchInputNamedIssue as Any? ?? NSNull(),
            "commands": Dictionary(uniqueKeysWithValues: CommandSection.allBuiltIns.map {
                ($0.id, !model.commandAvailability.disabledIDs.contains($0.id))
            }),
            "removedBuiltInCommands": model.commandAvailability.removedIDs.sorted(),
            "commandPluralsEnabled": model.commandPluralsEnabled,
            "pluralOverrides": Dictionary<String, Bool>(uniqueKeysWithValues: CommandPlurals.eligible.compactMap { command in
                model.commandPlurals.choice(for: command).map { (command.id, $0) }
            }),
            "commandTimingEnabled": model.commandTimingEnabled,
            "commandTimingModes": Dictionary(uniqueKeysWithValues: model.commandTimingKeys.map { ($0, model.commandTiming.mode(for: $0).rawValue) }),
            "commandTimingEffectiveModes": Dictionary(uniqueKeysWithValues: model.commandTimingKeys.map {
                ($0, model.commandTiming.effectiveMode(for: $0, enabled: model.commandTimingEnabled).rawValue)
            }),
            "commandSentenceRulesValid": model.commandRejectionWords.loadValid,
            "commandSentenceRules": Dictionary(uniqueKeysWithValues: model.commandRejectionKeys.map {
                ($0, model.commandRejectionWords.entry(for: $0).sentence.fields)
            }),
            "commandRejectionWords": Dictionary(uniqueKeysWithValues: model.commandRejectionKeys.map {
                let entry = model.commandRejectionWords.entry(for: $0)
                return ($0, ["before": entry.before, "after": entry.after])
            }),
            "plurals": Dictionary(uniqueKeysWithValues: CommandPlurals.eligible.map { ($0.id, model.commandPlurals.isEnabled($0)) }),
            "notificationRepliesEnabled": model.notificationReplies.settings.enabled,
            "notificationReplyIdleSeconds": model.notificationReplies.settings.idleSeconds,
            "notificationReplySeconds": model.notificationReplies.settings.replySeconds,
            "notificationReplySpellings": model.phraseDictionaries[NotificationReplyCore.Commands.replySpellingKey] ?? NotificationReplyCore.Commands.defaultReplySpellings,
            "notificationEndReplySpellings": model.phraseDictionaries[NotificationReplyCore.Commands.endReplySpellingKey] ?? NotificationReplyCore.Commands.defaultEndReplySpellings,
            "notificationCancelReplySpellings": model.phraseDictionaries[NotificationReplyCore.Commands.cancelReplySpellingKey] ?? NotificationReplyCore.Commands.defaultCancelReplySpellings,
            "notificationOpenChatSpellings": model.phraseDictionaries[NotificationReplyCore.Commands.openChatSpellingKey] ?? NotificationReplyCore.Commands.defaultOpenChatSpellings,
            "notificationStopSpeakingSpellings": model.phraseDictionaries[NotificationReplyCore.Commands.stopSpeakingSpellingKey] ?? NotificationReplyCore.Commands.defaultStopSpeakingSpellings,
            "ultrafastForNewVoiceChats": model.newVoiceDefaults.speed == "ultrafast",
            "voiceDefaults": model.newVoiceDefaults.fields,
            "voiceStartupActions": ["applyDefaults": model.voiceStartupActions.applyDefaults,
                                    "commandID": model.voiceStartupActions.commandID] as [String: Any],
            "voiceStartupChoices": model.startupChoices.map { ["id": $0.id, "name": $0.name] },
            "listeningRule": ["condition": model.listeningRule.condition.rawValue, "delaySeconds": model.listeningRule.delay,
                              "scriptConfigured": !model.listeningRule.path.isEmpty] as [String: Any],
            "reuseLastCreatedVoiceChat": VoiceChatReuseSettings().enabled,
            "reuseVoiceChatOnlyIfPinned": VoiceChatReuseSettings().pinnedOnly,
            "lastHChatCreatedVoiceChat": VoiceChatReuseSettings().rememberedThread?.uuidString.lowercased() ?? "",
            "speechModel": model.speechModel.rawValue, "wordHintsEnabled": model.wordHintsEnabled,
            "nemotronEnglish": model.nemotronEnglish.rawValue, "includeOtherPhrases": model.includeOtherPhrases,
            "wordHintCount": model.wordHintCount,
            "microphone": model.inputs.selectedUID,
            "inputNoiseReductionEnabled": model.inputNoiseReductionEnabled,
            // Include the same owner state in the revision so a newer priority edit cannot be
            // overwritten by a stale agent request. Found by Claude Opus 5.5. Fixed by GPT-6.1 Sol.
            "microphonePriority": model.inputs.priority.saved,
            AgentFlowRecording.intervalKey: model.agentFlowRecordingIntervalMilliseconds,
            "display": UserDefaults.standard.string(forKey: WindowDisplay.preferenceKey) ?? "", "rewindVideoSeconds": model.rewindVideoSeconds,
            "automaticChecks": updater.automaticChecks, "automaticDownloads": updater.automaticDownloads,
            "automaticRestarts": updater.automaticRestarts,
            "phrases": phrases, "appSpellings": model.appNameSpellings.overrides,
            "appNameExclusions": model.appNameSpellings.exclusionOverrides,
            "effectiveAppNameExclusions": model.appNameSpellings.effectiveExclusions,
            "speakerDestinations": try HControlField.json(speaker),
            "effectiveSpeakerPrefixSpellings": speakerSpellings,
            "repeat": Dictionary(uniqueKeysWithValues: repeatKeys.map { ($0, CommandRepetition.enabled($0)) }),
            "sound": Dictionary(uniqueKeysWithValues: soundKeys.map { ($0, UserDefaults.standard.string(forKey: FeedbackSounds.preferenceKey($0)) ?? "default") })]
        let bytes = try JSONSerialization.data(withJSONObject: settings, options: [.sortedKeys, .withoutEscapingSlashes])
        let revision = SHA256.hash(data: bytes).map { String(format: "%02x", $0) }.joined()
        return ["revision": revision, "settings": settings]
    }

    private func requireRevision(_ request: HControlRequest) throws {
        try request.checkExpiry()
        guard request.string("revision") == (try settingsSnapshot()["revision"] as? String) else {
            throw HControlFailure.conflict("Settings changed. Read settings.read before editing again.")
        }
    }
    private static func rowID(_ row: String, slot: PhraseSlot, model: GateModel, allowNew: Bool) throws -> UUID? {
        if row == "main" || (allowNew && row == "new") { return nil }
        guard let id = UUID(uuidString: row), model.phraseAliases[slot]?.contains(where: { $0.id == id }) == true else { throw HControlFailure.conflict("The phrase row changed.") }
        return id
    }
    private static func rowText(_ id: UUID?, slot: PhraseSlot, model: GateModel) throws -> String {
        guard let id else { return model[keyPath: model.phraseKeyPath(for: slot)] }
        guard let row = model.phraseAliases[slot]?.first(where: { $0.id == id }) else { throw HControlFailure.conflict("The phrase row changed.") }
        return row.text
    }
}

private extension HControlRequest {
    func phraseSlot() throws -> PhraseSlot {
        guard let slot = PhraseSlot(rawValue: string("slot")) else { throw HControlFailure.invalid("Unknown phrase slot.") }
        return slot
    }
}
