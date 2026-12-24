import Foundation

enum MicrophoneState: String, Codable {
    case muted, listening

    // Both desktop Voice presentations label the action the button will perform.
    // Keep exact matches so speaker controls or unrelated text cannot authorize a toggle.
    static func accessibilityLabel(_ label: String) -> MicrophoneState? {
        switch label.lowercased().trimmingCharacters(in: .whitespacesAndNewlines) {
        case "unmute microphone", "turn on microphone": return .muted
        case "mute microphone", "turn off microphone": return .listening
        default: return nil
        }
    }
}
// Keep Ethan's directional requests distinct through matching, feedback and dispatch.
// A toggle is a limitation of today's Codex shortcut. If Codex offers directional
// controls, connect them here without changing what the spoken commands mean.
enum VoiceAudioAction: String, CaseIterable, Hashable {
    case muteMicrophone, unmuteMicrophone, silenceSpeakers, unsilenceSpeakers
    var targetMuted: Bool {
        switch self {
        case .muteMicrophone, .silenceSpeakers: return true
        case .unmuteMicrophone, .unsilenceSpeakers: return false
        }
    }
    var controlsSpeakers: Bool {
        switch self {
        case .muteMicrophone, .unmuteMicrophone: return false
        case .silenceSpeakers, .unsilenceSpeakers: return true
        }
    }
    var shortcutSentMessage: String {
        controlsSpeakers ? "Speaker shortcut sent." : "Microphone shortcut sent."
    }
    // The phrase fields that request this action, in detection order.
    var slots: [PhraseSlot] {
        switch self {
        case .muteMicrophone: return [.mutePhrase]
        case .unmuteMicrophone: return [.unmutePhrase]
        case .silenceSpeakers: return [.silentPhrase, .silencePhrase]
        case .unsilenceSpeakers: return [.unsilencePhrase]
        }
    }
    func isMuted(in snapshot: VoiceSnapshot) -> Bool? {
        if controlsSpeakers { return snapshot.outputMuted }
        return snapshot.microphone.map { $0 == .muted }
    }
}
// OI-187, Ethan 7 December 2026: “Mute Chat” and “Unmute Chat” set BOTH Codex Voice channels.
// Each channel is read first and changed only when it differs. This is the spoken owner of the
// Voice audio phrases: detectors, receipts and repeats use it. Since 8 December 2026 spoken
// “Mute mic” / “Unmute mic” are directional too (microphone channel only; see
// VoiceAudioPhrase.direction in NativeVoice.swift). The two speaker-only cases keep their
// VoiceAudioAction raw keys and their one-toggle Sent policy. The two Chat cases use their
// slot raw values as receipt keys, so HomeCommand, titles and cue owners stay derived from the
// slot. VoiceAudioAction remains the single-channel transport and has no Chat case, so a Chat
// request can never fall through a controlsSpeakers Boolean. — Claude Opus 5.5
enum VoiceAudioPhrase: String, CaseIterable, Hashable {
    case muteMicrophone, unmuteMicrophone, silenceSpeakers, unsilenceSpeakers
    case muteChat = "muteChatPhrase", unmuteChat = "unmuteChatPhrase"
    var channel: VoiceAudioAction? { VoiceAudioAction(rawValue: rawValue) }
    // Which phrases set an exact state, and on which channels, is VoiceAudioPhrase.direction
    // (NativeVoice.swift); the former Chat-only chatTargetMuted was folded into it so there is
    // one spec. — Claude Opus 5.5
    // The phrase fields that request this action, in detection order.
    var slots: [PhraseSlot] {
        switch self {
        case .muteChat: return [.muteChatPhrase]
        case .unmuteChat: return [.unmuteChatPhrase]
        case .muteMicrophone, .unmuteMicrophone, .silenceSpeakers, .unsilenceSpeakers: return channel?.slots ?? []
        }
    }
}
// Ethan's “set speed” uses the same three names as Codex's native Speed menu. — GPT-6.1 Sol
enum CodexSpeed: String, Codable, CaseIterable {
    case standard = "Standard", fast = "Fast", ultrafast = "Ultrafast"
    var relayValue: String { rawValue.lowercased() }
}

enum PhraseCommand: Equatable { case wake, sleep }

struct MicrophoneOwnership {
    private(set) var ownsUnmute = false
    mutating func willToggle(to target: MicrophoneState) {
        if target == .listening { ownsUnmute = true }
    }
    mutating func confirmed(_ state: MicrophoneState) {
        if state == .muted { ownsUnmute = false }
    }
}

