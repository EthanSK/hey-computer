// Read only what H Chat's command owners already know. No app scans, device probes, script
// validation, action handlers or second file reader are part of commands.list. — GPT-6.2 Astra
import Foundation

@MainActor extension GateModel {
    func commandInventory(settingsRevision: String) -> CommandInventory {
        let observedAt = Date().timeIntervalSince1970
        let info = Bundle.main.infoDictionary
        let running = CommandInventory.Build(version: info?["CFBundleShortVersionString"] as? String ?? "?",
                                              build: info?["CFBundleVersion"] as? String ?? "?")
        let installed = InstalledBuildRecord.launchIdentity.flatMap { launch in
            InstalledBuildRecord.current().map { $0.sameInstallation(as: launch) }
        } == true
        var rows: [CommandInventory.Row] = []
        for group in HomeCommand.all {
            if group == .speakerOutput { rows.append(inventorySpeakers()) }
            for slot in group.slots { rows.append(inventorySlot(slot, group: group)) }
        }
        // The two old window presets retain editable data but have no built-in owner.
        for slot in PhraseSlot.allCases where HomeCommand.containing(slot) == nil {
            rows.append(inventorySlot(slot, group: nil))
        }
        rows += inventoryCustom()
        rows += inventoryNotifications()
        // “Mod Mic Spotify on” uses the extension detector. Publish only its
        // currently admitted phrases, never a second list of rooms or aliases.
        if !lightActions.isEmpty {
            let key = MicLightAction.key
            let rejection = commandRejectionWords.entry(for: key)
            var row = CommandInventory.Row(kind: .independent, id: key, title: LightsActionApp.name)
            row.sentenceTimingKey = key
            row.sentenceTiming = commandTiming.mode(for: key).rawValue
            row.sentenceTimingEffective = commandTiming.effectiveMode(for: key, enabled: commandTimingEnabled).rawValue
            row.sentenceTimingEnabled = commandTiming.usesTiming(key, enabled: commandTimingEnabled)
            row.rejectionWordsKey = key
            row.rejectionWords = .init(before: rejection.before, after: rejection.after)
            row.phrases = lightActions.map {
                .init(role: "primary", text: $0.words, spellingSource: $0.stockSpellings.isEmpty ? nil : "default",
                      configuredSpellings: $0.stockSpellings, effectiveSpellings: $0.effectiveSpellings)
            }
            rows.append(row)
        }
        for index in rows.indices {
            guard let key = rows[index].rejectionWordsKey else { continue }
            let rule = commandRejectionWords.entry(for: key).sentence
            rows[index].sentenceDetection = .init(mode: rule.mode.rawValue, before: rule.before, after: rule.after)
        }
        return CommandInventory(rows: rows, customLoadStatus: customLoadStatus, generation: customGeneration,
            similarPhrases: similarPhrases, running: running, installed: installed ? running : nil,
            observedAt: observedAt, settingsRevision: settingsRevision)
    }

