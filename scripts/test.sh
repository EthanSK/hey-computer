#!/bin/zsh
# Compile and run the local regression suites with injected transports, never live Voice calls.
set -euo pipefail
cd "${0:A:h:h}"
python3 -B .agents/skills/hello-chat/scripts/test-install-staging.py
# Parse the real controls with the parser from the same installed Swift toolchain.
host="$(dirname "$(dirname "$(xcrun --find swiftc)")")/lib/swift/host"
xcrun swift -I "$host" -L "$host" -Xlinker -rpath -Xlinker "$host" Tests/ControlHelpAudit.swift
speed_sources=(Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/VoiceBridge.swift Sources/SpotifyVolumeSession.swift Sources/VoiceCallMonitor.swift Sources/Diagnostics.swift Sources/VoicePeerPriority.swift Sources/VoicePeerMailbox.swift Sources/VoiceChatReuse.swift Sources/CodexChatSpeed.swift Sources/NewVoiceDefaults.swift Sources/ModelBarVoiceSpeed.swift Sources/CodexConfigClient.swift Sources/CodexVoiceSpeed.swift Sources/CodexVoiceDraft.swift Tests/CodexChatSpeedTests.swift)
build_dir="${HELLOCHAT_BUILD_DIR:-$PWD/.build.noindex}"
mkdir -p "$build_dir"
# These individual swiftc recipes bypass SwiftPM. Build the actual library once.
detector=Sources/CodexVoiceChangeDetector
swift test --package-path "$detector" --scratch-path "$build_dir/detector" --jobs 2
detector_bin="$(swift build --package-path "$detector" --scratch-path "$build_dir/detector" --show-bin-path)"
detector_flags=(-I "$detector_bin" -I "$detector_bin/Modules" "$detector_bin/libCodexVoiceChangeDetector.a")
swiftc -swift-version 5 -parse-as-library Sources/AgentFlowRecordingCommand.swift Tests/AgentFlowRecordingCommandTests.swift -o "$build_dir/AgentFlowRecordingCommandTests"
"$build_dir/AgentFlowRecordingCommandTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandInventory.swift Tests/CommandInventoryTests.swift -o "$build_dir/CommandInventoryTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/AppCommands.swift Sources/InputAudioLevel.swift Sources/SpeechContinuity.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeAdjustment.swift Sources/VolumeCommandGrammar.swift Sources/SpotifyVolumePhrase.swift Sources/SpotifyVolumeSession.swift Sources/SpeechPreparationGate.swift Sources/CustomScriptPhrases.swift Sources/CustomActions.swift Sources/ShowChatPhrase.swift Sources/CommandRecognitionContext.swift Tests/CommandEndingPrototypeTests.swift -o "$build_dir/CommandEndingTests"
"$build_dir/CommandEndingTests"
"$build_dir/CommandInventoryTests"
swiftc -swift-version 5 -parse-as-library Sources/InputNoiseReduction.swift Tests/InputNoiseReductionTests.swift -o "$build_dir/InputNoiseReductionTests" -framework AVFoundation -framework AudioToolbox
"$build_dir/InputNoiseReductionTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/SpeechPreparationGate.swift Sources/CustomScriptPhrases.swift Sources/CustomActions.swift Tests/CustomScriptPhraseTests.swift -o "$build_dir/CustomScriptPhraseTests"
"$build_dir/CustomScriptPhraseTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/NotificationReplyCore.swift Tests/NotificationReplyCoreTests.swift -o "$build_dir/NotificationReplyCoreTests"
"$build_dir/NotificationReplyCoreTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/NotificationReplyCore.swift Tests/NotificationReplyStopSpeakingTests.swift -o "$build_dir/NotificationReplyStopSpeakingTests"
"$build_dir/NotificationReplyStopSpeakingTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/NotificationReplyCore.swift Tests/NotificationReplyCueTests.swift -o "$build_dir/NotificationReplyCueTests"
"$build_dir/NotificationReplyCueTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/NotificationReplyCore.swift Tests/NotificationReplySpellingTests.swift -o "$build_dir/NotificationReplySpellingTests"
"$build_dir/NotificationReplySpellingTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/NotificationReplyCore.swift Sources/NotificationReplySpeech.swift Tests/NotificationReplySpeechTests.swift -o "$build_dir/NotificationReplySpeechTests"
"$build_dir/NotificationReplySpeechTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/NotificationReplyCore.swift Sources/NotificationReplySpeech.swift Tests/NotificationReplyBoundaryTests.swift -o "$build_dir/NotificationReplyBoundaryTests"
"$build_dir/NotificationReplyBoundaryTests"
swiftc -swift-version 5 -parse-as-library Sources/NotificationReplyOrigin.swift Tests/NotificationReplyOriginTests.swift -o "$build_dir/NotificationReplyOriginTests" -lsqlite3
"$build_dir/NotificationReplyOriginTests"
swiftc -swift-version 5 -parse-as-library Sources/NotificationReplyOrigin.swift Tests/NotificationReplyRelayArrivalTests.swift -o "$build_dir/NotificationReplyRelayArrivalTests" -lsqlite3
"$build_dir/NotificationReplyRelayArrivalTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/TranscriptHistory.swift Sources/TranscriptArchive.swift Sources/AgentControlMailbox.swift Sources/AgentControlArchive.swift Tests/AgentControlTests.swift -o "$build_dir/AgentControlTests"
"$build_dir/AgentControlTests"
# The MCP server over a fake transport, a temporary mailbox and its own stdio loop, all in a
# private fixture home; it never reaches the installed app. — Claude Opus 5.5
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/AgentControlMailbox.swift Sources/AgentControlMCP.swift Tests/AgentControlMCPTests.swift -o "$build_dir/AgentControlMCPTests"
mcp_home=$(mktemp -d "${build_dir:A}/mcp-fixture-home.XXXXXX")
mcp_home=${mcp_home:A}
CFFIXED_USER_HOME="$mcp_home" "$build_dir/AgentControlMCPTests" "$mcp_home" "$PWD/Resources/AgentGuide.md" "$PWD/AGENTS.md"
rm -rf -- "$mcp_home"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Tests/CommandRepetitionTests.swift -o "$build_dir/CommandRepetitionTests"
"$build_dir/CommandRepetitionTests"
swiftc -swift-version 5 -parse-as-library Sources/SavedWindowFrame.swift Tests/SavedWindowFrameTests.swift -o "$build_dir/SavedWindowFrameTests" -framework AppKit
"$build_dir/SavedWindowFrameTests"
swiftc -swift-version 5 -parse-as-library Sources/InactiveWindowToolTips.swift Tests/InactiveWindowToolTipsTests.swift -o "$build_dir/InactiveWindowToolTipsTests" -framework AppKit
"$build_dir/InactiveWindowToolTipsTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Tests/CommandAvailabilityTests.swift -o "$build_dir/CommandAvailabilityTests"
"$build_dir/CommandAvailabilityTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/SpokenCommandJournal.swift Tests/SpokenCommandJournalTests.swift -o "$build_dir/SpokenCommandJournalTests"
"$build_dir/SpokenCommandJournalTests"
swiftc $detector_flags -swift-version 5 -parse-as-library $speed_sources -o "$build_dir/CodexChatSpeedTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -lsqlite3
"$build_dir/CodexChatSpeedTests"
swiftc $detector_flags -swift-version 5 -parse-as-library ${speed_sources[1,-2]} Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/AppCommands.swift Sources/ChatTitleSearch.swift Sources/ShowChatPhrase.swift Sources/ChatTitleCatalogue.swift Sources/ShowChatCommand.swift Tests/ShowChatCommandTests.swift -o "$build_dir/ShowChatCommandTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -lsqlite3
"$build_dir/ShowChatCommandTests"
swiftc $detector_flags -swift-version 5 -parse-as-library ${speed_sources[1,-2]} Tests/ModelBarVoiceSpeedTests.swift -o "$build_dir/ModelBarVoiceSpeedTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -lsqlite3
"$build_dir/ModelBarVoiceSpeedTests"
swiftc $detector_flags -swift-version 5 -parse-as-library ${speed_sources[1,-2]} Tests/VoiceChatReuseTests.swift -o "$build_dir/VoiceChatReuseTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -lsqlite3
"$build_dir/VoiceChatReuseTests"
swiftc -swift-version 5 -parse-as-library Sources/AppShortcuts.swift Tests/AppShortcutTests.swift -o "$build_dir/AppShortcutTests" -framework AppIntents
"$build_dir/AppShortcutTests"
swiftc -swift-version 5 -parse-as-library Sources/CodexVoiceChangeDetector/Sources/VoiceObserverRegistration.swift Tests/VoiceObserverRegistrationTests.swift -o "$build_dir/VoiceObserverRegistrationTests" -framework AppKit -framework ApplicationServices
"$build_dir/VoiceObserverRegistrationTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/SettingsNumberBinding.swift Sources/SpotifyVolumeSession.swift Tests/SpotifyVolumeTests.swift -o "$build_dir/SpotifyVolumeTests"
"$build_dir/SpotifyVolumeTests" "$build_dir/SpotifyVolumeChecks.noindex"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeCommandGrammar.swift Sources/SpotifyVolumePhrase.swift Sources/SpotifyVolumeSession.swift Tests/SpotifyVolumePhraseTests.swift -o "$build_dir/SpotifyVolumePhraseTests"
"$build_dir/SpotifyVolumePhraseTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeCommandGrammar.swift Sources/SpotifyVolumePhrase.swift Sources/SpotifyVolumeSession.swift Sources/SpeechPreparationGate.swift Sources/CustomScriptPhrases.swift Sources/CustomActions.swift Sources/ShowChatPhrase.swift Sources/CommandRecognitionContext.swift Tests/ValueRolloverTests.swift -o "$build_dir/ValueRolloverTests"
"$build_dir/ValueRolloverTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/SpeechPreparationGate.swift Sources/CustomScriptPhrases.swift Sources/CustomActions.swift Sources/ShowChatPhrase.swift Sources/CommandRecognitionContext.swift Tests/CommandBoundaryInventoryTests.swift -o "$build_dir/CommandBoundaryInventoryTests"
"$build_dir/CommandBoundaryInventoryTests"
swiftc -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/SystemOutputVolume.swift Tests/SystemOutputVolumeTests.swift -o "$build_dir/SystemOutputVolumeTests" -framework CoreAudio -framework AudioToolbox
"$build_dir/SystemOutputVolumeTests"
swiftc -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/SystemOutputVolume.swift Tests/SystemOutputVolumeDrainTests.swift -o "$build_dir/SystemOutputVolumeDrainTests" -framework CoreAudio -framework AudioToolbox
"$build_dir/SystemOutputVolumeDrainTests"
swiftc -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/SystemOutputVolume.swift Sources/PlaybackOutputVolume.swift Tests/PlaybackOutputVolumeTests.swift -o "$build_dir/PlaybackOutputVolumeTests" -framework CoreAudio -framework AudioToolbox -framework AppKit
"$build_dir/PlaybackOutputVolumeTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeCommandGrammar.swift Sources/SpotifyVolumePhrase.swift Sources/SpotifyVolumeSession.swift Tests/VolumeCommandTests.swift -o "$build_dir/VolumeCommandTests"
"$build_dir/VolumeCommandTests"
# R9 typed value ownership and full-owner sign grammar (inert values only). — Claude Opus 5.5
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeCommandGrammar.swift Sources/SpotifyVolumePhrase.swift Sources/SpotifyVolumeSession.swift Sources/PhraseHighlights.swift Tests/ValueOwnershipTests.swift -o "$build_dir/ValueOwnershipTests"
"$build_dir/ValueOwnershipTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeCommandGrammar.swift Sources/SpotifyVolumePhrase.swift Sources/SpotifyVolumeSession.swift Tests/VolumeNearMissTests.swift -o "$build_dir/VolumeNearMissTests"
"$build_dir/VolumeNearMissTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/SpotifyVolumeSession.swift Sources/VoiceStatusRefresh.swift Tests/VoiceStatusRefreshTests.swift -o "$build_dir/VoiceStatusRefreshTests"
"$build_dir/VoiceStatusRefreshTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/SpotifyVolumeSession.swift Sources/VoiceCallMonitor.swift Tests/VoiceTimelineTests.swift -o "$build_dir/VoiceTimelineTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -lsqlite3
"$build_dir/VoiceTimelineTests" "$build_dir/SpotifyVolumeChecks.noindex/timeline.sqlite"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/VoiceBridge.swift Sources/SpotifyVolumeSession.swift Sources/VoiceCallMonitor.swift Sources/Diagnostics.swift Sources/VoicePeerPriority.swift Sources/VoicePeerMailbox.swift Tests/VoicePeerPriorityTests.swift -o "$build_dir/VoicePeerPriorityTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -lsqlite3
"$build_dir/VoicePeerPriorityTests"
# R6: Show Voice's staged result on injected ports; it reuses the selected-pane reader. — Claude Opus 5.5
swiftc $detector_flags -swift-version 5 -parse-as-library ${speed_sources[1,-2]} Sources/ShowVoiceCommand.swift Tests/ShowVoiceTests.swift -o "$build_dir/ShowVoiceTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -lsqlite3
"$build_dir/ShowVoiceTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StartupSpeech.swift Tests/StartupSpeechTests.swift -o "$build_dir/StartupSpeechTests"
"$build_dir/StartupSpeechTests" "$build_dir/StartupSpeechChecks.noindex"
speech_model_sources=(Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/SpeechPreparationGate.swift Sources/CustomScriptPhrases.swift Sources/CustomActions.swift Sources/SpeechModel.swift Sources/SpeechModelCatalog.swift Sources/SpeechModelStore.swift)
swiftc -swift-version 5 -parse-as-library $speech_model_sources Tests/SpeechModelTests.swift -o "$build_dir/SpeechModelTests" -framework AVFoundation
"$build_dir/SpeechModelTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/NotificationReplyCore.swift Sources/RecognitionWordHints.swift Tests/RecognitionWordHintsTests.swift -o "$build_dir/RecognitionWordHintsTests"
"$build_dir/RecognitionWordHintsTests"
# Optional model downloads use an injected transport and temporary folders only.
swiftc -swift-version 5 -parse-as-library $speech_model_sources Sources/SpeechModelDownloader.swift Sources/SpeechModelLibrary.swift Tests/SpeechModelStoreTests.swift -o "$build_dir/SpeechModelStoreTests" -framework AVFoundation -framework Combine
"$build_dir/SpeechModelStoreTests" "$build_dir/SpeechModelChecks.noindex" Resources/SpeechModels.json
swiftc -swift-version 5 -parse-as-library Sources/TranscriptViewport.swift Tests/TranscriptViewportTests.swift -o "$build_dir/TranscriptViewportTests"
"$build_dir/TranscriptViewportTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/AgentFlowRecordingMonitor.swift Tests/AgentFlowRecordingTests.swift -o "$build_dir/AgentFlowRecordingTests" -framework AppKit -framework ApplicationServices -framework CoreAudio
"$build_dir/AgentFlowRecordingTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/AppInstanceLock.swift Tests/AppInstanceTests.swift -o "$build_dir/AppInstanceTests"
"$build_dir/AppInstanceTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Tests/CoreTests.swift -o "$build_dir/CoreTests" -framework AppKit -framework ApplicationServices -framework CoreAudio
"$build_dir/CoreTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/InputAudioLevel.swift Sources/SpeechPCM.swift Tests/SpeechPCMTests.swift -o "$build_dir/SpeechPCMTests" -framework AVFoundation
"$build_dir/SpeechPCMTests"
swiftc -swift-version 5 -parse-as-library Sources/InputAudioLevel.swift Sources/AudioMeter.swift Tests/AudioMeterTests.swift -o "$build_dir/AudioMeterTests"
swiftc -swift-version 5 -parse-as-library Sources/InputAudioLevel.swift Sources/AudioMeter.swift Sources/HChatAppearance.swift Sources/LavaMargin.swift Sources/NativeMeter.swift Tests/MicrophoneMeterNativeTests.swift -o "$build_dir/MicrophoneMeterNativeTests" -framework SwiftUI -framework AppKit
"$build_dir/MicrophoneMeterNativeTests"
"$build_dir/AudioMeterTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/VoiceBridge.swift Sources/Diagnostics.swift Sources/SpotifyVolumeSession.swift Sources/VoiceCallMonitor.swift Sources/VoicePeerPriority.swift Sources/VoicePeerMailbox.swift Sources/VoiceChatReuse.swift Sources/CodexChatSpeed.swift Sources/CodexVoiceDraft.swift Sources/NewVoiceDefaults.swift Sources/ModelBarVoiceSpeed.swift Sources/CodexConfigClient.swift Sources/CodexVoiceSpeed.swift Sources/NativeVoice.swift Tests/NativeVoiceTests.swift -o "$build_dir/NativeVoiceTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -lsqlite3
# Keep the real configuration protocol's diagnostics in the fixture's home.
mkdir -p "$build_dir/native-test-home"
CFFIXED_USER_HOME="${build_dir:A}/native-test-home" "$build_dir/NativeVoiceTests" | tee "$build_dir/NativeVoiceTests.log"
# The owner's exact case-count assertion is the single expected-count source. Require its
# actual run stamp too: a call accidentally nested in an optional helper must fail publication.
grep -Eq '^Passed [1-9][0-9]* combined Chat fake-transport cases with injected time and no live ports$' "$build_dir/NativeVoiceTests.log"
# Spoken wake + existing-chat reuse: reuse navigation must not expire the same spoken Start
# before its new-chat fallback or reuse press (7 Dec 2026). Injected clock/navigation; no live ports.
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/VoiceBridge.swift Sources/Diagnostics.swift Sources/SpotifyVolumeSession.swift Sources/VoiceCallMonitor.swift Sources/VoicePeerPriority.swift Sources/VoicePeerMailbox.swift Sources/VoiceChatReuse.swift Sources/CodexChatSpeed.swift Sources/CodexVoiceDraft.swift Sources/NewVoiceDefaults.swift Sources/ModelBarVoiceSpeed.swift Sources/CodexConfigClient.swift Sources/CodexVoiceSpeed.swift Sources/NativeVoice.swift Tests/WakeReuseFixture.swift Tests/WakeReuseDispatchTests.swift -o "$build_dir/WakeReuseDispatchTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -lsqlite3
"$build_dir/WakeReuseDispatchTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/InputAudioLevel.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/MicrophoneInputs.swift Sources/MicrophoneCapture.swift Sources/DockMonitor.swift Sources/ResourceUsage.swift Tests/InputPolicyTests.swift -o "$build_dir/InputPolicyTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -framework AudioToolbox -framework AVFoundation -framework IOKit
"$build_dir/InputPolicyTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/InputAudioLevel.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/MicrophoneInputs.swift Sources/SystemInputSwitch.swift Sources/MicrophoneCapture.swift Sources/DockMonitor.swift Sources/ResourceUsage.swift Tests/InputSwitchTests.swift -o "$build_dir/InputSwitchTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -framework AudioToolbox -framework AVFoundation -framework IOKit
"$build_dir/InputSwitchTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/InputAudioLevel.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/MicrophoneInputs.swift Sources/SystemInputSwitch.swift Sources/MicrophoneCapture.swift Sources/DockMonitor.swift Sources/ResourceUsage.swift Tests/NamedMicrophoneFallbackTests.swift -o "$build_dir/NamedMicrophoneFallbackTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -framework AudioToolbox -framework AVFoundation -framework IOKit
"$build_dir/NamedMicrophoneFallbackTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/InputAudioLevel.swift Sources/SpeechContinuity.swift Tests/SpeechContinuityTests.swift -o "$build_dir/SpeechContinuityTests"
"$build_dir/SpeechContinuityTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/InputAudioLevel.swift Sources/SpeechContinuity.swift Tests/SpeechCommandAdmissionTests.swift -o "$build_dir/SpeechCommandAdmissionTests"
"$build_dir/SpeechCommandAdmissionTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/SpeechPreparationGate.swift Tests/SpeechPreparationTests.swift -o "$build_dir/SpeechPreparationTests"
"$build_dir/SpeechPreparationTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/Diagnostics.swift Tests/DiagnosticsTests.swift -o "$build_dir/DiagnosticsTests"
"$build_dir/DiagnosticsTests" "$build_dir/DiagnosticChecks.noindex"

swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/SpeechResampler.swift Tests/SpeechResamplerTests.swift -o "$build_dir/SpeechResamplerTests" -framework AVFoundation
"$build_dir/SpeechResamplerTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/TranscriptHistory.swift Sources/TranscriptArchive.swift Tests/TranscriptArchiveTests.swift -o "$build_dir/TranscriptArchiveTests"
"$build_dir/TranscriptArchiveTests"

# Read the one existing transcript archive in pages, then exercise the actual native
# scroller in an invisible fixture window. Its logs/preferences use a private home. — GPT-6.1 Sol
swiftc -swift-version 5 -parse-as-library Sources/TranscriptHistory.swift Tests/TranscriptHistoryTests.swift -o "$build_dir/TranscriptHistoryTests"
"$build_dir/TranscriptHistoryTests"
# Scrolling back is temporary: the return rule runs on explicit uptimes, and the native
# fixture below drives the real pane with a manual clock instead of waiting. — Claude Opus 5.5
swiftc -swift-version 5 -parse-as-library Sources/TranscriptScrollback.swift Tests/TranscriptScrollbackTests.swift -o "$build_dir/TranscriptScrollbackTests" -framework AppKit
"$build_dir/TranscriptScrollbackTests"
swiftc -DDEBUG -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/PhraseHighlights.swift Sources/HeardTranscript.swift Sources/TranscriptViewport.swift Sources/TranscriptHistory.swift Sources/TranscriptScrollback.swift Sources/TranscriptPane.swift Tests/TranscriptHistoryNativeTests.swift -framework SwiftUI -framework AppKit -framework ApplicationServices -framework CoreAudio -o "$build_dir/TranscriptHistoryNativeTests"
mkdir -p "$build_dir/TranscriptHistoryFixtureHome.noindex"
CFFIXED_USER_HOME="$build_dir/TranscriptHistoryFixtureHome.noindex" "$build_dir/TranscriptHistoryNativeTests"
# Use actual native views with synthetic levels and a manual transcript clock; never
# order a window in or start capture to qualify hidden rendering. — GPT-6.1 Sol
swiftc -DDEBUG -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/PhraseHighlights.swift Sources/HeardTranscript.swift Sources/TranscriptViewport.swift Sources/TranscriptHistory.swift Sources/TranscriptScrollback.swift Sources/TranscriptPane.swift Sources/InputAudioLevel.swift Sources/AudioMeter.swift Sources/HChatAppearance.swift Sources/LavaMargin.swift Sources/NativeMeter.swift Sources/WindowRenderingVisibility.swift Tests/HiddenRenderingNativeTests.swift -framework SwiftUI -framework AppKit -framework ApplicationServices -framework CoreAudio -o "$build_dir/HiddenRenderingNativeTests"
mkdir -p "$build_dir/HiddenRenderingFixtureHome.noindex"
CFFIXED_USER_HOME="$build_dir/HiddenRenderingFixtureHome.noindex" "$build_dir/HiddenRenderingNativeTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Tests/StandaloneWakeTests.swift -o "$build_dir/StandaloneWakeTests"
"$build_dir/StandaloneWakeTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/StartupSpeech.swift Sources/SpokenCommandJournal.swift Sources/SpeakerOutput.swift Sources/NativeOutputRouting.swift Tests/SpeakerOutputTests.swift -o "$build_dir/SpeakerOutputTests"
"$build_dir/SpeakerOutputTests"
# Preserve the original device-pause fixtures through the shared recognition context.
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/InputAudioLevel.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/StartupSpeech.swift Sources/SpokenCommandJournal.swift Sources/SpeakerOutput.swift Sources/NativeOutputRouting.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/MicrophoneInputs.swift Sources/SystemInputSwitch.swift Sources/MicrophoneCapture.swift Sources/DockMonitor.swift Sources/ResourceUsage.swift Sources/SpeechPreparationGate.swift Sources/CustomScriptPhrases.swift Sources/CustomActions.swift Sources/ShowChatPhrase.swift Sources/CommandRecognitionContext.swift Tests/PauseContinuationTests.swift -o "$build_dir/PauseContinuationTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -framework AudioToolbox -framework AVFoundation -framework IOKit
"$build_dir/PauseContinuationTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/StartupSpeech.swift Sources/SpokenCommandJournal.swift Sources/SpeakerOutput.swift Sources/NativeOutputRouting.swift Tests/NativeOutputRoutingTests.swift -o "$build_dir/NativeOutputRoutingTests" -framework CoreAudio
"$build_dir/NativeOutputRoutingTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/StartupSpeech.swift Sources/SpokenCommandJournal.swift Sources/SpeakerOutput.swift Sources/NativeOutputRouting.swift Tests/CommandWordingTests.swift -o "$build_dir/CommandWordingTests"
"$build_dir/CommandWordingTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/StartupSpeech.swift Tests/PhraseListTests.swift -o "$build_dir/PhraseListTests"
"$build_dir/PhraseListTests"
python3 scripts/sync-video-music-contract.py --check
swiftc -swift-version 5 -parse-as-library Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Tests/VideoMusicResumeTests.swift -o "$build_dir/VideoMusicResumeTests"
"$build_dir/VideoMusicResumeTests" "$PWD/Tests/Fixtures/SpotifyIdentityV1.json"
swiftc -swift-version 5 -parse-as-library Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Tests/VideoMusicObservationTests.swift -o "$build_dir/VideoMusicObservationTests"
"$build_dir/VideoMusicObservationTests"
swiftc -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Sources/VideoBridge.swift Tests/VideoMusicBridgeTests.swift -o "$build_dir/VideoMusicBridgeTests" -framework Combine
"$build_dir/VideoMusicBridgeTests"
swiftc -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Sources/VideoBridge.swift Tests/VideoBridgeTests.swift -o "$build_dir/VideoBridgeTests" -framework Combine
"$build_dir/VideoBridgeTests"
# OI-178/OI-186 (Chrome Zoom): arithmetic, strict replies, inspect/set/successor and the scheduler hook; inert transport. — Claude Opus 5.5
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/DesktopSession.swift Sources/AppCommands.swift Sources/AppActivation.swift Sources/DesktopCommands.swift Sources/Diagnostics.swift Sources/ChromeTabZoom.swift Tests/ChromeTabZoomTests.swift -o "$build_dir/ChromeTabZoomTests" -framework AppKit -framework ApplicationServices
"$build_dir/ChromeTabZoomTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/DesktopSession.swift Sources/AppCommands.swift Sources/AppActivation.swift Sources/DesktopCommands.swift Sources/Diagnostics.swift Sources/ChromeTabZoom.swift Tests/ChromeTabZoomWireTests.swift -o "$build_dir/ChromeTabZoomWireTests" -framework AppKit -framework ApplicationServices
"$build_dir/ChromeTabZoomWireTests"
swiftc -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Sources/VideoBridge.swift Tests/RewindCommandTests.swift -o "$build_dir/RewindCommandTests" -framework Combine
"$build_dir/RewindCommandTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeCommandGrammar.swift Sources/SpotifyVolumePhrase.swift Sources/SpotifyVolumeSession.swift Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Sources/VideoBridge.swift Tests/YouTubeVolumeTests.swift -o "$build_dir/YouTubeVolumeTests" -framework Combine
"$build_dir/YouTubeVolumeTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeCommandGrammar.swift Sources/SpotifyVolumePhrase.swift Sources/SpotifyVolumeSession.swift Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Sources/VideoBridge.swift Tests/VideoVolumeCommandTests.swift -o "$build_dir/VideoVolumeCommandTests" -framework Combine
"$build_dir/VideoVolumeCommandTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/DesktopSession.swift Sources/AppCommands.swift Sources/AppActivation.swift Sources/DesktopCommands.swift Sources/ChromeTabZoom.swift Sources/Diagnostics.swift Tests/DesktopCommandTests.swift -o "$build_dir/DesktopCommandTests" -framework AppKit -framework ApplicationServices
"$build_dir/DesktopCommandTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/StartupSpeech.swift Sources/SpokenCommandJournal.swift Sources/SpeakerOutput.swift Sources/NativeOutputRouting.swift Sources/DesktopSession.swift Sources/AppCommands.swift Sources/AppActivation.swift Sources/DesktopCommands.swift Sources/ChromeTabZoom.swift Sources/HistoryNavigation.swift Sources/WindowDisplay.swift Sources/Diagnostics.swift Tests/NavigationMediaTests.swift -o "$build_dir/NavigationMediaTests" -framework AppKit -framework ApplicationServices
"$build_dir/NavigationMediaTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/AppCommands.swift Tests/AppSpellingTests.swift -o "$build_dir/AppSpellingTests"
"$build_dir/AppSpellingTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/DesktopSession.swift Sources/AppCommands.swift Sources/AppActivation.swift Sources/DesktopCommands.swift Sources/ChromeTabZoom.swift Sources/Diagnostics.swift Tests/BambuAppSpellingTests.swift -o "$build_dir/BambuAppSpellingTests" -framework AppKit -framework ApplicationServices
"$build_dir/BambuAppSpellingTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/DesktopSession.swift Sources/AppCommands.swift Sources/AppActivation.swift Sources/DesktopCommands.swift Sources/ChromeTabZoom.swift Sources/Diagnostics.swift Tests/VeSyncAppSpellingTests.swift -o "$build_dir/VeSyncAppSpellingTests" -framework AppKit -framework ApplicationServices
"$build_dir/VeSyncAppSpellingTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/ShowChatPhrase.swift Tests/ShowChatPhraseTests.swift -o "$build_dir/ShowChatPhraseTests"
"$build_dir/ShowChatPhraseTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/AppCommands.swift Sources/ChatTitleSearch.swift Tests/ChatTitleSearchTests.swift -o "$build_dir/ChatTitleSearchTests"
"$build_dir/ChatTitleSearchTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/AppCommands.swift Sources/ChatTitleSearch.swift Sources/ChatTitleCatalogue.swift Tests/ChatTitleCatalogueTests.swift -o "$build_dir/ChatTitleCatalogueTests" -lsqlite3
"$build_dir/ChatTitleCatalogueTests" "$build_dir/ChatTitleCatalogueChecks.noindex"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Sources/VideoBridge.swift Sources/AppCommands.swift Sources/Diagnostics.swift Sources/SpotifyVolumeSession.swift Sources/SpeechPreparationGate.swift Sources/CustomScriptPhrases.swift Sources/CustomActions.swift Sources/CustomCommandSound.swift Sources/NotificationReplyCore.swift Sources/FeedbackSounds.swift Tests/FeedbackSoundTests.swift -o "$build_dir/FeedbackSoundTests" -framework AppKit -framework Combine -framework AVFoundation
"$build_dir/FeedbackSoundTests"
# OI-196: the highlight suite installs the real value and title parsers, exactly as GateModel does.
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeCommandGrammar.swift Sources/SpotifyVolumePhrase.swift Sources/SpotifyVolumeSession.swift Sources/ShowChatPhrase.swift Sources/CommandArgumentPresentation.swift Sources/PhraseHighlights.swift Tests/PhraseHighlightTests.swift -o "$build_dir/PhraseHighlightTests"
"$build_dir/PhraseHighlightTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/StartupSpeech.swift Sources/SpokenCommandJournal.swift Sources/SpeakerOutput.swift Sources/NativeOutputRouting.swift Sources/PhraseHighlights.swift Tests/PluralPhraseTests.swift -o "$build_dir/PluralPhraseTests"
"$build_dir/PluralPhraseTests"

swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Tests/AppPathsTests.swift -o "$build_dir/AppPathsTests"
"$build_dir/AppPathsTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/WarmSpeechLease.swift Sources/WarmSpeechChannel.swift Sources/SpeechModelCatalog.swift Sources/WarmSpeechTicket.swift Sources/InstalledBuildRecord.swift Tests/InstalledBuildRecordTests.swift -o "$build_dir/InstalledBuildRecordTests"
"$build_dir/InstalledBuildRecordTests"
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Tests/CodexDiscoveryTests.swift -o "$build_dir/CodexDiscoveryTests" -framework AppKit -framework ApplicationServices -framework CoreAudio
"$build_dir/CodexDiscoveryTests" | tee "$build_dir/CodexDiscoveryTests.log"
grep -Eq '^Passed [1-9][0-9]* passive Chat audio collector fixtures; every AX/app port was injected and no UI write ran$' "$build_dir/CodexDiscoveryTests.log"
python3 scripts/test-transcript-backup.py
python3 scripts/test-release.py
python3 scripts/test-command-test-product.py
python3 scripts/test-speaker-owner-regressions.py
python3 scripts/test-fetch-speech-models.py
# Only the isolated, no-network control path. No pairing, microphone or lighting effects.
if command -v node >/dev/null && node -e 'process.exit(Number(process.versions.node.split(".")[0]) >= 18 ? 0 : 1)'; then
  node Resources/MicLight/controller.mjs --check
  node --test Tests/MicLightTransport.mjs Tests/HueLights.mjs