// One list owns every default field, its saved key and its dictionary identity.
// Voice, browser, music and desktop fields retain their own display groups.
enum PhraseSlot: String, CaseIterable, Identifiable {
    case wakePhrase, sleepPhrase, mutePhrase, unmutePhrase, silentPhrase, silencePhrase, unsilencePhrase
    // OI-187: the combined Chat commands follow the four single-channel rows. — Claude Opus 5.5
    case muteChatPhrase, unmuteChatPhrase
    case pauseVideoPhrase, playVideoPhrase, rewindVideoPhrase, rewindFivePhrase, rewindTenPhrase
    case lightBrightnessPhrase, lightColourPhrase
    case pauseMusicPhrase, playMusicPhrase, spotifyVolumePhrase, outputVolumePhrase, youtubeVolumePhrase, nextTrackPhrase
    // OI-178/OI-186 (Chrome Zoom): absolute “Set zoom N” follows Zoom out, so Home lists it directly
    // below Zoom out (Home's Mac group follows this case order). Only its own position is new: every
    // other slot keeps its relative order, saved key, sound and matching priority. — Claude Opus 5.5
    case switchAppPhrase, openAppPhrase, switchInputPhrase, zoomInPhrase, zoomOutPhrase, setZoomPhrase, showVoicePhrase, backPhrase, forwardPhrase, setSpeedPhrase, showTranscriptionPhrase, codexWidthHalfPhrase, codexWidePhrase, showChatPhrase
    case agentFlowPhrase, stopAgentFlowPhrase, sendAgentFlowPhrase
    case leftHalfPhrase, rightHalfPhrase, topHalfPhrase, bottomHalfPhrase, fullWindowPhrase
    var isHueControl: Bool { self == .lightBrightnessPhrase || self == .lightColourPhrase }
    var isWindowSize: Bool { self == .leftHalfPhrase || self == .rightHalfPhrase || self == .topHalfPhrase || self == .bottomHalfPhrase || self == .fullWindowPhrase }
    var id: String { rawValue }
    var label: String {
        switch self {
        case .wakePhrase: return "Start Voice"
        case .sleepPhrase: return "End Voice"
        case .mutePhrase: return "Mute phrase"
        case .unmutePhrase: return "Unmute phrase"
        case .silentPhrase: return "Silent phrase"
        case .silencePhrase: return "Silence phrase"
        case .unsilencePhrase: return "Unsilence phrase"
        case .muteChatPhrase: return "Mute Chat phrase"
        case .unmuteChatPhrase: return "Unmute Chat phrase"
        case .pauseVideoPhrase: return "Pause video phrase"
        case .playVideoPhrase: return "Play video phrase"
        case .rewindVideoPhrase: return "Rewind video phrase"
        case .rewindFivePhrase: return "Rewind five seconds phrase"
        case .rewindTenPhrase: return "Rewind ten seconds phrase"
        case .pauseMusicPhrase: return "Pause music phrase"
        case .playMusicPhrase: return "Play music phrase"
        case .spotifyVolumePhrase: return "Spotify volume phrase"
        case .outputVolumePhrase: return "Output volume phrase"
        case .lightBrightnessPhrase: return "Light brightness"
        case .lightColourPhrase: return "Light colour"
        case .youtubeVolumePhrase: return "YouTube volume phrase"
        case .nextTrackPhrase: return "Next track phrase"
        case .backPhrase: return "Back phrase"
        case .forwardPhrase: return "Forward phrase"
        case .switchAppPhrase, .openAppPhrase: return "App prefix"
        case .switchInputPhrase: return "Switch input phrase"
        case .leftHalfPhrase: return "Left half phrase"
        case .rightHalfPhrase: return "Right half phrase"
        case .topHalfPhrase: return "Top half phrase"
        case .bottomHalfPhrase: return "Bottom half phrase"
        case .fullWindowPhrase: return "Full window phrase"
        case .zoomInPhrase: return "Zoom in phrase"
        case .zoomOutPhrase: return "Zoom out phrase"
        case .setZoomPhrase: return "Set zoom phrase"
        case .showVoicePhrase: return "Show Voice phrase"
        case .showChatPhrase: return "Show chat phrase"
        case .showTranscriptionPhrase: return "Show live transcription phrase"
        case .agentFlowPhrase: return "Start Agent Flow phrase"
        case .stopAgentFlowPhrase: return "Stop Agent Flow phrase"
        case .sendAgentFlowPhrase: return "Send Agent Flow phrase"
        case .codexWidthHalfPhrase: return "Codex width half phrase"
        case .codexWidePhrase: return "Codex wide phrase"
        case .setSpeedPhrase: return "Set speed phrase"
        }
    }
    // Shown under the field. App prefixes are followed by an app name; both bring an app forward,
    // opening it if needed (Ethan, 14 November 2026: "open should switch ... make it interchangeable").
    static let volumeChangeHelp = "Say plus ten or minus ten to raise or lower it by ten percentage points."
    var historyHelp: String {
        let action = "Say the phrase followed by undo or redo to go back or forward one change."
        return self == .youtubeVolumePhrase ? action + " This needs a bridge with YouTube volume history." : action
    }
    var example: String? {
        switch self {
        case .leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase: return "Say a running app’s name first, like “Safari window right” or “Safari top half”. Requires Agentic Mouse."
        case .switchAppPhrase: return "Say a phrase followed by an app name."
        case .rewindVideoPhrase: return "A phrase with a duration uses that duration."
        case .lightBrightnessPhrase: return "Say a level from 1 to 100. \(Self.volumeChangeHelp) \(historyHelp)"
        case .lightColourPhrase: return "Say a colour like blue or warm white. Plus or minus ten moves each light a tenth of the way around the colour wheel. \(historyHelp)"
        case .spotifyVolumePhrase, .outputVolumePhrase, .youtubeVolumePhrase:
            return "Say a phrase followed by a volume from 0 to 100. \(Self.volumeChangeHelp) \(historyHelp)"
        case .setSpeedPhrase: return "Say a phrase followed by Standard, Fast or Ultrafast. \(historyHelp)"
        // Chrome's own zoom range (ChromeZoomMath.range); other apps refuse an exact amount. — Claude Opus 5.5
        case .setZoomPhrase: return "Say a phrase followed by a zoom from 25 to 500 percent. Google Chrome only. \(historyHelp)"
        case .showChatPhrase: return "Say a phrase followed by the chat’s name. An approximate name works when it has one clear match."

        default: return nil
        }
    }
    var defaultText: String {
        switch self {
        case .wakePhrase: return "Hello Chat"
        case .sleepPhrase: return "Bye Chat"
        // OI-187: the shipped Chat words now name the combined command. The microphone-only
        // rows keep their saved keys and take their established “mic” words. — Claude Opus 5.5
        case .mutePhrase: return "Mute mic"
        case .unmutePhrase: return "Unmute mic"
        case .muteChatPhrase: return "Mute Chat"
        case .unmuteChatPhrase: return "Unmute Chat"
        case .silentPhrase: return "Silence Voice"
        case .silencePhrase: return "Silence Chat"
        case .unsilencePhrase: return "Unsilence Voice"
        case .pauseVideoPhrase: return "Pause video"
        case .playVideoPhrase: return "Play video"
        case .rewindVideoPhrase: return "Rewind video"
        case .rewindFivePhrase: return "Rewind video five seconds"
        case .rewindTenPhrase: return "Rewind video ten seconds"
        case .pauseMusicPhrase: return "Pause music"
        case .playMusicPhrase: return "Play music"
        case .spotifyVolumePhrase: return "Spotify volume"
        case .outputVolumePhrase: return "Volume"
        case .lightBrightnessPhrase: return "Set light brightness"
        case .lightColourPhrase: return "Set light colour"
        case .youtubeVolumePhrase: return "YouTube volume"
        case .nextTrackPhrase: return "Next track"
        case .backPhrase: return "Go back"
        case .forwardPhrase: return "Go forward"
        case .switchAppPhrase: return "Switch app"
        case .openAppPhrase: return "Open app"
        // Ethan's 4 December named microphones: the stock phrase is the prefix, and names
        // live in SwitchInputNamedMicrophones. — Claude Opus 5.5
        case .switchInputPhrase: return "Switch input"
        case .leftHalfPhrase: return "Left half"
        case .rightHalfPhrase: return "Right half"
        case .topHalfPhrase: return "Top half"
        case .bottomHalfPhrase: return "Bottom half"
        case .fullWindowPhrase: return "Full"
        case .zoomInPhrase: return "Zoom in"
        case .zoomOutPhrase: return "Zoom out"
        case .setZoomPhrase: return "Set zoom"
        case .showVoicePhrase: return "Show voice"
        case .showChatPhrase: return "Show chat"
        case .showTranscriptionPhrase: return "Show live transcription"
        case .agentFlowPhrase: return "Start Agent Flow"
        case .stopAgentFlowPhrase: return "Stop Agent Flow"
        case .sendAgentFlowPhrase: return "Send Agent Flow"
        case .codexWidthHalfPhrase: return "Codex width half"
        case .codexWidePhrase: return "Codex wide"
        case .setSpeedPhrase: return "Set speed"
        }
    }
    // Browser-video phrases go through Agent Flow Bridge and never reach Codex Voice.
    var controlsVideo: Bool { [.pauseVideoPhrase, .playVideoPhrase, .youtubeVolumePhrase].contains(self) || isRewind }
    var isRewind: Bool { [.rewindVideoPhrase, .rewindFivePhrase, .rewindTenPhrase].contains(self) }
    // A rewind or volume amount is itself a number, so its repeat count needs an explicit “times”.
    // The scheduler's admission and the transcript's argument colour read this one rule (formerly
    // inline in GateModel.reserveSpeech; unchanged). — Claude Opus 5.5
    // Set zoom joins them: its own amount is a number (“Set zoom 150”), so only “N times” repeats it.
    // — Claude Opus 5.5
    var repeatCountRequiresTimes: Bool { isHueControl || isRewind || [.spotifyVolumePhrase, .outputVolumePhrase, .youtubeVolumePhrase, .setZoomPhrase].contains(self) }
    // OI-178/OI-186 (Percentage Zoom): “Zoom in 20” means 20 percent, so only “N times” repeats
    // these commands; a bare number is the command's own percentage (ZoomPercent). — Claude Opus 5.5
    var bareNumberIsArgument: Bool { [.zoomInPhrase, .zoomOutPhrase].contains(self) }
    // Commands whose trigger is followed by a spoken argument (an app, title, value or rewind
    // duration). One list shared by GateModel's continuation forms and StandaloneWake's
    // same-owner collapse; formerly GateModel's local `argumentSlots`. — Claude Opus 5.5
    // Set zoom's percentage is such a value: “Set zoom” alone is unfinished, never a command.
    // — Claude Opus 5.5
    var takesSpokenArgument: Bool {
        isHueControl || [.switchAppPhrase, .openAppPhrase, .showChatPhrase, .setSpeedPhrase, .setZoomPhrase,
         .outputVolumePhrase, .spotifyVolumePhrase, .youtubeVolumePhrase, .rewindVideoPhrase].contains(self)
    }
    var settingsTitle: String {
        if isRewind { return "Rewind video" }
        if self == .spotifyVolumePhrase { return "Spotify volume" }
        if self == .outputVolumePhrase { return "Output volume" }
        if self == .youtubeVolumePhrase { return "YouTube volume" }
        if self == .nextTrackPhrase { return "Next track" }
        if controlsMusic { return self == .pauseMusicPhrase ? "Pause music" : "Play music" }
        return action.settingsTitle
    }
    var controlsMusic: Bool { [.pauseMusicPhrase, .playMusicPhrase, .spotifyVolumePhrase, .nextTrackPhrase].contains(self) }
    // Desktop phrases act on Mac apps and never reach Codex Voice either.
    var controlsDesktop: Bool { isHueControl || isWindowSize || [.switchAppPhrase, .openAppPhrase, .switchInputPhrase, .zoomInPhrase, .zoomOutPhrase, .setZoomPhrase, .showVoicePhrase, .outputVolumePhrase, .backPhrase, .forwardPhrase, .setSpeedPhrase, .showTranscriptionPhrase, .codexWidthHalfPhrase, .codexWidePhrase, .showChatPhrase, .agentFlowPhrase, .stopAgentFlowPhrase, .sendAgentFlowPhrase].contains(self) }
    // Ethan's later “Actually, no … above unsilence” replaces Silence-first: the pair
    // follows the microphone rows, preserving every other row's relative order. — GPT-6.1 Sol
    static let voiceSlots = allCases.filter { !$0.controlsVideo && !$0.controlsMusic && !$0.controlsDesktop }
    static let videoSlots = allCases.filter(\.controlsVideo)
    static let musicSlots = allCases.filter(\.controlsMusic)
    static let desktopSlots = allCases.filter(\.controlsDesktop)
    // Ethan asked for Show Voice near the top. These are catalogue
    // groups only; matching order, saved slots and sound identities stay put. — GPT-6.1 Sol
    static let homeVoiceSlots: [PhraseSlot] = [.wakePhrase, .sleepPhrase, .showVoicePhrase]
        + voiceSlots.filter { $0 != .wakePhrase && $0 != .sleepPhrase }
    // The Mac group's own order: Switch input, then Switch/Open app. Home lists it after
    // Voice, video and music, directly below Switch audio (see HomeCommand.all). — Claude Opus 5.5
    static let homeAppSlots: [PhraseSlot] = [.switchInputPhrase, .switchAppPhrase, .openAppPhrase, .leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase, .agentFlowPhrase, .stopAgentFlowPhrase, .sendAgentFlowPhrase]
    // Ethan requested personal window scripts, not built-in commands. Keep stored keys
    // readable, but remove their Home rows and automatic command ownership.
    // Found by Ethan. Fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    var isRetiredWindowPreset: Bool { self == .codexWidthHalfPhrase || self == .codexWidePhrase }
    static let homeDesktopSlots = desktopSlots.filter { $0 != .showVoicePhrase && !homeAppSlots.contains($0) && !$0.isRetiredWindowPreset }
    // Refactor of fieldGroups: Ethan’s “one setting” for Switch/Open now applies to
    // every command, retaining all saved slots, dictionaries and sounds. — GPT-6.1 Sol
    static func settingsGroups(_ slots: [PhraseSlot]) -> [[PhraseSlot]] {
        var groups: [[PhraseSlot]] = []
        for slot in slots {
            if !slot.controlsMusic, let index = groups.firstIndex(where: { group in
                guard let first = group.first else { return false }
                return first.action == slot.action || (first.isRewind && slot.isRewind)
            }) { groups[index].append(slot) }
            else { groups.append([slot]) }
        }
        return groups
    }
    var ending: Bool { self == .sleepPhrase }
    var identifier: String { self == .sleepPhrase ? "endPhrase" : rawValue }
    func isDefault(_ text: String) -> Bool { PhraseMatcher.words(text) == PhraseMatcher.words(defaultText) }
    // Retain shipped primary forms as editable alternatives when a stock primary is renamed.
    // Custom text and dictionaries remain owned by their existing slot. — GPT-6.1 Sol
    var previousVoiceDefault: String? {
        switch self {
        case .silentPhrase: return "Silent Chat"
        case .unsilencePhrase: return "Unsilence Chat"
        case .outputVolumePhrase: return "Set volume"
        default: return nil
        }
    }
    func spellingKey(for text: String) -> String {
        isDefault(text) ? rawValue : rawValue + ":" + PhraseList.key(text)
    }
    func stockSpellings(for text: String, in configuration: PhraseConfiguration? = nil) -> [String] {
        let additions = addedStockSpellings(for: text)
        let legacy = previousVoiceDefault.map { PhraseList.key($0) == PhraseList.key(text) } ?? false
        let existing = isDefault(text) || legacy ? Array(PhraseMatcher.knownSpellings(for: text, similar: true, ending: ending).dropFirst()) : []
        var seen = Set([PhraseList.key(text)])
        // A phrase is something you choose to say. An alternate spelling is how it might
        // come out in the transcript. Older compatibility lists also named complete rows.
        // Keep one stock owner when both exist, without rewriting any saved dictionary.
        if let configuration {
            if self == .wakePhrase {
                // Older installs may already have “Hello Shat” as a separate editable phrase. — GPT-6.3 Astra
                seen.formUnion(configuration.phrases(for: self).map(PhraseList.key))
            }
            if self == .unsilencePhrase && legacy {
                for row in configuration.phrases(for: self) where !isDefault(row) {
                    seen.insert(PhraseList.key(row))
                }
            }
            if self == .silentPhrase && legacy,
               configuration.phrases(for: .silencePhrase).contains(where: PhraseSlot.silencePhrase.isDefault) {
                seen.formUnion(PhraseSlot.silencePhrase.stockSpellings(for: PhraseSlot.silencePhrase.defaultText).map(PhraseList.key))
            }
        }
        return (existing + additions).filter { seen.insert(PhraseList.key($0)).inserted }
    }
    func addedStockSpellings(for text: String) -> [String] {
        Self.stockSpellingAdditions[self]?[PhraseList.key(text)] ?? []
    }
    // Literal recognition forms keyed to shipped trigger text. A row must exist in the
    // current configuration before its forms participate, and deleting it stays effective.
    private static let stockSpellingAdditions: [Self: [String: [String]]] = {
        let right = ["Write", "Writ", "Rite", "Wright"]
        var rows: [Self: [String: [String]]] = [
            .wakePhrase: ["Hello Chat": ["Hello Shat"], "Hey Chat": ["Hey Chad", "Hay Chat", "Hey Chatt"],
                          "Start chat": ["Start chatt", "Start the chat"]],
            .sleepPhrase: ["Goodbye Chat": ["Good buy Chat", "Goodbye Chatt", "Goodbye Charts"], "End chat": ["End chatt", "End the chat"]],
            // OI-187: Chat forms belong to the combined owner; mic forms stay with the microphone.
            // PhraseList.upgradeChatAudioCommands moves saved rows the same way. — Claude Opus 5.5
            // Ethan's optional “the” is a finite spelling of the command words only. Never
            // strip it from app names, chat titles, custom phrases or the recognizer's text.
            // Ethan's mute targets: “voice” means the mic, “speaker” playback,
            // and “Chat” both. “Silence Voice” is still its own playback command.
            .mutePhrase: ["Mute mic": ["Mute Mike", "Mute the mic", "Mute microphone", "Mute the microphone", "Mute voice", "Mute the voice"]],
            .unmutePhrase: ["Unmute mic": ["Unmute Mike", "Unmute the mic", "Unmute microphone", "Unmute the microphone", "Unmute voice", "Unmute the voice"]],
            .muteChatPhrase: ["Mute Chat": ["Mute Chatt", "Mute the Chat"]],
            .unmuteChatPhrase: ["Unmute Chat": ["Unmute Chatt", "Unmute the Chat"]],
            .silentPhrase: ["Silence Voice": ["Silence the Voice"], "Silent Chat": ["Silent Chatt", "Silent the Chat"], "Mute speakers": ["Mute the speakers", "Mute speaker", "Mute the speaker"],
                            "Silent speakers": ["Silent the speakers"], "Silent speaker": ["Silent the speaker"],
                            // Keep “shush” and its repeated-h transcriptions in one editable dictionary,
                            // bounded by the existing 120-character spelling limit. No global fuzzy rule. — GPT-6.1 Sol
                            "Shush": ["Shoosh", "Shut up", "Be quiet"] + (2...119).map { "S" + String(repeating: "h", count: $0) }
                                + (2...116).map { "Shus" + String(repeating: "h", count: $0) }],
            .silencePhrase: ["Silence Chat": ["Silence Chatt", "Silence the Chat"], "Silence speakers": ["Silence the speakers"],
                             "Silence speaker": ["Silence the speaker"]],
            .unsilencePhrase: ["Unsilence Voice": ["Unsilence the Voice"], "Unsilence Chat": ["Unsilence Chatt", "Unsilenced shot", "Unmute speakers", "Unmute speaker", "Unmute the speakers", "Unmute the speaker"], "Unsilent speakers": ["Unsilent the speakers"],
                               "Unsilent speaker": ["Unsilent the speaker"], "Unsilence speakers": ["Unsilence the speakers", "Unsilenced speakers", "Unsilenced the speakers"],
                               "Unsilence speaker": ["Unsilence the speaker", "Unsilenced speaker", "Unsilenced the speaker"]],
            .pauseVideoPhrase: ["Pause video": ["Pause vid", "Paws vid"]],
            .playVideoPhrase: ["Play video": ["Play vid", "Play a video", "Resume the video", "Resume this video", "Resume video"]],
            .rewindVideoPhrase: ["Rewind video": ["Rewind the video", "Rewind this video", "Rewind vid"]],
            // Ethan's requested “pose music” spelling joins this spelling owner only; an explicit
            // saved dictionary, custom primary or disabled row keeps precedence. Fixtures PM-01/PM-N*
            // in Tests/Fixtures/CommandRegressions.json. — Claude Opus 5.5
            .pauseMusicPhrase: ["Pause music": ["Pause the music", "Paws music", "Paws the music", "Pose music"]],
            .playMusicPhrase: ["Play music": ["Play the music", "Resume music", "Resume the music"]],
            // Ethan's requested “Spot a five volume” and “Spot of five volume” join this stock
            // spelling owner only, like the other added forms: a saved dictionary, deleted row,
            // disabled matching or another action's exact trigger keeps precedence. The value is
            // still parsed after the whole spelling, so “five” is never the level. Fixtures:
            // SPOT-R9 in Tests/ValueOwnershipTests.swift. — Claude Opus 5.5
            // R10: “Support five volume” and “Spot five volume” are two more recovered recognizer
            // forms of the same request, authorized by Ethan via root, under the same precedence.
            // Literal policy: each counts wherever it occurs with a valid amount. — Claude Opus 5.5
            .spotifyVolumePhrase: ["Spotify volume": ["Spotify volume to", "Set Spotify volume", "Set Spotify volume to", "Set the Spotify volume", "Set the Spotify volume to", "Spot ify volume",
                                                      "Spot a five volume", "Spot of five volume",
                                                      "Support five volume", "Spot five volume"]],
            .nextTrackPhrase: ["Next track": ["Next song", "Skip track", "Skip song"]],
            .backPhrase: ["Go back": []],
            .forwardPhrase: ["Go forward": ["Go forth"]],
            .lightBrightnessPhrase: ["Set light brightness": ["Set the light brightness", "Set lights brightness"],
                                     "Light brightness": ["Lights brightness"]],
            .lightColourPhrase: ["Set light colour": ["Set light color", "Set the light colour", "Set the light color", "Set lights colour", "Set lights color"],
                                 "Light colour": ["Light color", "Lights colour", "Lights color"]],
            .youtubeVolumePhrase: ["YouTube volume": ["YouTube volume to", "Set YouTube volume", "Set YouTube volume to", "Set the YouTube volume", "Set the YouTube volume to", "You tube volume"],
                                   "Video volume": ["Video volume to", "Set video volume", "Set video volume to", "Set the video volume", "Set the video volume to"]],
            .outputVolumePhrase: ["Set volume": ["Set volume to", "Set the volume", "Set the volume to", "Change volume", "Change volume to", "System volume", "Computer volume"]],
            .switchAppPhrase: ["Switch app": ["Switch apps", "Switch the app"], "Switch up": ["Switch upp"],
                               "Switch to": ["Switch too"]],
            .openAppPhrase: ["Open app": ["Open apps", "Open the app"], "Show app": ["Show apps", "Show the app"],
                             "Show me": ["Show mee"]],
            .zoomInPhrase: ["Zoom in": ["Zoom inn", "Zoom it in"]],
            .zoomOutPhrase: ["Zoom out": ["Zoom it out", "Zoom back out"]],
            .setSpeedPhrase: ["Set speed": ["Set speed to", "Set the speed", "Set the speed to"]],
            // OI-178/OI-186 (Chrome Zoom): Ethan's absolute “Zoom N” and “Set zoom N” forms, as stock
            // spellings of the one Set zoom trigger (like Set speed's), so they share its sound,
            // repeat choice and on/off switch, and a saved dictionary, deleted row or another
            // action's exact phrase keeps precedence. A bare “Zoom” never takes “Zoom in”/“Zoom out”:
            // the shared resolver gives a longer complete phrase the words it contains
            // (DirectCommandSequence.resolve, “A longer complete target owns its prefix”), and the
            // value parser needs a number right after the trigger, so “Zoom in 20” is never Set zoom.
            // — Claude Opus 5.5
            .setZoomPhrase: ["Set zoom": ["Set zoom to", "Set the zoom", "Set the zoom to"], "Zoom": ["Zoom to"]],
            .showVoicePhrase: ["Show voice": ["Show the voice", "Show the voice chat", "Show voice chat", "Show Codex Voice",
                                              "Sho voice"]],
            .showChatPhrase: ["Show chat": ["Show the chat"]],
            // “Chrome right half” was transcribed as “Chrome write half”.
            // Keep these complete suffixes local to window sizing. Never rewrite
            // “write” in dictation, an app name or another command.
            .rightHalfPhrase: ["Right half": right.map { $0 + " half" },
                               "Window right": right.map { "Window " + $0 }],
            .showTranscriptionPhrase: ["Show live transcription": ["Show the live transcription", "Show life transcription", "Show the life transcription"]],
            .agentFlowPhrase: ["Start Agent Flow": ["Start Agents flow", "Start Agentflow", "Start Agent flo", "Start Asian flow"]],
            .stopAgentFlowPhrase: ["Stop Agent Flow": ["Stop Agents flow", "Stop Agentflow", "Stop Agent flo", "Stop Asian flow"]],
            .sendAgentFlowPhrase: ["Send Agent Flow": ["Send Agents flow", "Send Agentflow", "Send Agent flo"]],
            // The prefix's spellings also extend every named-microphone phrase. The retired
            // stock text keeps its forms for anyone who re-adds it as a row. — Claude Opus 5.5
            .switchInputPhrase: ["Switch input": ["Switch the input", "Switch microphone", "Switch the microphone", "Switch mic", "Switch the mic", "Change input", "Change the input"],
                                 "Switch input headset": ["Switch input to headset", "Switch microphone to headset"]],
        ]
        for (slot, number, numeral) in [(Self.rewindFivePhrase, "five", "5"), (.rewindTenPhrase, "ten", "10")] {
            rows[slot] = [
                "Rewind video \(number) seconds": ["Rewind video \(number) secs", "Rewind video by \(number) seconds"],
                "Rewind video \(numeral) seconds": ["Rewind video \(numeral) secs"],
                "Rewind \(number) seconds": ["Rewind \(number) secs", "Rewind by \(number) seconds", "Skip back \(number) seconds"],
                "Rewind \(numeral) seconds": ["Rewind \(numeral) secs"],
                "Rewind the video \(number) seconds": ["Rewind the video \(number) secs"],
                "Rewind the video \(numeral) seconds": ["Rewind the video \(numeral) secs"],
                "Go back \(number) seconds": ["Go back \(number) secs"],
                "Go back \(numeral) seconds": ["Go back \(numeral) secs"],
            ]
        }
        // Ethan's paired “unshush” uses the same bounded spelling family, with no
        // second fuzzy matcher or a live Voice toggle during configuration. — GPT-6.1 Sol
        rows[.unsilencePhrase, default: [:]]["Unshush"] = (rows[.silentPhrase]?["Shush"] ?? [])
            .filter { !["shutup", "bequiet"].contains(PhraseList.key($0)) }.map { "Un" + $0 }
            .filter { $0.count <= 120 }
        // Ethan's “un-shut up”, including ASR's “U N” split, restores the same
        // Voice speaker channel. Keep it in Unshush's editable spelling owner. — GPT-6.1 Sol
        rows[.unsilencePhrase, default: [:]]["Unshush", default: []] +=
            ["Unshut up", "Un shut up", "U N shut up"] + PhraseMatcher.dePrefixes.map { $0 + " shut up" }
        return rows.mapValues { forms in Dictionary(uniqueKeysWithValues: forms.map { (PhraseList.key($0.key), $0.value) }) }
    }()
    func savedValue(in defaults: UserDefaults = .standard) -> String {
        guard let saved = defaults.string(forKey: rawValue) else { return defaultText }
        // Standardize only the old shipped lowercase audio defaults. Custom text stays verbatim.
        return !ending && self != .wakePhrase && saved == defaultText.lowercased() ? defaultText : saved
    }
    // The command each section requests. Silent/Silence and, since Ethan's 14 November 2026
    // decision, Switch app/Open app are two sections for one action; each keeps its own sound.
    var action: PhraseAction {
        switch self {
        case .wakePhrase: return .wake
        case .sleepPhrase: return .end
        case .mutePhrase: return .muteMicrophone
        case .unmutePhrase: return .unmuteMicrophone
        case .silentPhrase, .silencePhrase: return .silenceSpeakers
        case .unsilencePhrase: return .unsilenceSpeakers
        case .muteChatPhrase: return .muteChat
        case .unmuteChatPhrase: return .unmuteChat
        case .pauseVideoPhrase: return .pauseVideo
        case .playVideoPhrase: return .playVideo
        case .rewindVideoPhrase: return .rewind
        case .rewindFivePhrase: return .rewindFive
        case .rewindTenPhrase: return .rewindTen
        case .pauseMusicPhrase, .playMusicPhrase: return .mediaPlayPause
        case .spotifyVolumePhrase: return .spotifyVolume
        case .outputVolumePhrase: return .outputVolume
        case .lightBrightnessPhrase: return .lightBrightness
        case .lightColourPhrase: return .lightColour
        case .youtubeVolumePhrase: return .youtubeVolume
        case .nextTrackPhrase: return .nextTrack
        case .backPhrase: return .back
        case .forwardPhrase: return .forward
        case .switchAppPhrase, .openAppPhrase: return .app
        case .switchInputPhrase: return .switchInput
        case .leftHalfPhrase, .rightHalfPhrase, .topHalfPhrase, .bottomHalfPhrase, .fullWindowPhrase: return .windowSnap
        case .zoomInPhrase: return .zoomIn
        case .zoomOutPhrase: return .zoomOut
        case .setZoomPhrase: return .setZoom
        case .showVoicePhrase: return .showVoice
        case .showChatPhrase: return .showChat
        case .showTranscriptionPhrase: return .showTranscription
        case .agentFlowPhrase: return .agentFlow
        case .stopAgentFlowPhrase: return .stopAgentFlow
        case .sendAgentFlowPhrase: return .sendAgentFlow
        case .codexWidthHalfPhrase, .codexWidePhrase: return .codexWidth
        case .setSpeedPhrase: return .setSpeed
        }
    }
}

// Ethan’s two horizontal Codex presets share one editor, while each phrase keeps its cue. — GPT-6.1 Sol
enum CodexWidthPreset: String, CaseIterable {
    case half, wide
    var slot: PhraseSlot { self == .half ? .codexWidthHalfPhrase : .codexWidePhrase }
}

enum PhraseAction: String, CaseIterable {
    case wake, end, muteMicrophone, unmuteMicrophone, silenceSpeakers, unsilenceSpeakers, pauseVideo, playVideo, rewind, rewindFive, rewindTen, mediaPlayPause, spotifyVolume, outputVolume, youtubeVolume, lightBrightness, lightColour, nextTrack, back, forward, app, switchInput, zoomIn, zoomOut, showVoice, setSpeed, showTranscription, codexWidth, showChat
    case agentFlow, stopAgentFlow, sendAgentFlow, windowSnap
    case setZoom // OI-178/OI-186 absolute Chrome zoom (“Set zoom 150”). — Claude Opus 5.5
    case muteChat, unmuteChat // OI-187 combined microphone and speaker commands. — Claude Opus 5.5
    // Former “brackets Codex” scope stays on the microphone/speed rows. Ethan's
    // 28 November exact Voice titles already name call playback/start/end. — GPT-6.1 Sol
    var settingsTitle: String {
        switch self {
        case .wake: return PhraseSlot.wakePhrase.label
        case .end: return PhraseSlot.sleepPhrase.label
        case .muteMicrophone: return "Mute microphone (Codex Voice)"
        case .unmuteMicrophone: return "Unmute microphone (Codex Voice)"
        case .silenceSpeakers: return "Silence Voice"
        case .unsilenceSpeakers: return "Unsilence Voice"
        // Ethan's combined command names; channel scope is shared by Home and inventory.
        // Wording by Claude Sonnet 5.5, 11 December 2026; phrases stay unchanged.
        case .muteChat: return "Mute Chat (microphone and Voice sound)"
        case .unmuteChat: return "Unmute Chat (microphone and Voice sound)"
        case .pauseVideo: return "Pause video"
        case .playVideo: return "Play video"
        case .rewind: return "Rewind video"
        case .rewindFive: return "Rewind video 5 seconds"
        case .rewindTen: return "Rewind video 10 seconds"
        case .mediaPlayPause: return "Music"
        case .spotifyVolume: return "Spotify volume"
        case .outputVolume: return "Output volume"
        case .lightBrightness: return "Light brightness"
        case .lightColour: return "Light colour"
        case .youtubeVolume: return "YouTube volume"
        case .nextTrack: return "Next track"
        case .back: return "Back"
        case .forward: return "Forward"
        case .windowSnap: return "Size window"
        case .app: return "Switch app"
        case .switchInput: return "Switch input"
        case .zoomIn: return "Zoom in"
        case .zoomOut: return "Zoom out"
        case .setZoom: return "Set zoom"
        case .showVoice: return "Show Voice"
        case .showChat: return "Show chat"
        case .showTranscription: return "Show live transcription"
        case .agentFlow: return "Start Agent Flow"
        case .stopAgentFlow: return "Stop Agent Flow"
        case .sendAgentFlow: return "Send Agent Flow"
        case .codexWidth: return "Codex width"
        case .setSpeed: return "Set speed (Codex Voice)"
        }
    }
    var slots: [PhraseSlot] { PhraseSlot.allCases.filter { $0.action == self } }
}

