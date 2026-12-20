// The two Voice reuse choices share their production rows with offscreen checks.
// Phrase and device settings remain with their existing owners. — GPT-6.1 Sol
import SwiftUI

struct VoiceChatReuseSettingsRows: View {
    @Binding var enabled: Bool
    @Binding var pinnedOnly: Bool
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
        Toggle("Use existing Voice chat (experimental)", isOn: $enabled)
            .accessibilityIdentifier("reuseLastCreatedVoiceChat")
            .help("Open Voice in the last Voice chat Hey Mac created instead of a new chat.")
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            // Ethan's nested option uses the same return arrow as his response
            // preferences; keep a real labeled checkbox beside it. — GPT-6.1 Sol
            Text("⮑").accessibilityHidden(true)
            // Ethan, 7 Dec 2026: label this option experimental (off by default for fresh
            // installs). Binding, identifier and tooltip stay unchanged.
            Toggle("Only if still pinned (experimental)", isOn: $pinnedOnly)
                .toggleStyle(.checkbox)
                .disabled(!enabled).accessibilityIdentifier("reuseVoiceChatOnlyIfPinned")
                .help(enabled ? "Reuse that chat only while it’s pinned in the Codex sidebar." : "Turn on Use existing Voice chat first.")
        }.padding(.leading, 16)
        Text("Uses the last Voice chat Hey Mac created. If it’s unavailable, Hey Mac opens a new chat.")
            .foregroundStyle(.secondary)
        }
    }
}

// Ethan wants active experiments visible on Home. Read the existing choices directly;
// the nested pin condition is not an active experiment while reuse is off. — GPT-6.1 Sol
struct VoiceChatReuseExperimentBanner: View {
    @AppStorage(VoiceChatReuseSettings.enabledKey) private var enabled = VoiceChatReuseSettings.enabledDefault
    @AppStorage(VoiceChatReuseSettings.pinnedOnlyKey) private var pinnedOnly = VoiceChatReuseSettings.pinnedOnlyDefault
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if enabled {
            VStack(alignment: .leading, spacing: 4) {
                Label("Experimental features enabled", systemImage: "flask")
                    .font(.headline)
                Text("Existing Voice chat opening")
                if pinnedOnly { Text("Only if still pinned") }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(Color.orange.opacity(contrast == .increased ? 0.24 : 0.12),
                        in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.primary.opacity(contrast == .increased ? 0.45 : 0.16)))
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("voiceExperimentsBanner")
        }
    }
}