    private func inventorySlot(_ slot: PhraseSlot, group: HomeCommand?) -> CommandInventory.Row {
        let active = patterns(for: slot)
        let enabled = group != nil && commandAvailability.isEnabled(slot)
        var row = CommandInventory.Row(kind: group == nil ? .legacy : .builtin, id: slot.rawValue,
            title: slot.settingsTitle, groupID: group?.id, configuredEnabled: enabled,
            operationRefs: slot.inventoryOperations, grammar: slot.inventoryGrammar(self))
        if let group {
            row.sentenceTiming = commandTiming.mode(for: group.id).rawValue
            row.sentenceTimingEffective = commandTiming.effectiveMode(for: group.id, enabled: commandTimingEnabled).rawValue
            row.sentenceTimingKey = group.id
            let rejection = commandRejectionWords.entry(for: group.id)
            row.rejectionWords = .init(before: rejection.before, after: rejection.after); row.rejectionWordsKey = group.id
            row.sentenceTimingEnabled = commandTiming.usesTiming(group.id, enabled: commandTimingEnabled)
            if slot != .sendAgentFlowPhrase {
                row.repeats = .init(enabled: CommandRepetition.enabled(group.id), maximum: CommandRepetition.maximum,
                                    requiresTimes: slot.repeatCountRequiresTimes)
            }
            if CommandPlurals.applies(to: group) { row.pluralsEnabled = commandPlurals.isEnabled(group) }
        } else {
            row.recognition = slot.isRetiredWindowPreset ? "retired" : "unsupported"
            row.actionAvailability = "unsupported"
        }
        for (index, text) in (phraseConfiguration.rows[slot] ?? []).enumerated() {
            let saved = phraseDictionaries[slot.spellingKey(for: text)]
            var form = CommandInventory.Form(role: index == 0 ? "primary" : "alias", text: text,
                spellingSource: saved == nil ? "default" : "saved", configuredSpellings: saved ?? slot.stockSpellings(for: text, in: phraseConfiguration))
            switch phraseConfiguration.issue(slot, row: index) {
            case .duplicate(let other): form.issue = "duplicate"; form.ownerSlot = other.rawValue
            case .conflict(let other): form.issue = "conflict"; form.ownerSlot = other.rawValue
            case nil:
                if PhraseList.key(text).isEmpty { form.issue = "empty" }
                else if !enabled { form.issue = group == nil ? row.recognition : "disabled" }
                else if let pattern = active.first(where: { $0.text == text }) {
                    // Take only alternatives accepted by the compiled owner. A generated plural
                    // cannot also be a configured spelling of this trigger (GateCore.addPlurals).
                    let configured = Set(form.configuredSpellings.map(PhraseList.key))
                    let generatedKeys = Set(([text] + form.configuredSpellings).flatMap(PluralForms.variants(of:)).map(PhraseList.key))
                    let alternatives = PhraseMatcher.knownSpellings(for: pattern.text, similar: pattern.similar,
                        ending: pattern.ending, dictionaries: pattern.dictionaries).dropFirst()
                    for spelling in alternatives {
                        let key = PhraseList.key(spelling)
                        if generatedKeys.contains(key), !configured.contains(key), pattern.similar, commandPlurals.isEnabled(slot) {
                            form.derivedPlurals.append(spelling)
                        } else { form.effectiveSpellings.append(spelling) }
                    }
                } else { form.issue = "shadowed" }
            }
            if slot == .switchInputPhrase { form.connectors = SwitchInputNamedMicrophones.connectors }
            row.phrases.append(form)
        }
        if group != nil {
            if !enabled { row.recognition = "disabled" }
            else if !row.phrases.contains(where: { $0.issue == nil }) {
                row.recognition = row.phrases.first?.issue ?? "unconfigured"
            }
        }
        if slot == .sleepPhrase, row.active,
           FinalizedEndSpelling.isConfigured(alternativesEnabled: similarPhrases, endPatterns: active),
           !isFinalEndReserved(FinalizedEndSpelling.spelling) {
            row.conditionalSpellings = [.init(text: FinalizedEndSpelling.spelling,
                requires: "wholeFinalUtteranceInIdentifiedEligibleActiveCallWithoutOtherOwner")]
        }
        if slot == .unsilencePhrase, commandTiming.protectsSpeak(enabled: commandTimingEnabled) {
            let protected = row.phrases.filter { $0.issue == nil }
                .flatMap { [$0.text] + $0.effectiveSpellings + $0.derivedPlurals }
                .filter { PhrasePattern.isSpeak(PhraseMatcher.words($0)[...]) }
            if !protected.isEmpty { row.beforeAndAfterPhrases = protected }
        }
        if slot == .switchInputPhrase { row.targets = inventoryInputs() }
        if slot == .switchAppPhrase || slot == .openAppPhrase {
            // Dynamic installed/running app lookup remains at the real action. Explicitly empty
            // overrides are choices, so include the row even when no spelling survives.
            let ids = Set(AppNameSpellings.defaults.keys).union(appNameSpellings.overrides.keys)
                .union(AppNameSpellings.defaultExclusions.keys).union(appNameSpellings.exclusionOverrides.keys).sorted()
            row.targets = ids.enumerated().map { index, id in
                let override = appNameSpellings.overrides[id]
                let effective = appNameSpellings.spellings(for: id).filter { appNameSpellings.permitsSpokenName($0, for: id) }
                return .init(id: "app-\(index)", names: override ?? AppNameSpellings.defaults[id] ?? [],
                             effectiveNames: row.active ? effective : [], excludedNames: appNameSpellings.excludedNames(for: id),
                             exclusionSource: appNameSpellings.exclusionOverrides[id] == nil ? "default" : "saved",
                             binding: override == nil ? "default" : "saved",
                             recognition: row.active ? (effective.isEmpty ? "noAlias" : "active") : row.recognition)
            }
        }
        return row
    }