// Ethan's "main list" is Home's distinct commands, including combined phrase groups.
// Derive this catalogue from the same groups as their editors so future phrase slots inherit an on/off choice. — GPT-6.1 Sol
struct HomeCommand: Identifiable, Equatable {
    let id: String
    let slots: [PhraseSlot]
    var title: String { slots.first?.settingsTitle ?? "Switch audio" }
    // Captions show saved phrases in order, even when the first repeats the fixed title.
    // Spellings stay in their own editor; this is not a second matching rule. — GPT-6.1 Sol
    func phrases(in configuration: PhraseConfiguration) -> [String] {
        slots.flatMap { configuration.rows[$0] ?? [] }.filter { !PhraseMatcher.words($0).isEmpty }
    }
    static let speakerOutput = HomeCommand(id: "speakerOutput", slots: [])
    // Ethan, 4 December 2026: “the start voice phrase should always be at the top … Put the
    // input, audio, and app things further down.” This replaces his 1 December audio/app-first
    // order. Voice (Start Voice Phrase first), video and music keep their order. The Mac group
    // follows, in its previous relative order (Switch audio, Switch input, Switch app), then
    // the other Mac commands. Home groups this catalogue by extension without changing recognition.
    // — Claude Opus 5.5
    private static func groups(_ slots: [PhraseSlot]) -> [HomeCommand] {
        PhraseSlot.settingsGroups(slots).compactMap { slots in slots.first.map { HomeCommand(id: $0.rawValue, slots: slots) } }
    }
    static let all: [HomeCommand] = groups(PhraseSlot.homeVoiceSlots + PhraseSlot.videoSlots + PhraseSlot.musicSlots)
        + [speakerOutput] + groups(PhraseSlot.homeAppSlots + PhraseSlot.homeDesktopSlots)
    static func containing(_ slot: PhraseSlot) -> HomeCommand? { all.first { $0.slots.contains(slot) } }
    static func forAction(_ action: String) -> HomeCommand? {
        if action == speakerOutput.id { return speakerOutput }
        let key = action == "app" ? PhraseSlot.switchAppPhrase.rawValue : (VoiceAudioAction(rawValue: action)?.slots.first?.rawValue ?? action)
        return PhraseSlot(rawValue: key).flatMap(containing)
    }
}

// Store only disabled identities; missing and future commands stay enabled without rewriting phrases or editor values. — GPT-6.1 Sol
struct CommandAvailability: Equatable {
    static let preferenceKey = "disabledCommands"
    // A group switch is temporary. “Remove” additionally hides the row.
    // Only disabledIDs controls recognition. Store the display annotation
    // with that record so an older app still knows not to listen.
    private static let hiddenPrefix = "removedFromHome:"
    private(set) var removedIDs = Set<String>()
    private(set) var disabledIDs: Set<String>
    init(disabledIDs: Set<String> = []) { self.disabledIDs = disabledIDs }
    static func load(from defaults: UserDefaults = .standard) -> Self {
        let stored = defaults.stringArray(forKey: preferenceKey) ?? []
        var value = Self(disabledIDs: Set(stored.filter { !$0.hasPrefix(hiddenPrefix) }))
        value.removedIDs = Set(stored.filter { $0.hasPrefix(hiddenPrefix) }.map {
            String($0.dropFirst(hiddenPrefix.count))
        }).intersection(value.disabledIDs)
        return value
    }
    func save(to defaults: UserDefaults = .standard) {
        if disabledIDs.isEmpty { defaults.removeObject(forKey: Self.preferenceKey) }
        else {
            let annotations = removedIDs.map { Self.hiddenPrefix + $0 }
            defaults.set((disabledIDs.sorted() + annotations).sorted(), forKey: Self.preferenceKey)
        }
    }
    func isEnabled(_ command: HomeCommand) -> Bool { !disabledIDs.contains(command.id) }
    func isEnabled(_ slot: PhraseSlot) -> Bool { !slot.isRetiredWindowPreset && (HomeCommand.containing(slot).map(isEnabled) ?? true) }
    mutating func setEnabled(_ value: Bool, for command: HomeCommand) {
        setEnabled(value, id: command.id)
    }
    mutating func setEnabled(_ value: Bool, id: String, remove: Bool = false) {
        if value {
            disabledIDs.remove(id)
            removedIDs.remove(id)
        } else {
            disabledIDs.insert(id)
            if remove { removedIDs.insert(id) }
        }
    }
}

// Ethan, 4 December 2026: “anything should allow the plural … check box on by default … in the
// settings of each phrase”. Plurals are on for every command except Start and End Voice Phrase.
// Ethan, 12 December: one app default and explicit per-command choices.
// Keep old opt-outs without freezing inherited values. Command availability
// stays independent of these derived forms. — GPT-6.3 Astra
struct CommandPlurals: Equatable {
    static let preferenceKey = "singularOnlyCommands"
    static let defaultKey = "commandPluralsEnabled"
    static let enabledKey = "explicitPluralCommands"
    var defaultEnabled = true
    private(set) var enabledIDs: Set<String> = []
    private(set) var disabledIDs: Set<String>
    init(disabledIDs: Set<String> = []) { self.disabledIDs = disabledIDs }
    static func load(from defaults: UserDefaults = .standard) -> Self {
        var settings = Self(disabledIDs: Set(defaults.stringArray(forKey: preferenceKey) ?? []))
        settings.defaultEnabled = defaults.object(forKey: defaultKey) as? Bool ?? true
        settings.enabledIDs = Set(defaults.stringArray(forKey: enabledKey) ?? []).subtracting(settings.disabledIDs)
        return settings
    }
    func save(to defaults: UserDefaults = .standard) {
        defaults.set(defaultEnabled, forKey: Self.defaultKey)
        if enabledIDs.isEmpty { defaults.removeObject(forKey: Self.enabledKey) }
        else { defaults.set(enabledIDs.sorted(), forKey: Self.enabledKey) }
        if disabledIDs.isEmpty { defaults.removeObject(forKey: Self.preferenceKey) }
        else { defaults.set(disabledIDs.sorted(), forKey: Self.preferenceKey) }
    }
    // Wake and End never take generated forms, so plurals add no new start or end trigger.
    static func applies(to command: HomeCommand) -> Bool {
        !command.slots.contains { $0.action == .wake || $0.action == .end }
    }
    static var eligible: [HomeCommand] { HomeCommand.all.filter(applies) }
    func choice(for command: HomeCommand) -> Bool? {
        if disabledIDs.contains(command.id) { return false }
        return enabledIDs.contains(command.id) ? true : nil
    }
    func isEnabled(_ command: HomeCommand) -> Bool { Self.applies(to: command) && (choice(for: command) ?? defaultEnabled) }
    func isEnabled(_ slot: PhraseSlot) -> Bool { !slot.isRetiredWindowPreset && (HomeCommand.containing(slot).map(isEnabled) ?? false) }
    mutating func setEnabled(_ value: Bool?, for command: HomeCommand) {
        guard Self.applies(to: command) else { return }
        enabledIDs.remove(command.id)
        disabledIDs.remove(command.id)
        if value == true { enabledIDs.insert(command.id) }
        if value == false { disabledIDs.insert(command.id) }
    }
}

// The plural rules, shared by phrase rows, their spellings, Switch audio prefixes, Switch input
// names' prefixes and (namePlural) the speaker and microphone names themselves.
// Ethan's “unmutes” also applies to a channel-qualified action. Inflect
// the command verb without changing the channel, app name or saved phrase.
enum PluralForms {
    // “headset”, “earbud” and “earphone” join the audio-device nouns for phrase rows such as
    // the retired “Switch input headset”.
    static let nouns: Set<String> = ["app", "application", "device", "earbud", "earphone", "headphone", "headset", "input",
                                     "mic", "microphone", "output", "song", "speaker", "tab", "track", "transcription", "vid", "video", "window"]
    private static let singularDeterminers: Set<String> = ["a", "an", "another", "each", "every", "one", "that", "this"]
    static func variants(of text: String) -> [String] {
        var forms = [plural(of: text)].compactMap { $0 }
        let words = PhraseMatcher.words(text)
        if words.count > 1, let first = words.first,
           ["unmute", "mute", "unsilence", "silence"].contains(first) {
            let form = ([first + "s"] + words.dropFirst()).joined(separator: " ")
            if form.count <= 120 { forms.append(form) }
        }
        return forms
    }
    static func plural(of text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = PhraseMatcher.words(trimmed)
        if words.count == 1 {
            // Repeated-h hushing noises are spelling variants, not hundreds of
            // new command words. Keep lexical “Shush” and “Unshush” available.
            guard !words[0].hasSuffix("hh") else { return nil }
            return namePlural(of: trimmed)
        }
        guard words.count >= 2, let last = words.last, nouns.contains(last),
              !singularDeterminers.contains(words[words.count - 2]) else { return nil }
        return appending("s", to: trimmed, replacingLast: false)
    }
    // Ethan, 5 December 2026, after H Chat heard “Switch audio headsets” and did nothing: “The
    // plural version of any word should trigger it.” Speaker and named-microphone names are
    // user-chosen, so no noun list can anticipate them. A name's last word takes its regular
    // English plural instead: Headset → Headsets, Head search → Head searches, Study → Studies.
    // The full command prefix must still be heard, so a name never becomes a command alone.
    // A last word that already ends in “s”, contains a digit, is a single letter or a number
    // word, or follows a singular determiner (“This computer”) stays as saved. Irregular
    // plurals are not guessed. Callers add the result only when no saved name, other command
    // or custom-script phrase already has those words. — Claude Opus 5.5
    static func namePlural(of name: String) -> String? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let words = PhraseMatcher.words(trimmed)
        guard let last = words.last, last.count >= 2, last.allSatisfy(\.isLetter), !last.hasSuffix("s"),
              CommandNumber.read([last], at: 0) == nil,
              words.count < 2 || !singularDeterminers.contains(words[words.count - 2]) else { return nil }
        if last.hasSuffix("y"), let before = last.dropLast().last, !"aeiou".contains(before) {
            return appending("ies", to: trimmed, replacingLast: true)
        }
        return appending(["x", "z", "ch", "sh"].contains(where: last.hasSuffix) ? "es" : "s", to: trimmed, replacingLast: false)
    }
    // Custom-script phrases are exact and user-owned. A generated form that appears inside one,
    // word for word, is withheld so a built-in plural never starts reserving that phrase.
    static func appears(_ text: String, inAny phrases: [String]) -> Bool {
        let words = PhraseMatcher.words(text)
        guard !words.isEmpty else { return false }
        return phrases.contains { phrase in
            let literal = PhraseMatcher.words(phrase)
            return literal.count >= words.count
                && (0...(literal.count - words.count)).contains { literal[$0..<($0 + words.count)].elementsEqual(words) }
        }
    }
    // Adds `suffix` after the last letter or digit, keeping trailing punctuation after it and
    // an upper-case ending upper case. `replacingLast` drops that last character first (y → ies).
    // — Claude Opus 5.5
    private static func appending(_ suffix: String, to trimmed: String, replacingLast: Bool) -> String? {
        guard let end = trimmed.unicodeScalars.lastIndex(where: { CharacterSet.alphanumerics.contains($0) }) else { return nil }
        let ending = trimmed.unicodeScalars[end]
        let upper = CharacterSet.uppercaseLetters.contains(ending) && ending.properties.changesWhenLowercased
        let split = trimmed.unicodeScalars.index(after: end)
        let stem = String(trimmed.unicodeScalars[..<(replacingLast ? end : split)])
        let plural = stem + (upper ? suffix.uppercased() : suffix) + String(trimmed.unicodeScalars[split...])
        return plural.count <= 120 ? plural : nil
    }
}

// One editor lease across Home and Settings; the edited row stays put until its sheet closes. — GPT-6.1 Sol
struct CommandEditorRequest: Identifiable, Equatable {
    enum Origin: Equatable { case home, settings }
    let command: HomeCommand
    let origin: Origin
    var id: String { command.id }
}

// Ethan's extra phrases (14 November 2026): each section keeps its saved main phrase and can list
// more explicit phrases below it. Typing "Open app / Switch app" is another way to add rows.
struct PhraseRow: Identifiable, Equatable {
    let id: UUID
    var text: String
    init(_ text: String, id: UUID = UUID()) { self.id = id; self.text = text }
}

