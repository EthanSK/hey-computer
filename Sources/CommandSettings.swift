/*
 ============================================================================
 **MOVED FROM — MOVE HISTORY**
 2026-11-24: HelloChatApp.swift, MainView's inline Switch speakers row.
 The speaker row is shared by Home and Settings. The shared sheet host, Enabled
 control and Disabled Commands section are new behavior, reusing the existing
 CommandPhrasesView and SpeakerOutputEditor rather than copying their settings.
 Origin: H Chat continuation 01a1f046-3f24-76c2-833d-80f22ec44dab. — GPT-6.1 Sol
 ============================================================================
 */
import SwiftUI

// The sheet belongs to the window, so disabling its row cannot dismiss an unfinished editor. — GPT-6.1 Sol
struct CommandSettingsHost: ViewModifier {
    @ObservedObject var model: GateModel
    let origin: CommandEditorRequest.Origin
    func body(content: Content) -> some View {
        content.settingsSheet(item: Binding(
            get: { model.commandEditor?.origin == origin ? model.commandEditor : nil },
            set: { if $0 == nil { model.closeCommandSettings(from: origin) } }),
            onDismiss: { model.closeCommandSettings(from: origin) }) { request in
                if request.command == .speakerOutput {
                    SpeakerOutputEditor(initial: model.speakerOutputSettings,
                        otherPatterns: model.speakerOutputConflictingPhrases,
                        literalPhrases: (model.customCommands ?? []).flatMap(\.phrases),
                        initialEnabled: model.commandAvailability.isEnabled(.speakerOutput),
                        saveEnabled: { model.setCommandEnabled($0, command: .speakerOutput) },
                        initialPlurals: model.commandPlurals.choice(for: .speakerOutput), pluralsEnabled: model.commandPluralsEnabled,
                        savePlurals: { model.setCommandPlurals($0, command: .speakerOutput) },
                        initialTiming: model.commandTiming.mode(for: HomeCommand.speakerOutput.id),
                        timingEnabled: model.commandTimingEnabled,
                        timingValid: model.commandTiming.loadValid,
                        saveTiming: { model.setCommandTimingMode($0, key: HomeCommand.speakerOutput.id) },
                        initialRejection: model.commandRejectionWords.entry(for: HomeCommand.speakerOutput.id),
                        rejectionLoadValid: model.commandRejectionWords.loadValid,
                        saveRejection: { model.setCommandRejectionWords($0, key: HomeCommand.speakerOutput.id) },
                        preview: model.previewSound, save: model.saveSpeakerOutputSettings)
                } else {
                    CommandPhrasesView(model: model, slots: request.command.slots)
                }
            }
            .onDisappear { model.closeCommandSettings(from: origin) }
    }
}