    private func inventoryCustom() -> [CommandInventory.Row] {
        var occurrences: [String: Int] = [:]
        return (customCommands ?? []).map { command in
            let control = command.soundIdentity.control
            let index = occurrences[control, default: 0]
            occurrences[control] = index + 1
            // The existing per-name control can repeat. A length prefix makes the ordinal
            // unambiguous even for names containing punctuation or other ordinals.
            var row = CommandInventory.Row(kind: .custom, id: "\(control.utf8.count):\(control):\(index)", title: command.name)
            if let key = customTimingKey(command) {
                row.sentenceTimingKey = key
                let rejection = commandRejectionWords.entry(for: key)
                row.rejectionWords = .init(before: rejection.before, after: rejection.after); row.rejectionWordsKey = key
                row.sentenceTiming = commandTiming.mode(for: key).rawValue
                row.sentenceTimingEffective = commandTiming.effectiveMode(for: key, enabled: commandTimingEnabled).rawValue
                row.sentenceTimingEnabled = commandTiming.usesTiming(key, enabled: commandTimingEnabled)
            }
            row.phrases = command.phrases.enumerated().map { position, phrase in
                .init(role: position == 0 ? "primary" : "alias", text: phrase,
                      issue: reservesCustomPhrase(phrase) ? "shadowed" : nil)
            }
            if row.phrases.allSatisfy({ $0.issue != nil }) { row.recognition = "shadowed" }
            return row
        }
    }

    private func inventoryNotifications() -> [CommandInventory.Row] {
        typealias Commands = NotificationReplyCore.Commands
        let forms = notificationReplies.commandForms()
        func command(_ key: String, _ title: String, _ stock: [String], _ values: [[String]]) -> CommandInventory.Row {
            let enabled = notificationReplies.settings.enabled && !commandAvailability.disabledIDs.contains(key)
            let state = !enabled || values.isEmpty ? "disabled" : forms.hasConflictingFinishes ? "conflict" : "active"
            let saved = phraseDictionaries[key]
            let form = CommandInventory.Form(role: "primary", text: title, issue: state == "active" ? nil : state,
                spellingSource: saved == nil ? "default" : "saved", configuredSpellings: saved ?? stock,
                effectiveSpellings: state == "active" ? values.dropFirst().map { $0.joined(separator: " ") } : [])
            var row = CommandInventory.Row(kind: .independent, id: key, title: title,
                scope: [Commands.stopSpeakingSpellingKey, Commands.openChatSpellingKey].contains(key) ? "currentNotification" : "nextNotificationReply",
                configuredEnabled: enabled, recognition: state, phrases: [form])
            let rejection = commandRejectionWords.entry(for: key)
            row.rejectionWords = .init(before: rejection.before, after: rejection.after); row.rejectionWordsKey = key
            return row
        }
        return [command(Commands.replySpellingKey, Commands.replyPhrase, Commands.defaultReplySpellings, forms.replyForms),
                command(Commands.endReplySpellingKey, Commands.endReplyPhrase, Commands.defaultEndReplySpellings, forms.endReplyForms),
                command(Commands.cancelReplySpellingKey, Commands.cancelReplyPhrase, Commands.defaultCancelReplySpellings, forms.cancelReplyForms),
                command(Commands.stopSpeakingSpellingKey, Commands.stopSpeakingPhrase, Commands.defaultStopSpeakingSpellings, forms.stopSpeakingForms),
                command(Commands.openChatSpellingKey, Commands.openChatPhrase, Commands.defaultOpenChatSpellings, forms.openChatForms)]
    }