enum PhraseList {
    static let defaultsKey = "phraseAliases"
    static let editableShortFormsKey = "appShortFormsAreEditable"
    static let outputVolumeShortPhraseDefaultsKey = "outputVolumeShortPhrase20261207"
    private static let speakerSpeakDefaultsKey = "speakerSpeakPhrase20261219"
    private static let windowDirectionDefaultsKey = "windowDirectionDefaults20261224"
    private static let hueShortDefaultsKey = "hueLightShortPhrases20261224"
    private static let speakerSilenceDefaultsKey = "speakerSilencePhrase20261222"
    static let outputVolumePrimaryDefaultsKey = "outputVolumePrimary20261208"
    // Ethan: saying the name in conversation must not start a recording.
    // Only the formerly shipped bare forms are retired. A saved empty dictionary
    // still means no alternatives. Never rewrite a different app or command.
    static func upgradeAgentFlow(in defaults: UserDefaults) {
        let slot = PhraseSlot.agentFlowPhrase
        let bare = Set(["Agent Flow", "Agents flow", "Agentflow", "Agent flo", "Asian flow"].map(key))
        let old = defaults.string(forKey: slot.rawValue)
        if let old, bare.contains(key(old)) { defaults.set(slot.defaultText, forKey: slot.rawValue) }
        if var aliases = defaults.object(forKey: defaultsKey) as? [String: [String]],
           let rows = aliases[slot.rawValue] {
            let primary = key(slot.savedValue(in: defaults))
            let kept = rows.filter { !bare.contains(key($0)) && key($0) != primary }
            if kept != rows {
                aliases[slot.rawValue] = kept
                defaults.set(aliases, forKey: defaultsKey)
            }
        }
        guard var dictionaries = defaults.dictionary(forKey: "phraseDictionaries") as? [String: [String]] else { return }
        let original = dictionaries
        let previous = slot.rawValue + ":" + key(slot.defaultText)
        if let chosen = dictionaries.removeValue(forKey: previous) { dictionaries[slot.rawValue] = chosen }
        for name in Array(dictionaries.keys) where name == slot.rawValue || name.hasPrefix(slot.rawValue + ":") {
            dictionaries[name] = dictionaries[name]?.filter { !bare.contains(key($0)) && (name != slot.rawValue || !slot.isDefault($0)) }
        }
        if original != dictionaries { defaults.set(dictionaries, forKey: "phraseDictionaries") }
    }
    // Store each batch once. A deleted row stays deleted when a later version adds defaults.
    // Returns the Chat audio split's refused pairs (OI-187) so the caller can log them;
    // existing callers ignore it. — Claude Opus 5.5
    @discardableResult
    static func seedDefaults(in defaults: UserDefaults, customPhrases: [String]? = [], conflictsWithSpeaker: (PhrasePattern) -> Bool = { _ in false }) -> [String] {
        upgradeAgentFlow(in: defaults)
        upgradeOutputVolumePrimary(in: defaults, customPhrases: customPhrases, conflictsWithSpeaker: conflictsWithSpeaker)
        // First, while saved microphone values still carry the previous build's meaning.
        let refused = upgradeChatAudioCommands(in: defaults, customPhrases: customPhrases, conflictsWithSpeaker: conflictsWithSpeaker)
        upgradeVoiceNames(in: defaults, conflictsWithSpeaker: conflictsWithSpeaker)
        upgradeNavigationNames(in: defaults, conflictsWithSpeaker: conflictsWithSpeaker)
        let batches: [(key: String, additions: [(PhraseSlot, [String])])] = [
            ("phraseDefaults20261115", [(.wakePhrase, ["Hey Chat"]), (.sleepPhrase, ["Goodbye Chat"]),
                                       (.switchAppPhrase, ["Switch up", "Switch to", "Switch"])]),
            ("voiceStartEndAliases20261122", [(.wakePhrase, ["Start chat"]), (.sleepPhrase, ["End chat"])]),
            ("rewindVideoPhrases1", [
                (.rewindFivePhrase, ["Rewind video 5 seconds", "Rewind five seconds", "Rewind 5 seconds", "Rewind the video five seconds", "Rewind the video 5 seconds", "Go back five seconds", "Go back 5 seconds"]),
                (.rewindTenPhrase, ["Rewind video 10 seconds", "Rewind ten seconds", "Rewind 10 seconds", "Rewind the video ten seconds", "Rewind the video 10 seconds", "Go back ten seconds", "Go back 10 seconds"])]),
            ("mutePhraseDefaults20261118", [(.mutePhrase, ["Mute mic"]), (.silentPhrase, ["Mute speakers"])]),
            // “Silent speakers and unsilent speakers, or speaker singular” are Codex Voice
            // actions. They use the same directional controls and editable rows as Silent Chat.
            ("codexVoiceSpeakerPhrases20261121", [
                (.silentPhrase, ["Silent speakers", "Silent speaker"]),
                (.silencePhrase, ["Silence speakers", "Silence speaker"]),
                (.unsilencePhrase, ["Unsilent speakers", "Unsilent speaker", "Unsilence speakers", "Unsilence speaker"])]),
            // Ethan's "un-silence" and "unmute" restore Codex Voice speaker audio.
            // “Unmute Chat” now has a separate combined owner. — GPT-6.2 Sol
            ("codexVoiceSpeakerRestorePhrases20261124", [
                (.unsilencePhrase, ["Unmute speakers", "Unmute speaker", "Unsilence", "Unmute"])]),
            // Ethan, 20 November 2026: "Show app Codex", "Show Codex", "Show me Codex". Keep each prefix editable.
            // The short forms require an exact app name or spelling. Show voice has its own slot.
            ("appShowPrefixDefaults20261121", [(.openAppPhrase, ["Show app", "Show me", "Show", "Open"])]),
            // Add once after older rows; deletion and custom primary phrases stay effective. — GPT-6.1 Sol
            ("speakerShushPhrase20261127", [(.silentPhrase, ["Shush"])]),
            ("speakerUnshushPhrase20261128", [(.unsilencePhrase, ["Unshush"])]),
            ("voiceLegacyNames20261128", [(.silentPhrase, ["Silent Chat"]), (.unsilencePhrase, ["Unsilence Chat"])]),
            // Ethan’s “light brightness plus or minus a value” and “light colour”.
            (hueShortDefaultsKey, [(.lightBrightnessPhrase, ["Light brightness"]),
                                   (.lightColourPhrase, ["Light colour"])]),
            // An editable alias of the existing video-volume action; deletion stays effective. — Claude Opus 5.5
            ("videoVolumePhrase20261129", [(.youtubeVolumePhrase, ["Video volume"])]),
            // Ethan's “volume ten” / “volume plus ten” / “volume minus ten” reuse the
            // existing global system-output command and percentage grammar. An editable row
            // works with spellings off; this one-time batch preserves later removal. — GPT-6.1 Sol
            (outputVolumeShortPhraseDefaultsKey, [(.outputVolumePhrase, ["Volume"])]),
            ("speakerNoShutUpPhrase20261202", [(.unsilencePhrase, ["No shut up"])]),
            // Ethan's “speak again” is one more editable phrase for the same
            // Voice-output action. Keep the existing un-shut-up spellings,
            // custom primaries, deletions and microphone command separate.
            // — GPT-6.1 Sol
            ("speakerSpeakAgainPhrase20261206", [(.unsilencePhrase, ["Speak again"])]),
            // Ethan’s “Speak” means the same as “unshut up”. An independent row
            // also works with alternate spellings off, and can be removed without
            // changing “Speak again”. The Voice microphone has a separate owner.
            (speakerSpeakDefaultsKey, [(.unsilencePhrase, ["Speak"])]),
            // Ethan's standalone “Silence” is speaker-only, the counterpart to “Speak”. — GPT-6.3 Astra
            (speakerSilenceDefaultsKey, [(.silencePhrase, ["Silence"])]),
            ("switchInputPhrases20261203", [(.switchInputPhrase, ["Switch input"])]),
            // Both requested absolute forms are editable rows and work with spellings off.
            // A later deleted row stays deleted; this is not a second phrase source. — GPT-6.1 Sol
            ("setZoomShortPhrase20261209", [(.setZoomPhrase, ["Zoom"])]),
            ("windowSizeDefaults20261220", [(.fullWindowPhrase, ["Fullscreen", "Full screen"])]),
            // “Codex window right” selects the same action as “Codex right half”.
            // Seed once so removing a phrase or editing it survives a restart.
            (windowDirectionDefaultsKey, [(.leftHalfPhrase, ["Window left"]), (.rightHalfPhrase, ["Window right"]),
                                          (.topHalfPhrase, ["Window top"]), (.bottomHalfPhrase, ["Window bottom"]),
                                          (.fullWindowPhrase, ["Window full", "Window full screen", "Window fullscreen"])])
        ]
        for batch in batches where !defaults.bool(forKey: batch.key) {
            let saved = defaults.object(forKey: defaultsKey)
            var rows = decode(saved)
            let dictionaries = defaults.dictionary(forKey: "phraseDictionaries") as? [String: [String]] ?? [:]
            var seen = Set(PhraseSlot.allCases.flatMap { slot in
                let phrases = [slot.savedValue(in: defaults)] + (rows[slot] ?? [])
                return phrases + phrases.flatMap { dictionaries[slot.spellingKey(for: $0)] ?? [] }
            }.map(key))
            if [outputVolumeShortPhraseDefaultsKey, speakerSpeakDefaultsKey, speakerSilenceDefaultsKey, hueShortDefaultsKey, windowDirectionDefaultsKey].contains(batch.key) {
                // An existing custom script keeps its exact phrase. Unknown custom-file state
                // defers this batch until the normal loader can establish those owners.
                guard let customPhrases else { continue }
                seen.formUnion(customPhrases.map(key))
            }
            for (slot, phrases) in batch.additions where slot.isDefault(slot.savedValue(in: defaults)) {
                // The two speaker trigger families share a panel. Respect a customized primary in either.
                if slot.action == .silenceSpeakers && !slot.action.slots.allSatisfy({ $0.isDefault($0.savedValue(in: defaults)) }) { continue }
                // Switch app and Open app also share one panel.
                if slot == .openAppPhrase && !PhraseSlot.switchAppPhrase.isDefault(PhraseSlot.switchAppPhrase.savedValue(in: defaults)) { continue }
                for phrase in phrases where !seen.contains(key(phrase)) {
                    let pattern = PhrasePattern(slot: slot, text: phrase, similar: false, dictionaries: .init())
                    guard !conflictsWithSpeaker(pattern) else { continue }
                    rows[slot, default: []].append(phrase)
                    seen.insert(key(phrase))
                }
            }
            defaults.set(encode(rows, preserving: saved), forKey: defaultsKey)
            if batch.key == "appShowPrefixDefaults20261121",
               PhraseSlot.openAppPhrase.isDefault(PhraseSlot.openAppPhrase.savedValue(in: defaults)),
               PhraseSlot.switchAppPhrase.isDefault(PhraseSlot.switchAppPhrase.savedValue(in: defaults)) {
                // If a longer custom speaker phrase blocked the Open row, keep the old
                // "Open Safari" shortcut. Its exact speaker phrase still owns its own words.
                defaults.set(seen.contains(key("Open")), forKey: editableShortFormsKey)
            }
            defaults.set(true, forKey: batch.key)
        }
        return refused
    }
    // OI-187 (Ethan, 7 December 2026): “Mute Chat” and “Unmute Chat” now set BOTH Voice channels
    // and own new slots. The microphone-only slots keep their saved keys, sounds and repeat
    // choices, and now default to “Mute mic” / “Unmute mic”. One pass per pair, before anything
    // reads the changed defaults:
    // - Established Chat forms (the shipped Chat text and its stock chat/chad/Chatt spellings)
    //   move from the microphone owner to the Chat owner with their Chat spellings. A microphone
    //   owner without a Chat form leaves the Chat command empty: a deleted trigger is never
    //   recreated.
    // - Microphone forms (mic, Mike, the mic, microphone) and unknown user spellings stay with the
    //   microphone owner. Promote an existing exact mic row or a due factory default only.
    //   Spellings always need an eligible mic dictionary. If none can hold the words without
    //   overriding an explicit empty list, defer this split. See PhraseListTests, OI-187.
    // - Dictionary keys are re-keyed for the changed default text. Unknown preference keys,
    //   explicit empty lists, edited primaries and every other slot are untouched.
    // - Explicit off choices (disabled, singular only, repeat off, sound off) carry to the Chat
    //   command, because it receives the former command's own words.
    // - When a speaker destination or an earlier row would claim a moved Chat form, the pair is
    //   refused: the microphone keeps its exact previous rows and spellings, Chat stays empty and
    //   the pair is returned for the caller to log.
    // Preserve explicit Chat edits, including empty rows. A saved primary alone cannot prove
    // companion writes finished. See PhraseListTests, “Chat audio split”. — Claude Opus 5.5, Codex
    static let chatAudioMigrationKey = "chatAudioCommands20261207"
    struct ChatAudioSplit {
        let microphone: PhraseSlot, chat: PhraseSlot
        let previousDefault: String
        let pendingStockBatch: String?
        // Literal FeedbackSounds cue keys; FeedbackSoundTests checks them against PhraseSlot.cue.
        let microphoneCue: String, chatCue: String
    }
    static let chatAudioSplits = [
        ChatAudioSplit(microphone: .mutePhrase, chat: .muteChatPhrase, previousDefault: "Mute Chat",
                       pendingStockBatch: "mutePhraseDefaults20261118", microphoneCue: "MicrophoneMuted", chatCue: "ChatMuted"),
        ChatAudioSplit(microphone: .unmutePhrase, chat: .unmuteChatPhrase, previousDefault: "Unmute Chat",
                       pendingStockBatch: nil, microphoneCue: "MicrophoneUnmuted", chatCue: "ChatUnmuted")]
    // Keep only the changed trigger and spelling rows in the existing migration marker while
    // applying the split. On an interrupted launch, reconstruct the original rows IN MEMORY for
    // entries that still equal our projection. Other edits and newly registered owners are read
    // afresh. No domain replacement, replay of unrelated preferences or second settings store.
    private struct ChatRows {
        typealias Rows = [String: [String]]
        var primaries: [String: String] = [:], aliases: Rows, dictionaries: Rows
        init(_ defaults: UserDefaults) {
            for split in chatAudioSplits {
                for slot in [split.microphone, split.chat] {
                    primaries[slot.rawValue] = defaults.string(forKey: slot.rawValue)
                }
            }
            aliases = defaults.dictionary(forKey: defaultsKey) as? Rows ?? [:]
            dictionaries = defaults.dictionary(forKey: "phraseDictionaries") as? Rows ?? [:]
        }
        var snapshot: Rows {
            var rows = primaries.mapValues { [$0] }
            for split in chatAudioSplits {
                for name in [split.microphone.rawValue, split.chat.rawValue] {
                    rows["alias." + name] = aliases[name]
                    for (id, list) in dictionaries where id == name || id.hasPrefix(name + ":") {
                        rows["list." + id] = list
                    }
                }
            }
            return rows
        }
        mutating func recover(_ pending: [String: Rows]) {
            guard let old = pending["from"], let new = pending["to"] else { return }
            let live = snapshot
            for id in Set(old.keys).union(new.keys) where live[id] == new[id] {
                let components = id.split(separator: ".", maxSplits: 1).map(String.init)
                guard let name = components.last, chatAudioSplits.contains(where: { split in
                    [split.microphone.rawValue, split.chat.rawValue].contains { name == $0 || name.hasPrefix($0 + ":") }
                }) else { continue }
                if id == "alias." + name { aliases[name] = old[id] }
                else if id == "list." + name { dictionaries[name] = old[id] }
                else if id == name { primaries[name] = old[id]?.first }
            }
        }
    }
    private static func upgradeChatAudioCommands(in defaults: UserDefaults, customPhrases: [String]?,
                                                  conflictsWithSpeaker: (PhrasePattern) -> Bool) -> [String] {
        let state = defaults.object(forKey: chatAudioMigrationKey)
        guard state as? Bool != true else { return [] }
        let live = ChatRows(defaults)
        var original = live
        if let pending = state as? [String: ChatRows.Rows] { original.recover(pending) }
        var result = original
        var dictionaries = original.dictionaries
        let originalAvailability = CommandAvailability.load(from: defaults), originalPlurals = CommandPlurals.load(from: defaults)
        var availability = originalAvailability, plurals = originalPlurals
        var refused: [String] = [], inherited: [String: Any] = [:]
        for split in chatAudioSplits {
            let mic = split.microphone, chat = split.chat, oldDefault = split.previousDefault
            let chatKeys = Set(([chat.defaultText] + chat.stockSpellings(for: chat.defaultText)).map(key))
            let existingChat = original.primaries[chat.rawValue]
            let oldAliases = original.aliases[mic.rawValue] ?? []
            let existingAliases = original.aliases[chat.rawValue]
            // A newer, explicitly edited or cleared Chat primary wins. A lone stock primary can
            // also be a cut between the earlier seed's primary and its companion writes.
            let editedChat = existingChat.map { !chatKeys.contains(key($0)) } ?? false
            let implicitMic = editedChat && original.primaries[mic.rawValue] == nil && oldAliases.isEmpty &&
                dictionaries[mic.rawValue] == nil && dictionaries[mic.rawValue + ":" + key(mic.defaultText)] == nil
            let oldPrimary = original.primaries[mic.rawValue] ?? (implicitMic ? mic.defaultText : oldDefault)
            // The previous build keyed the bare slot to its Chat default text.
            let previous = result, previousLists = dictionaries
            let bare = dictionaries.removeValue(forKey: mic.rawValue)
            let oldMicKey = mic.rawValue + ":" + key(mic.defaultText)
            // If the earlier writer got as far as the new dictionary, that bare list already
            // belongs to the mic. A second re-key would orphan its explicit (even empty) list.
            let alreadyRekeyed = existingChat != nil && !chatKeys.contains(key(oldPrimary))
                && dictionaries[oldMicKey] == nil && (dictionaries[chat.rawValue] != nil
                    || !(bare ?? []).contains { chatKeys.contains(key($0)) })
            let oldChatDefaultEntries = alreadyRekeyed ? nil : bare
            let oldMicDefaultEntries = alreadyRekeyed ? bare : dictionaries.removeValue(forKey: oldMicKey)
            func oldEntries(_ text: String) -> [String]? {
                if key(text) == key(oldDefault) { return oldChatDefaultEntries }
                if key(text) == key(mic.defaultText) { return oldMicDefaultEntries }
                return dictionaries[mic.rawValue + ":" + key(text)]
            }
            // The previous build's stock forms of its Chat default, including Unmute's mic forms.
            let oldDefaultStock = chat.stockSpellings(for: chat.defaultText)
                + (mic == .unmutePhrase ? [mic.defaultText] + mic.stockSpellings(for: mic.defaultText) : [])
            let oldRows = ([oldPrimary] + oldAliases).filter { !key($0).isEmpty }
            var moved = oldRows.filter { chatKeys.contains(key($0)) }
            // Earlier unjournaled seed may have written both primaries but left the old bare
            // Chat dictionary and the now-promoted duplicate mic alias behind.
            let partialPrimary = existingChat.map(chat.isDefault) == true && mic.isDefault(oldPrimary)
                && moved.isEmpty && dictionaries[chat.rawValue] == nil
                && oldChatDefaultEntries?.contains(where: { chatKeys.contains(key($0)) }) == true
            if partialPrimary, let existingChat { moved = [existingChat] }
            let kept = oldAliases.filter { !key($0).isEmpty && !chatKeys.contains(key($0)) }
            let primaryMoved = chatKeys.contains(key(oldPrimary))

            // Resolve the other owners without our candidate first. Inserting the proposed
            // exact trigger first would hide their effective spellings, including plurals.
            var rows = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map { slot in
                (slot, [result.primaries[slot.rawValue] ?? slot.savedValue(in: defaults)] + (result.aliases[slot.rawValue] ?? []))
            })
            rows[mic] = []
            rows[chat] = []
            let others = PhraseConfiguration(rows: rows)
            let literals = customPhrases ?? []
            let effective = PhraseDictionaries(savedByTrigger: previousLists, active: others,
                                               plurals: originalPlurals, literalPhrases: literals)
            var claims = Set(literals.map(key))
            for slot in PhraseSlot.allCases where !slot.isRetiredWindowPreset {
                for phrase in others.phrases(for: slot) {
                    let id = slot.isDefault(phrase) ? key(phrase) : slot.spellingKey(for: phrase)
                    claims.insert(key(phrase))
                    claims.formUnion((effective[id] ?? slot.stockSpellings(for: phrase)).map(key))
                }
            }
            func claimedElsewhere(_ text: String, for slot: PhraseSlot) -> Bool {
                customPhrases == nil || claims.contains(key(text)) || PluralForms.appears(text, inAny: literals)
                    || conflictsWithSpeaker(PhrasePattern(slot: slot, text: text, similar: false, dictionaries: .init()))
            }
            // OI-187: spellings require Similar phrases even after the split. A saved
            // dictionary alone must never create an unconditional primary or alias. The
            // original Unmute factory and Mute's due stock batch still get their defaults.
            let micFormInUse = kept.contains(where: mic.isDefault)
                || (key(oldPrimary) == key(oldDefault) && oldChatDefaultEntries == nil &&
                    (split.pendingStockBatch.map { !defaults.bool(forKey: $0) } ?? true))
            // Chat owner: the moved rows in order, with only their Chat spellings.
            var extras: [String] = []
            for text in moved {
                guard let explicit = oldEntries(text) else { continue }
                let id = chat.spellingKey(for: text)
                if dictionaries[id] == nil { dictionaries[id] = explicit.filter { chatKeys.contains(key($0)) } }
                extras += explicit.filter { !key($0).isEmpty && !chatKeys.contains(key($0)) }
                if key(text) != key(oldDefault) { dictionaries[mic.rawValue + ":" + key(text)] = nil }
            }
            let chatPrimary = existingChat ?? moved.first ?? ""
            result.primaries[chat.rawValue] = chatPrimary
            var seenChat = Set(([chatPrimary] + (existingAliases ?? [])).map(key))
            if !editedChat && existingAliases != [] {
                let additions = moved.filter { seenChat.insert(key($0)).inserted }
                if !additions.isEmpty { result.aliases[chat.rawValue] = (existingAliases ?? []) + additions }
            }
            var primary = primaryMoved ? "" : oldPrimary
            var micAliases = kept
            if primaryMoved && micFormInUse && !claimedElsewhere(mic.defaultText, for: mic) {
                primary = mic.defaultText
            }
            // Promote, never duplicate, an existing exact row.
            if (primary != oldPrimary || existingChat != nil && mic.isDefault(primary)), !key(primary).isEmpty { micAliases.removeAll { key($0) == key(primary) } }
            if !implicitMic { result.primaries[mic.rawValue] = primary }
            // Re-key: the previous mic-default list is now the bare key; a dormant Chat list keeps
            // its text-specific key on the microphone owner.
            if let oldMicDefaultEntries { dictionaries[mic.rawValue] = oldMicDefaultEntries }
            if let oldChatDefaultEntries, !moved.contains(where: { key($0) == key(oldDefault) }) {
                dictionaries[mic.rawValue + ":" + key(oldDefault)] = oldChatDefaultEntries
            }
            // Retain exact rows. Add spellings to one active microphone dictionary, preferring
            // its primary and then its aliases. An explicit [] excludes that owner from a merge.
            let micRows = ([primary] + micAliases).filter { !key($0).isEmpty }
            let eligible = micRows.filter { !claimedElsewhere($0, for: mic) }
            let represented = Set((eligible + eligible.flatMap { dictionaries[mic.spellingKey(for: $0)] ?? [] }).map(key))
            let missing = extras.filter { !represented.contains(key($0)) }
            let destination = eligible.first { dictionaries[mic.spellingKey(for: $0)] != [] }
            let needsOwner = !missing.isEmpty && destination == nil
            if !missing.isEmpty, let destination {
                let destinationKey = mic.spellingKey(for: destination)
                let wasRow = oldRows.contains { key($0) == key(destination) }
                var list = dictionaries[destinationKey] ?? (wasRow ? mic.stockSpellings(for: destination) : [])
                var seen = Set(list.map(key))
                for entry in missing where seen.insert(key(entry)).inserted { list.append(entry) }
                dictionaries[destinationKey] = list
            }
            if micAliases != oldAliases { result.aliases[mic.rawValue] = micAliases.isEmpty ? nil : micAliases }
            // Validate what will actually be active, including hydrated defaults, plurals
            // and alternate forms, against the pre-existing claims. An exact new primary
            // may otherwise silently suppress a different owner's saved spelling.
            rows[mic] = [primary] + micAliases
            rows[chat] = [chatPrimary] + (result.aliases[chat.rawValue] ?? [])
            let projected = PhraseConfiguration(rows: rows)
            var projectedPlurals = plurals
            if let command = HomeCommand.containing(chat), plurals.disabledIDs.contains(mic.rawValue) {
                projectedPlurals.setEnabled(false, for: command)
            }
            // A newly promoted mic primary may add stock variants the old configuration
            // never had. Withhold conflicting additions without rewriting a saved list.
            if primaryMoved, mic.isDefault(primary), dictionaries[mic.rawValue] == nil {
                let stock = mic.stockSpellings(for: primary)
                let safe = stock.filter { !claimedElsewhere($0, for: mic) }
                if stock != safe { dictionaries[mic.rawValue] = safe }
            }
            let forms = PhraseDictionaries(savedByTrigger: dictionaries, active: projected,
                                           plurals: projectedPlurals, literalPhrases: literals)
            let conflict = moved.contains { text in
                guard projected.phrases(for: chat).contains(where: { key($0) == key(text) }) else { return !editedChat }
                let id = chat.isDefault(text) ? key(text) : chat.spellingKey(for: text)
                let list = dictionaries[chat.spellingKey(for: text)] ?? chat.stockSpellings(for: text)
                return ([text] + list + (forms[id] ?? [])).contains { claimedElsewhere($0, for: chat) }
            } || extras.contains { claimedElsewhere($0, for: mic) }
            if conflict || needsOwner {
                result = previous
                dictionaries = previousLists
                dictionaries[mic.rawValue] = nil
                dictionaries[oldMicKey] = nil
                // Keep the previous microphone behaviour exactly; the Chat command starts empty.
                refused.append(chat.rawValue)
                result.primaries[mic.rawValue] = partialPrimary ? oldDefault : oldPrimary
                result.primaries[chat.rawValue] = partialPrimary ? "" : (existingChat ?? "")
                if partialPrimary, !oldAliases.contains(where: mic.isDefault) {
                    result.aliases[mic.rawValue] = [oldPrimary] + oldAliases
                }
                let hasOldDefaultRow = oldRows.contains(where: { key($0) == key(oldDefault) })
                let previousForms = oldChatDefaultEntries ?? (hasOldDefaultRow ? oldDefaultStock : nil)
                if let previousForms { dictionaries[mic.rawValue + ":" + key(oldDefault)] = previousForms }
                if let oldMicDefaultEntries { dictionaries[mic.rawValue] = oldMicDefaultEntries }
                continue
            }
            // The former command's explicit off choices also apply to its own moved words.
            if let command = HomeCommand.containing(chat) {
                if availability.disabledIDs.contains(mic.rawValue) { availability.setEnabled(false, for: command) }
            }
            plurals = projectedPlurals
            let repeatKey = CommandRepetition.preferencePrefix + chat.rawValue
            if defaults.object(forKey: repeatKey) == nil,
               defaults.object(forKey: CommandRepetition.preferencePrefix + mic.rawValue) as? Bool == false {
                inherited[repeatKey] = false
            }
            let cueKey = "commandSound." + split.chatCue
            if defaults.object(forKey: cueKey) == nil, defaults.string(forKey: "commandSound." + split.microphoneCue) == "off" {
                inherited[cueKey] = "off"
            }
        }
        result.dictionaries = dictionaries
        let old = original.snapshot, projected = result.snapshot
        let changed = Set(old.keys).union(projected.keys).filter { old[$0] != projected[$0] }
        defaults.set(["from": old.filter { changed.contains($0.key) },
                      "to": projected.filter { changed.contains($0.key) }], forKey: chatAudioMigrationKey)
        // Inherit opt-outs first. They are additive and independently idempotent. Never use a
        // partially saved Chat primary as a completion marker. — Codex, OI-187
        if availability != originalAvailability { availability.save(to: defaults) }
        if plurals != originalPlurals { plurals.save(to: defaults) }
        for id in inherited.keys.sorted() { defaults.set(inherited[id], forKey: id) }
        if live.aliases != result.aliases { defaults.set(result.aliases, forKey: defaultsKey) }
        if live.dictionaries != dictionaries { defaults.set(dictionaries, forKey: "phraseDictionaries") }
        for split in chatAudioSplits {
            for slot in [split.microphone, split.chat] where live.primaries[slot.rawValue] != result.primaries[slot.rawValue] {
                defaults.set(result.primaries[slot.rawValue], forKey: slot.rawValue)
            }
        }
        // An unreadable registry is a temporary missing ownership proof. Keep the projection
        // record for a later verified read, rather than permanently treating our blank rows as
        // deliberate user deletions. Explicit divergent edits still win during recovery.
        if customPhrases != nil { defaults.set(true, forKey: chatAudioMigrationKey) }
        return refused
    }
    // Ethan now requires “go” before Back/Forward, with “go forth” as a spelling.
    // Upgrade only factory primaries and their old factory alternatives. Explicit custom
    // commands, dictionaries, sound/repeat settings and unknown preference keys survive. — GPT-6.1 Sol
    private static func upgradeNavigationNames(in defaults: UserDefaults, conflictsWithSpeaker: (PhrasePattern) -> Bool) {
        let migration = "navigationGoNames20261129"
        guard !defaults.bool(forKey: migration) else { return }
        defer { defaults.set(true, forKey: migration) }
        let saved = defaults.object(forKey: defaultsKey)
        var aliases = decode(saved)
        var dictionaries = defaults.dictionary(forKey: "phraseDictionaries") as? [String: [String]] ?? [:]
        let rows = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map { ($0, [$0.savedValue(in: defaults)] + (aliases[$0] ?? [])) })
        let configuration = PhraseConfiguration(rows: rows)
        let activeDictionaries = PhraseDictionaries(savedByTrigger: dictionaries, active: configuration)
        for (slot, old, retired) in [(PhraseSlot.backPhrase, "Back", ["Back", "Navigate back"]),
                                     (.forwardPhrase, "Forward", ["Forward", "Forth", "Navigate forward"])] {
            let primary = defaults.string(forKey: slot.rawValue)
            guard primary == nil || key(primary!) == key(old) else { continue }
            let obsolete = Set(retired.map(key))
            if let values = aliases[slot] { aliases[slot] = values.filter { !obsolete.contains(key($0)) } }
            if let values = dictionaries[slot.rawValue] {
                dictionaries[slot.rawValue] = values.filter { !obsolete.contains(key($0)) }
            }
            let pattern = PhrasePattern(slot: slot, text: slot.defaultText, similar: false, dictionaries: .init())
            let occupied = PhraseSlot.allCases.filter { $0.action != slot.action }.contains { other in
                configuration.phrases(for: other).contains { text in
                    PhrasePattern(slot: other, text: text, similar: true, dictionaries: activeDictionaries).kind(for: slot.defaultText) != nil
                }
            }
            // A conflicting existing command retains its words; do not fall back to bare navigation.
            defaults.set(occupied || conflictsWithSpeaker(pattern) ? "" : slot.defaultText, forKey: slot.rawValue)
        }
        defaults.set(encode(aliases, preserving: saved), forKey: defaultsKey)
        if !dictionaries.isEmpty { defaults.set(dictionaries, forKey: "phraseDictionaries") }
    }
    // Rename only the original factory primary, never a custom/empty phrase. Existing exact
    // phrases, dictionaries and physical-output commands keep ownership of any collision.
    // Stock spelling overrides remain attached to the legacy row as well. — GPT-6.1 Sol
    private static func upgradeVoiceNames(in defaults: UserDefaults, conflictsWithSpeaker: (PhrasePattern) -> Bool) {
        let migration = "voicePrimaryNames20261128"
        guard !defaults.bool(forKey: migration) else { return }
        defer { defaults.set(true, forKey: migration) }
        var aliases = decode(defaults.object(forKey: defaultsKey))
        var dictionaries = defaults.dictionary(forKey: "phraseDictionaries") as? [String: [String]] ?? [:]
        var rows = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map { slot in
            (slot, [defaults.string(forKey: slot.rawValue) ?? slot.previousVoiceDefault ?? slot.defaultText] + (aliases[slot] ?? []))
        })
        for slot in [PhraseSlot.silentPhrase, .unsilencePhrase] {
            guard let old = slot.previousVoiceDefault, let primary = rows[slot]?.first,
                  key(primary) == key(old) else { continue }
            if let saved = dictionaries[slot.rawValue], dictionaries[slot.rawValue + ":" + key(old)] == nil {
                dictionaries[slot.rawValue + ":" + key(old)] = saved
            }
            // The two Silence trigger slots share one editor. A custom sibling remains
            // the user's choice, just as in the older additive-default migrations.
            let stockGroup = slot.action.slots.allSatisfy { member in
                guard let value = rows[member]?.first else { return true }
                return member.isDefault(value) || member.previousVoiceDefault.map { key($0) == key(value) } == true
            }
            guard stockGroup else {
                if defaults.object(forKey: slot.rawValue) == nil { defaults.set(old, forKey: slot.rawValue) }
                continue
            }
            let new = slot.defaultText
            let configuration = PhraseConfiguration(rows: rows)
            let activeDictionaries = PhraseDictionaries(savedByTrigger: dictionaries, active: configuration)
            let occupied = PhraseSlot.allCases.filter { $0.action != slot.action }.contains { other in
                configuration.phrases(for: other).contains { text in
                    PhrasePattern(slot: other, text: text, similar: true, dictionaries: activeDictionaries).kind(for: new) != nil
                }
            }
            let pattern = PhrasePattern(slot: slot, text: new, similar: false, dictionaries: .init())
            guard !occupied, !conflictsWithSpeaker(pattern) else {
                // An absent setting must not acquire the new default through fallback after refusal.
                if defaults.object(forKey: slot.rawValue) == nil { defaults.set(old, forKey: slot.rawValue) }
                continue
            }
            if !(aliases[slot] ?? []).contains(where: { key($0) == key(old) }) { aliases[slot, default: []].append(old) }
            defaults.set(new, forKey: slot.rawValue)
            rows[slot] = [new] + (aliases[slot] ?? [])
        }
        defaults.set(encode(aliases, preserving: defaults.object(forKey: defaultsKey)), forKey: defaultsKey)
        if !dictionaries.isEmpty { defaults.set(dictionaries, forKey: "phraseDictionaries") }
    }
    // Ethan, 8 December 2026: Volume is the main wording. Existing custom/empty
    // primaries, deleted short rows and other phrase owners stay deliberate choices.
    // Move each dictionary with its own old row, as the Voice-name upgrade does.
    private static func upgradeOutputVolumePrimary(in defaults: UserDefaults, customPhrases: [String]?, conflictsWithSpeaker: (PhrasePattern) -> Bool) {
        guard !defaults.bool(forKey: outputVolumePrimaryDefaultsKey) else { return }
        let slot = PhraseSlot.outputVolumePhrase, old = slot.previousVoiceDefault!, new = slot.defaultText
        let primary = defaults.string(forKey: slot.rawValue)
        guard primary == nil || key(primary!) == key(old) else {
            defaults.set(true, forKey: outputVolumePrimaryDefaultsKey); return
        }
        // An absent value must not acquire the new default while custom ownership is unknown.
        guard let customPhrases else {
            if primary == nil { defaults.set(old, forKey: slot.rawValue) }
            return
        }
        defer { defaults.set(true, forKey: outputVolumePrimaryDefaultsKey) }
        let saved = defaults.object(forKey: defaultsKey)
        var aliases = decode(saved)
        var dictionaries = defaults.dictionary(forKey: "phraseDictionaries") as? [String: [String]] ?? [:]
        func retainOldPrimary() { if primary == nil { defaults.set(old, forKey: slot.rawValue) } }
        if defaults.bool(forKey: outputVolumeShortPhraseDefaultsKey),
           !(aliases[slot] ?? []).contains(where: { key($0) == key(new) }) {
            retainOldPrimary(); return // An earlier short-row deletion stays deleted.
        }
        let rows = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.map { other in
            (other, [other == slot ? (primary ?? old) : other.savedValue(in: defaults)] + (aliases[other] ?? []))
        })
        let configuration = PhraseConfiguration(rows: rows)
        let active = PhraseDictionaries(savedByTrigger: dictionaries, active: configuration)
        let occupied = PhraseSlot.allCases.filter { $0.action != slot.action }.contains { other in
            configuration.phrases(for: other).contains { phrase in
                PhrasePattern(slot: other, text: phrase, similar: true, dictionaries: active).kind(for: new) != nil
            }
        }
        let pattern = PhrasePattern(slot: slot, text: new, similar: false, dictionaries: .init())
        guard !occupied, !customPhrases.contains(where: { key($0) == key(new) }), !conflictsWithSpeaker(pattern) else {
            retainOldPrimary(); return
        }
        let legacyKey = slot.rawValue + ":" + key(old), shortKey = slot.rawValue + ":" + key(new)
        if let legacy = dictionaries[legacyKey], let former = dictionaries[slot.rawValue], legacy != former {
            retainOldPrimary(); return // Never overwrite a divergent saved row's spelling choice.
        }
        if let former = dictionaries[slot.rawValue] { dictionaries[legacyKey] = former }
        dictionaries[slot.rawValue] = dictionaries[shortKey]
        dictionaries.removeValue(forKey: shortKey)
        aliases[slot] = (aliases[slot] ?? []).filter { key($0) != key(new) }
        if !(aliases[slot] ?? []).contains(where: { key($0) == key(old) }) { aliases[slot, default: []].append(old) }
        defaults.set(encode(aliases, preserving: saved), forKey: defaultsKey)
        defaults.set(dictionaries, forKey: "phraseDictionaries")
        defaults.set(new, forKey: slot.rawValue)
    }
    static func key(_ text: String) -> String { PhraseMatcher.words(text).joined() }
    // Trimmed, nonempty pieces in typed order.
    static func pieces(_ text: String) -> [String] {
        text.split(separator: "/", omittingEmptySubsequences: false)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty }
    }
    // Applied when a row is submitted or loses focus, never per keystroke. The first piece stays in
    // the row; later pieces are new rows, skipping any already listed. Existing rows are never removed.
    static func commit(_ text: String, others: [String]) -> (text: String, added: [String])? {
        guard text.contains("/") else { return nil }
        let parts = pieces(text)
        var seen = Set(others.map(key)), added: [String] = []
        if let first = parts.first { seen.insert(key(first)) }
        for part in parts.dropFirst() where !key(part).isEmpty && seen.insert(key(part)).inserted { added.append(part) }
        return (parts.first ?? "", added)
    }
    // One section's rows after its main row (`index` nil) or an extra row is submitted or left.
    // New pieces go directly below the row they were typed in. An extra row left without letters
    // or numbers can't match and isn't saved, so it goes; the main row always stays.
    static func commit(main: String, rows: [PhraseRow], at index: Int?) -> (main: String, rows: [PhraseRow]) {
        var main = main, rows = rows
        let row = index.map { $0 + 1 } ?? 0
        let all = [main] + rows.map(\.text)
        if let committed = commit(all[row], others: all.indices.filter { $0 != row }.map { all[$0] }) {
            rows.insert(contentsOf: committed.added.map { PhraseRow($0) }, at: row)
            if let index { rows[index].text = committed.text } else { main = committed.text }
        }
        if let index, key(rows[index].text).isEmpty { rows.remove(at: index) }
        return (main, rows)
    }
    static func decode(_ value: Any?) -> [PhraseSlot: [String]] {
        guard let saved = value as? [String: [String]] else { return [:] }
        var result: [PhraseSlot: [String]] = [:]
        for slot in PhraseSlot.allCases { if let rows = saved[slot.rawValue], !rows.isEmpty { result[slot] = rows } }
        return result
    }
    // Blank rows stay visible while editing but aren't saved. Unknown keys from another build are kept.
    static func encode(_ rows: [PhraseSlot: [String]], preserving saved: Any?) -> [String: [String]] {
        // Subsequent stock batches also pass through here. Keep explicit empty arrays
        // distinct from absent rows, including those saved before the Chat split.
        var result = (saved as? [String: [String]] ?? [:]).filter { key, list in
            PhraseSlot(rawValue: key) == nil || list.isEmpty
        }
        for (slot, texts) in rows {
            let kept = texts.filter { !key($0).isEmpty }
            if !kept.isEmpty { result[slot.rawValue] = kept }
        }
        return result
    }
}