// Reuses the command gear's existing saved/draft binding. Recognition reads GateModel's
// one settings owner; this view does not keep a second preference. — GPT-6.1 Sol
struct CommandTimingPicker: View {
    @Binding var mode: CommandTimingSettings.Mode
    let appEnabled: Bool
    var isValid = true
    var commandKey = ""
    private var inheritedLabel: String {
        switch CommandTimingSettings.inheritedMode(for: commandKey, enabled: appEnabled) {
        case .both: "Before and after"
        case .timed: "After only"
        case .literal, .inherited: "Off"
        }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Picker(selection: $mode) {
                Text("Use app setting (\(inheritedLabel))").tag(CommandTimingSettings.Mode.inherited)
                Text("After only").tag(CommandTimingSettings.Mode.timed)
                Text("Before and after").tag(CommandTimingSettings.Mode.both)
                Text("Off").tag(CommandTimingSettings.Mode.literal)
            } label: {
                HStack(spacing: 6) {
                    Text(CommandTimingCopy.title)
                    CommandInfoButton(title: CommandTimingCopy.title, detail: CommandTimingCopy.detail)
                }
            }
            .accessibilityIdentifier("commandTimingMode")
            .help(isValid ? CommandTimingCopy.commandHelp : CommandTimingCopy.loadFailure)
            .disabled(!isValid)
            if isValid && mode == .inherited && appEnabled && commandKey == PhraseSlot.unsilencePhrase.rawValue {
                Text("Speak and Speak again also need a pause before them.").font(.caption)
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            if !isValid {
                Text(CommandTimingCopy.loadFailure).font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// The parent decides whether this is an immediate setting or part of its existing
// command draft. There is no second preference store. — GPT-6.1 Sol
struct CommandRejectionWordsEditor: View {
    @Binding private var entry: CommandRejectionWords.Entry
    let isValid: Bool
    let validation: ((Bool) -> Void)?
    @State private var beforeText: String
    @State private var afterText: String
    @State private var sentenceMode: CommandRejectionWords.SentenceRule.Mode
    @State private var sentenceBefore: String
    @State private var sentenceAfter: String
    @State private var lastCommitted: CommandRejectionWords.Entry
    @State private var problem: String?
    @FocusState private var focused: Bool
    init(entry: Binding<CommandRejectionWords.Entry>, isValid: Bool = true, validation: ((Bool) -> Void)? = nil) {
        _entry = entry; self.isValid = isValid; self.validation = validation
        _beforeText = State(initialValue: entry.wrappedValue.before.joined(separator: ", "))
        _afterText = State(initialValue: entry.wrappedValue.after.joined(separator: ", "))
        let rule = entry.wrappedValue.sentence
        _sentenceMode = State(initialValue: rule.mode)
        _sentenceBefore = State(initialValue: rule.before.joined(separator: ", "))
        _sentenceAfter = State(initialValue: rule.after.joined(separator: ", "))
        _lastCommitted = State(initialValue: entry.wrappedValue)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Picker("Sentence detection", selection: $sentenceMode) {
                ForEach(CommandRejectionWords.SentenceRule.Mode.allCases, id: \.self) { mode in
                    Text(mode.rawValue.capitalized).tag(mode)
                }
            }
            .accessibilityIdentifier("commandSentenceMode").disabled(!isValid)
            .help(editorHelp("Choose Trial to show matches or On to skip commands next to these phrases."))
            if sentenceMode != .off {
                Text(sentenceMode == .trial ? "Show matches in the live transcription legend without skipping commands." :
                    "Skip this command when a phrase comes right before or after it without a pause, even during video playback.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                    GridRow {
                        Text("Before")
                        TextField("Before", text: $sentenceBefore, prompt: Text("Phrases separated by commas"))
                            .accessibilityIdentifier("commandSentenceBefore").focused($focused).disabled(!isValid)
                            .help(editorHelp("Match any of these phrases just before the command, without a pause. Separate phrases with commas."))
                            .labelsHidden()
                    }
                    GridRow {
                        Text("After")
                        TextField("After", text: $sentenceAfter, prompt: Text("Phrases separated by commas"))
                            .accessibilityIdentifier("commandSentenceAfter").focused($focused).disabled(!isValid)
                            .help(editorHelp("Wait for a pause or one of these phrases just after the command. Separate phrases with commas."))
                            .labelsHidden()
                    }
                }
                if sentenceMode == .on && !sentenceAfter.isEmpty {
                    Text("After phrases wait for the next words or a pause.").font(.caption).foregroundStyle(.secondary)
                }
            }
            HStack(spacing: 6) {
                Text("Rejection words")
                CommandInfoButton(title: "Rejection words", detail: "Hey Mac skips this command when one of these words comes right before or after it. For example, with “to” in Back’s Before list, “I want to go back” is skipped, but “go back” still works.\n\nWith After words, the command waits for your next word or for you to stop speaking. These words still apply while a video is playing.")
            }
            Text("Skip this command if one of these words comes immediately before or after it.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 6) {
                GridRow {
                    Text("Before")
                    TextField("Before", text: $beforeText, prompt: Text("Words separated by commas"))
                        .accessibilityIdentifier("commandRejectionBefore").help(editorHelp("Skip this command when one of these words comes right before it.")).focused($focused)
                        .disabled(!isValid)
                        .labelsHidden()
                }
                GridRow {
                    Text("After")
                    TextField("After", text: $afterText, prompt: Text("Words separated by commas"))
                        .accessibilityIdentifier("commandRejectionAfter").help(editorHelp("Skip this command when one of these words comes right after the whole command.")).focused($focused)
                        .disabled(!isValid)
                        .labelsHidden()
                }
            }
            if let problem { Text("Not saved. " + problem).font(.caption).foregroundStyle(.red) }
            if !isValid { Text(Self.loadFailure).font(.caption).foregroundStyle(.secondary) }
        }
        .onChange(of: sentenceMode) { value in
            if value == .off {
                sentenceBefore = lastCommitted.sentence.before.joined(separator: ", ")
                sentenceAfter = lastCommitted.sentence.after.joined(separator: ", ")
            }
            commit()
        }
        .onChange(of: sentenceBefore) { _ in commit(write: validation != nil) }
        .onChange(of: sentenceAfter) { _ in commit(write: validation != nil) }
        .onChange(of: beforeText) { _ in commit(write: validation != nil) }
        .onChange(of: afterText) { _ in commit(write: validation != nil) }
        .onSubmit { commit() }
        .onChange(of: focused) { value in if !value { commit() } }
        .onDisappear { commit() }
        .onChange(of: entry) { value in
            guard value != lastCommitted else { return }
            sentenceMode = value.sentence.mode
            sentenceBefore = value.sentence.before.joined(separator: ", ")
            sentenceAfter = value.sentence.after.joined(separator: ", ")
            lastCommitted = value; beforeText = value.before.joined(separator: ", "); afterText = value.after.joined(separator: ", ")
        }
    }
    private static let loadFailure = "Rejection words couldn’t be read. Saved words have been kept."
    private func editorHelp(_ text: String) -> String { isValid ? text : Self.loadFailure }

    private func commit(write: Bool = true) {
        guard isValid else { return }
        do {
            let rule = try CommandRejectionWords.SentenceRule(mode: sentenceMode,
                before: CommandRejectionWords.SentenceRule.parse(sentenceBefore),
                after: CommandRejectionWords.SentenceRule.parse(sentenceAfter))
            let next = try CommandRejectionWords.Entry(before: CommandRejectionWords.parse(beforeText),
                after: CommandRejectionWords.parse(afterText), sentence: rule)
            problem = nil; validation?(true)
            guard write, next != lastCommitted else { return }
            lastCommitted = next; entry = next
        } catch { problem = error.localizedDescription; validation?(false) }
    }
}

// Ethan explicitly allowed an information sign. Reuse CommandInfoButton's existing
// About-title hover help; the explanation lives in its popover, not a new authored tooltip.
// — GPT-6.1 Sol
enum CommandTimingCopy {
    static let title = "Sentence timing"
    static let commandHelp = "Choose when you need to pause around this command."
    private static let startHelp = "Also pause before Go back, Zoom in, Speak, Speak again and commands that open apps, switch apps or size windows."
    static let appHelp = "Wait for a pause after commands. " + startHelp
    static let loadFailure = "Command timing settings couldn’t be read. Saved choices have been kept."
    static var detail: String {
        let gap = CommandEnding.threshold.formatted(.number.precision(.fractionLength(1)))
        let videoGap = CommandEnding.videoBackGap.formatted(.number.precision(.fractionLength(1)))
        return "Usually, pause for \(gap) seconds after the full command. Include any name, number or duration. If you keep talking, Hey Mac skips it.\n\n\(startHelp) This helps ignore phrases like “as we zoom in”. Choose Before and after for any command that runs too easily.\n\nYou can chain complete commands together. During video, most commands need no pause. Before and after still applies, and Go back waits \(videoGap) seconds at the end."
    }
}

struct CommandEnabledToggle: View {
    let command: HomeCommand
    @Binding var isOn: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Toggle("Enabled", isOn: $isOn)
                .toggleStyle(.checkbox)
                .help("Listen for this command’s phrases. Use its group menu on Home to remove it from the list.")
                .accessibilityIdentifier(command.id + "Enabled")
            if !isOn {
                Text("Hey Mac ignores this command. You can turn it back on in More Settings under Disabled Commands.")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

// Ethan's default-on plural choice (4 December 2026), beside Repeat count, with its explanation
// directly below. `example` is a plural recognition actually uses, or nil. Since 5 December
// speaker and microphone names take plurals too (PluralForms.namePlural); app names don't.
// — Claude Opus 5.5
struct CommandPluralsToggle: View {
    let command: HomeCommand
    static let help = "Also listen for plurals, including single words such as “Unmutes”. Each command’s gear can override this setting. App names stay as saved."
    @Binding var choice: Bool?
    let appEnabled: Bool
    let example: String?
    var hasAlternateSpellings = true
    private var isOn: Bool { choice ?? appEnabled }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Toggle("Plurals", isOn: Binding(get: { isOn }, set: { choice = $0 }))
                    .toggleStyle(.checkbox)
                    .help(Self.help)
                    .accessibilityIdentifier(command.id + "Plurals")
                if choice == nil {
                    Text("Follows app setting").font(.caption).foregroundStyle(.secondary)
                } else {
                    Button("Use app setting", systemImage: "arrow.counterclockwise") { choice = nil }
                        .controlSize(.small)
                        .help("Use the app’s Plurals setting for this command.")
                        .accessibilityIdentifier(command.id + "InheritPlurals")
                }
            }
            Text(caption).font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier(command.id + "PluralsExplanation")
        }
    }
    private var caption: String {
        guard isOn else { return "Adds no extra plurals. Saved phrases and spellings stay available." }
        guard hasAlternateSpellings else { return "Turn on Recognize alternate spellings in Settings to use added plurals." }
        if let example { return "Also hears “\(example)”." }
        return "Includes single words and phrases such as “Switch outputs”."
    }
    // The first saved phrase whose plural this command's own recognizer accepts. — Claude Opus 5.5
    static func example(phrases: [String], recognizes: (String, String) -> Bool) -> String? {
        for phrase in phrases {
            if let plural = PluralForms.variants(of: phrase).first(where: { recognizes(phrase, $0) }) { return plural }
        }
        return nil
    }
}

// Extraction of MainView's existing speaker title, info, destinations and gear; both lists open the same editor. — GPT-6.1 Sol
// The colour belongs to the command recognition flash. Keep controls together
// and let long phrase lists use the full width below them. — GPT-6.3 Astra
struct CommandHeading: View {
    let title: String
    let detail: String
    let pulse: CommandPulse
    let identifier: String
    var enabled = true
    var toggle: ((Bool) -> Void)?
    let editing: Bool
    let open: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            Text(title).fontWeight(.semibold).fixedSize(horizontal: false, vertical: true)
                .foregroundStyle(enabled ? Color.primary : Color.secondary)
            CommandInfoButton(title: title, detail: detail)
            Spacer(minLength: 0)
            if let toggle {
                Toggle(title, isOn: Binding(get: { enabled }, set: toggle))
                    .labelsHidden().toggleStyle(.switch).controlSize(.small)
                    .accessibilityIdentifier("extensionCommand." + pulse.id)
                        .help(enabled ? "Stop listening for this command. Keep its phrases and settings." : "Listen for this command’s saved phrases.")
            }
            CommandColourBadge(pulse, title: title)
            CommandSettingsButton(title: title, open: open)
                .disabled(editing).accessibilityIdentifier(identifier)
        }
    }
}

