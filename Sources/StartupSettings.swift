import AppKit
import SwiftUI

// The Codex Model Bar gear on Home and Integrations in Settings edit the
// same defaults. The optional command is independent of spoken phrases. — GPT-6.3 Astra
struct VoiceStartupSettingsRow: View {
    @ObservedObject var model: GateModel
    @State private var open = false
    var body: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Codex Model Bar · Voice startup").fontWeight(.medium)
                Text("Automatic model and reasoning need Codex Model Bar and Accessibility. Speed uses the Voice startup skill.")
                    .font(.caption).foregroundStyle(.secondary)
            }.fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            CommandSettingsButton(title: "Voice startup") { open = true }
                .accessibilityIdentifier("voiceStartupSettings")
        }
        .settingsSheet(isPresented: $open) {
            AppOptionsDialog(title: "Voice startup", symbol: "waveform") {
                VoiceStartupSettings(model: model)
            }
        }
    }
}

struct VoiceStartupSettings: View {
    @ObservedObject var model: GateModel
    var body: some View {
        let choices = model.startupChoices
        let selected = model.voiceStartupActions.commandID
        let missing = !selected.isEmpty && !choices.contains { $0.id == selected }
        Toggle("Apply settings to new Voice chats", isOn: $model.voiceStartupActions.applyDefaults)
            .help("Use Codex Model Bar after a new call connects. Reopening a chat keeps its settings.")
            .accessibilityIdentifier("applyVoiceDefaults")
        if model.voiceStartupActions.applyDefaults {
            NewVoiceChoices(choices: $model.newVoiceDefaults)
            VoiceSpeedExplanation().font(.caption).fixedSize(horizontal: false, vertical: true)
        }
        Divider()
        Text("Extra startup command").font(.headline)
        Picker("Command", selection: $model.voiceStartupActions.commandID) {
            Text("None").tag("")
            ForEach(choices, id: \.id) { choice in Text(choice.name).tag(choice.id) }
            if missing { Text("Unavailable").tag(selected) }
        }
        .accessibilityIdentifier("voiceStartupCommand")
        .help("Choose a saved command to run once after Hey Mac starts a new Voice chat.")
        Text("Runs once after a new call connects, even if you turn off the settings above. Choose only a command you trust to run automatically.")
            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if choices.isEmpty {
            Label("Use + beside a heading in Commands to add a custom command.", systemImage: "plus.circle")
                .font(.caption).foregroundStyle(.secondary)
        }
        if missing {
            Label("The saved command changed or was removed. Choose it again to run it.", systemImage: "exclamationmark.triangle")
                .foregroundStyle(.orange)
        }
        if !model.startupCommandStatus.isEmpty {
            Text(model.startupCommandStatus).foregroundStyle(.secondary)
        }
    }
}

struct ListeningAutomationToggle: View {
    @ObservedObject var model: GateModel
    var body: some View {
        Toggle("Listen automatically", isOn: $model.automaticListening)
            .accessibilityIdentifier("automaticListening")
            .help("Start and stop listening when your saved condition changes. A manual choice takes priority.")
    }
}

struct ListeningSettingsButton: View {
    @ObservedObject var model: GateModel
    @State private var open = false
    var body: some View {
        CommandSettingsButton(title: "Listening") { open = true }
            .accessibilityIdentifier("listeningSettings")
            .settingsSheet(isPresented: $open) { ListeningSettings(model: model) }
    }
}

struct FollowListeningRuleButton: View {
    @ObservedObject var model: GateModel
    var editing = false
    var body: some View {
        Button("Use saved condition", systemImage: "arrow.triangle.2.circlepath") { model.followListeningRule() }
            .disabled(editing || model.busy)
            .help(editing ? "Save or cancel your changes first." : model.busy ? ControlHelp.busy : "Clear your manual choice and check the saved condition now.")
            .accessibilityIdentifier("followListeningRule")
    }
}

struct ListeningOverrideNotice: View {
    @ObservedObject var model: GateModel
    var body: some View {
        if model.listeningRuleOverridden {
            ViewThatFits(in: .horizontal) {
                HStack {
                    summary.fixedSize()
                    Spacer()
                    FollowListeningRuleButton(model: model).fixedSize()
                }
                VStack(alignment: .leading) {
                    summary
                    FollowListeningRuleButton(model: model)
                }
            }.controlSize(.small)
        }
    }
    private var explanation: String {
        if model.listeningRule.condition == .docked {
            return model.manualListeningOff ? "Listening stays off when you dock." : "Listening stays on when you undock."
        }
        return model.manualListeningOff ? "Listening stays off until you switch back." : "Listening stays on until you switch back."
    }
    private var summary: some View {
        Text(explanation)
            .font(.caption).foregroundStyle(.secondary)
            .accessibilityIdentifier("listeningOverride")
    }
}

