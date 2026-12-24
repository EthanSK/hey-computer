// Catalogue and persisted choices only; no microphone, app input or audio routes. — GPT-6.1 Sol
import Foundation

@main enum CommandAvailabilityTests {
    static func main() {
        let commands = HomeCommand.all
        precondition(commands.count == 35)
        precondition(HomeCommand.containing(.lightBrightnessPhrase)?.slots == [.lightBrightnessPhrase])
        precondition(HomeCommand.containing(.lightColourPhrase)?.slots == [.lightColourPhrase])
        precondition(HomeCommand.containing(.sendAgentFlowPhrase)?.slots == [.sendAgentFlowPhrase])
        precondition(HomeCommand.containing(.sendAgentFlowPhrase) != HomeCommand.containing(.agentFlowPhrase))
        precondition(HomeCommand.containing(.agentFlowPhrase)?.id == PhraseSlot.agentFlowPhrase.rawValue)
        precondition(HomeCommand.containing(.agentFlowPhrase)?.slots == [.agentFlowPhrase])
        precondition(Set(commands.map(\.id)).count == commands.count)
        precondition(Set(commands.flatMap(\.slots)) == Set(PhraseSlot.allCases.filter { !$0.isRetiredWindowPreset }), "Every active phrase slot inherits a command switch")
        precondition(HomeCommand.containing(.codexWidthHalfPhrase) == nil && HomeCommand.containing(.codexWidePhrase) == nil)
        precondition(!CommandAvailability().isEnabled(.codexWidthHalfPhrase) && !CommandAvailability().isEnabled(.codexWidePhrase))
        // Ethan, 4 December: Start Voice Phrase always first; input, audio and app lower down.
        // The Mac group keeps its relative order and follows Voice, video and music. — Claude Opus 5.5
        precondition(commands.prefix(3).flatMap(\.slots) == [.wakePhrase, .sleepPhrase, .showVoicePhrase])
        let ids = commands.map(\.id), audio = ids.firstIndex(of: "speakerOutput")!
        precondition(Array(ids[audio..<(audio + 3)]) == ["speakerOutput", PhraseSlot.switchInputPhrase.rawValue, PhraseSlot.switchAppPhrase.rawValue])
        // Show Voice belongs to the Voice group while also controlling the desktop;
        // controlsDesktop is not a Home section classifier. — GPT-6.1 Sol
        precondition(commands[..<audio].flatMap(\.slots) == PhraseSlot.homeVoiceSlots + PhraseSlot.videoSlots + PhraseSlot.musicSlots)
        precondition(["callDotPhrase", "hangUpDotPhrase"].allSatisfy { PhraseSlot(rawValue: $0) == nil })
        precondition(HomeCommand.containing(.rightHalfPhrase)?.slots == [.leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase])
        precondition(HomeCommand.containing(.openAppPhrase) == HomeCommand.containing(.switchAppPhrase))
        precondition(HomeCommand.containing(.rewindFivePhrase) == HomeCommand.containing(.rewindVideoPhrase))
        precondition(HomeCommand.containing(.rewindTenPhrase) == HomeCommand.containing(.rewindVideoPhrase))
        precondition(HomeCommand.containing(.zoomInPhrase) != HomeCommand.containing(.zoomOutPhrase))
        precondition(HomeCommand.containing(.showChatPhrase) != HomeCommand.containing(.showVoicePhrase))
        precondition(HomeCommand.containing(.pauseMusicPhrase) != HomeCommand.containing(.playMusicPhrase))
        precondition(HomeCommand.containing(.muteChatPhrase) != HomeCommand.containing(.mutePhrase))
        precondition(HomeCommand.containing(.unmuteChatPhrase) != HomeCommand.containing(.unmutePhrase))
        precondition(HomeCommand.containing(.muteChatPhrase) != HomeCommand.containing(.silentPhrase))
        precondition(HomeCommand.containing(.unmuteChatPhrase) != HomeCommand.containing(.unsilencePhrase))
        for slot in PhraseSlot.allCases { precondition(HomeCommand.forAction(slot.rawValue) == HomeCommand.containing(slot)) }
        for action in VoiceAudioAction.allCases { precondition(HomeCommand.forAction(action.rawValue) == HomeCommand.containing(action.slots[0])) }
        precondition(HomeCommand.forAction("app") == HomeCommand.containing(.openAppPhrase))
        precondition(HomeCommand.forAction("speakerOutput") == .speakerOutput)
        let suite = "HChatAvailabilityTests." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        var saved = CommandAvailability.load(from: defaults)
        precondition(commands.allSatisfy(saved.isEnabled), "An existing or future command is on without a disabled identity")
        let future = HomeCommand(id: "futureCommand", slots: [])
        precondition(saved.isEnabled(future))
        for command in commands {
            saved.setEnabled(false, for: command); saved.save(to: defaults)
            precondition(!CommandAvailability.load(from: defaults).isEnabled(command))
            for slot in command.slots { precondition(!saved.isEnabled(slot)) }
        }
        precondition(saved.isEnabled(future))
        saved.setEnabled(false, for: future)
        saved.save(to: defaults)
        for command in commands { saved.setEnabled(true, for: command) }
        saved.save(to: defaults)
        precondition(CommandAvailability.load(from: defaults).disabledIDs == [future.id], "Keep unknown identities across app-version changes")
        saved.setEnabled(true, for: future); saved.save(to: defaults)
        precondition(defaults.object(forKey: CommandAvailability.preferenceKey) == nil)
        precondition(commands.allSatisfy(CommandAvailability.load(from: defaults).isEnabled))
        print("Command availability: \(commands.count) groups, all phrase slots, directional choices and persistence passed")
    }
}