// Every section's rows, main phrase first. The first section to claim a phrase keeps it: main
// phrases before extra rows, then section order. A repeat for the same action is redundant; a
// repeat for a different action is ignored so a new row can never take over a working command.
struct PhraseConfiguration: Equatable {
    enum Issue: Equatable { case duplicate(PhraseSlot), conflict(PhraseSlot) }
    let rows: [PhraseSlot: [String]]
    private(set) var issues: [PhraseSlot: [Int: Issue]] = [:]
    private var active: [PhraseSlot: [String]] = [:]

    init(rows: [PhraseSlot: [String]]) {
        self.rows = rows
        var owners: [String: PhraseSlot] = [:], claimed: [PhraseSlot: [Int]] = [:]
        let order = PhraseSlot.allCases.map { ($0, 0) }
            + PhraseSlot.allCases.flatMap { slot in (1..<max(1, rows[slot]?.count ?? 0)).map { (slot, $0) } }
        for (slot, index) in order {
            guard let text = rows[slot]?[safe: index] else { continue }
            let key = PhraseList.key(text)
            guard !key.isEmpty else { continue }
            if let owner = owners[key] {
                issues[slot, default: [:]][index] = owner.action == slot.action ? .duplicate(owner) : .conflict(owner)
            } else {
                owners[key] = slot; claimed[slot, default: []].append(index)
            }
        }
        for (slot, indices) in claimed { active[slot] = indices.sorted().compactMap { rows[slot]?[safe: $0] } }
    }
    // Phrases that take part in detection, highlighting and startup capture, in row order.
    func phrases(for slot: PhraseSlot) -> [String] { active[slot] ?? [] }
    func issue(_ slot: PhraseSlot, row: Int) -> Issue? { issues[slot]?[row] }
    var allPhrases: [String] { PhraseSlot.allCases.flatMap { phrases(for: $0) } }
}

extension Array {
    subscript(safe index: Int) -> Element? { indices.contains(index) ? self[index] : nil }
}

// Dictionaries are explicit full phrases, one per line. Blank means the default phrase only.
enum PhraseDictionary {
    static let maximumBytes = 256 * 1024
    static let maximumEntries = 2_000
    enum ValidationError: LocalizedError {
        case tooLarge, tooMany, invalidLine(Int), conflictingCommand(Int, String), notText
        var errorDescription: String? {
            switch self {
            case .tooLarge: return "Dictionary must be 256 KB or smaller."
            case .tooMany: return "Dictionary can contain up to 2,000 spellings."
            case .invalidLine(let line): return "Line \(line) needs letters or numbers and at most 120 characters."
            case .conflictingCommand(let line, let label): return "Line \(line) is already the default \(label.lowercased())."
            case .notText: return "Choose a UTF-8 plain text file."
            }
        }
    }
    static func parse(_ text: String, for slot: PhraseSlot? = nil) throws -> [String] {
        guard text.utf8.count <= maximumBytes else { throw ValidationError.tooLarge }
        var entries: [String] = [], seen: Set<String> = []
        for (index, line) in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: .newlines).enumerated() {
            let value = line.trimmingCharacters(in: .whitespacesAndNewlines)
            if value.isEmpty { continue }
            guard value.count <= 120, !PhraseMatcher.words(value).isEmpty,
                  !value.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) }) else {
                throw ValidationError.invalidLine(index + 1)
            }
            let normalized = PhraseMatcher.words(value).joined()
            if let slot, let other = PhraseSlot.allCases.first(where: { PhraseMatcher.words($0.defaultText).joined() == normalized }),
               slot.action != other.action {
                throw ValidationError.conflictingCommand(index + 1, other.label) // Same-action aliases are safe; never reverse another built-in command.
            }
            if seen.insert(normalized).inserted { entries.append(value) }
            guard entries.count <= maximumEntries else { throw ValidationError.tooMany }
        }
        return entries
    }
    static func read(_ url: URL, for slot: PhraseSlot? = nil) throws -> [String] {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let data = try file.read(upToCount: maximumBytes + 1) ?? Data()
        guard data.count <= maximumBytes else { throw ValidationError.tooLarge }
        guard let text = String(data: data, encoding: .utf8) else { throw ValidationError.notText }
        return try parse(text.trimmingCharacters(in: CharacterSet(charactersIn: "\u{feff}")), for: slot)
    }
}