struct ListeningSettings: View {
    @ObservedObject var model: GateModel
    @State private var draft: ListeningRule
    @State private var invalid = false
    @DismissSettings private var dismiss
    init(model: GateModel) {
        self.model = model
        _draft = State(initialValue: model.listeningRule)
    }
    private var editing: Bool { draft != model.listeningRule }
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                HChatSectionTitle(title: "Listening", symbol: "mic.fill")
                Spacer()
                Button(editing ? "Cancel" : "Done", systemImage: editing ? "xmark" : "checkmark") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                    .help(editing ? "Discard changes to the condition." : "Close Listening settings.")
            }
            ListeningAutomationToggle(model: model)
            Picker("Listen when", selection: $draft.condition) {
                ForEach(ListeningRule.Condition.allCases, id: \.rawValue) { condition in
                    Text(condition.label).tag(condition)
                }
            }
            .help("Choose when to start listening. Listening stops when the condition no longer applies.")
            .accessibilityIdentifier("listeningCondition")
            switch draft.condition {
            case .displays:
                Text("Counts active displays, including an open laptop screen. With the lid closed, one external display counts as one.")
                    .foregroundStyle(.secondary)
            case .docked:
                Text("Unplug power or disconnect the last external display to stop listening.")
                    .foregroundStyle(.secondary)
            case .script:
                TextField("Executable path", text: $draft.path)
                    .textFieldStyle(.roundedBorder)
                    .help("Enter the full path to a trusted executable file. It runs as you, without arguments.")
                    .accessibilityIdentifier("listeningScript")
                Text("Only save a script you trust. Exit with 0 to listen or 1 to stop. An error or a timeout after 3 seconds stops listening.")
                    .foregroundStyle(.secondary)
                Text("Checks at launch, on wake and when displays or power change. The script receives DISPLAY_COUNT, EXTERNAL_DISPLAY_COUNT and ON_POWER.")
                    .font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
            }
            HStack(spacing: 6) {
                Text("Start delay")
                Spacer()
                TextField("Seconds", value: $draft.delay, format: .number.grouping(.never))
                    .textFieldStyle(.roundedBorder).frame(width: 58)
                    .help("Enter 0 to start immediately, or a delay of up to 600 seconds.")
                Text("seconds")
                Stepper("Start delay", value: $draft.delay, in: 0...600).labelsHidden()
                    .help("Increase or decrease the start delay by one second.")
            }
            .accessibilityIdentifier("listeningDelay")
            .help("Wait up to 10 minutes after the condition becomes true. If it’s already true when the app opens, listening starts immediately.")
            if !(0...600).contains(draft.delay) {
                Text("Enter a delay from 0 to 600 seconds.").foregroundStyle(.orange)
            } else if invalid { Label("Enter the full path to an executable file.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange) }
            if editing {
                Button("Save condition", systemImage: "checkmark") {
                    invalid = !model.setListeningRule(draft)
                }.help(!(0...600).contains(draft.delay) ? "Enter a delay from 0 to 600 seconds first." : "Save this condition. It takes effect when automatic listening is on and there’s no manual override.")
                .disabled(!(0...600).contains(draft.delay))
                .accessibilityIdentifier("saveListeningRule")
            }
            Divider()
            LabeledContent("Active displays") { Text("\(model.dock.activeDisplays)").monospacedDigit() }
            DockStatus(dock: model.dock)
            if model.automaticListening {
                if model.listeningRuleOverridden {
                    Text(model.manualListeningEnabled ? "You turned listening on manually. It stays on until you turn it off or use the condition." :
                        "You turned listening off. It stays off until you turn it on or use the condition.")
                    FollowListeningRuleButton(model: model, editing: editing)
                } else if model.listeningRule.condition == .script {
                    Text(model.listeningCheck).foregroundStyle(.secondary)
                    Button("Check again", systemImage: "arrow.clockwise") { model.recheckListeningRule() }
                        .disabled(editing)
                        .help(editing ? "Save or cancel your changes first." : "Run the saved script and use its result now.")
                }
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .onChange(of: draft) { _, _ in invalid = false }
        .padding(20).settingsDialog(width: 470)
    }
}
