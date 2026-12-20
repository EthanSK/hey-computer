import Foundation
import SwiftUI

// Settings describes the shared Model Bar startup flow and keeps its existing
// underlined public-page link. — GPT-6.1 Sol
struct VoiceSpeedExplanation: View {
    static let modelBarURL = URL(string: "https://ethansk.github.io/codex-model-bar/")!
    static var message: AttributedString {
        var value = AttributedString("For new chats only. After Voice opens, Model Bar sets the model and reasoning. The Hey Mac startup skill can set the speed for the next turn. The first reply may start sooner.")
        if let range = value.range(of: "Model Bar") {
            value[range].link = modelBarURL
            value[range].underlineStyle = .single
        }
        return value
    }
    var body: some View {
        Text(Self.message)
            .foregroundStyle(.secondary)
            .accessibilityIdentifier("voiceSpeedExplanation")
            .help("Open the Model Bar website to learn how it sets up new Voice chats.")
    }
}

struct NewVoiceChoices: View {
    @Binding var choices: NewVoiceDefaults
    var catalog: () -> [NewVoiceDefaults.Model] = { NewVoiceDefaults.catalog() }
    @State private var models: [NewVoiceDefaults.Model] = []
    var body: some View {
        let model = choices.selected(in: models)
        let efforts = model?.supportedEfforts ?? Array(Set(models.flatMap(\.supportedEfforts))).sorted()
        Group {
            Picker("New Voice chat model", selection: $choices.model) {
                Text("Latest supported").tag("latest")
                ForEach(models) { entry in Text(entry.displayName).tag(entry.id) }
                if choices.model != "latest" && model == nil { Text("\(choices.model) (unavailable)").tag(choices.model) }
            }
            .accessibilityIdentifier("newVoiceModel")
            .help("Use the latest supported GPT model or choose one for new Voice chats.")
            Picker("Speed", selection: $choices.speed) {
                ForEach(CodexSpeed.allCases.reversed(), id: \.rawValue) { tier in Text(tier.rawValue).tag(tier.relayValue) }
                Text("Keep current speed").tag("preserve")
            }
            .accessibilityIdentifier("newVoiceSpeed")
            .help("If Ultrafast isn’t available, try Fast, then Standard. Fast can only fall back to Standard.")
            Picker("Reasoning effort", selection: $choices.reasoning) {
                ForEach(efforts, id: \.self) { value in Text(value == "xhigh" ? "Extra high" : value.capitalized).tag(value) }
                if !efforts.contains(choices.reasoning) { Text("\(choices.reasoning.capitalized) (unavailable)").tag(choices.reasoning) }
            }
            .accessibilityIdentifier("newVoiceReasoning")
            .help("Choose how much reasoning to use in new Voice chats.")
            if let target = choices.resolved(in: models), let model {
                Text("\(model.displayName) · \(target.speed == "preserve" ? "Keep current speed" : target.speed.capitalized) · \(target.reasoning == "xhigh" ? "Extra high" : target.reasoning.capitalized)")
                    .foregroundStyle(.secondary).accessibilityIdentifier("resolvedVoiceDefaults")
            } else {
                Text("This combination isn’t available. Choose a supported model and reasoning level.")
                    .foregroundStyle(.orange)
            }
        }
        .onAppear { models = catalog() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            models = catalog()
        }
    }
}

struct VoiceStartupSkillRow: View {
    @Binding var status: StartupSpeechSkillInstaller.State
    @State private var failed = false
    var body: some View {
        Group {
            if status != .available {
                Section("Voice startup skill", symbol: "sparkles") {
                    Text("Passes your opening words to Codex. If Hey Mac couldn’t apply your model, speed or reasoning, the agent can finish setup when it has the controls.")
                    if status == .conflict {
                        Text("There’s an edited or unrecognised copy in your Codex skills folder. Hey Mac left it alone.")
                            .foregroundStyle(.secondary).accessibilityIdentifier("startupSkillConflict")
                    } else {
                        Button(status == .update ? "Update startup skill" : "Install startup skill", systemImage: "arrow.down.circle") {
                            do { _ = try StartupSpeechSkillInstaller.installBundled(); failed = false }
                            catch { failed = true }
                            status = StartupSpeechSkillInstaller.bundledState()
                        }
                        .help("Add Hey Mac’s Voice startup instructions to your local Codex skills.")
                        .accessibilityIdentifier("installVoiceStartupSkill")
                        if failed { Text("Couldn’t install the skill. Check that your Codex skills folder is writable.").foregroundStyle(.red) }
                    }
                }
            }
        }
    }
}