elif [[ -n "${GITHUB_ACTIONS:-}" ]]; then
  echo "Mic Light offline checks need Node.js 18 or later" >&2
  exit 1
fi
python3 scripts/test-prepare-site.py
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/UpdateSafety.swift Tests/UpdateSafetyTests.swift -o "$build_dir/UpdateSafetyTests" -framework ApplicationServices
"$build_dir/UpdateSafetyTests"
swiftc -swift-version 5 -parse-as-library Sources/StartupOwnership.swift Tests/StartupOwnershipTests.swift -o "$build_dir/StartupOwnershipTests"
"$build_dir/StartupOwnershipTests"
swiftc -swift-version 5 -parse-as-library Sources/UpdateInstallation.swift Tests/UpdateInstallationTests.swift -o "$build_dir/UpdateInstallationTests"
"$build_dir/UpdateInstallationTests"
zsh scripts/test-warm-speech.sh

swiftc -swift-version 5 -parse-as-library Sources/DesktopSession.swift Tests/DesktopSessionTests.swift -o "$build_dir/DesktopSessionTests" -framework AppKit
"$build_dir/DesktopSessionTests"

swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/PhraseHighlights.swift Sources/HeardTranscript.swift Tests/TranscriptRenderingTests.swift -o "$build_dir/TranscriptRenderingTests" -framework SwiftUI
"$build_dir/TranscriptRenderingTests"

swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/PhraseHighlights.swift Tests/PhraseDictionaryTests.swift -o "$build_dir/PhraseDictionaryTests" -framework AppKit -framework ApplicationServices -framework CoreAudio
"$build_dir/PhraseDictionaryTests"

python3 scripts/prepare-command-help.py --check

# Named command defaults and relative adjustments use injected players/hardware only.
swiftc -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/SpeechPreparationGate.swift Sources/CustomScriptPhrases.swift Sources/CustomActions.swift Sources/CustomCommandSound.swift Tests/CustomCommandSoundTests.swift -o "$build_dir/CustomCommandSoundTests" -framework AVFoundation
"$build_dir/CustomCommandSoundTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/SpeechPreparationGate.swift Sources/CustomScriptPhrases.swift Sources/CustomActions.swift Sources/CustomCommandSound.swift Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Sources/VideoBridge.swift Sources/AppCommands.swift Sources/Diagnostics.swift Sources/VolumeAdjustment.swift Sources/SpotifyVolumeSession.swift Sources/NotificationReplyCore.swift Sources/FeedbackSounds.swift Tests/CustomCommandFeedbackTests.swift -o "$build_dir/CustomCommandFeedbackTests" -framework AppKit -framework Combine -framework AVFoundation
"$build_dir/CustomCommandFeedbackTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeAdjustment.swift Sources/VolumeCommandGrammar.swift Sources/SpotifyVolumePhrase.swift Sources/SpotifyVolumeSession.swift Sources/SystemOutputVolume.swift Tests/RelativeVolumeTests.swift -o "$build_dir/RelativeVolumeTests" -framework CoreAudio
"$build_dir/RelativeVolumeTests"