struct PhraseDictionaries: Equatable {
    private let spellings: [String: [String]]
    private let normalized: [String: Set<String>]
    private let spans: [String: Int]
    init(_ spellings: [String: [String]] = [:]) {
        self.spellings = spellings
        normalized = spellings.mapValues { Set($0.map { PhraseMatcher.words($0).joined() }) }
        spans = normalized.mapValues { $0.map(\.count).max() ?? 0 }
    }
    // `plurals` adds PluralForms to commands whose Plurals choice is on. `literalPhrases` are
    // custom-script phrases: a generated plural never claims words inside one, so an existing
    // script keeps its exact phrase. Without `plurals` this is the previous derivation. — Claude Opus 5.5
    init(savedByTrigger saved: [String: [String]], active configuration: PhraseConfiguration? = nil,
         plurals: CommandPlurals? = nil, literalPhrases: [String] = []) {
        var owners: [String: PhraseAction] = [:]
        if let configuration {
            for slot in PhraseSlot.allCases {
                for text in configuration.phrases(for: slot) { owners[PhraseList.key(text)] = slot.action }
            }
        }
        func respectingExactClaims(_ entries: [String], for slot: PhraseSlot) -> [String] {
            entries.filter { owners[PhraseList.key($0)].map { $0 == slot.action } ?? true }
        }
        // New factory spellings must not take over a saved script or destination after an
        // update. Authored spelling lists below remain untouched; only derived defaults yield.
        let claimedKeys = Set(literalPhrases.map(PhraseList.key)).union(saved.values.joined().map(PhraseList.key))
        var forms: [String: [String]] = [:]
        if let configuration {
            for slot in PhraseSlot.allCases {
                for phrase in configuration.phrases(for: slot) {
                    let key = slot.spellingKey(for: phrase)
                    if !slot.addedStockSpellings(for: phrase).isEmpty, saved[key] == nil {
                        let stock = slot.stockSpellings(for: phrase, in: configuration)
                        let destination = slot.isDefault(phrase) ? PhraseList.key(phrase) : key
                        forms[destination] = respectingExactClaims(stock, for: slot)
                            .filter { !claimedKeys.contains(PhraseList.key($0)) }
                    }
                }
            }
        }
        for (key, entries) in saved {
            guard let slotKey = key.split(separator: ":", maxSplits: 1).first,
                  let slot = PhraseSlot(rawValue: String(slotKey)) else { continue }
            let destination = key == slot.rawValue ? PhraseList.key(slot.defaultText) : key
            // A later edit can give an exact trigger another action. Preserve saved spellings
            // and withhold the conflicting alternative until that exact trigger is removed.
            forms[destination] = respectingExactClaims(entries, for: slot)
        }
        if let configuration, let plurals {
            Self.addPlurals(to: &forms, configuration: configuration, plurals: plurals, literalPhrases: literalPhrases,
                            current: { slot, phrase in respectingExactClaims(slot.stockSpellings(for: phrase, in: configuration), for: slot) })
        }
        self.init(forms)
    }
    // Plurals are derived like built-in spellings: never saved, recomputed from the current
    // phrases and effective spellings, so a deleted spelling's plural goes with it and an
    // explicit spelling list is never rewritten. A plural is withheld when any phrase or
    // spelling already has those exact words, when two actions would generate it, or when a
    // custom-script phrase contains it. — Claude Opus 5.5
    private static func addPlurals(to forms: inout [String: [String]], configuration: PhraseConfiguration, plurals: CommandPlurals,
                                   literalPhrases: [String], current: (PhraseSlot, String) -> [String]) {
        var claims: [String: Set<PhraseAction>] = [:]
        var bases: [(slot: PhraseSlot, destination: String, forms: [String])] = []
        for slot in PhraseSlot.allCases where !slot.isRetiredWindowPreset {
            for phrase in configuration.phrases(for: slot) {
                let destination = slot.isDefault(phrase) ? PhraseList.key(phrase) : slot.spellingKey(for: phrase)
                let effective = forms[destination] ?? current(slot, phrase)
                for text in [phrase] + effective { claims[PhraseList.key(text), default: []].insert(slot.action) }
                if plurals.isEnabled(slot) { bases.append((slot, destination, [phrase] + effective)) }
            }
        }
        var generated: [String: Set<PhraseAction>] = [:]
        var candidates: [(slot: PhraseSlot, destination: String, existing: [String], added: [String])] = []
        for base in bases {
            var seen = Set(base.forms.map(PhraseList.key)), added: [String] = []
            for plural in base.forms.flatMap(PluralForms.variants(of:)) {
                let key = PhraseList.key(plural)
                // Words some phrase or spelling already has stay with their current owner.
                guard seen.insert(key).inserted, claims[key] == nil, !PluralForms.appears(plural, inAny: literalPhrases) else { continue }
                generated[key, default: []].insert(base.slot.action)
                added.append(plural)
            }
            if !added.isEmpty { candidates.append((base.slot, base.destination, Array(base.forms.dropFirst()), added)) }
        }
        for candidate in candidates {
            let accepted = candidate.added.filter { generated[PhraseList.key($0)] == [candidate.slot.action] }
            if !accepted.isEmpty { forms[candidate.destination] = candidate.existing + accepted }
        }
    }
    subscript(_ key: String) -> [String]? { spellings[key] }
    fileprivate func forms(for key: String) -> Set<String>? { normalized[key] }
    func contains(_ candidate: String, for key: String) -> Bool { forms(for: key)?.contains(candidate) == true }
    func maximumSpan(for key: String) -> Int { spans[key] ?? 0 }
}

// OI-196 (Ethan, 7 December 2026): “when the transcript recognizes command parameters, visibly
// highlight the full meaningful argument, including ‘plus ten’ or ‘minus ten’, in a distinct light
// blue from the command phrase”, with one design language for every command's parameters. This is
// the one presentation record an argument owner reports from its own parse: the command words it
// matched, the meaningful argument words (a leading connector such as “to”, “for” or “the” stays
// neutral) and, when its grammar validated one, the written sign before the first argument word.
// The tokenizer keeps only letters and digits, so without that sign “+10” would lose its “+”.
// Presentation only: admission, receipts and effects never read it, and it is not proof of a run.
// — Claude Opus 5.5
struct CommandArgumentSpan: Equatable {
    let trigger: Range<Int>
    let argument: Range<Int>
    /// UTF-16 offset of a validated written sign (“+”, “-” or “−”) in the parsed text.
    var signUTF16: Int? = nil
    /// The owner key of the parsed trigger, so shared ownership can veto a span that another
    /// complete command owns. Empty when the reporting parser has no competing owners.
    var owner = ""
}

// Slot identity keeps an edited phrase exact even when its text happens to be another slot's default.
struct PhrasePattern: Equatable {
    static func withRecordingDestinations(_ bases: [Self], customOwns: (String) -> Bool = { _ in false }) -> [Self] {
        // Expand the optional destination from exactly the enabled Send spellings,
        // once per settings change. Never borrow an existing custom command.
        let send = PhraseSlot.sendAgentFlowPhrase

        let extended = bases.flatMap { base -> [PhrasePattern] in
            var seen = Set<String>()
            let aliases = PhraseMatcher.knownSpellings(for: base.text, similar: base.similar, ending: false, dictionaries: base.dictionaries)
            let saved = base.similar ? base.dictionaries[PhraseList.key(base.text)] ?? [] : []
            return (aliases + saved).filter { seen.insert($0).inserted && !customOwns($0) }.flatMap { alias in
                ["new chat", "um new chat", "uh new chat"].map {
                    PhrasePattern(text: alias + " " + $0, similar: false, slot: send)
                }
            }
        }
        return extended + bases
    }

    let text: String
    let similar: Bool
    let ending: Bool
    let dictionaries: PhraseDictionaries
    private let slot: PhraseSlot?
    private let prepared: PhraseMatcher.Prepared
    private let targetOwner: String?
    // A shorter command may have a different effect from a more specific
    // phrase in this same detector, even when they share timing and colour.
    var acceptsSpecificTarget = false
    // Formerly customRewindOwners/customRewindKeys; duration and new video-volume arguments share ownership. — GPT-6.1 Sol
    private var customArgumentOwners: [[String]] = []
    private var customArgumentKeys: Set<String> = []
    // OI-196: a literal destination command (Switch audio, named Switch input) is compiled as
    // prefix + connector + spoken name. Its builder records those words so the transcript can show
    // the name as the command's argument without guessing from text. Never read by matching,
    // ownership or admission. — Claude Opus 5.5
    private struct DestinationLead: Equatable { let prefix: String; let lead: String }
    private var destinationLead: DestinationLead?
    var finalizedOccurrence: Range<Int>?
    init(text: String, similar: Bool, ending: Bool = false, dictionaries: PhraseDictionaries = .init(), slot: PhraseSlot? = nil, targetOwner: String? = nil) {
        self.text = text; self.similar = similar; self.ending = ending; self.dictionaries = dictionaries; self.slot = slot; self.targetOwner = targetOwner
        prepared = .init(text, similar: similar, ending: ending, dictionaries: dictionaries)
    }
    init(slot: PhraseSlot, text: String, similar: Bool, dictionaries: PhraseDictionaries) {
        if !slot.isDefault(text), let entries = dictionaries[slot.spellingKey(for: text)] {
            self.init(text: text, similar: similar, ending: slot.ending,
                      dictionaries: PhraseDictionaries([PhraseList.key(text): entries]), slot: slot)
        } else {
            self.init(text: text, similar: similar && slot.isDefault(text), ending: slot.ending, dictionaries: dictionaries, slot: slot)
        }
    }
    // LITERAL POLICY (Ethan, 6 December 2026): the former direct-utterance guards for the
    // “Unsilenced shot” spelling, Shush/Unshush/“Speak again”, bare Go back/Go forward and the
    // leading-hesitation list are removed with the sentence rules. Every alias of one action is
    // one shared owner. Dynamic microphone/speaker aliases derive one owner from the actual
    // destination, so singular/plural spellings cannot hold each other as different actions.
    // DirectCommandSequence resolves these owners once for every detector. — Claude Opus 5.5; GPT-6.1 Sol
    var ownerKey: String { targetOwner ?? slot.map { "action:" + $0.action.rawValue } ?? "phrase:" + PhraseList.key(text) }
    var isRewindCommand: Bool { slot?.isRewind == true }
    var takesSpokenArgument: Bool { slot?.takesSpokenArgument == true }
    var isRewindArgumentOwner: Bool { slot == .rewindVideoPhrase }
    var isWidthPreset: Bool { slot == .codexWidthHalfPhrase || slot == .codexWidePhrase }
    // R12 F6/G4: lets the one typed-argument source (ValueArgumentEvidence) group the same enabled
    // patterns by their value owner for both admission and highlighting. Read-only. — Claude Opus 5.5
    var registeredSlot: PhraseSlot? { slot }
    // A prefix awaiting an app/title/value is not a completed command boundary.
    // Derive wording from PhraseConfiguration, never a second list of triggers. — GPT-6.1 Sol
    var separatesDirectCommands: Bool {
        guard let slot else { return true }
        // Fixed Voice commands can precede another complete request in the same
        // recognizer update (Ethan's Start then Show live transcription). Only
        // prefixes with an unfinished argument stay excluded. — GPT-6.1 Sol
        // Set zoom waits for its percentage like the other value prefixes. — Claude Opus 5.5
        return !slot.isHueControl && ![PhraseSlot.switchAppPhrase, .openAppPhrase, .showChatPhrase,
                 .spotifyVolumePhrase, .outputVolumePhrase, .youtubeVolumePhrase,
                 .setSpeedPhrase, .setZoomPhrase].contains(slot)
    }
    // Existing exact custom commands could already own these formerly unsupported durations.
    // Cache only derived recognition ownership, never a second editable phrase store. — GPT-6.1 Sol
    func reservingCustomRewinds(_ phrases: [String]) -> Self {
        guard slot == .rewindVideoPhrase else { return self }
        return reservingCustomArguments(phrases) { words, prefix in
            if case .seconds = RewindDuration.argument(words, after: prefix.end) { return true }
            return false
        }
    }
    // Newly shipped Video volume and bare Volume aliases preserve saved scripts,
    // including a longer script whose numeric prefix is already a valid volume. — GPT-6.1 Sol
    func reservingCustomVolumePhrases(_ phrases: [String]) -> Self {
        guard (slot == .youtubeVolumePhrase && PhraseList.key(text) == "videovolume")
            || (slot == .outputVolumePhrase && PhraseList.key(text) == "volume") else { return self }
        return reservingCustomArguments(phrases, allowEmbeddedPrefix: true) { _, _ in true }
    }
    // The newly introduced absolute Zoom prefix must preserve existing saved scripts, just as
    // the shorter Volume prefix does. Existing Zoom in/out owners retain their precedence.
    // Found and fixed by GPT-6.1 Sol.
    func reservingCustomValuePhrases(_ phrases: [String]) -> Self {
        guard slot == .setZoomPhrase || slot?.isHueControl == true else { return self }
        return reservingCustomArguments(phrases, allowEmbeddedPrefix: true) { _, _ in true }
    }
    private func reservingCustomArguments(_ phrases: [String], allowEmbeddedPrefix: Bool = false, accepts: ([String], (start: Int, end: Int)) -> Bool) -> Self {
        var result = self
        result.customArgumentOwners = phrases.map(PhraseMatcher.words).filter { words in
            PhraseMatcher.matches(in: words, prepared: prepared).contains { prefix in
                (allowEmbeddedPrefix || prefix.start == 0) && accepts(words, prefix)
            }
        }
        result.customArgumentKeys = Set(result.customArgumentOwners.map { $0.joined() })
        return result
    }
    func awaitsCustomRewindContinuation(_ words: [String], range: Range<Int>) -> Bool {
        range.lowerBound == 0 && awaitsCustomArgumentContinuation(words)
    }
    func awaitsCustomArgumentContinuation(_ words: [String]) -> Bool {
        customArgumentOwners.contains { $0.starts(with: words) }
    }
    // Spoken-value parsing expands dictionary prefixes individually. Carry their derived
    // script ownership into that expansion without changing the original spelling policy. — GPT-6.1 Sol
    // R9: the spelling keeps this prefix's slot, so shared literal ownership treats it as the
    // same command (a slotless spelling was a separate owner that lost its own words). — Claude Opus 5.5
    func valuePrefixSpelling(_ text: String) -> Self {
        var result = Self(text: text, similar: false, slot: slot, targetOwner: targetOwner)
        result.customArgumentOwners = customArgumentOwners
        result.customArgumentKeys = customArgumentKeys
        return result
    }
    static func isSpeak(_ words: ArraySlice<String>) -> Bool {
        words.first == "speak" || words.first == "speaks"
    }
    var isSpeakerRestore: Bool { slot == .unsilencePhrase }
    func isBareSpeakerRestore(_ words: ArraySlice<String>) -> Bool {
        guard slot == .unsilencePhrase else { return false }
        let spoken = words.joined()
        return ["unmute", "unsilence", "unmutes", "unsilences"].contains(spoken)
    }
    func matches(in tokens: [String], timings: [(word: String, start: Double, end: Double)]? = nil, forReservation: Bool = false,
                 commandContinuation: (Range<Int>) -> Bool = { _ in false }, startingAt: Int = 0) -> [(start: Int, end: Int)] {
        if !customArgumentKeys.isEmpty && customArgumentKeys.contains(tokens.joined()) { return [] }
        let blockSplitUn = slot.map { [.muteMicrophone, .silenceSpeakers, .pauseVideo, .muteChat].contains($0.action) } ?? false
        let rewindBoundaries = slot == .rewindVideoPhrase ? DesktopSpeechBoundaries.indices(words: tokens, timings: timings, gap: DesktopSpeechBoundaries.commandGapSeconds) : []
        func rewindWords(after prefix: Int) -> [String] {
            RewindDuration.commandWords(tokens, after: prefix, boundaries: rewindBoundaries)
        }
        // REGRESSION RW-02 (“Rewind video twenty” then play and mute amid playback): a unitless
        // amount followed by ordinary words stays invalid (“twenty bananas”), but a validated
        // following direct command closes it, as it already closes width presets. Owning
        // fixtures: Tests/RewindCommandTests.swift and Tests/Fixtures/CommandRegressions.json.
        // Found by GPT-6.2 Astra, Claude Fable 5.2 and Gemini 4 Neon; fixed by Claude Opus 5.5. — Claude Opus 5.5
        func rewindEnd(_ match: (start: Int, end: Int)) -> Int? {
            switch RewindDuration.argument(rewindWords(after: match.end), after: match.end) {
            case .bare: return match.end
            case .seconds(_, let end, _):
                return PhraseMatcher.closeInTime(start: match.start, end: end, tokens: tokens, timings: timings) ? end : nil
            case .invalid:
                guard let end = RewindDuration.amountClosedByFollowingWord(tokens, after: match.end),
                      PhraseMatcher.closeInTime(start: match.start, end: end, tokens: tokens, timings: timings),
                      commandContinuation(match.start..<end) else { return nil }
                return end
            }
        }
        return PhraseMatcher.matches(in: tokens, prepared: prepared, timings: timings,
                                     blockSplitUn: blockSplitUn, startingAt: startingAt).filter { match in
            if let finalizedOccurrence, match.start..<match.end != finalizedOccurrence { return false }
            switch slot {
            case .unsilencePhrase:
                // A streaming "mute [the] speak…" can revise to "mute speaker".
                // Its target fragment never owns an opposite command, even
                // with literal timing or with video playing.
                guard Self.isSpeak(tokens[match.start..<match.end]) else { return true }
                let before = tokens[..<match.start]
                let verb = before.last == "the" ? before.dropLast().last : before.last
                return verb != "mute" && verb != "unmute" && verb != "silence"
            case .rewindVideoPhrase:
                return rewindEnd(match) != nil
            // No fixed phrase uses its following prose as an intent test, including legacy
            // window presets (which remain retired). Parsed arguments and competing owners retain
            // their own guards. Found by GPT-6.1 Sol. Fixed by GPT-6.1 Sol. — Claude Opus 5.5; GPT-6.1 Sol
            default: return true
            }
        }.map { match in
            guard slot == .rewindVideoPhrase, let end = rewindEnd(match) else { return match }
            return (start: match.start, end: end)
        }
    }
    // Transcript-only reuse must retain the detector's scan bound and context.
    // Argument/custom-owner filters inspect the whole suffix, so those
    // few patterns deliberately keep full scans. Detection still starts at zero. — GPT-6.1 Sol
    var highlightContextWords: Int? {
        guard customArgumentKeys.isEmpty, slot != .rewindVideoPhrase else { return nil }
        return prepared.maxSpan + (isSpeakerRestore ? 2 : 1)
    }
    // Ethan's “rewind video <any number of seconds>” is an argument, not a list of
    // new phrases. Keep legacy fixed-distance owners and their cues. — GPT-6.1 Sol
    // First word after this rewind trigger, for the amount-only sign check.
    func rewindAmountStart(in words: [String], range: Range<Int>) -> Int? {
        guard slot == .rewindVideoPhrase else { return nil }
        return PhraseMatcher.matches(in: words, prepared: prepared).first(where: { $0.start == range.lowerBound && $0.end <= range.upperBound })?.end
    }
    func rewindArgument(in words: [String], range: Range<Int>) -> RewindDuration.Argument? {
        guard slot == .rewindVideoPhrase,
              let prefix = PhraseMatcher.matches(in: words, prepared: prepared).first(where: { $0.start == range.lowerBound && $0.end <= range.upperBound }) else { return nil }
        let command = range.upperBound > prefix.end ? Array(words.prefix(range.upperBound)) : words
        return RewindDuration.argument(command, after: prefix.end)
    }
    func kind(for candidate: String) -> PhraseMatcher.MatchKind? {
        PhraseMatcher.matchKind(candidate, to: text, similar: similar, ending: ending, dictionaries: dictionaries)
    }
    // OI-196: the builder's own prefix and connector for this literal destination phrase.
    func presentingDestination(prefix: String, connector: String) -> Self {
        var result = self
        result.destinationLead = DestinationLead(prefix: PhraseMatcher.words(prefix).joined(),
                                                 lead: PhraseMatcher.words(prefix + connector).joined())
        return result
    }
    // OI-196: within a matched destination phrase, where its command words end and where its name
    // begins. An exact destination matches its own compact words, so the builder's prefix and
    // prefix + connector must each end exactly at a heard word boundary; a split inside one heard
    // word (“switchaudio”) presents no argument rather than guessing. — Claude Opus 5.5
    func destinationArgument(in tokens: [String], start: Int, end: Int) -> (triggerEnd: Int, argument: Range<Int>)? {
        guard let destinationLead, start >= 0, start < end, end <= tokens.count else { return nil }
        var heard = "", triggerEnd: Int?, nameStart: Int?
        for index in start..<end {
            heard += tokens[index]
            if heard == destinationLead.prefix { triggerEnd = index + 1 }
            if heard == destinationLead.lead { nameStart = index + 1; break }
        }
        guard let triggerEnd, let nameStart, nameStart < end else { return nil }
        return (triggerEnd, nameStart..<end)
    }
    // OI-196: a rewind span's trigger words and its spoken amount, from the detector's own trigger
    // match and RewindDuration's introducer rule (“by”/“for” stay neutral). A bare rewind has no
    // amount; an amount closed by the next command is the same validated amount. — Claude Opus 5.5
    func rewindAmount(in tokens: [String], start: Int, end: Int) -> (triggerEnd: Int, amount: Range<Int>)? {
        guard slot == .rewindVideoPhrase, start >= 0, end <= tokens.count,
              let trigger = PhraseMatcher.matches(in: Array(tokens.prefix(end)), prepared: prepared).first(where: { $0.start == start && $0.end <= end }), trigger.end < end else { return nil }
        let amountStart = RewindDuration.amountStart(tokens, after: trigger.end)
        guard amountStart < end else { return nil }
        return (trigger.end, amountStart..<end)
    }
    // REGRESSION RW-HL (“Rewind video twenty” not highlighted): a matched rewind spans its
    // amount, but its colour belongs to the trigger words alone. Comparing “rewindvideotwenty”
    // with “rewindvideo” dropped the whole accepted span. Owning fixture:
    // Tests/PhraseHighlightTests.swift (RW-HL). Found by GPT-6.2 Astra, Claude Fable 5.2 and
    // Gemini 4 Neon, timed-scan aspect by Claude Opus 5.5; fixed by Claude Opus 5.5. — Claude Opus 5.5
    func highlightKind(in tokens: [String], start: Int, end: Int) -> PhraseMatcher.MatchKind? {
        if slot == .rewindVideoPhrase,
           let trigger = PhraseMatcher.matches(in: Array(tokens.prefix(end)), prepared: prepared).first(where: { $0.start == start && $0.end <= end }) {
            return kind(for: tokens[start..<trigger.end].joined())
        }
        return kind(for: tokens[start..<end].joined())
    }
}