    private func inventorySpeakers() -> CommandInventory.Row {
        let settings = speakerOutputSettings
        let enabled = commandAvailability.isEnabled(.speakerOutput)
        let compiled = InventoryDestinations(inventoryDestinations(speakers: true))
        var row = CommandInventory.Row(kind: .builtin, id: HomeCommand.speakerOutput.id, title: HomeCommand.speakerOutput.title,
            groupID: HomeCommand.speakerOutput.id, configuredEnabled: enabled, operationRefs: ["output.switch"],
            grammar: "destination", repeats: .init(enabled: CommandRepetition.enabled(HomeCommand.speakerOutput.id),
                maximum: CommandRepetition.maximum, requiresTimes: false), pluralsEnabled: commandPlurals.isEnabled(.speakerOutput))
        row.sentenceTiming = commandTiming.mode(for: HomeCommand.speakerOutput.id).rawValue
        row.sentenceTimingEffective = commandTiming.effectiveMode(for: HomeCommand.speakerOutput.id, enabled: commandTimingEnabled).rawValue
        row.sentenceTimingKey = HomeCommand.speakerOutput.id
        let rejection = commandRejectionWords.entry(for: HomeCommand.speakerOutput.id)
        row.rejectionWords = .init(before: rejection.before, after: rejection.after)
        row.rejectionWordsKey = HomeCommand.speakerOutput.id
        row.sentenceTimingEnabled = commandTiming.usesTiming(HomeCommand.speakerOutput.id, enabled: commandTimingEnabled)
        if !enabled { row.recognition = "disabled" }
        else if settings.hasUnresolvedModeProvider { row.recognition = "unsupported" }
        else if speakerOutputConflict != nil { row.recognition = "conflict" }
        else if compiled.prefixes.isEmpty { row.recognition = settings.issue == nil ? "unconfigured" : "invalid" }
        if settings.hasUnresolvedModeProvider { row.actionAvailability = "unsupported" }
        let prefixes = SpeakerOutputSettings.lines(settings.prefixes)
        let known = Set(prefixes.flatMap { prefix in
            [prefix] + (settings.prefixSpellings?[PhraseList.key(prefix)] ?? SpeakerOutputSettings.builtInSpellings(for: prefix))
        }.map(PhraseList.key))
        for prefix in prefixes {
            let saved = settings.prefixSpellings?[PhraseList.key(prefix)]
            let configured = saved ?? SpeakerOutputSettings.builtInSpellings(for: prefix)
            let effective = configured.filter { compiled.prefixes.contains(PhraseList.key($0)) }
            let plurals = ([prefix] + effective).compactMap(PluralForms.plural(of:)).filter {
                compiled.prefixes.contains(PhraseList.key($0)) && !known.contains(PhraseList.key($0))
            }
            row.phrases.append(.init(role: "prefix", text: prefix, issue: row.active ? nil : row.recognition,
                spellingSource: saved == nil ? "default" : "saved", configuredSpellings: configured,
                effectiveSpellings: effective, derivedPlurals: plurals, connectors: SpeakerOutputSettings.connectors(for: prefix)))
        }
        row.targets = settings.destinations.map { entry in
            let output = entry.output.trimmingCharacters(in: .whitespacesAndNewlines)
            return compiled.target(id: entry.id, output: output, label: output, names: SpeakerOutputSettings.lines(entry.names),
                binding: entry.command?.isEnabled == true ? "custom" : "output", state: row.recognition)
        }
        return row
    }

    private func inventoryInputs() -> [CommandInventory.Target] {
        let compiled = InventoryDestinations(inventoryDestinations(speakers: false))
        return switchInputNamedMicrophones.microphones.map { entry in
            let state = !commandAvailability.isEnabled(.switchInputPhrase) ? "disabled" :
                !entry.isComplete ? "incomplete" : switchInputNamedIssue != nil ? "conflict" : "active"
            return compiled.target(id: entry.id, output: entry.id.uuidString, label: entry.deviceName,
                names: entry.spokenNames, binding: entry.uid == nil ? "unconfigured" :
                    entry.followsCommandMicrophone ? "commandMicrophone" : "microphone", state: state)
        }
    }
}

// Factor the actual, already-compiled combinations back into their owner's token spans.
// Output strings used as lookup keys never leave this temporary index. — GPT-6.2 Astra
private struct InventoryDestinations {
    var prefixes = Set<String>()
    var names: [String: Set<String>] = [:]

    init(_ commands: [(pattern: PhrasePattern, output: String)]) {
        for (pattern, output) in commands {
            let words = PhraseMatcher.words(pattern.text)
            guard let parts = pattern.destinationArgument(in: words, start: 0, end: words.count) else { continue }
            prefixes.insert(words.prefix(parts.triggerEnd).joined())
            names[output, default: []].insert(words[parts.argument].joined())
        }
    }

    func target(id: UUID, output: String, label: String, names saved: [String], binding: String, state: String) -> CommandInventory.Target {
        let accepted = names[output] ?? []
        let effective = saved.filter { accepted.contains(PhraseList.key($0)) }
        let configured = Set(saved.map(PhraseList.key))
        let plural = effective.compactMap(PluralForms.namePlural(of:)).filter {
            let key = PhraseList.key($0)
            return accepted.contains(key) && !configured.contains(key)
        }
        return .init(id: id.uuidString.lowercased(), label: label, names: saved, effectiveNames: effective,
                     derivedPlurals: plural, binding: binding, recognition: state == "active" && effective.isEmpty ? "shadowed" : state)
    }
}