struct SpeakerOutputCommandRow: View {
    @ObservedObject var model: GateModel
    let origin: CommandEditorRequest.Origin
    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            CommandHeading(title: HomeCommand.speakerOutput.title,
                           detail: "Switches Mac audio to a speaker you’ve added. Say a phrase followed by its name. This keeps your microphone and alert output in place.",
                           pulse: .home(.speakerOutput), identifier: "speakerOutputSettings",
                           enabled: model.commandAvailability.isEnabled(.speakerOutput), editing: model.commandEditor != nil) {
                model.openCommandSettings(.speakerOutput, from: origin)
            }
            let phrases = SpeakerOutputSettings.lines(model.speakerOutputSettings.prefixes)
            Text(phrases.isEmpty ? "No phrases" : phrases.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("speakerOutputPhrases")
            let names = model.speakerOutputSettings.destinations.compactMap { SpeakerOutputSettings.lines($0.names).first }
            Text(names.isEmpty ? "No speakers added" : names.joined(separator: " · "))
                .font(.caption).foregroundStyle(.secondary)
        }
    }
}

struct DisabledCommandsSection: View {
    @ObservedObject var model: GateModel
    var body: some View {
        Section("Disabled Commands", symbol: "pause.circle.fill") {
            let removed = CommandSection.allBuiltIns.filter { model.commandAvailability.disabledIDs.contains($0.id) }
            if removed.isEmpty {
                Text("No commands removed. Use the menu beside a group on Home to remove a built-in command.").foregroundStyle(.secondary)
                    .accessibilityIdentifier("disabledCommandsEmpty")
            } else {
                Menu {
                    ForEach(removed) { item in
                        Button {
                            model.setBuiltIn(item, enabled: true)
                        } label: { Label(item.title, systemImage: "arrow.uturn.backward") }
                            .help("Restore this command with its saved phrases and settings.")
                    }
                } label: { Label("Restore command", systemImage: "arrow.uturn.backward") }
                    .fixedSize()
                    .help("Choose a command to return to Home and start listening for its phrases again.")
                    .accessibilityIdentifier("restoreDisabledCommand")
                ForEach(model.disabledCommands) { command in
                    if command == .speakerOutput {
                        SpeakerOutputCommandRow(model: model, origin: .settings)
                    } else {
                        PhraseFields(model: model, configuration: model.phraseConfiguration, slots: command.slots,
                            rewindSeconds: model.rewindVideoSeconds, origin: .settings).equatable()
                    }
                }
            }
        }.accessibilityIdentifier("disabledCommandsSection")
    }
}