// Whole spoken seconds share the bridge's limit. Do not widen repeat counts or
// percentage parsing when adding hundreds/thousands to this command. — GPT-6.1 Sol
enum RewindDuration {
    static let range = 1...3600
    enum Argument: Equatable { case bare, seconds(Int, end: Int, hasUnit: Bool), invalid }
    static let units: Set<String> = ["second", "seconds", "sec", "secs"]
    // REGRESSION RW-06: “for twenty seconds” and a recognizer's “20s” fell back to the saved
    // default after the final. “for” introduces only a following number, so “Rewind video for
    // me” keeps its bare meaning; “20th”/“3pm” stay invalid. Found by Claude Opus 5.5 and
    // Gemini 4 Neon; fixed by Claude Opus 5.5. — Claude Opus 5.5
    private static func compactSeconds(_ word: String) -> Int? {
        guard let first = word.firstIndex(where: { !$0.isNumber }), first > word.startIndex,
              ["s", "sec", "secs"].contains(String(word[first...])) else { return nil }
        return Int(word[..<first])
    }
    private static func introducer(_ words: [String], at start: Int) -> Int {
        // Ethan's “rewind video to twenty” names the same relative duration. “to” is a
        // connector, never an absolute seek or a reason to fall back to the saved amount.
        if words[safe: start] == "by" || words[safe: start] == "to" { return start + 1 }
        if words[safe: start] == "for", numericLooking(words, at: start + 1) { return start + 1 }
        return start
    }
    // OI-196: the first amount word after the trigger, past this grammar's own “by”/“for”.
    static func amountStart(_ words: [String], after start: Int) -> Int { introducer(words, at: start) }
    // REGRESSION RW-N8: “for minus five”, “for 20th”, “a thousand” and “20s 30s” looked like
    // no amount, or like a shorter one, and could seek the saved default or the first value.
    // A word that looks numeric must be parsed whole or refused. Found by Claude Opus 5.5 and
    // Gemini 4 Neon; fixed by Claude Opus 5.5. — Claude Opus 5.5
    private static let numericWords: Set<String> = ["minus", "negative", "plus", "point", "hundred", "thousand"]
    private static func numericLooking(_ words: [String], at index: Int) -> Bool {
        guard let word = words[safe: index] else { return false }
        return word.contains(where: \.isNumber) || numericWords.contains(word) || number(words, at: index) != nil
    }
    // The end of a valid amount when only an ordinary following word made it invalid.
    // Units, numbers and numeric continuations never close this way. — Claude Opus 5.5
    static func amountClosedByFollowingWord(_ words: [String], after start: Int) -> Int? {
        let at = introducer(words, at: start)
        let end: Int
        if let first = words[safe: at], compactSeconds(first) != nil { end = at + 1 }
        else if let number = number(words, at: at) { end = at + number.words + (units.contains(words[safe: at + number.words] ?? "") ? 1 : 0) }
        else { return nil }
        guard let next = words[safe: end], !numericLooking(words, at: end),
              !["hundred", "thousand", "point", "minus", "negative", "plus", "minute", "minutes", "hour", "hours", "percent"].contains(next),
              !units.contains(next), case .seconds = argument(Array(words.prefix(end)), after: start) else { return nil }
        return end
    }
    static func argument(_ words: [String], after start: Int) -> Argument {
        if case .value(_, let used) = CommandRepetition.count(in: words, after: start),
           words[start + used - 1] == "times" { return .bare }
        let at = introducer(words, at: start)
        guard let first = words[safe: at] else { return at == start ? .bare : .invalid }
        if let compact = compactSeconds(first) {
            guard range.contains(compact) else { return .invalid }
            let end = at + 1
            if let next = words[safe: end] {
                if case .value(_, let used) = CommandRepetition.count(in: words, after: end),
                   words[end + used - 1] == "times" { return .seconds(compact, end: end, hasUnit: true) }
                if numericLooking(words, at: end) || ["second", "seconds", "sec", "secs", "minute", "minutes", "hour", "hours", "percent"].contains(next) { return .invalid }
            }
            return .seconds(compact, end: end, hasUnit: true)
        }
        if first.contains(where: \.isNumber), Int(first) == nil { return .invalid } // “20th”, “3pm”, “2x”
        guard let number = number(words, at: at) else {
            let invalid = at != start || first.allSatisfy(\.isNumber) ||
                ["minus", "negative", "plus", "point", "hundred", "thousand", "second", "seconds", "sec", "secs", "minute", "minutes", "hour", "hours"].contains(first)
            return invalid ? .invalid : .bare
        }
        guard range.contains(number.value) else { return .invalid }
        var end = at + number.words
        let unit = ["second", "seconds", "sec", "secs"].contains(words[safe: end] ?? "")
        if unit { end += 1 }
        if let next = words[safe: end] {
            if unit, case .value(_, let used) = CommandRepetition.count(in: words, after: end),
               words[end + used - 1] == "times" { return .seconds(number.value, end: end, hasUnit: true) }
            if numericLooking(words, at: end) || ["second", "seconds", "sec", "secs", "minute", "minutes", "hour", "hours", "percent"].contains(next) { return .invalid }
            if !unit && !["please", "now"].contains(next) { return .invalid }
        }
        return .seconds(number.value, end: end, hasUnit: unit)
    }
    // Continuous playback need not produce a whole-room final. Use the existing
    // real word-time boundary to close this command, while a following number,
    // unit or invalid numeric continuation still belongs to its argument.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    static func commandWords(_ words: [String], after prefix: Int, boundaries: [Int]) -> [String] {
        let continuation: Set<String> = ["and", "hundred", "thousand", "point", "minus", "negative", "plus",
            "second", "seconds", "sec", "secs", "minute", "minutes", "hour", "hours", "percent"]
        for end in boundaries where end > prefix && end < words.count {
            // REGRESSION RW-N8: after a real 1–2 s word gap, “Rewind video for | 20s” kept only
            // “for” and could seek the saved default. Any numeric-looking word (compact, signed or
            // invalid forms included) and an introducer before one stay with the amount, so the
            // amount is parsed whole or refused. Found by GPT-6.2 Astra; fixed by Claude Opus 5.5.
            let introducer = ["by", "for"].contains(words[end]) && (end + 1 == words.count || numericLooking(words, at: end + 1))
            guard !numericLooking(words, at: end), !introducer, !continuation.contains(words[end]) else { continue }
            return Array(words.prefix(end))
        }
        return words
    }
    private static func number(_ words: [String], at start: Int) -> (value: Int, words: Int)? {
        guard let first = words[safe: start] else { return nil }
        if let numeric = Int(first) { return (numeric, 1) }
        // “a hundred”, “an hundred” and “a thousand” are one hundred and one thousand.
        if ["a", "an"].contains(first), ["hundred", "thousand"].contains(words[safe: start + 1] ?? "") {
            var spoken = words; spoken[start] = "one"
            return number(spoken, at: start)
        }
        // CommandNumber retains its deliberately small repeat/percentage vocabulary.
        func belowThousand(_ position: Int) -> (value: Int, words: Int)? {
            let units = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine"]
            if let word = words[safe: position], let digit = units.firstIndex(of: word),
               words[safe: position + 1] == "hundred" {
                var end = position + 2, value = (digit + 1) * 100
                if words[safe: end] == "and" { end += 1 }
                if let tail = CommandNumber.read(words, at: end), (1...99).contains(tail.value) { value += tail.value; end += tail.words }
                else if end != position + 2 { return nil }
                return (value, end - position)
            }
            return CommandNumber.read(words, at: position)
        }
        if let leading = CommandNumber.read(words, at: start), (1...3).contains(leading.value),
           leading.words == 1, words[safe: start + 1] == "thousand" {
            var end = start + 2, value = leading.value * 1000
            if words[safe: end] == "and" { end += 1 }
            if let tail = belowThousand(end), (1...999).contains(tail.value) { value += tail.value; end += tail.words }
            else if end != start + 2 { return nil }
            return (value, end - start)
        }
        return belowThousand(start)
    }
    // `amountStart` is the first word after the trigger. A sign anywhere from the trigger's
    // last word to the end of the amount (“-nineteen”, “- 5”) refuses it; a hyphen inside a
    // word (“twenty-five”) never does, and trigger punctuation is outside the amount span.
    // REGRESSION RW-N8. Found by Gemini 4 Neon; fixed by Claude Opus 5.5. — Claude Opus 5.5
    static func invalidPunctuation(_ text: String, words: [String], range: Range<Int>, amountStart: Int? = nil) -> Bool {
        let source = text as NSString
        let spans = try! NSRegularExpression(pattern: "[\\p{L}\\p{N}]+")
            .matches(in: text, range: NSRange(location: 0, length: source.length)).map(\.range)
        guard spans.count == words.count, !range.isEmpty, range.upperBound <= spans.count else { return true }
        let from: Int
        if let amountStart, amountStart > range.lowerBound, amountStart <= range.upperBound {
            from = NSMaxRange(spans[amountStart - 1])
        } else { from = spans[range.lowerBound].location }
        let raw = source.substring(with: NSRange(location: from, length: NSMaxRange(spans[range.upperBound - 1]) - from))
        let sign = amountStart == nil
            ? "(?<![\\p{L}\\p{N}])[-−+]\\s*(?:[0-9]|one\\b|two\\b|three\\b|four\\b|five\\b|six\\b|seven\\b|eight\\b|nine\\b|ten\\b|twenty\\b|thirty\\b|forty\\b|fifty\\b|sixty\\b|seventy\\b|eighty\\b|ninety\\b)"
            : "(?<![\\p{L}\\p{N}])[-−+]\\s*[\\p{L}\\p{N}]"
        return raw.range(of: sign + "|[0-9]\\s*[.,]\\s*[0-9]", options: [.regularExpression, .caseInsensitive]) != nil
    }
}

// The first word index after a recognizer pause re-prime, and the quiet that the
// model measured before it (capped at its own reset threshold). — Claude Opus 5.5
struct PauseJunction: Equatable {
    let index: Int
    let quietSeconds: Double
}

// Occurrence identity uses the original word clock. The phrase matcher's
// pause-adjusted timing has a separate job. Native point times are measured;
// estimated arrival points retain the detector's existing positional fallback.
struct SpeechOccurrenceTimings {
    typealias Span = (word: String, start: Double, end: Double)
    var spans: [Span] = []
    var nativePoints: Set<Int> = []
    func aligned(with words: [String]) -> Self {
        spans.map(\.word) == words ? self : Self()
    }
    func hasMeasuredWords(in range: Range<Int>) -> Bool {
        DesktopSpeechBoundaries.hasAudioSpans(spans, in: range, nativePoints: nativePoints)
    }
    func audioRange(in words: Range<Int>) -> ClosedRange<Double>? {
        guard !words.isEmpty, words.lowerBound >= 0, words.upperBound <= spans.count else { return nil }
        let start = spans[words.lowerBound].start, end = spans[words.upperBound - 1].end
        return start.isFinite && end.isFinite && start <= end ? start...end : nil
    }
    static func overlaps(_ a: ClosedRange<Double>, _ b: ClosedRange<Double>) -> Bool {
        // Positive-duration samples retain half-open interval semantics. A native
        // point can identify itself without inventing an acoustic duration.
        if a.lowerBound == a.upperBound {
            return a.lowerBound == b.lowerBound || b.lowerBound < a.lowerBound && a.lowerBound < b.upperBound
        }
        if b.lowerBound == b.upperBound { return overlaps(b, a) }
        return a.lowerBound < b.upperBound && b.lowerBound < a.upperBound
    }
}

// Desktop commands can follow earlier speech in one unpunctuated ASR result.
// Use real word spans, never synthesized hypothesis-arrival timestamps, to
// recognize the same audio boundary already used by the microphone detector.
enum DesktopSpeechBoundaries {
    // Extraction of StandaloneWake's existing native word-gap value, now shared by
    // its context slicing and rewind's local argument boundary. — GPT-6.1 Sol
    static let commandGapSeconds = 0.35
    // SpeechTimingTracker uses zero-length spans for arrival estimates. They can locate
    // a receipt but cannot replace an already-consumed occurrence's identity.
    // Found by Claude Opus 5.5. Fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    static func hasAudioSpans(_ timings: [(word: String, start: Double, end: Double)]?, in range: Range<Int>, nativePoints: Set<Int> = []) -> Bool {
        guard let timings, !range.isEmpty, range.lowerBound >= 0, range.upperBound <= timings.count else { return false }
        return range.allSatisfy { index in
            let span = timings[index]
            return span.start.isFinite && span.end.isFinite
                && (span.end > span.start || nativePoints.contains(index) && span.end == span.start)
        }
    }
    // The former reported-speech lead-in test (introducesQuotation) is removed with the literal
    // policy: quotation no longer decides whether a configured phrase counts. — Claude Opus 5.5
    static func indices(words: [String], timings: [(word: String, start: Double, end: Double)]?, gap: Double) -> [Int] {
        guard let timings, timings.map(\.word) == words, timings.count > 1 else { return [] }
        return (1..<timings.count).filter { index in
            let previous = timings[index - 1], next = timings[index]
            return previous.start.isFinite && previous.end.isFinite && next.start.isFinite && next.end.isFinite &&
                previous.end > previous.start && next.end > next.start &&
                next.start - previous.end + 1e-9 >= gap
        }
    }
}

struct PhraseMatcher {
    enum MatchKind: String { case exact, dictionary, fuzzy }
    // OI-187: “mute chat” / “unmute chat” keep their generated chat/chad forms, which now follow
    // the combined Chat owner's text. The microphone-only defaults are listed separately so the
    // split “un mute mic” guard and highlight class still cover them. — Claude Opus 5.5
    static let mutePhrase = PhraseSlot.muteChatPhrase.defaultText.lowercased(), unmutePhrase = PhraseSlot.unmuteChatPhrase.defaultText.lowercased()
    static let muteMicrophonePhrase = PhraseSlot.mutePhrase.defaultText.lowercased(), unmuteMicrophonePhrase = PhraseSlot.unmutePhrase.defaultText.lowercased()
    static let silentPhrase = PhraseSlot.silentPhrase.defaultText.lowercased(), silencePhrase = PhraseSlot.silencePhrase.defaultText.lowercased(), unsilencePhrase = PhraseSlot.unsilencePhrase.defaultText.lowercased()
    static let microphonePhrases = [mutePhrase]
    static let controlPhrases = [mutePhrase, unmutePhrase, muteMicrophonePhrase, unmuteMicrophonePhrase, silentPhrase, silencePhrase, unsilencePhrase]
    // Ethan's natural "pause the video" / "play video". Verbs stay directional: "play" never
    // matches pause, and only the listed determiners may sit between the verb and "video".
    static let pauseVideoPhrase = PhraseSlot.pauseVideoPhrase.defaultText.lowercased(), playVideoPhrase = PhraseSlot.playVideoPhrase.defaultText.lowercased()
    static let videoPhrases = [pauseVideoPhrase, playVideoPhrase]
    private static let videoVariants: [String: Set<String>] = [
        pauseVideoPhrase: combinations(["pause", "paws"], ["video", "thevideo", "thisvideo"]),
        playVideoPhrase: combinations(["play"], ["video", "thevideo", "thisvideo"]),
    ]
    // Old stock primaries remain explicit editable rows after the Voice name migration.
    // Preserve their finite dictionaries when such a row is present. — GPT-6.1 Sol
    private static let defaultEndings = Dictionary(uniqueKeysWithValues: PhraseSlot.allCases.flatMap { slot in
        [(words(slot.defaultText).joined(), slot.ending)] + (slot.previousVoiceDefault.map { [(words($0).joined(), slot.ending)] } ?? [])
    }) // Normalize defaults once; this lookup runs for every candidate span.
    // Real-word speech substitutions only (Ethan, 15 November 2026). No generated letter edits.
    // Explicit dictionaries and custom rows remain user-owned and are never pruned.
    private static let audioVariants: [String: Set<String>] = [
        mutePhrase: combinations(["mute", "muted"], ["chat", "chad"]),
        unmutePhrase: combinations(["unmute", "unmuted"], ["chat", "chad"]),
        silentPhrase: combinations(["silence", "silenced"], ["voice"]),
        "silent chat": combinations(["silent", "silenced"], ["chat", "chad"]),
        silencePhrase: combinations(["silence", "silenced"], ["chat", "chad"]),
        unsilencePhrase: combinations(["unsilence", "unsilenced"], ["voice"]),
        "unsilence chat": combinations(["unsilence", "unsilenced"], ["chat", "chad"]),
    ]