private extension PhraseSlot {
    @MainActor func inventoryGrammar(_ model: GateModel) -> String? {
        switch self {
        case .sendAgentFlowPhrase: return "[new chat], default selected Codex chat at recording start"
        case .rewindVideoPhrase:
            let range = RewindDuration.range
            return "[\(range.lowerBound)…\(range.upperBound) seconds], default \(model.rewindVideoSeconds)"
        case .rewindFivePhrase: return "fixed 5 seconds"
        case .rewindTenPhrase: return "fixed 10 seconds"
        case .spotifyVolumePhrase, .outputVolumePhrase, .youtubeVolumePhrase:
            let level = VolumeAdjustment.percentRange, delta = VolumeAdjustment.relativeRange
            let directions = VolumeCommandGrammar.raiseWords.union(VolumeCommandGrammar.lowerWords).sorted().joined(separator: "/")
            return "\(level.lowerBound)…\(level.upperBound)% or \(directions) (+/-/−) \(delta.lowerBound)…+\(delta.upperBound) percentage points, or undo/redo" + (self == .youtubeVolumePhrase ? " with compatible bridge" : "")
        case .setSpeedPhrase: return CodexSpeed.allCases.map(\.rawValue).joined(separator: "/") + " (also ultra fast), or undo/redo"
        case .lightBrightnessPhrase: return "1…100% or plus/minus 1…100 percentage points, or undo/redo"
        case .lightColourPhrase: return HueColour.allCases.map(\.rawValue).joined(separator: "/") + " or plus/minus 1…100% of a turn, or undo/redo"
        case .setZoomPhrase: return "25…500% or undo/redo (Chrome tab)"
        case .leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase: return "running app name BEFORE the phrase (Agentic Mouse)"
        case .switchAppPhrase, .openAppPhrase: return "app name, up to \(AppCommandDetector.maximumNameWords) words"
        case .showChatPhrase: return (model.showChatPinnedOnly ? "pinned " : "") + "chat title, up to \(ShowChatPhrase.maximumTitleWords) words"
        case .switchInputPhrase: return "[microphone name]"
        default: return nil
        }
    }

    // Links identify related operations. Their arguments and exact effects remain in capabilities.
    // Audio phrases now share the direct configured-toggle policy; state is unverified. — GPT-6.1 Sol
    var inventoryOperations: [String] {
        switch self {
        case .agentFlowPhrase: return ["agentFlow.start"]
        case .stopAgentFlowPhrase: return ["agentFlow.stop"]
        case .sendAgentFlowPhrase: return []
        case .wakePhrase: return ["shortcut.start"]
        case .sleepPhrase: return ["shortcut.end"]
        case .mutePhrase: return ["shortcut.muteMicrophone"]
        case .unmutePhrase: return ["shortcut.unmuteMicrophone"]
        case .muteChatPhrase: return ["shortcut.muteChat"]
        case .unmuteChatPhrase: return ["shortcut.unmuteChat"]
        case .silentPhrase, .silencePhrase: return ["shortcut.silenceSpeakers"]
        case .unsilencePhrase: return ["shortcut.unsilenceSpeakers"]
        case .showVoicePhrase: return ["voice.show"]
        case .leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase: return ["desktop.snap"]
        case .switchAppPhrase, .openAppPhrase: return ["desktop.open"]
        case .switchInputPhrase: return ["input.selectConfigured"]
        case .zoomInPhrase, .zoomOutPhrase: return ["desktop.zoom"]
        case .backPhrase, .forwardPhrase: return ["desktop.navigate"]
        case .pauseMusicPhrase, .playMusicPhrase: return ["music.toggle"]
        case .nextTrackPhrase: return ["music.nextTrack"]
        case .pauseVideoPhrase, .playVideoPhrase, .rewindFivePhrase, .rewindTenPhrase, .rewindVideoPhrase: return ["video.control"]
        case .spotifyVolumePhrase: return ["spotify.volume"]
        case .lightBrightnessPhrase, .lightColourPhrase: return ["hue.adjust"]
        case .outputVolumePhrase: return ["output.volume"]
        case .youtubeVolumePhrase: return ["video.volume"]
        default: return []
        }
    }
}