# This exceptional End spelling only enters the shared detector after a real final.
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/VolumeAdjustment.swift Sources/SpotifyVolumeSession.swift Sources/FinalizedEndSpelling.swift Tests/FinalizedEndSpellingTests.swift -o "$build_dir/FinalizedEndSpellingTests"
"$build_dir/FinalizedEndSpellingTests"
swiftc -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/CodexWindowWidth.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Tests/CodexWindowWidthTests.swift -o "$build_dir/CodexWindowWidthTests" -framework AppKit -framework ApplicationServices -framework CoreAudio
"$build_dir/CodexWindowWidthTests"

swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Tests/ShowTranscriptionPhraseTests.swift -o "$build_dir/ShowTranscriptionPhraseTests"
"$build_dir/ShowTranscriptionPhraseTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Tests/ZoomRepeatTests.swift -o "$build_dir/ZoomRepeatTests"
"$build_dir/ZoomRepeatTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Tests/PoliteCommandOpenerTests.swift -o "$build_dir/PoliteCommandOpenerTests"
"$build_dir/PoliteCommandOpenerTests"
swiftc -swift-version 5 -parse-as-library Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Tests/EndAttributionTests.swift -o "$build_dir/EndAttributionTests"
"$build_dir/EndAttributionTests"
# Voice Clarity: shipped EQ, renderer and tap session engine on synthetic audio and injected
# hardware, then the main-actor owner and Settings lines. No tap, device or prompt. — Claude Opus 5.5
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/SettingsNumberBinding.swift Sources/SpotifyVolumeSession.swift Sources/VoiceClarityEqualizer.swift Sources/VoiceClarityPolicy.swift Sources/VoiceClarityAudio.swift Tests/VoiceClarityTests.swift -o "$build_dir/VoiceClarityTests" -framework CoreAudio -framework AudioToolbox
"$build_dir/VoiceClarityTests"
swiftc $detector_flags -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/SettingsNumberBinding.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/DesktopSession.swift Sources/AppActivation.swift Sources/Diagnostics.swift Sources/VoiceBridge.swift Sources/SpotifyVolumeSession.swift Sources/VoiceCallMonitor.swift Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Sources/MusicPlayback.swift Sources/SpotifyVoiceVolume.swift Sources/VoiceClarityEqualizer.swift Sources/VoiceClarityPolicy.swift Sources/VoiceClarityAudio.swift Sources/InputAudioLevel.swift Sources/LavaMargin.swift Sources/HChatAppearance.swift Sources/CommandInfoButton.swift Sources/VoiceClarity.swift Tests/VoiceClaritySettingsTests.swift -o "$build_dir/VoiceClaritySettingsTests" -framework AppKit -framework ApplicationServices -framework CoreAudio -framework AudioToolbox -framework SwiftUI -lsqlite3
"$build_dir/VoiceClaritySettingsTests"
# The command regression gate's pure owner. scripts/test-command-regressions.sh runs every
# case again at the GateModel owner with a checked count. — Claude Opus 5.5
swiftc -swift-version 5 -parse-as-library Sources/VolumeAdjustment.swift Sources/AppPaths.swift Sources/CommandPhraseTiming.swift Sources/GateCore.swift Sources/CommandRepetition.swift Sources/StandaloneWake.swift Sources/CommandEnding.swift Sources/CommandPlaybackEvidence.swift Sources/CommandTimingSettings.swift Sources/PhraseHighlights.swift Sources/SpotifyMusicIdentityContract.generated.swift Sources/VideoMusicWireContract.generated.swift Sources/VideoMusicResume.swift Sources/VideoMusicObservation.swift Sources/VideoBridge.swift Tests/CommandRegressionTests.swift -o "$build_dir/CommandRegressionTests" -framework Combine
"$build_dir/CommandRegressionTests" "$PWD/Tests/Fixtures/CommandRegressions.json"