    static func hasOpenEndedWakeVariants(_ phrase: String, similar: Bool, ending: Bool, dictionaries: PhraseDictionaries = .init()) -> Bool {
        false // The shipped dictionary is now finite; no unlisted CH-word or letter-edit expansion.
    }
    private static func usesWakeDictionary(_ expected: [String], similar: Bool, ending: Bool) -> Bool {
        similar && expected == ["hello", "chat"] && !ending
    }
    // The popover derives its finite list from the matcher and displays ordinary word spacing.
    static func knownSpellings(for phrase: String, similar: Bool, ending: Bool, dictionaries: PhraseDictionaries = .init()) -> [String] {
        let expected = words(phrase), compact = expected.joined()
        guard !compact.isEmpty else { return [] }
        guard similar || videoVariants[expected.joined(separator: " ")] != nil else { return [phrase] }
        if similar, let entries = dictionaries[compact] {
            return [phrase] + entries.filter { words($0).joined() != compact }
        }
        guard PhraseSlot.allCases.contains(where: { ($0.isDefault(phrase) || $0.previousVoiceDefault.map { words($0) == expected } == true) && $0.ending == ending }) else { return [phrase] }
        var candidates: Set<String>
        if usesWakeDictionary(expected, similar: similar, ending: ending) {
            candidates = wakeVariants.union(weakWakeVariants)
        } else if ending, expected == ["bye", "chat"] {
            candidates = endVariants.union(observedEndVariants)
        } else if let variants = audioVariants[expected.joined(separator: " ")] {
            candidates = variants
        } else if let variants = videoVariants[expected.joined(separator: " ")] {
            candidates = variants
        } else {
            return [phrase]
        }
        candidates.remove(compact)
        return [phrase] + candidates.filter {
            equivalentCompact($0, expected: expected, compact: compact, similar: similar, allowEndAddressEdit: ending)
        }.sorted().map { spelling in
            // Equivalent display forms ("goodbye" / "good bye") must be stable between editor/control reads. — GPT-6.1 Sol
            if let full = commandDisplaySpellings.first(where: { words($0).joined() == spelling }) { return full }
            if spelling == "aswellchat" { return "as well chat" }
            for name in ["voice", "chad", "chat"] where spelling.hasSuffix(name) {
                return String(spelling.dropLast(name.count)) + " " + name
            }
            for name in ["thevideo", "thisvideo", "video"] where spelling.hasSuffix(name) {
                let tail = name == "video" ? name : String(name.dropLast(5)) + " video"
                return String(spelling.dropLast(name.count)) + " " + tail
            }
            return spelling
        }
    }

    // Presentation uses the same acceptance rules as command detection. A
    // highlighted phrase is a textual match, not proof a Voice action ran.
    static func matchKind(_ candidate: String, to phrase: String, similar: Bool,
                          ending: Bool = false, dictionaries: PhraseDictionaries = .init()) -> MatchKind? {
        guard equivalent(candidate, to: phrase, similar: similar, allowEndAddressEdit: ending, dictionaries: dictionaries) else { return nil }
        let expected = words(phrase)
        let actual = words(candidate).joined(), compact = expected.joined()
        if actual == compact { return .exact }
        if similar && dictionaries.contains(actual, for: compact) { return .dictionary }
        if (!ending && expected == ["hello", "chat"]) || (ending && expected == ["bye", "chat"])
            || controlPhrases.contains(expected.joined(separator: " "))
            || videoVariants[expected.joined(separator: " ")] != nil {
            return .dictionary
        }
        return .fuzzy
    }
    // Ethan replaced the huge combinatorial dictionary on 15 November 2026 with plausible
    // real-word ASR substitutions. Spellings below are explicit full phrases, not arbitrary
    // address/name cross-products. H Chat / B Chat discussion names remain absent. The older
    // Hey-as-discussion rule is superseded by his explicit request to add Hey Chat as a default.
    private static let wakeSpellings: Set<String> = [
        "hello chat", "hello cat", "hello chad", "hello chats", "hello chart", "hello charts", "hello chance",
        "hallo chat", "hallo chad", "hullo chat", "hullo chad", "hullo chart", "halo chat", "hollow chat",
        "yellow chat", "hello chard", "hello chants", "oh hello chat",
    ]
    private static let endSpellings: Set<String> = [
        "bye chat", "by chat", "buy chat", "byte chat", "bite chat",
        "bye chad", "by chad", "bye chats", "by chats", "bye chart", "by chart",
        "bye charts", "by charts", "buy charts", "byte charts", "by the charts",
        "goodbye chat", "good bye chat", "goodbye chad", "good buy charts", "bye bye chat",
    ]
    private static let commandDisplaySpellings = wakeSpellings.union(endSpellings).sorted()
    private static let wakeVariants = Set(wakeSpellings.map { words($0).joined() })
    private static let endVariants = Set(endSpellings.map { words($0).joined() })
    // Retain this observed phrase's existing extra context checks; it is never an End alias.
    private static let weakWakeVariants: Set<String> = ["aswellchat"]
    private static let observedEndVariants: Set<String> = []
    static var defaultVariantCounts: (wake: Int, end: Int, weakWake: Int) {
        (wakeVariants.union(weakWakeVariants).count, endVariants.count, weakWakeVariants.count)
    }
    static var defaultVariantsOverlap: Bool { !wakeVariants.union(weakWakeVariants).isDisjoint(with: endVariants) }
    private static let maximumDefaultSpan = max(
        wakeVariants.map(\.count).max() ?? 9, endVariants.map(\.count).max() ?? 9)
    private static func combinations(_ addresses: Set<String>, _ names: Set<String>) -> Set<String> {
        Set(addresses.flatMap { address in names.map { address + $0 } })
    }
    static func isWeakWakeVariant(_ candidate: String) -> Bool { weakWakeVariants.contains(candidate) }
    private var consumedWakes = 0
    private var consumedEnds = 0
    mutating func reset() { consumedWakes = 0; consumedEnds = 0 }
    static func words(_ text: String) -> [String] {
        text.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }
    static func equivalent(_ candidate: String, to phrase: String, similar: Bool, allowEndAddressEdit: Bool = false, dictionaries: PhraseDictionaries = .init()) -> Bool {
        let expected = words(phrase), actual = words(candidate).joined()
        return equivalentCompact(actual, expected: expected, compact: expected.joined(), similar: similar, allowEndAddressEdit: allowEndAddressEdit, dictionaries: dictionaries)
    }
    private static func equivalentCompact(_ actual: String, expected: [String], compact: String, similar: Bool, allowEndAddressEdit: Bool, dictionaries: PhraseDictionaries = .init()) -> Bool {
        if actual == compact { return !compact.isEmpty }
        return alternativeForms(expected, compact: compact, similar: similar, ending: allowEndAddressEdit,
                                dictionaries: dictionaries).contains(actual)
    }
    private static let allWakeVariants = wakeVariants.union(weakWakeVariants)
    private static let literalVideoVariants = videoVariants.mapValues { $0.filter { !$0.hasPrefix("paws") } }

    // An edited dictionary (including one deliberately emptied) overrides stock spellings.
    // Single comparisons and the live listener use this same rule. — GPT-6.3 Astra
    private static func alternativeForms(_ expected: [String], compact: String, similar: Bool, ending: Bool,
                                         dictionaries: PhraseDictionaries) -> Set<String> {
        if similar, let entries = dictionaries.forms(for: compact) { return entries }
        guard defaultEndings[compact] == ending else { return [] }
        let key = expected.joined(separator: " ")
        if !similar { return literalVideoVariants[key] ?? [] }
        if usesWakeDictionary(expected, similar: similar, ending: ending) { return allWakeVariants }
        if ending, expected == ["bye", "chat"] { return endVariants }
        return audioVariants[key] ?? videoVariants[key] ?? []
    }

    // Scrolling and command recognition share the main thread. Derive immutable
    // spelling and span data when its owning pattern changes, once for all the
    // speech updates and transcript highlights using that pattern. — GPT-6.3 Astra
    fileprivate struct Prepared: Equatable {
        let compact: String
        let maxSpan: Int
        let alternatives: Set<String>
        let guardSplit, inverse, exactASCII: Bool
        let initials: Set<UInt8>?

        init(_ text: String, similar: Bool, ending: Bool, dictionaries: PhraseDictionaries) {
            let expected = words(text)
            let key = expected.joined(separator: " ")
            compact = expected.joined()
            maxSpan = maximumMatchSpan(expected: expected, similar: similar, ending: ending, dictionaries: dictionaries)
            alternatives = alternativeForms(expected, compact: compact, similar: similar, ending: ending, dictionaries: dictionaries)
            guardSplit = controlPhrases.contains(key) || videoPhrases.contains(key)
            inverse = expected.first?.hasPrefix("un") == true
            exactASCII = !similar && videoVariants[key] == nil && compact.utf8.allSatisfy { $0 < 128 }

            // A non-ASCII form can start with a decomposed letter. Keep the
            // original Unicode comparison whenever the byte shortcut is unsafe.
            var leads = Set<UInt8>()
            for form in [compact] + alternatives {
                guard let first = form.utf8.first, form.utf8.allSatisfy({ $0 < 128 }) else {
                    initials = nil
                    return
                }
                leads.insert(first)
            }
            initials = leads
        }
    }

    // Extraction of the existing matches scan bound, shared with transcript
    // invalidation so longer dictionary/spelled-letter aliases cannot be missed. — GPT-6.1 Sol
    enum LiteralPrefix { case partial, complete, different }
    // A decoder can split or fuse configured words. Use the same compact text
    // and word scan bound for an unfinished literal as for the complete match.
    static func literalPrefix(_ tokens: ArraySlice<String>, compact: String, maximumSpan: Int) -> LiteralPrefix {
        guard !tokens.isEmpty, !compact.isEmpty else { return .different }
        var candidate = ""
        for word in tokens.prefix(maximumSpan) {
            candidate += word
            if candidate == compact { return .complete }
        }
        return tokens.count < maximumSpan && compact.hasPrefix(candidate) ? .partial : .different
    }
    static func maximumMatchSpan(expected: [String], similar: Bool, ending: Bool, dictionaries: PhraseDictionaries) -> Int {
        let common = similar && (expected == ["hello", "chat"] && !ending || expected == ["bye", "chat"] && ending)
        return max(common ? maximumDefaultSpan : expected.count + 1,
                   similar ? dictionaries.maximumSpan(for: expected.joined()) : 0)
    }
    static func matches(in tokens: [String], phrase: String, similar: Bool, ending: Bool = false,
                        timings: [(word: String, start: Double, end: Double)]? = nil, dictionaries: PhraseDictionaries = .init(),
                        blockSplitUn: Bool = false, startingAt: Int = 0) -> [(start: Int, end: Int)] {
        matches(in: tokens, prepared: Prepared(phrase, similar: similar, ending: ending, dictionaries: dictionaries),
                timings: timings, blockSplitUn: blockSplitUn, startingAt: startingAt)
    }

    // Ethan's “de-shut up” restores Voice sound. Phrase matching joins words, so
    // D-E, D E and De share one editable spelling. A shorter “shut up” must never
    // take the opposite action, even in notification speech or after an edit.
    fileprivate static let dePrefixes = ["D", "De", "Dee"]
    private static let restorePrefixes = Set(dePrefixes.map { $0.lowercased() } + ["un"])
    static func isEmbeddedSilence(_ words: [String], range: Range<Int>) -> Bool {
        let start = range.lowerBound
        guard start > 0, words[start].first == "s", words[range].joined() == "shutup" else { return false }
        return (1...min(start, 3)).contains { length in
            restorePrefixes.contains(words[(start - length)..<start].joined())
        }
    }

    fileprivate static func matches(in tokens: [String], prepared: Prepared,
                                    timings: [(word: String, start: Double, end: Double)]? = nil,
                                    blockSplitUn: Bool = false, startingAt: Int = 0) -> [(start: Int, end: Int)] {
        let compact = prepared.compact, maxSpan = prepared.maxSpan, exactASCII = prepared.exactASCII
        guard !compact.isEmpty else { return [] }
        var result: [(start: Int, end: Int)] = [], start = min(tokens.count, max(0, startingAt))
        while start < tokens.count {
            if let initials = prepared.initials, let first = tokens[start].utf8.first, first < 128,
               !initials.contains(first) {
                start += 1
                continue
            }
            // A letter-split inverse cannot execute its embedded silence command.
            // Found and fixed by GPT-6.1 Sol.
            let splitUn = start > 0 && tokens[start - 1] == "un"
                || start > 1 && tokens[start - 2] == "u" && tokens[start - 1] == "n"
            if splitUn, blockSplitUn || prepared.guardSplit, !prepared.inverse {
                start += 1; continue // A split "un mute" / "un silence" / "un pause" must never also match the opposite command.
            }
            var found = false
            var candidate = "", exactEnd: Int?, firstVariantEnd: Int?, asciiCandidate = exactASCII
            // Preserve exact-over-shorter-dictionary precedence while growing each
            // candidate once; repeated slice joins were in the live main-thread sample.
            // A timed-out exact match still cannot fall back to a shorter spelling.
            // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
            for length in 1...min(maxSpan, tokens.count - start) {
                let end = start + length
                candidate += tokens[end - 1]
                if candidate == compact { exactEnd = end; break }
                if exactASCII {
                    // No variant can match an exact-mode phrase, so only the prefix test remains. — Claude Opus 5.5
                    asciiCandidate = asciiCandidate && tokens[end - 1].utf8.allSatisfy { $0 < 0x80 }
                    if asciiCandidate && !compact.utf8.starts(with: candidate.utf8) { break }
                    continue
                }
                if firstVariantEnd == nil,
                   prepared.alternatives.contains(candidate),
                   closeInTime(start: start, end: end, tokens: tokens, timings: timings) {
                    firstVariantEnd = end
                }
            }
            if let end = exactEnd ?? firstVariantEnd,
               closeInTime(start: start, end: end, tokens: tokens, timings: timings),
               !isEmbeddedSilence(tokens, range: start..<end) {
                result.append((start, end)); start = end; found = true
            }
            // "Good bye Chat" must be one command, not a second nested "bye Chat".
            if !found { start += 1 }
        }
        return result
    }
    // Ethan's "hello ... much later ... chat" must not become a command.
    // These are model audio timestamps when exposed, with observed revision
    // times as fallback. StandaloneWake owns the separate post-keyword pause.
    static func maximumDuration(for wordCount: Int) -> Double { max(3, Double(wordCount) * CommandPhraseTiming.maximumWordGap) }

    static func closeInTime(start: Int, end: Int, tokens: [String],
                            timings: [(word: String, start: Double, end: Double)]?, pauseJunction: PauseJunction? = nil) -> Bool {
        guard let timings else { return true } // Text-only callers have no audio clock.
        guard timings.map(\.word) == tokens, start >= 0, end <= timings.count, start < end else { return false }
        let phrase = timings[start..<end]
        guard phrase.allSatisfy({ $0.start.isFinite && $0.end.isFinite && $0.end >= $0.start }),
              let first = phrase.first, let last = phrase.last else { return false }
        let junction = pauseJunction.flatMap { $0.index > start && $0.index < end ? $0 : nil }
        var silence = 0.0
        for index in (start + 1)..<end {
            let gap = timings[index].start - timings[index - 1].end
            let isJunction = junction?.index == index
            guard timings[index].start >= timings[index - 1].start,
                  isJunction || CommandPhraseTiming.acceptsContinuationGap(gap) else { return false }
            silence += CommandPhraseTiming.silenceAllowance(for: gap, quiet: isJunction ? junction?.quietSeconds ?? 0 : 0)
        }
        guard last.end - first.start - silence <= maximumDuration(for: end - start) + 1e-9 else { return false }
        return true
    }
    mutating func consume(_ text: String, wake: String, sleep: String, similar: Bool = false,
                          timings: [(word: String, start: Double, end: Double)]? = nil) -> PhraseCommand? {
        let tokens = Self.words(text)
        var latest: (end: Int, command: PhraseCommand, ordinal: Int)?
        var wakes = 0, ends = 0
        // Count phrase occurrences, rather than character positions: revising
        // an earlier word must not turn the same phrase into a new command.
        // Backends explicitly reset this matcher at their context boundary.
        for (phrase, command) in [(wake, PhraseCommand.wake), (sleep, .sleep)] {
            for match in Self.matches(in: tokens, phrase: phrase, similar: similar, ending: command == .sleep, timings: timings) {
                    let end = match.end
                    if command == .wake { wakes += 1 } else { ends += 1 }
                    let ordinal = command == .wake ? wakes : ends
                    if latest == nil || end >= latest!.end { latest = (end, command, ordinal) }
            }
        }
        defer { consumedWakes = max(consumedWakes, wakes); consumedEnds = max(consumedEnds, ends) }
        guard let latest, latest.ordinal > (latest.command == .wake ? consumedWakes : consumedEnds) else { return nil }
        return latest.command
    }

}

struct VoiceSnapshot: Codable {
    var pid: Int32?
    var inputRunning: Bool
    var recorderRunning: Bool
    var microphone: MicrophoneState?
    var outputMuted: Bool? = nil
    var accessibilityAllowed: Bool
    var endControlAvailable = false
    var savedVoiceActive: Bool? = nil
    // Positive saved native session identity; never an inferred AX control.
    var savedCallConfirmed: Bool? = nil
    var controlsComplete = true
    var scanNodes = 0
    var scanTimeouts = 0
    var scanDepth = 0
    var scanFailure = ""
    var applicationReady = true
    var applicationLaunching = false
    var applicationHasWindow = true
    var applicationHasWebContent = true
    var applicationAbsent = false
    // A failed AX window read is unknown, not proof that the last window closed.
    // Optional for older snapshots; production always supplies the actual fact.
    // Found and fixed by GPT-6.1 Sol. — GPT-6.1 Sol
    var applicationWindowStateKnown: Bool? = nil
    var callPresent: Bool { pid != nil && inputRunning }

    // Codex exposes End on a pending Voice panel before audio is connected.
    // A microphone control is stronger. With End alone, require corroboration
    // from audio input or a saved live session in the same Codex process.
    var voiceConnectionEvidence: String? {
        guard pid != nil, accessibilityAllowed else { return nil }
        if savedCallConfirmed == true { return "saved_native_session" }
        if microphone != nil { return "microphone_control" }
        guard endControlAvailable else { return nil }
        if savedVoiceActive == true { return "end_control_and_saved_session" }
        return inputRunning ? "end_control_and_input" : nil
    }
}

// A cached expected state never authorizes a new toggle. Unknown means stop and ask for a fresh
// check; this prevents background AX failures or Agent Flow changes from inverting a muted call.
enum GateDecision: Equatable {
    case unchanged, toggle, unavailable
    static func set(_ target: MicrophoneState, current: MicrophoneState?) -> GateDecision {
        guard let current else { return .unavailable }
        return current == target ? .unchanged : .toggle
    }
}

// Dot calls and Codex Voice share microphone labels, but not a call owner.
// The observed Dot region is Call controls; keep this one boundary shared by
// discovery and Voice exclusion. Found by Claude Opus 5.5; fixed by GPT-6.1 Sol.
enum CodexCallControlScope: Equatable {
    case voice, dot, unknown
    static func isDotContainer(role: String?, label: String) -> Bool {
        role == "AXGroup" && label == "Call controls"
    }
    static func classify(_ ancestors: [(role: String, label: String)]) -> Self {
        for ancestor in ancestors {
            if isDotContainer(role: ancestor.role, label: ancestor.label) { return .dot }
            if ["AXWindow", "AXApplication"].contains(ancestor.role) { return .voice }
        }
        return .unknown
    }
}
