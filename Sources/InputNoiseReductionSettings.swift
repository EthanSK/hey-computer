// Home owns the optional command-microphone setting. The saved request and the
// applied/failure state stay separate; rendering never creates an audio unit.
// Placement/taste: Claude Opus 5.5. Info copy: Claude Sonnet 5.5.
// Integration: GPT-6.1 Sol.
import SwiftUI

struct InputNoiseReductionSettings: View {
    @Binding var enabled: Bool
    let state: InputNoiseReductionState
    let waiting: Bool

    static let title = "Voice isolation"
    static let caption = "Reduces background noise in command microphone audio before recognition. Codex Voice and other apps are unchanged."
    static let explanation = "Applies before Hey Mac recognizes commands, including Check speech recognition. It isn't echo cancellation and doesn't identify who's speaking, so singing and other voices may still be heard. Microphone level shows the audio before this applies."

    var body: some View {
        if InputNoiseReductionAvailability.isAvailable {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(Self.title)
                CommandInfoButton(title: Self.title, detail: Self.explanation)
                    .accessibilityIdentifier("inputNoiseReductionInfo")
                Spacer()
                Toggle(Self.title, isOn: $enabled).labelsHidden()
                    .accessibilityIdentifier("inputNoiseReduction")
                    .help("Reduce background noise before Hey Mac recognizes commands. Other apps and the raw microphone meter are unchanged.")
            }
            Text(Self.caption).font(.caption).foregroundStyle(.secondary)
            if waiting {
                Text(enabled ? "Turns on when the current action finishes." : "Turns off when the current action finishes.")
                    .font(.caption).foregroundStyle(.secondary)
                    .accessibilityIdentifier("inputNoiseReductionWaiting")
            } else if enabled, state == .unsupported {
                Label("Voice isolation isn't available on this Mac. Listening continues without it.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.red)
                    .accessibilityIdentifier("inputNoiseReductionUnsupported")
            } else if enabled, state == .unavailable {
                Label("Couldn't start, so listening continues without it. Turn this off and on, or restart listening, to try again.", systemImage: "exclamationmark.triangle")
                    .font(.caption).foregroundStyle(.red)
                    .accessibilityIdentifier("inputNoiseReductionFailure")
            }
        }
        }
    }
}
