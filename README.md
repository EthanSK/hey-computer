<p align="center"><img src="docs/icon.svg" width="112" height="112" alt="Hey Mac icon"></p>

# Hey Mac

<!-- tagline:start -->
Hands-free control
<!-- tagline:end -->

Say **Hello Chat** to start Codex Voice, and **Bye Chat** to end it.

Hey Mac listens for commands on your Mac. Open apps, switch speakers, play a video or dictate a message without reaching for the keyboard. You can also use it to start and end Codex Voice.

[Website](https://ethansk.github.io/hey-mac/) · [Watch the narrated walkthrough](https://ethansk.github.io/hey-mac/#walkthrough)

> [!NOTE]
> [Download Hey Mac for Apple Silicon](https://github.com/EthanSK/hey-mac/releases/latest). Release builds are signed and notarised, with automatic updates and **Check for Updates…** in the app menu and Settings. You can also [build from source](#build-from-source).

Say **Start Agent Flow** or **Stop Agent Flow** to control the current dictation, including one started with the mouse. Saying the app name alone does nothing. Start leaves an existing recording alone. Stop needs a compatible running Agent Flow and never starts a recording. Edit each phrase and its spellings on Home.

Say **Send Agent Flow** to dictate to the Codex chat selected when recording starts. Say **Send Agent Flow new chat** to use a new chat instead. Hey Mac waits briefly for “new chat”, even during video playback. Wait for Agent Flow to start recording before dictating. Stop the recording as usual. Agent Flow handles delivery. You need a version that supports choosing a chat for one recording. Hey Mac leaves a busy recorder and your usual destination alone.

## How It Works

Sentence timing is on by default. Most commands only need a 0.3-second pause after the command and any argument. **Go back**, **Zoom in**, **Speak**, **Speak again**, opening or switching apps, and sizing windows also need a 0.3-second pause before them or the start of a new utterance. This helps ignore phrases like “as we zoom in”. Another word within that time continues the sentence and cancels the pending command. You can still chain complete commands without pausing between them. When Agent Flow Bridge confirms a video is playing, pause for 0.6 seconds after **Go back** or its repeat count. During playback, **Before and after** still applies. Most other commands need no pause. If playback cannot be read, normal timing stays in effect. Find the switch and explanation in **Settings → Recognition**. Open a command’s gear to use the app setting, **After only**, **Before and after** or **Off**. Notification Reply and speech dismissal keep their own current-notification rules.

Sentence detection is a separate, local choice in each command’s gear. Back starts On for phrases such as “you can” and “you can’t” immediately before the command. “Can you” in the opposite order doesn’t match. A new utterance or measured gap of at least 0.3 seconds breaks the comparison. Other commands start Off. Edit Before and After as comma-separated phrases. An active After list needs the matching words, a mismatch or an observed speech ending. Trial shows recent matches in Legend without holding or skipping commands. Rejection words, manual spellings and timing still apply independently. Playback changes the pause, leaving the sentence rules in place.

| Say | What happens |
| --- | --- |
| **Hello Chat** | Opens Voice in Codex. No need to turn it on first. Uses the configured phrase and the sentence-timing choice above. Hey Mac cannot identify the speaker or tell a quoted phrase from a request. |
| **Mute Chat** / **Unmute Chat** | Sends the current Codex Voice microphone and sound shortcuts once each. Last command reports Sent; their resulting state is unverified. |
| **Mute mic** / **Unmute mic** | With the default spellings enabled, **Mute voice** and **Unmute voice** also control only the microphone. Hey Mac sends the Codex microphone shortcut once. **Sent** leaves the resulting state unverified. |
| **Silence Voice**, **Shush**, **Shh**, **Shut up**, **Silence Chat**, **Silent Chat**, **Mute speakers**, **Silent speaker(s)** / **Unsilence Voice**, **Unshush**, **Unshh**, **No shut up**, **Speak**, **Speak again**, **Unsilence Chat**, **Unsilent speaker(s)**, **Unmute speaker(s)** | Each sends one Voice speaker toggle; the microphone stays independent. Configured aliases share the sentence-timing choice above. Bare **Unmute** controls the speaker. It can also start **Unmute Chat** or **Unmute voice**. With sentence timing on, the short form waits for the pause or a final result so the last word can pick the right control. The recognizer’s progress before it showed **Unmute** cannot by itself prove that pause. Silence Voice stays immediately above Unsilence Voice on Home. |
| **Bye Chat** | Ends Voice, after checking Codex's End Voice control is showing. Also cancels Voice while it's opening, and ends a call you started yourself in Codex. |
| **Pause music** / **Play music** | Play leaves music running when Hey Mac can see that Spotify or Apple Music is playing. Otherwise it sends the Mac’s Play/Pause key, which can pause an unreadable player. Pause sends that key once. macOS chooses the player. |
| **Next track**, **Next song** | Presses Next Track once. If Spotify is playing and Hey Mac can read the track, it checks whether a different track starts playing. It never skips twice to check. |
| **Go back** / **Go forward** (also **Go forth**) | Sends the standard auxiliary Back/Forward mouse-button pair through macOS’s hardware-input route, like Agentic Mouse. “Go” is required by the stock phrases. Hey Mac checks that the same app remains active and does not move focus, the cursor or the text caret. The receiving app owns navigation support. |
| **Switch audio to Kitchen**, **Switch speakers computer** | Selects a saved ordinary playback destination. Configure its names and output in Switch audio’s gear. Microphone and alert output stay independent; existing prefixes and mappings are retained. |
| **Switch input** + a microphone name, **Switch input** | Selects the Mac microphone. In its gear, add each microphone you use with its names and spellings, then say the phrase followed by a name, such as “Switch input to Headset”. With **Plurals** on, a saved name also works as a plural, such as “Switch input to Headsets”. On its own, the phrase uses Hey Mac’s current Command microphone, or the microphone or priority order chosen in the gear. Speaker output stays unchanged. No personal device is preconfigured. |
| **Volume thirty**, **Volume to 30 percent**, **Set volume thirty** | Sets the current playback output from 0–100 without changing its route, microphone, alert output or mute. An enabled known relay uses its actual active destination; a stopped relay keeps ordinary Mac output volume. Hardware without adjustable software volume reports that limitation. Use **Volume plus ten** or **Volume minus ten** for a relative change. This is separate from Spotify. |
| **Spotify volume normal**, **Spotify volume lower** / **lowered** | During Voice with automatic lowering enabled, Normal restores the saved pre-chat level. Lower/Lowered uses the configured maximum volume during Voice; a muted microphone or silenced Voice still keeps the normal level. The existing Spotify settings are also in this command’s gear. |
| **YouTube volume thirty**, **Video volume 30 percent** | Sets the chosen YouTube player from 0–100 through Agent Flow Bridge. **Video volume plus ten** and **Video volume minus ten** add or subtract ten percentage points; **up ten** and **down ten** work too. Playing, paused and mute states stay the same. Relative changes require updated native bridge and extension support; older versions report that an update is needed without sending the change. |
| **Spotify volume 40**, **Spotify volume forty percent** | Sets the running Spotify player to a volume from 0 to 100. Spoken numbers work too; “forty five” sets 45. Keeps system volume, playback and your saved maximum volume during Voice unchanged. Use **Spotify volume plus ten** or **Spotify volume minus ten** for a relative change. A deliberate volume choice stays in place after the call. |
| **Set speed Standard / Fast / Ultrafast** | Sets the current Codex Voice chat’s speed through Model Bar, preserving model and reasoning. Codex may remember the selected speed for future chats. Requires Model Bar build 62 or newer. |
| **Pause video** / **Play video** | Controls one Chrome video through [Agent Flow Bridge](https://github.com/EthanSK/AgentFlow/tree/main/companions/youtube-bridge#install). Works with YouTube and standard web video players. Play's gear has **Use previous Spotify state**, on by default: pause Spotify only if it was paused while watching that same video. Music that played alongside it is left alone. Missing history or an older bridge leaves Spotify unchanged. |
| **Codex window right**, **Safari top half**, **Chrome full** | Say a running app’s name, then **window** and **left**, **right**, **top** or **bottom**. You can also say the direction followed by **half**. **Full**, **fullscreen** and **full screen** fill the usable desktop on the same display. Requires [Agentic Mouse](https://github.com/EthanSK/agentic-mouse) with Accessibility access. Use 1.4.23 or later for top and bottom. |
| **Switch app Chrome** / **Open app Chrome** | Both bring the app forward, opening it if it isn't running. Accepts common names and clear mishearings such as “BS Code” for VS Code. Say the full app name when two apps sound similar. |
| **Show me Codex**, **Show Codex**, **Show app Codex** / **Open Safari** | Brings the named app forward. Short forms accept an exact name or a saved spelling. |
| **Show voice** | Opens the current Voice conversation in Codex, or the most recent saved Voice chat after a call. |
| **Show chat kitchen audio** | Finds an approximate chat title and shows one clear match in the Codex editor. Searches pinned chats by default; turn off **Search pinned chats only** in its Home gear to include other local Codex chats. Similar or duplicate names need more of the title. Titles are data, so command words inside a title do not run other actions. This opens the chat without starting Voice. |
| **Show live transcription** | Brings Hey Mac’s existing Home window forward and scrolls to Live transcription, without clearing it or changing Voice. Its gear edits the phrase, spellings, cue and repeat setting. |
| **Rewind video thirty seconds** | Moves the selected browser video back by the spoken number of seconds (1–3,600), keeping its paused or playing state. Numeric and spoken numbers work, with optional “by”. A number followed by “seconds” runs immediately. A unitless number can also finish at a real word-time boundary before later speech; otherwise it waits for the existing recognition final. Without a number, the phrase uses the saved Home amount when speech recognition finishes the phrase; add “now” to use that amount immediately. This prevents a partial “Rewind video” from first seeking by the default before its number arrives. A brief message shows how far the video actually moved. The rewind sound plays once on confirmation if enabled. Existing fixed phrases and sounds stay available under Fixed timings. |
| **Zoom in** / **Zoom out** | Sends one zoom step to the front app. Most apps get the standard zoom shortcut and decide what it does. In Google Chrome, Agent Flow Bridge moves to Chrome's next zoom level; without the Bridge, the shortcut is sent. |
| **Zoom in 20**, **Zoom out 20 percent** | Changes Google Chrome's zoom by 20% of its current zoom, so “Zoom in 20” at 150% gives 180%. Exact amounts work only in Chrome, through Agent Flow Bridge's tab-zoom support; Chrome's range is 25% to 500%, and an amount outside it isn't set. Other apps can't report their zoom, so Hey Mac sends nothing and says why. |
| **Set zoom 150**, **Zoom 80**, **Zoom to 120 percent** | Sets Google Chrome's zoom to exactly that percentage, from 25% to 500%, through Agent Flow Bridge's tab-zoom support. Other apps get nothing and Hey Mac says why; **Zoom in** and **Zoom out** without a number still work everywhere. |
| **Zoom in three times**, **Go back 3** | Runs a command that many times, up to 100. Repeat count is on for every command by default. Say the number after the whole command, including any app or speaker name. Without a number, it runs once. For rewind and zoom, always include “times”, since a number alone can be a distance or percentage. For Spotify volume, separate the value with “percent”: “Spotify volume forty percent three times”. Play music checks for playback each time. Repeated Play/Pause key presses can leave playback as it was. Turn off **Repeat count** in a command’s gear on Home. |

Each Voice, video, music, app, zoom and custom command has its own short sound. Most commands play their sound once when Hey Mac starts them. Repeats and corrections don’t replay it. Rewind waits until the browser reports how far the video moved. Check Last command for the result. Ending a call directly in Codex also plays the End sound, without repeating one already played for that call. Buttons and keyboard shortcuts keep their existing sounds.

Notification Replies' four controls also have distinct quiet cues, with **Sound** in each gear. Each plays once when its control is accepted: Reply, End reply for a nonempty submission request, Cancel reply and stop speaking. Speaker cleanup is reported separately. Saved sound overrides, None and the app's sound-effect volume are kept.

For safe conversation about the app, call the helper **Hey Mac** and its End command **B Chat**. These are discussion names, not extra voice commands. The default dictionary no longer accepts the old UI-name alias or B/Be/Bee spellings as End. Every command phrase, End included, is matched literally wherever it's heard, so use these names when discussing a command. Matching and transcript highlighting share the dictionary.

Speech recognition runs on your Mac, by default with the bundled Nemotron model through Core ML, using CPU and Neural Engine with GPU off. Hey Mac then drives Codex through its own Voice shortcut and End Voice control. Local phrase detection needs no Agent Flow, proxy, server, account or API key.

Say **Volume undo** or **Volume redo** to move one change at a time. **Spotify volume**, **Zoom** in Chrome and **Set speed** in Codex Voice take the same endings. Hey Mac remembers up to 32 verified changes per target until it quits. A new change clears that target’s redo steps. **YouTube volume** and **Video volume** require an Agent Flow Bridge with player history support. They never change Mac volume.

## Requirements

- A Mac with Apple Silicon. The Core ML speech models need a Neural Engine.
- macOS 15 or later. Optional Apple Speech needs macOS 26 or later and installed English speech files.
- The Codex desktop app, signed in, with Voice available on your account. Hey Mac finds Codex by its bundle identifier, so both `Codex.app` and older installs named `ChatGPT.app` work.
- Internet for Codex Voice. Hey Mac's own detection doesn't need it.
- To build: Xcode 26 or later (Swift 6.2 toolchain) and Python 3. The first build downloads the pinned default speech model, so it needs internet too.

## Recommended Setup

If you already use the app, choose **Check for Updates**. Keep your existing installation in place. The app name changes to Hey Mac. Your phrases, settings, permissions and local files use the same app identity. The older installation path can still be called `HelloChat.app` on disk.


1. Open Codex, sign in and start Voice yourself once to check it works.
2. [Download Hey Mac](https://github.com/EthanSK/hey-mac/releases/latest), unzip it and move `Hey Mac.app` to `/Applications`.
3. Open Hey Mac. It fills unset **Voice chat hotkey** (Command-Control-Shift-V) and **End voice chat** (Control-Option-Shift-V), preserving existing choices and leaving **Toggle voice chat** alone. If Codex is already running, restart it once to apply new shortcuts. If a default shortcut is already used, resolve the conflict in Codex settings. Allow **Microphone** for local listening and **Accessibility** for Codex's Voice shortcut and End Voice control. If macOS doesn't ask for Accessibility, add Hey Mac in System Settings → Privacy & Security → Accessibility.
4. Choose your microphone on Home. **System default** follows macOS's default input. The gear beside **Command microphone** opens an optional **Priority order**: add microphones, move them up or down, and turn it on to use the first connected one. If none listed is connected, Hey Mac follows the system default. Turning priority order off restores your saved single choice. Codex Voice keeps its own input setting.
5. Leave **Local speech model** on **Nemotron Speech EN 0.6B** to get started. It’s included and needs no separate download or API key. Turn on **Listening enabled**. While the local neural model loads, the meter shows the selected microphone’s level. Wait for **Listening** before speaking a command. Hey Mac discards speech during startup. Listening status is also in the menu bar. Transcripts are saved on this Mac by default. To stop saving, turn off **Save transcripts** in **Settings → Transcript Archive**.
6. Say **Hello Chat**. When you're done, say **Bye Chat**.

If Microphone access was denied, use **Microphone settings…** on Home. After allowing access in macOS, return to Hey Mac: it resumes the retained Listening On choice once. Turning Listening Off cancels that recovery. Click the **Hey Mac** version row at the top of the menu to open Home; the separate Voice item keeps your configured start or end phrase.

## Agent Bridge

A paired agent can discover Hey Mac's native actions and edit its settings on the receiving Mac. Read the [agent control protocol](docs/agent-control.md) for discovery, arguments, call identities and receipts.

Local agents can also use Hey Mac as an MCP server: configure your client to start `"/Applications/Hey Mac.app/Contents/MacOS/HelloChat" --mcp`. It offers Hey Mac's operations as five tools, sends control guidance and the full public project `AGENTS.md` at startup, and exposes the full agent guide and project instructions as resources. Hey Mac needs to be running. See [MCP setup](docs/agent-control.md#mcp-server).

## Siri and Apple Vocal Shortcuts

Hey Mac provides eight native actions in Apple's Shortcuts app: Start chat, End chat, Mute chat microphone, Unmute chat microphone, Silence chat speakers, Restore chat speakers, Set Voice to Ultrafast and Get chat status. They use the same controls as the app. Start can work while local listening is off; it does not turn the local speech model on. Get chat status only reads the current state.

**Set Voice to Ultrafast**, also in Settings, opens the current local Voice chat and selects Ultrafast in Codex’s native Speed menu. It keeps that chat’s model, reasoning and draft. The selection applies to its next turn; it does not change a running turn or the realtime speaking voice. If Voice is off, the chat name is ambiguous, more than one chat pane is open or you start interacting during selection, the action refuses rather than guessing. Like Codex’s own speed control, it may remember the selected speed for future chats.

In **Settings → Integrations → Codex Model Bar · Voice startup**, choose the model, reasoning and speed for new Voice chats. Install and open [Model Bar](https://ethansk.github.io/codex-model-bar/) build 86 or newer and allow Accessibility for automatic model and reasoning selection. On Home, install the Voice startup skill to recover opening words and finish supported per-chat settings such as speed. This needs agent tools in that chat. The first response can start before setup finishes.

**Extra startup command** can run one saved custom command after a new call connects, even with automatic model settings off. It starts with **None**. Use **+** beside a command group to create one. Choose only a command you trust to run automatically. Reopening an existing Voice chat leaves it alone.

On a supported Mac, **System Settings → Accessibility → Vocal Shortcuts** can map a personally trained phrase to one of those actions or a saved shortcut containing it. Apple processes Vocal Shortcuts audio on the device. Train it with your own voice; this app cannot supply your enrollment. Siri is another way to invoke the preconfigured app shortcuts.

Vocal Shortcuts is optional. It does not automatically replace Hey Mac's detector, and enabling both means both can hear the same request. Compare them separately before choosing. Fixed trained phrases also do not replace the variable app-name commands, ongoing transcripts or startup speech capture. Apple does not publish a head-to-head accuracy or energy comparison with Nemotron. See [Apple's Vocal Shortcuts guide](https://support.apple.com/en-mt/guide/mac-help/mchlf4548bb6/27/mac/27).

## Build From Source

```sh
git clone https://github.com/EthanSK/hey-mac.git
cd hey-mac
zsh scripts/build.sh
zsh scripts/test.sh
open .build.noindex
```

Copy `Hey Mac.app` from the opened build folder into `/Applications`, then open it. Quit an existing Hey Mac copy and move its old bundle out of `/Applications` before copying the replacement. Normal Quit preserves an independent Codex call.

Normal builds update through **Check for Updates…** or automatic updates.

**Last updated**, below Version in Settings → About and in the menu-bar menu, shows when this build was installed on this Mac, to the minute. It stays the same across restarts. Local warm updates and the normal updater leave a handover record; the replacement app confirms its identity and installation minute before showing a date. An older install, a manual copy or an update whose minute cannot be confirmed shows **Unavailable**, including the first update from a build without this record.

`scripts/build.sh`:

- resolves FluidAudio 0.18.4, pinned exactly in `Package.swift`;
- downloads the files of each model listed under `bundled` in `Resources/SpeechModels.json` (only Nemotron) at their pinned Hugging Face revision, checks each SHA-256 and bundles them with an exact copy of that catalog; the other models are downloaded in the app only when chosen;
- renders `Resources/AppIcon.svg` at every required size with `scripts/make-icon.swift`, and, when they're missing, two short test recordings with macOS's `say` (Daniel voice);
- copies the sounds, the FluidAudio licence and the third-party notices;
- signs and verifies `.build.noindex/Hey Mac.app`, then prints its path.

| Variable | Effect |
| --- | --- |
| `HELLOCHAT_BUILD_DIR` | Absolute directory for all build output, models, recordings and test executables. Defaults to `.build.noindex` in the repository. |
| `HELLOCHAT_SIGNING_IDENTITY` | Code-signing identity. Defaults to your first Developer ID Application certificate, otherwise ad-hoc. |
| `HELLOCHAT_SPEECH_FIXTURES_DIR` | Directory containing existing `SpeechCheck.wav` and `SpeechNegative.wav` to reuse instead of generating new ones. |

macOS ties Microphone and Accessibility permission to the app's signature, so with ad-hoc signing it may ask again after a rebuild. The bundle identifier stays `com.ethansk.HeyChat` from the app's earlier name, so existing permissions carry over.

### Checks

- `zsh scripts/test.sh` compiles and runs unit tests for literal phrase matching, occurrence ownership, Codex discovery, Voice control logic, audio handling, speech model packaging and downloads (with an injected transport), the transcript archive and the backup script. They never use a microphone or start a Voice call.
- `".build.noindex/Hey Mac.app/Contents/MacOS/HelloChat" --check-speech` runs the bundled recordings through the real model and matcher. Add `--model parakeet160`, `--model nemotron560` or `--model appleLocal` to try another model; a Parakeet model must be downloaded first. **Settings → Recognition → Check speech recognition** does the same from the app.
- The same executable with `--check-phrase-variants` runs text-only checks of the compiled phrase dictionary and command variants. It never captures audio, writes a transcript or starts Voice.

These checks use fixed recordings and text. They don't show how well Hey Mac hears you in your room, or prove Voice works end to end.

## In the App

The Help menu links to setup instructions and issue reporting. The main window groups the transcript, settings and commands:

- The wave at the top follows low, middle and high frequencies from the existing microphone meter. It settles back to its usual shape in quiet moments. The blue sides move with it. Use Reduce Motion in macOS to keep them still.
- Click the coloured dot beside a command to choose its colour or restore the default. The wave and sides pulse once when the command starts. Check **Last command** for the result.
- **Live transcription** comes first, with Refresh and the local transcript. Last command below it shows a command when it starts running, then its outcome; a Spotify Automation-permission failure offers Allow Spotify control directly in that entry without replaying the missed volume change. The history button opens recent command results. The transcript view stays a bounded height. Scroll up to load earlier saved recognition contexts in pages, back to the beginning of the local archive. New words follow while you are at or near the bottom. Scrolling up is temporary: your reading position stays while you scroll or select, including when an older page is added. After 10 seconds without scrolling or selecting, the next new words return the view to the bottom and drop the older pages; without new words it stays where you left it. Refresh returns to the bottom at once, then rechecks chat status. Previously saved transcripts stay unchanged. Recognition reset and quiet-period rules stay unchanged. Save transcripts still controls disk retention; turning it off creates no new archive, and existing saved files remain readable. Legend explains the colours. Purple text marks a heard command. A solid purple background means sent, green with an underline means confirmed, an orange outline means Hey Mac deliberately skipped the command and red means the command couldn’t run. Last command shows the latest result. Saved transcripts can include the position and status of matched commands. Earlier recordings without results show recognised words only. Complete command arguments share a light-blue highlight: for example, “plus ten”, “twenty seconds”, a device or app name, a chat title or a repeat count. Command parts can retain their matching colours across a recognizer reset; the original text stays unchanged. Only a confirmed result establishes the effect. Voice start/end remain in the menu bar and spoken commands.
- **Settings** groups Listening enabled, preparation or waiting messages when needed, the command microphone and its level, and Speech model. The circled star below the info button on the left of **Command microphone** opens **Recommended microphone setup** in the equipment guide. The microphone meter shows actual dBFS (0 is full scale), with a fast rise, measured fall and brief peak/clip indication. Speech model's gear opens **Settings → Local speech models**. The heading is a label, not another button.
- **Commands** groups built-in and custom commands by app or purpose. Home owns these phrase and microphone editors; the separate Settings window keeps advanced options and links back to Home. **Mute Chat** and **Unmute Chat** set both the microphone and call playback. **Mute mic** / **Unmute mic** set only the microphone. **Silence Voice** / **Unsilence Voice** keep their separate one-toggle actions.

Personal window layouts belong in **Custom commands**, not the built-in list. Their scripts can invoke the installed executable with `--codex-window-size width FRACTION [DISPLAY_UUID]` or `--codex-window-size height FRACTION [DISPLAY_UUID]`. A fraction is greater than zero and at most one, measured against the display's usable area outside the menu bar and Dock. Width aligns the right edge; height preserves width and horizontal position. Omitting the display uses the focused Codex window's current display. The utility verifies the same native window, display and input state before each write and checks the resulting frame. It does not launch Codex, start Voice or enter macOS full screen. Existing saved width settings remain readable, but no width or height phrases are enabled as built-ins.

The **Switch app** panel combines the saved Switch and Open rows. Its defaults include **Switch app**, **Open app**, **Switch up**, **Switch to**, **Switch**, **Show app**, **Show me**, **Show** and **Open**, followed by an app name. Existing custom rows and dictionaries stay saved. **Add phrase** in a command’s panel adds another trigger for that command. Typing phrases separated by **/**, such as “Open app / Launch app”, adds them as separate rows when you press Return or leave the field. Extra phrases match exactly and highlight like the main phrase. Default Wake rows include **Hey Chat**, and default End rows include **Goodbye Chat**. The new rows are added once to unchanged default sections; custom main phrases are preserved, and deleted extra rows are not added again. A phrase another command already uses is ignored for the new one, and its row says which command has it. Main phrases take priority, then extra rows in list order.

Say **Show voice** to open the current call’s chat in Codex. When no call is running, Hey Mac opens the most recent available Voice chat on this Mac. If the current call is unclear or there’s no saved Voice chat, it leaves the window alone.

When macOS reports that Home is hidden, minimised or fully covered, Hey Mac pauses the microphone meter's display subscription and transcript styling, layout and history-page work. Listening and commands keep running. Showing Home catches up with the latest level and words; a visible window keeps updating even when another app has focus. This reduces optional display work without suspending the speech recognizer.

**Show live transcription** is a separate local command. It opens Home if closed, brings that same window forward and scrolls to the words Hey Mac heard. It does not require a Codex call or account. If an existing custom script already owns its phrase, that script keeps it; Home explains the conflict so you can choose different words.

Optional command-microphone noise reduction is also hidden and disabled behind `InputNoiseReductionAvailability`. Saved choices remain stored, but cannot enable processing while it is unavailable. Its retained Apple Sound Isolation implementation is separate from Codex Voice Clarity and Control Centre's Mic Mode; it does not change other apps or identify the speaker.

For a fresh installation, command recognition, the transcription view, Mac output-volume changes and command cues run locally with the bundled default model; Hey Mac does not charge for or call a transcription API. macOS microphone permission is needed to hear commands. Codex Voice requires the user’s own available Codex account and call; Spotify volume uses the installed Spotify app and macOS Automation permission, rather than a Spotify Web API account connection. Output devices without software volume report that limitation instead of switching devices. Physical speaker switching uses the Mac’s connected outputs directly on a fresh installation, without Python, Homebrew or a separate helper. Connect a Bluetooth speaker in macOS Sound settings first, then add its spoken name in Switch audio’s gear. An already installed optional Switch Audio Output helper keeps its private device configuration and favourites; Hey Mac never retries an uncertain helper request through another route. No private device names or accounts are needed for the bundled path.

**Switch audio** on Home configures spoken prefixes and speaker names. Say a prefix followed by a saved name, such as “Switch audio to Kitchen”. Switch audio is the default first phrase. Switch output, Switch speakers, Switch speaker, Change audio and Switch back also work with alternate spellings off. Edit or add lines in the editor. Existing custom prefixes, spellings and destination mappings are retained. Speaker names and prefixes match exactly, ignoring capitalization and punctuation. With **Plurals** on, the default, a prefix ending in a word such as output or speaker also works with an “s”, such as “Switch outputs to Kitchen”. A saved one-word or last-word speaker name also works as a plural, such as “Switch audio to Headsets” for Headset. Names already ending in “s”, ending in a number or following a word such as “this” keep only their saved form. A plural that would be ambiguous, or that another speaker, microphone or Custom Command already uses, is left out. Conflicting commands are disabled rather than choosing an output ambiguously.

In **Switch input**’s gear, each named microphone can also list fallback microphones in order. “Switch input to <name>” uses its chosen microphone when connected, otherwise the first connected fallback. If none is connected it doesn’t switch, rather than choosing a similar device. Fallbacks use the same ordered list as the Command microphone’s priority order. Choosing or reordering them never changes the current input.

The editor lists connected CoreAudio outputs on a fresh installation. The bundled connected-output path checks the exact device identity, makes one ordinary-default-output write, and verifies the selected output and unchanged microphone/alert routes. It does not connect Bluetooth devices or change volume or mute. Duplicate names are excluded rather than selected ambiguously. The optional Switch Audio Output skill at `<Codex home>/skills/switch-audio-output` reads reconnectable favourites from its private `<Codex home>/state/switch-audio-output/audio-output.json` and retains its microphone-protection policy. Hey Mac does not retry that helper’s uncertain result through the native path. A confirmed system default does not prove every app follows it or that audio was physically heard.

**App spellings…** inside Switch app lists installed apps and their recognized spellings. Select an app and edit one spelling per line. Examples include Codec, Codecs and Kodaks for Codex, BS Code for VS Code, Agent Floor for Agent Flow, V-sync for VeSync and Record books for Rekordbox. Saving replaces that app's built-in alternatives; an empty list uses app names only. Restore built-in removes the override. Spellings stay attached to the app's bundle identity, and Switch and Open read the same saved configuration. Native app names always work, independently of phrase dictionaries and their alternate-spelling switch. The editor checks other installed apps' names and spellings for conflicts; ambiguous matches never choose an arbitrary app.

Listed app prefixes recognize exact names from the installed-app catalog and saved app spellings without waiting for room silence. Each app's spellings settings also has an editable excluded-name list, applied to native names, saved spellings and fuzzy matching. Built-in exclusions block bare “Live” for Ableton while retaining “Ableton”; this does not affect Show live transcription or other apps. An empty saved exclusion list excludes nothing. App switching also puts Hey Mac's Home window behind the requested app, including when that app already has keyboard focus; the command reports confirmation only after both focus and window order agree.

Switch and Open normally wait for a brief speech pause so the model can finish the app name. Once the timing rule is satisfied, the exact running Google Chrome name and its saved spellings can finish a Switch request without an extra lookup, including “Switch app Chrome”, “Switch Chrome”, “Switch Google Chrome” and “Switch app Google Chrome”, while background video continues. Exact running names and the existing legacy aliases keep their fast route. New and custom spellings compare running apps and the cached Applications catalog together, so a running alias cannot hide a closed app's real name. The running copy is preferred, and an installed app opens if it isn't running. The short **Open**, **Show** and **Show me** forms need an exact name or a known alias. The full **Switch app** and **Open app** forms also accept clear mishearings. Zoom works in the front app on an unlocked desktop with Accessibility access.

Plurals is on by default in **Settings → Recognition**. Single words such as “Unmutes” work too. Override the choice in a command’s gear or choose **Use app setting** to follow the app setting again. Start and End Voice keep their saved forms.

Sentence timing uses the app setting unless you override it for a command. App-name commands also require a complete valid target. Recognition and native shortcut delivery still take time. Matching remains literal within those boundaries: a complete configured phrase counts wherever it is heard, including quoted, negated or played-back speech. Hey Mac cannot tell who spoke. Recognition errors or delayed results can still affect detection; this is not a guarantee of intent. Built-in alternatives are a short list of plausible real-word mishearings, including the observed “unsilenced chat”. They do not generate arbitrary letter edits or accept every word beginning with “ch”. Audio commands match their configured phrases without a separate address requirement. Custom phrases match their exact saved wording, with normal capitalization, spacing and punctuation handling. Alternate spellings apply to default phrases; custom phrases match exactly. The one generated form is a plural: each command except Wake and End has a default-on **Plurals** checkbox beside Repeat count. When a phrase of two or more words ends in a command word such as output, input, mic, app, video or track, it also matches with an “s”, such as “Switch inputs” or “Pause videos”. Saved speaker and microphone names follow the same Plurals checkbox, such as “Switch input to Headsets”. App names stay exactly as saved. Plurals follow the alternate-spellings switch. They are never saved into your spelling lists, so deleted spellings stay deleted. A plural is left out when another phrase or spelling already has those words, when two commands would share it, or when a Custom Command or Switch audio phrase contains it. Each command’s gear on Home opens its settings. Each default trigger has one alternate-spellings editor showing the same effective list used for recognition. The info button beside every Home title explains the action. Play and Pause keep separate settings and directional browser actions; music still uses the system media toggle. Edit or import a UTF-8 text file with one full spelling per line, then Save to replace that default’s built-in alternatives. The default phrase itself always works; an empty dictionary uses only that phrase. A spelling cannot reuse another command’s default phrase, except for phrases sharing one action, such as Silent/Silence or Switch/Open. Restore built-in returns to the shipped dictionary. Editing a phrase disables its dictionary controls and keeps any saved dictionary dormant until you restore that default phrase.

**Mute Chat** and **Unmute Chat** send both configured Codex toggles once each; **Mute mic** and **Unmute mic** send only the microphone toggle. They bind the existing native call and send directly without reading Accessibility controls, activating Codex, polling state or retrying. Last command reports Sent, not a confirmed muted/unmuted state. A repeated distinct command sends another toggle. None changes Mac routes or starts a call.

**Silence Voice** / **Unsilence Voice** each send their configured Codex toggle once, without reading buttons, changing focus or waiting for confirmation. This works when another chat is selected. The app reports the shortcut as sent; the audio state remains unverified. Repeating either phrase sends another toggle. The microphone and speaker actions in the Shortcuts app and Agent Control also send one toggle each, reported as sent. None of these commands start a call.

Existing phrases, spellings and off choices are preserved. If the old microphone and Chat phrases cannot be safely separated, Hey Mac keeps the previous settings instead of enabling a conflicting Chat command.

When Hey Mac starts a new call, it saves the locally recognised words heard after the wake while Voice was connecting in `~/Library/Application Support/HelloChat/VoiceStartup/pending.json`. Use Home to install the `hello-chat-voice-startup` skill in the configured Codex skills directory (`~/.codex/skills` by default). The app updates its unchanged copies on launch. The installed skill comes directly from the bundled [Voice startup instructions](Resources/VoiceStartup.md), which remain the single source of truth. It leaves unrelated skills and conflicting user-managed content untouched.

This temporary startup file is independent of Save transcripts. A new local Voice coordinator can read and clear the file through that skill, then say “I'm reading the start of your request from Hey Mac.” Recognition keeps extending the opening utterance after the Voice window opens. An early reader gets `capturing` with a provisional snapshot of the words recognised so far, labelled incomplete and left intact. The first coordinator to read owns the request. The request becomes ready at the recognizer's utterance end, or once Voice has opened, after some opening words beyond repeated wake greetings arrive and stay unchanged for 2 seconds, or at most 30 seconds of audio. Stability, limit and interrupted cutoffs are marked potentially incomplete. It never becomes ready at window confirmation alone. A recognizer context reset doesn't end the opening. Hey Mac's microphone has no echo cancellation, so on speakers this local text can still include the assistant's own reply if it starts within that pause. It does not paste, switch chats or press Return. The file is private, bounded, separate from transcript backups and replaced at the next new-call start. Waking an already-running call publishes nothing. A new call in a remembered chat publishes an opening bound to that exact new session; no words are released until that identity is confirmed. A call started with the button captures new words after the button press. The startup reader merges any overlap with native Voice instead of treating it as a second request. This read needs a Codex work turn: installing the skill does not make the conversational Voice model wait for the file before its first reply.

You can pause for up to 2 seconds between required parts of a command, including across recognizer lines and context resets. The existing total speaking-time budget still applies; only the extra measured silence is excluded from it. Completed commands and optional repeat counts keep their own completion rules. The app uses local model audio timestamps where available, with first-observed word times as a fallback. This does not limit the length of a Voice conversation or add a delay after a valid command.

### Listening conditions

**Listening enabled** remembers your choice across restarts. Open its gear to turn on **Listen automatically**. Your manual On or Off takes priority until you choose **Use saved condition** on Home or in Listening settings. Automatic listening is optional.

- **Two or more displays** is the first choice on a fresh install. It counts active macOS screens, including an open laptop screen. With the lid closed and one external display, the count is one. Mirrored displays count as macOS reports them.
- **Power and an external display** keeps the earlier docking behaviour. Existing users keep their saved choice and two-minute start delay.
- **Custom script** runs a trusted local executable as your user, without arguments. It receives `DISPLAY_COUNT`, `EXTERNAL_DISPLAY_COUNT` and `ON_POWER` (1 or 0). Exit with 0 to listen or 1 to stop. Errors and timeouts after three seconds stop listening. The app checks at launch, on wake, on power or display count changes and before a delayed start. Use **Check again** to test a change.

Listening stops when the condition no longer holds. The start delay is 0 to 600 seconds. If the condition already holds when the app launches, listening can start immediately. Notification replies still need power, an external display and a listening microphone.

Wake and end phrases keep working while Agent Flow is recording, using the same phrase-matching rules as normal listening.

If Core ML fails during recognition or a model reload, Hey Mac tries up to three local restarts without ending Codex Voice. After repeated failures it stops reloading until a power/display change, system wake or manual restart gives it another chance. Automatic listening uses your selected delay. A Core ML operation already in progress must return before its model can be safely replaced.

The menu bar has **Start listening** / **Stop listening** and the same Voice controls. **Settings…** (⌘,) has:

| Section | Contents |
| --- | --- |
| Voice chats | **Use existing Voice chat (experimental)** is off for fresh settings and tries the last Voice chat Hey Mac created when enabled. **Only if still pinned** also defaults off. Saved choices stay unchanged. Home shows an experimental banner while reuse is enabled. Choose model, speed and reasoning in **Integrations → Codex Model Bar · Voice startup**. Reused chats keep their settings. |
| Voice Clarity (hidden) | Retained behind a disabled build availability flag; old saved On values are ignored while unavailable. When explicitly made available, **Improve Codex Voice clarity** gently lifts speech frequencies in Codex audio during Voice. Other Codex sounds can also be affected. **Only during music playback** starts on and checks Spotify or other audio on the same output. The info icon beside the toggle explains its effect and permissions. Turning Clarity off releases its audio path and shows any unconfirmed cleanup. |
| Notification Replies | Optional spoken or typed replies after Codex notifications. **Enabled** uses the existing speech model and microphone for speech, or the floating **Type reply** editor. **Reply**, **End reply**, **Cancel reply** and **Shut up** each have an info button and a gear for their alternate spellings, like commands on Home. |
| Automatic Listening | Turn on **Listen automatically** to follow a display, power or script condition. Use the gear to choose a start delay. |
| Recognition | **Alternate spellings for default phrases** and **Check speech recognition**. Phrase and microphone editors are on Home. |
| Local speech models | Click the info button beside each model for advice before downloading. See its availability, size and download progress. **Download**, **Cancel**, **Try Again** and **Remove…** apply to optional Nemotron 3.5 and Parakeet models. The English Nemotron default is included and can't be removed; a model that's selected, waiting to be used or in use can't be removed either. Apple Speech belongs to macOS. Choose the model on Home. |
| Disabled Commands | Select **Restore command** to put a built-in command back on Home. The app keeps your phrases, spellings, sounds and settings. You can still use buttons, Shortcuts and app menus while a spoken command is off. |
| Resources | Hey Mac's own CPU and memory, and Core ML's estimated encoder placement. |
| Sounds | **Sound effects** (on by default), **Volume**, and a preview button for each phrase's short sound. Volume changes only Hey Mac's cues. In a command’s **Sound** menu, choose a Mac system sound or use **+** to add your own audio file (up to 10 seconds and 10 MB). Hey Mac saves a copy locally so you can reuse it for other commands. Preview plays only the sound. |
| Spotify | **Set volume during Voice**, off by default. The percentage is a maximum; an already quieter volume stays lower. Requires permission to control Spotify. |
| Transcript Archive | **Save transcripts** (on by default), the archive location, and this Mac’s optional backup configuration. |
| Updates | **Check for Updates…**, automatic checks and automatic downloads on release-configured builds. **Restart automatically to install updates** is on by default. Turn it off to install downloaded updates when you quit Hey Mac or choose to install them yourself. |
| Diagnostics | Readable recent event times and summaries, with technical fields under Details. The same timing/error logs exclude recognised words; Show logs in Finder keeps access to the original files. |
| Appearance | **Dark theme** is off by default. **Bring Home forward when a phrase is heard** is on by default. Detected commands raise Home without taking keyboard focus from the app you’re using. **Open Hey Mac windows on** remembers your display choice and uses an available display when disconnected. Zoom starts at 100%. **View → Zoom In / Zoom Out / Actual Size** works too. |

## Command groups

On Home, **Commands** includes apps and Mac controls in one list. Groups start expanded. Click a heading to hide or show its commands. Each group keeps its own place. A group switch turns built-in commands off and restores your choices when you turn it back on. Your own commands work independently.

To remove a built-in command, use **⋯** beside its group and select the command under **Remove command**. It disappears from the list and Hey Mac stops listening for all its spellings. Use the return arrow on that group to restore it. You can also go to **More Settings → Disabled Commands → Restore command**. Turning a group off and on leaves removed commands alone. The **+** button is for your own commands.

Click **+** beside a heading to [add a custom command](#custom-commands) there. Use the gear to move it later. The last group, **Custom commands**, holds commands you haven’t assigned to another group. Each gear opens a separate dialog. Scroll inside it for more options.

Use a command’s gear to edit its phrases. The coloured dot sets the flash you see in Hey Mac. The lighting effects share one dot under **Lights Action**.

**Command flash** in **Home → Commands → Lights Action** lets the Lights Action app briefly show the same colour on eligible lights that are already on. It only flashes for **Sent** or **Confirmed**. A sent command can still have an unverified effect. It starts off. Open a compatible version of Lights Action on this Mac and turn on Command flash. You can leave the microphone and music switches off. Hey Mac sends the colour, a request ID and a timestamp locally, without sending words or audio. Check **Last command** for the result.

**Agent Flow** handles dictation. **Agent Flow Bridge** handles browser video and Set zoom. Under **Commands**, Zoom in and Zoom out work across apps. Play music, Pause music and Next track use the Mac’s playback controls. Spotify’s own volume is under **Spotify**.

### Pause video while speaking

In **More Settings → Automatic video pauses** or **Home → Commands → Agent Flow Bridge**, choose what pauses a playing Chrome video.

- **Pause video while speaking** starts on. It uses the command microphone while Hey Mac is listening, even outside a call or when the call is muted. Any nearby voice can count. It doesn’t wait for a recognised word.
- **Pause video while Codex speaks** starts off. During a verified Codex Voice call, Hey Mac checks for speech in Codex’s own audio. It works independently of the microphone option. Other speech played by Codex can also count. If Hey Mac can’t isolate Codex audio, this option waits.

In **More Settings**, choose how long to wait before resuming. The default is 500 ms, half a second. If both options are on, both voices must be quiet for that time. Speaking again restarts the wait. Hey Mac only asks to resume the same video it paused. Taking over playback or changing clips cancels that resume. Enable at least one video command and the bridge’s automatic pause control. The bridge needs to support keeping a pause tied to the original player and clip.

**Ignore Mac audio when listening for speech** starts on. It only affects the microphone check. Hey Mac lets the matching Mac audio arrive before comparing the microphone with both channels of playback over the last three seconds. Until the first Mac playback comes through, the graph shows the microphone alone and this check waits. Turning the filter off skips the comparison. This leaves spoken commands, call audio and speaker volume alone.

**View audio graph** shows ten seconds of microphone levels. The blue line shows what remains after filtering. The percentage estimates the drop in level over the last second. Shading marks detected speech. A pause mark appears when the browser confirms a microphone pause.

Hey Mac doesn’t identify the speaker. Other nearby voices can count. Very short words can be missed. A changing echo or audio outside the comparison window can still cause unwanted pauses.

### Philips Hue

In **Home → Commands → Philips Hue**, adjust the available lights that are already on. Use the [Hue Bridge setup in Lights Action settings](#lights-action) in Hey Mac, or keep your existing compatible Hue controller. Pause lighting effects first.

- **Light brightness plus ten** raises each light by ten percentage points. **Light brightness minus five** lowers each by five. **Set light brightness to forty** sets them all to 40%. The range is 1 to 100.
- **Light colour blue** or **Set light colour to warm white** changes the colour of compatible bulbs. **Light colour plus ten** moves each a tenth of a turn around the colour wheel. **Light colour minus ten** goes the other way.
- **Light brightness undo** and **Light colour redo** step through separate histories while Hey Mac is open. A manual change or different set of lights prevents an older change from being applied.

These commands leave power, protected rooms and lighting scenes alone. They flash the artwork in Hey Mac without sending a separate command flash to your lights.

### Lights Action

Say **Open Lights Action** to show the app, even if you closed its window. **Open Mic Light** and **Open Light Cue** use the same app. You can also use either earlier name in the commands below.

See a light respond as you talk. With the standalone Lights Action app open, set up Hue there. In **Home → Commands**, turn on **Microphone lights** and **Music lights** in either order. They use separate lamps and share a room choice. The **Codex lights** switch follows spoken replies independently. Hey Mac shows the settings from Lights Action. An existing built-in effect stays in control until you turn it off.

To use Hey Mac’s built-in mic effect on its own, close the standalone app first. Install [Node.js 22 or later](https://nodejs.org/en/download) on the Mac. Open **Home → Commands → Lights Action**, click its settings button and enter the local IP address or .local name of your Philips Hue Bridge. Press the button on the bridge, then click **Connect**. This saves the local key in Keychain. An existing compatible Hue controller keeps its own connection and settings.

Choose one room or all eligible rooms, start listening and turn on Microphone lights. It uses one already lit, connected colour lamp with a supported gamut in each eligible room. Hallways and protected rooms are excluded. During ordinary lighting it chooses a contrasting colour or uses a distinct colour already present. Active effects or streaming can prevent it from starting.

With the standalone app running, **Stop Lights Action** pauses all its lighting. **Start Lights Action** resumes the same sources. To change one source, say **Start** or **Stop** followed by the app name and the source. **Mute** also turns off that source.

- **Start Lights Action mic** follows your microphone. You can also say **microphone**.
- **Stop Lights Action Codex voice** turns off lighting for spoken replies. You can also say **AI voice**, **Codex**, **voice** or **speaker**.
- **Start Lights Action music** follows the music apps you chose. You can also say **Spotify**.

You can also say **Lights Action music on**, **Lights Action mic off** or **Lights Action speaker on**. Each changes just that light source. Say **Start Codex light** or **Stop Codex light** to control just the light for spoken Codex replies. **Start Codex mic light** and **Stop Codex mic light** do the same thing. The earlier **Mod Mic** on and off phrases still work. These phrases leave playback and your actual microphone alone.

While it’s on, say **Set Lights Action** followed by a room name or **Set Lights Action all rooms**. With the built-in effect, **Stop Lights Action** ends that effect. Refresh rooms after a rename. Lights Action can continue after a call. Turning it off stops the mic effect. Music can keep running. The controller restores lamps as it releases them. Manual changes and loss of control take priority over restoration. Stopping Hey Mac’s meter ends a run it started. A continuous session already running through the local controller keeps using its own meter.

Only a numeric sound level goes to the bundled controller on this Mac. It sends light settings to the local bridge. The light shows that the mic picked up sound. It can’t show whether a phrase was recognised or someone heard you.

### Music lights

Music lights connects to the optional standalone Lights Action app. Set up Hue and choose the apps to follow in Lights Action. A compatible version can use separate lamps for speech and music at the same time. In Hey Mac’s Apps, use the Music lights switch for music lighting or open its settings to check availability and select a separate colour for replies. The standalone app owns its audio and lighting. Hey Mac can tell it that a Voice call started or ended without sharing a conversation ID or audio. It must independently confirm the call and isolate Codex audio. Hey Mac and the standalone app cannot write to the same lighting session at once.

## Custom commands

On Home, click **+** beside any heading in **Commands**. Enter a phrase, choose an action and click **Done**. Saving never runs the action. To move it, click its gear and change **Group**. Choose **Custom commands** to move it to the bottom without deleting it. Changing groups keeps the same phrases, action, sound and timing.

- **Open an app** brings a chosen Mac app forward. **Open a link** accepts a web address or an app’s own link.
- **Run a Shortcut** uses its exact name in Apple Shortcuts.
- **Send a webhook** makes one HTTPS POST with a fixed JSON object, without following redirects. Use a public endpoint that needs no secret in the address or body.
- **Call an MCP tool** starts a trusted local stdio server, checks that it supports tools and calls one named tool with fixed JSON arguments. Enter the server program and its startup arguments separately. The limit is 15 seconds. A timeout doesn’t mean the action had no effect. Check before trying again.
- **Run a script or CLI** works with your own executable, including a script that uses an agent SDK. You choose the program and any service it calls. Those services may charge you.

These actions can run from words heard nearby. Choose distinctive phrases. Only use trusted programs and links. The settings file is plain text and other processes can see program arguments. Keep secrets in Keychain and use a local script to retrieve them.

- **Phrases** run wherever the complete phrase is heard, including inside longer speech; capitalization, spaces and punctuation can differ. Saying a phrase twice runs its command twice. When a longer saved phrase starts with a shorter one, the longer phrase wins. Spoken words are never passed to the script. Each phrase belongs to one command, and built-in commands keep priority.
- **Name** is shown on Home and defaults to the main phrase. The command's sound follows its name and script settings, so renaming it or changing its script, arguments or folder gives it a new sound; phrase edits keep it.
- **Script** is the full path to a script or other program, used exactly as written: spaces are fine, and there is no shell, `~` or PATH lookup. A script needs execute permission (`chmod +x`) and a first line such as `#!/bin/bash`. Alternatively choose `/bin/bash` and add the script as the first argument. The editor checks the file before you can save.
- Hey Mac runs the script directly, not in Terminal, so your shell profile isn't loaded. The script gets Hey Mac's own PATH; for an app opened from the Finder or at login this is normally `/usr/bin:/bin:/usr/sbin:/sbin`, without Homebrew. Use full paths for other tools, or set PATH in the script. The editor shows the PATH in use and warns when a `#!/usr/bin/env` tool isn't on it.
- **Arguments** are optional. Each row is one value given to the script exactly as typed, such as `--quick` or a path with spaces. Quotes, `~` and `$` aren't expanded.
- **Working folder** is optional; the script starts there.

Commands are saved in `CustomPhrases.json` in Hey Mac's Application Support folder. To edit it by hand, use the **⋯** menu beside Custom commands to open or reload the file. If the file can't be read, Home shows why, keeps custom commands off and never rewrites it; fix it, then choose **Reload**. Existing script entries still work. The optional group only controls placement on Home. For example, this script can stay in Custom commands:

```json
[
  {
    "name": "Project check",
    "phrases": ["Check my project", "Run project check"],
    "executable": "/absolute/path/to/check-project",
    "arguments": ["--quick"],
    "workingDirectory": "/absolute/path/to/project"
  }
]
```

Both `arguments` and `workingDirectory` are optional. Hey Mac starts the script once after a complete matching utterance and doesn't retry it. Removing a command in its gear leaves the script file in place.

## Notification replies

Say **Shut up** or **Go away** to stop the current notification's speech and close its floating
reply panel. The same control dismisses a waiting or composing panel without sending its draft.
Speech playback requires the matching shared integration; after audio ends, dismissal uses ordinary
unsent cancellation. A concurrent Codex Voice call and its microphone state stay unchanged.
Complete configured phrases use Hey Mac's literal matching policy; stored notification text does
not identify who spoke. Exact event/instance, current listener and native child ownership still apply.

Enable **Settings → Notification Replies** with the shared Codex notification-speech integration installed. The Reply panel appears only when the Mac is connected to power and an external display and Hey Mac is listening. After a notification finishes, say **Reply** within seven seconds, then speak your answer. If intended speech is skipped by an Agent Flow check before audio starts or audio could not be prepared, the same seven-second opportunity starts when **Say Reply** appears after confirmed notification delivery. Say **End reply** to send it to the exact chat that produced the notification, or **Cancel reply** to discard it. Once Reply is confirmed, ordinary pauses keep listening until End or Cancel; losing the listener, notification owner or eligible chat still cancels without sending. The compact floating display keeps the complete original notification in every displayed state and streams the reply words while composing. It shows a pending confirmation honestly and keeps End/Cancel hints visible after Reply starts. Short content fits without filling the maximum height. Drag its header to move it, or use its close button to cancel an unsent reply. Last command keeps the outcome. Starting delivery is separate from a reply appearing in that chat. Browser video resumes after notification speech while the initial Say Reply window listens. Once Reply is confirmed, the updated Agent Flow Bridge holds a separate video pause until End, Cancel or an interruption. Other recordings and newer manual playback choices stay protected.

A complete Start Voice can leave an unused Say Reply opportunity and start Voice normally. A fresh unfinished wake is kept through that opportunity’s expiry; it still needs normal command confirmation. Accepted or typed replies keep their protection against other commands.

Click **Type reply** in the floating panel to type instead. Press **Return** or click **Submit reply** to send; **Shift–Return** adds a new line, and **Command–Return** also sends. The original notification stays visible above Cancel and Submit reply. Submission uses the same media cleanup and exact-chat checks as spoken End; Cancel discards the draft. Speech cannot change a typed draft or interpret words typed inside it as commands. With the existing listener still running, the notification dismissal phrases can close that panel. Unplugging closes an unused offer. An existing typed draft stays open. Once editing starts, the existing notification owner keeps it open until submission, cancellation or a genuine desktop, Voice, source or owner failure.

Edit each notification control’s alternate spellings from its gear in the same Settings section. **End reply** also accepts **Send reply**, **Send a reply** and **And reply** by default. Your own spelling list takes precedence. An empty spelling list keeps only the main phrase; **Recognize alternate spellings** applies to these controls too. A send spelling must finish the command: ordinary wording such as “read that and reply tomorrow” stays in the answer.

After Codex accepts the reply, Hey Mac brings its exact originating chat forward. A failed or cancelled reply does not open a chat automatically. Say **Show notification chat** or **Go to notification chat**, or use the floating panel’s **Open chat** button, including on its retained result: it opens that notification’s original chat without sending, changing or cancelling the reply. Navigation requires the verified current Codex process. Opening failure never resends an accepted reply.

This uses Hey Mac's existing microphone and selected local speech model. It adds no second recognizer and saves no audio. A detected active Codex Voice call, a pending Voice start, or newer input in the original chat prevents reply submission. During an active call, a negotiated notification can listen only for its own dismissal; it cannot start or send a Reply. A pending Voice start remains protected. An unreadable Voice status alone does not discard an ordinary notification reply. Spoken input requires listening; typed input retains the desktop, Voice and exact-origin checks without depending on microphone capture. Agent Flow recording can continue while Hey Mac listens for Reply; notification speech keeps its separate suppression check. The reply body cannot execute ambient Hey Mac commands. The ordinary Save transcripts preference still applies to the shared listener.

The app reads the exact originating chat's saved user-message boundary and optional open-question state to reject stale replies. It creates a blank, unpinned temporary Codex chat that obtains the exact reply from Hey Mac only after a fresh final check, then forwards it once to the original chat using Codex's native chat-message tool. This can reach a busy chat between its actions without waiting for the whole response; it cannot interrupt a running tool. The temporary chat uses the existing signed-in Codex account and is archived after finishing. A failed or uncertain send is never blindly resent. Exact native acceptance starts the existing bounded observation of saved arrival; delayed arrival in a busy chat remains pending rather than authorizing a duplicate send. The shared notification integration keeps its own speech provider, voice, FIFO and media ownership. See the [app/client contract](docs/notification-replies.md) for installation and verification boundaries.

## Spotify volume during chat

Enable **Settings → Spotify → Set volume during Voice** to cap Spotify's own slider at your maximum volume during Voice (50% initially) while a native call is on. A quieter setting stays quieter. **Allow Spotify control** requests macOS Automation permission; Spotify must already be open. This never starts playback or changes the Mac's output volume.

With Set volume during Voice enabled and a known active call, muting the microphone or silencing Voice output restores the saved Spotify level. This applies to confirmed native controls as well as Hey Mac's admitted command directions. Clearing one mute reason keeps the saved level while the other remains; the conversation cap returns when both clear. Repeated Hey Mac commands still send one configured toggle each. Manual slider protection and call-end restoration remain unchanged.

Say **Spotify volume** followed by a number from 0 to 100 to set Spotify directly, even when automatic lowering is off. Spotify must already be running. The phrase has its own settings gear on Home. Absolute values can be corrected as transcription completes a number; no extra wait for silence is added. Relative plus/minus amounts run once from a fresh player value. If recognition revises a relative amount after dispatch, Hey Mac does not apply another change and reports that the result needs checking. This deliberate choice survives the current call ending and leaves your saved maximum volume during Voice unchanged.

The original slider value is saved privately before it changes and restored after confirmed call end. If you change the slider yourself, that value wins for that call. Saved call identifiers keep a previous call's override from following you into a fresh call, including when End and Start happen between checks. Normal Hey Mac Quit restores immediately without ending the Codex call; an updater carries the saved value into the replacement app. After a crash, the next launch uses that receipt to recover. A helper that is no longer running cannot restore at a later call end.

Detection uses native Accessibility notifications and fresh call controls, including calls started or stopped directly in Codex and temporary chats. Saved call-boundary metadata is supplementary evidence during reconnects; Hey Mac does not subscribe to Codex's private server, read transcripts, or write its database. Incomplete control reads remain unknown. The private metadata format and UI can change across Codex versions; live manual-end and temporary-chat acceptance must be checked against the installed version.

### Per-output custom commands

In the Switch audio gear, a destination can run a custom command instead of selecting the Mac’s default output. Enter an executable path and separate arguments; Hey Mac does not use a shell or insert spoken text. Settings edits do not run the command. A failed or unconfirmed command never triggers a fallback route change.

An optional expected JSON state verifies the command’s own result. Without it, Hey Mac reports only that the command finished, not that audio reached a device. **Then select this output** runs normal selection after the command succeeds, useful for stopping a relay before returning to speakers. Leave it off when a relay handles playback while keeping the existing system output. Other destinations need their own explicitly configured cleanup commands.

## Codex Voice Clarity

Voice Clarity is currently unavailable and its entire Settings section is hidden. Its native implementation is retained behind `VoiceClarity.isAvailableInThisBuild` for later explicit opt-in; previous saved values do not run processing while the flag is off. The retained equalizer is intended to make speech clearer over music. The curve adds up to 3 dB around 2.8 kHz, cuts 1 dB around 300 Hz, and rolls off rumble below 80 Hz. In two synthetic speech samples over generated backing, it improved speech presence around 2–4 kHz by about 2.4–2.7 dB. Integrated loudness changed by 0.0–0.1 LUFS. The filter limits sample peaks to −1 dBFS.

**Only during music playback** starts on. It checks local Spotify playback at nonzero volume on Voice's output, or measures audio from other apps on that same output through a separate unmuted tap. That check excludes Codex's verified audio helper and Hey Mac, measures levels without identifying music, and never replays or saves the other audio. **Allow Spotify control** grants the existing macOS Automation permission for the Spotify check; other players do not need that permission. Turn the music condition off to use Clarity throughout verified Voice calls.

Hey Mac verifies the live call, Codex's audio-service helper, and its single output stream. A private Core Audio tap equalizes that helper's output and plays it through the same device at the original sample rate and channel count. Other Codex sounds from the same helper can also be affected during the call.

Turning off Clarity, quitting, ending the call, changing the output, or losing current playback evidence starts release. If Core Audio cannot confirm release, Settings shows that uncertainty and Hey Mac retries before creating another tap. Quit waits briefly for confirmation and can still exit if Core Audio stalls.

macOS may request system audio recording permission the first time a call qualifies. Each engagement starts with an unmuted check. Hey Mac starts processing after it receives actual samples from that route. A silent or denied check leaves native playback available. Manage access in **System Settings → Privacy & Security → Screen & System Audio Recording**.

## Paired Macs and Codex Voice

Hey Mac can keep one Codex Voice call when two paired Macs have active calls. Either Mac can detect the overlap, including calls opened directly in Codex or already active when Hey Mac starts. Configure opposite roles and the exact names the Macs use to reach each other in Agent Bridge. Leave both unconfigured for independent calls.

```sh
# On the Mac that normally keeps its call
defaults write com.ethansk.HeyChat voicePeerPriority -dict machine '<secondary bridge name>' role primary
# On the Mac that has priority during the optional scheduled hours
defaults write com.ethansk.HeyChat voicePeerPriority -dict machine '<primary bridge name>' role secondary
```

Both Macs need Hey Mac running in Applications, with Accessibility access and [Agent Bridge](https://github.com/EthanSK/agent-bridge) at `~/bin/agent-bridge`. The peer check also recognises an existing installation at `/Applications/HelloChat.app`. Install Agent Bridge separately and restart Hey Mac after configuring the pair. A single call works on either Mac. When both calls are verified, Hey Mac uses the native End control for the losing session. Its chat and work stay open.

For daily priority, add the same integer `secondaryStartHour` and `secondaryEndHour` (0–23) and named `timeZone` to each Mac's `voicePeerPriority` dictionary. With `2`, `11` and `Europe/London`, the secondary keeps its call from 02:00 until 11:00 UK time. The primary keeps its call from 11:00 until 02:00, or all day when the pair has no schedule.

The primary records the local time when Hey Mac first resolves each verified overlap. Either call can have started first or been running for hours. Both Macs use the same decision through delayed replies, retries and clock changes. If a peer check fails, Hey Mac checks again while the call remains active. Update both apps together. Automatic handoff requires matching protocol versions and schedules.

For read-only diagnosis, run `"/Applications/Hey Mac.app/Contents/MacOS/HelloChat" --voice-peer-status` locally or over the paired bridge. The command returns a status and, when verified, the current thread and session identifiers. To remove the pairing, delete the `voicePeerPriority` preference on both Macs and restart Hey Mac.

## Updates

Release-configured builds use Sparkle 2.10.1. **Check for Updates…** is in the app menu and Settings. Automatic checks/downloads use Sparkle’s saved preferences; the app does not overwrite your choices on launch. Updates are signed with Ed25519, as well as the app’s Developer ID signature.

Hey Mac saves the restart choice separately on each Mac. Changing it leaves automatic checks and downloads alone. Both automatic and manual restarts wait for Hey Mac to finish its own actions and speech checks. An active Codex Voice call or Agent Flow recording does not block the update. Normal Quit and update cleanup detach from Codex without ending its call.

Source builds retain the public update key and feed by default and can update to a newer public release. A change from an ad-hoc signature to the public Developer ID may require Microphone or Accessibility permission again. Builds with that key deliberately removed disable Sparkle checks and downloads. See [release setup and verification](RELEASE.md).

### Microphone and Voice audio shortcuts

Missing microphone and Voice audio bindings use Command–Control–Shift–M and Command–Control–Shift–O, respectively. Existing custom bindings are preserved. Mute mic and Unmute mic use the microphone shortcut; Silent, Silence and Unsilence use the Voice audio shortcut. Mute Chat and Unmute Chat send both shortcuts once each, without reading their current state. Shortcuts saved while Codex is running may still need applying in its native Keyboard shortcuts settings or a later restart. A saved key alone does not confirm live registration.

## Local speech models

| Model | Notes |
| --- | --- |
| Nemotron Speech EN 0.6B · 560 ms | Included. Start here for English commands. Works offline without word hints. |
| Nemotron 3.5 Latin 0.6B (supports word hints) · 560 ms | Choose British English or American English on Home. **Use word hints** starts on. It can help with unusual names in custom commands. If similar words trigger commands, try turning it off. |
| Parakeet Realtime EOU 120M · 320 ms | Smaller English model. Checks for words more often than Nemotron but missed more short phrases in local synthetic tests. |
| Parakeet Realtime EOU 120M · 160 ms | Checks for words twice as often as the 320 ms version. Missed more words in the same tests. |
| Apple Speech · local | Requires macOS 26 or later and installed English speech files. Hey Mac prefers British English and gives Apple Speech command phrases for context. If the files are missing, Apple Speech is unavailable and Hey Mac keeps using a working model. |

The time in milliseconds is the amount of audio in one update. Recognising the words, waiting for a pause and carrying out a command can take longer. Click the info button beside each model in **Settings → Local speech models** to compare them. The info button on Home describes the model in use.

New installations start with the English Nemotron. Existing saved choices are preserved. [NVIDIA recommends its English model for English-only use](https://huggingface.co/nvidia/nemotron-3.5-asr-streaming-0.6b). Local synthetic comparisons found mixed results for 3.5 with hints. Try your own phrases, including similar words you don’t want to trigger commands.

On Home, **More…** beside Settings opens the same window as the toolbar gear. The gear beside Speech model goes straight to **Local speech models**.

While Nemotron 3.5 is in use, choose **British English** (the default) or **American English** beside **Use word hints**. Both guide the same local model. Changing English works even with hints off and needs no download.

**Use word hints** starts on for main phrases, including custom commands and notification controls. **Include other phrases** adds the other ways you’ve chosen to say enabled commands. It starts off to keep the list small. Home shows how many phrases Hey Mac supplies. Alternate spellings, app and device names supplied as arguments, scripts and generated plurals stay out of this list. Hey Mac still checks phrases and spellings after transcription with either setting. Turning hints off clears the list without disabling commands. Your choices are saved.

Only Nemotron Speech EN is included in the app, so listening works offline from the first launch. Choosing an optional Nemotron 3.5 or Parakeet model that isn't downloaded asks first, then downloads its files from Hugging Face at the exact revision this release pins in `Resources/SpeechModels.json`. Progress, Cancel and Try Again appear on Home and in **Settings → Local speech models**. Recognition keeps using the current model until every file's SHA-256 matches; the choice is saved and the switch happens only then, after any current action finishes. Offline, unreachable, full-disk and server errors are shown as such and leave the current model running. Downloads go to `~/Library/Application Support/HelloChat/SpeechModels/<model>/<revision>/`. **Remove…** deletes a downloaded model that isn't selected, waiting to be used or in use. The included English model can’t be removed. Apple Speech uses the English assets macOS already has and is never downloaded by Hey Mac.

After updating from a version that bundled every model, a saved Parakeet choice stays saved. Hey Mac uses Nemotron and says so on Home until you download the saved model; it never downloads one without being asked.

All four Core ML choices run with `cpuAndNeuralEngine`, so GPU is excluded. Before listening, Hey Mac requires a Neural Engine and checks that Core ML's compute plan puts most of the encoder there. That's a compiler estimate, not measured utilisation: the CPU still handles audio, decoding and part of the model, and there's no Neural Engine-only mode. Apple doesn't expose where Apple Speech runs, so its Neural Engine use is unverified, and its work happens in a system service outside Hey Mac's own CPU and memory figures.

## Privacy and Data

- **Audio** is never saved. Command recognition uses the microphone you choose. Voice Clarity, when explicitly made available, processes the verified Codex helper’s output locally and plays it through the same device. Its default music condition can also measure other playback on that output without replaying or saving it.
- **Transcripts** are saved locally by default in `~/Library/Application Support/HelloChat/Transcripts/YYYY-MM-DD/`, one JSON file per recognition context with the latest text, model, microphone name and rough phrase timestamps. Files are `0600` and folders `0700`. Turn off **Save transcripts** to stop; existing files stay.
- Hey Mac keeps listening while Voice is on, so it can hear Bye Chat. Transcripts can include your side of the conversation and anything else the microphone picks up.
- **Logs** in `~/Library/Logs/HelloChat/` (`events.jsonl` and `events.previous.jsonl`, each capped at 512 KiB) contain timings and errors, never recognised words.
- **Network**: local recognition makes no network requests. An optional speech model is downloaded only after you ask for it, from public Hugging Face files at a pinned revision, without cookies, credentials, audio or transcripts. The build, Sparkle update checks/downloads and the optional backup script also use the network. Update checks do not include saved transcripts or audio.
- **Codex controls and call monitoring**: Hey Mac reads Codex's shortcuts in `~/.codex/keybindings.json` and fills missing Voice control bindings, preserving custom choices. It inspects native call controls for commands and observes call changes and saved call-start/end metadata for exact command-receipt ownership, including when optional sound effects and Spotify control are off. This supports the End cue when a call closes directly in Codex. It does not read conversation text or subscribe to a private server. Optional sound and Spotify settings do not disable the call-identity checks used by command receipts. Startup speech is handed to the local Voice skill through the private file above; Hey Mac does not navigate to a chat or submit a message. Start uses the global native shortcut without first activating Codex. The conversation, its audio, network connection and sign-in all belong to Codex.
- **Optional Spotify volume control**: when enabled, native window/control notifications trigger read-only call checks in the background. A confirmed muted microphone or silenced Voice output restores the saved pre-reduction Spotify level; the conversation limit returns only when both controls are clear. Hey Mac's corresponding commands use the same volume owner. Manual volume changes take precedence. Hey Mac also reads only saved call-start/end metadata from Codex's local timeline. Its private `SpotifyVolume/restore.json` receipt stores the original/applied volume, both mute reasons and an opaque call identifier. This volume feature does not read tracks or library contents.
- **Play video's previous music state**: the default-on command option requires Agent Flow's matching music-history capability. The bridge identifies the exact video and its earlier music choice. Hey Mac reads the running Spotify process, its launch time, current track identifier and playing state in memory, then pauses that same source once if required. Track identifiers are never saved or logged; no library contents are read. Music can play while the video is paused without replacing what played alongside that video before. A replaced source, expired reply or missing history leaves music alone; a newer music change during the requested Play supersedes its pending pause. This option never starts an old track. It uses the existing macOS Spotify Automation permission.
- **Pause video while Codex speaks** uses a private, unmuted audio tap for the verified Codex audio service during a confirmed Voice call. It starts off and can work without the command microphone. macOS may request system audio recording access. Speech detection runs locally in memory. No audio goes to the browser or a recording.
- **Ignore Mac audio when listening for speech** compares playback with the command microphone while listening, automatic pauses, a video command and filtering are all on. The private audio tap leaves playback audible and works even outside a Codex Voice call. macOS may request system audio recording access. Hey Mac compares short samples in memory. This feature saves no audio, sends no audio to the browser and creates no voice profile.
- **Voice Clarity** (currently hidden and disabled, including saved On values): when explicitly made available, during a confirmed Voice chat, equalizes Codex's audio-service helper through a private Core Audio process tap and plays it to the same output. With **Only during music playback** on, it also checks Spotify's player state and volume, or measures other audio on that output through a separate unmuted tap excluding the verified Codex helper and Hey Mac. The other audio is not replayed; only recent nonzero-level evidence is retained in memory. No audio is saved, logged or uploaded; logs record only timings, formats, device transport and outcomes. The Spotify check uses its Automation permission and reads no track details. macOS may ask for system audio recording permission when a call first qualifies.
- **Optional notification replies**: separately reads the specified chat's saved message boundary and open-question state, then sends the completed spoken reply only to that chat. Private status files contain no speech text. The existing transcript-saving choice still applies. This feature requires the shared notification-speech integration and is off by default for new installations.

### Optional Google Drive Backup

Transcripts stay on your Mac unless you install this separate script. It isn't installed by the build and needs [rclone](https://rclone.org/drive/) with your own Google Drive remote.

The Transcript Archive pane checks this Mac’s LaunchAgent before saying backup is configured. A configuration file is not proof that a recent upload succeeded.

```sh
# Print the LaunchAgent without installing it
python3 scripts/install-transcript-backup.py

# Install it with a dedicated rclone configuration and destination
python3 scripts/install-transcript-backup.py --install \
  --rclone-config /path/to/rclone.conf \
  --destination 'remote:HelloChat Backup/Transcripts'
```

The job runs daily at 05:45 local time, only while the Mac is on power; it does not start at login. If the Mac is asleep at the scheduled time, macOS starts the job after it wakes. It uploads one immutable JSON snapshot per changed UTC day with `rclone copy`, so it never deletes remote files, and it never uploads audio. With `--rclone-config`, it uses only that file and fails if it's missing. On a first installation without route options, it uses rclone's default configuration and `gdrive:HelloChat Backup/Transcripts`. Reinstalling preserves an existing dedicated configuration and destination unless you explicitly replace them. Consider your own Google client ID, following [rclone's guidance](https://rclone.org/drive/#making-your-own-client-id), to avoid shared quota errors.

### Start at Login

For ordinary login launch, add Hey Mac in **System Settings → General → Login Items & Apps → Open at Login** ([Apple's guide](https://support.apple.com/en-gb/guide/mac-help/mtusr003/mac)). No source checkout or Terminal is needed.

For the optional source-based crash-recovery job instead, copy Hey Mac to `/Applications`, quit it and run from the repository:

```sh
python3 scripts/install-startup.py
```

This adds a `com.ethansk.hello-chat` LaunchAgent that opens Hey Mac at login and reopens it after a crash. Quit still quits. A Sparkle relaunch returns to this existing job before opening the UI, preserving crash recovery. No job is added for users who have not installed one. Use `--dry-run` to print it first. To remove it:

```sh
launchctl bootout "gui/$(id -u)/com.ethansk.hello-chat"
rm ~/Library/LaunchAgents/com.ethansk.hello-chat.plist
```

## How Codex Control Works

- Hey Mac identifies Codex by the bundle identifier `com.openai.codex` and checks that the running executable belongs to that bundle. It doesn't depend on one install path.
- **Start** sends the **Voice chat hotkey** (`realtimeVoice`) through macOS’s global shortcut path. The default is Command-Control-Shift-V. **Toggle voice chat** (`composer.startVoiceMode`) is separate and is never configured or sent by Hey Mac. Custom letters, digits, punctuation (including grave/tilde), F1–F20 and navigation keys are preserved, including their modifiers. Unsupported keys or multi-step sequences produce a setup error.
- If Codex is closed, Hey Mac launches the registered Codex app, waits for its native window to be ready, then sends Start once. Opening/reopening gets a five-second minimum and up to ten seconds for interactive readiness; an explicitly unready window never becomes ready just because time passes. A replacement process gets one fresh bounded window. An already-open call is reused without the launch delay.
- An End button can appear before Voice connects. Hey Mac waits for the microphone control or corroborating activity before confirming the call. If confirmation times out, it reports that and leaves any pending Codex call alone.
- An already active saved call is reused without posting Start or guessing its microphone state. Explicit microphone commands send their configured toggle.
- Start requires an unlocked, active macOS desktop. A wake heard while locked is not queued for later. After unlocking, say the wake phrase again; old recognition and pending opening state are cleared without ending an existing call.
- **End** sends the dedicated `realtimeVoice.endCall` shortcut once after native saved-call ownership checks, without an Accessibility scan, activation or retry. Sent does not claim the call has ended; passive call observation remains separate.
- Shortcut writes are marked as saved, not proof of live registration. If Hey Mac adds bindings while Codex is running, it shows a restart message. Voice confirmation still depends on the actual call controls.
          <p>New Voice chats start with the latest supported GPT model, High reasoning and the fastest available speed as their preferred settings. Ultrafast can fall back to Fast, then Standard. Fast can fall back to Standard. Model Bar build 86 or newer handles model and reasoning after connection. The startup skill can finish supported settings for the next turn. The first reply may start sooner.</p>
- **Use existing Voice chat (experimental)** is off for fresh settings and preserves explicit saved choices. When enabled, it tries the last Voice chat Hey Mac itself successfully created and Home shows a coloured experimental banner. **Only if still pinned** separately defaults off; enabling it makes an unpinned chat use the normal new-chat path. A saved pin condition does not activate reuse while its parent is off. Hey Mac verifies the exact selected chat before one composer Voice-button press, then checks the resulting call identity. Missing, archived, ambiguous or unconfirmed selections use the normal new-chat path only before any call attempt. An attempted but unconfirmed start never causes a second shortcut or ends the call. Show Voice and manual calls never replace the remembered identity. The native Start press preserves the existing chat; the same new-call model/speed setup then runs after identity is confirmed. Native existing-chat call acceptance remains to be qualified separately from injected tests.

This isn't an official Codex wake-word API. A Codex update can change the shortcut or controls; Hey Mac then shows an error instead of guessing.

### ChatGPT and Codex presentations

Hey Mac already uses the same dedicated Start command for the ChatGPT and Codex presentations of the `com.openai.codex` desktop app. Its implementation is not restricted to Codex mode. It preserves the user's selected presentation: it does not switch modes or rewrite the app's turn-detail preference to make a call start.

[OpenAI documents Voice in Chat, Work, and Codex](https://learn.chatgpt.com/docs/features/voice), subject to account, rollout, and workspace availability. Both presentations use the dedicated **Voice chat hotkey** in **Settings → Voice**. Hey Mac uses that same configured `realtimeVoice` command; **Toggle voice chat** is not a fallback.

The shared command path does not establish native Voice availability or successful calls in both presentations. Verify each presentation separately; a successful Codex call alone does not verify ChatGPT-mode compatibility.

If a wake is acknowledged but Voice does not open, first test the configured Voice chat hotkey manually in that same presentation, after the current call has finished. A shortcut that also fails manually is not evidence of a Hey Mac key-delivery failure. Check native Voice availability and its shortcut registration before changing the sender. Hey Mac cannot enable a Voice feature that the desktop app has not made available.

The app's shortcut editor can also look different between presentations. The saved `conversationDetailMode` preference, account policy, and current route influence that view. Its configured value is not proof of the live effective value or Voice availability. Keep the selected mode and unrelated preferences intact during diagnosis.

## Limits

- It isn't speaker-locked or voice-identified: anyone the microphone can hear, including a video, can wake or end Voice.
- Command matching is literal within the configured sentence boundaries. Timing can reject a phrase embedded in continuing speech; it cannot identify the speaker or classify intent. Video playback increases the pause for Back and removes it for most other commands. A phrase in the video can still match if it meets those conditions.
- Matching leans towards waking, so it can hear a phrase nobody said, or miss one.
- Listening always uses some CPU. Resources in Settings shows Hey Mac's share; Neural Engine use isn't measured.
- Detection is local, but Hey Mac isn't an offline assistant: Codex Voice needs internet.
- Voice Clarity's broader playback check detects audio, not its content: a video or notification on the same output can also qualify. A running stream alone is insufficient; the check requires recent nonzero samples. Spotify also has its own state/volume/route check. During a Voice chat, the curve applies to Codex's other sounds from that helper too. Tap latency, acoustic echo on speakers, and listener preference still need hardware testing.
- So far it's been used on Ethan's own Mac, not tested across a range of fresh setups.

## Upgrading From Hey Chat

On first launch, Hey Mac moves `~/Library/Application Support/Hey Chat` and `~/Library/Logs/Hey Chat` to `~/Library/Application Support/HelloChat` and `~/Library/Logs/HelloChat`. Files already in the new folders win; anything that would collide stays at its old path. The bundle identifier and single-instance lock are unchanged, so permissions carry over and the old and new apps can't run at the same time.

## History

Hey Mac started as Hey Chat, a private project. It was renamed because “Hey” was often missed by the recogniser.

This repository previously held [HeyBoy](https://github.com/EthanSK/hey-mac/tree/archive/heyboy-before-hellochat), an older, unrelated Vosk and Deepgram voice assistant. Hey Mac replaces it; HeyBoy's history is preserved at the `archive/heyboy-before-hellochat` tag. HeyBoy's install instructions don't apply to Hey Mac.

## Maintaining the Website

The Website workflow regenerates the command and Settings tables from README and renders the icon/preview artwork before every Pages deployment. README-only changes update the site automatically without building the app or downloading speech models. The checked-in HTML is a generated preview, not a second editable reference.

On macOS, use Python 3.12, Node and the Xcode command line tools. Run `bash docs/type/prepare.sh` before pushing website changes. It uses the same pinned font builder as GitHub Pages and refreshes the artwork, reference tables and asset links together. Use `bash docs/type/prepare.sh --check` to test the saved files without rewriting them. Edit the reference tables in this README and the typeface in `docs/type/make-display.py`.

## License

Source-available under [Ethan Source-Available No-Sale Terms 1.1](LICENSE). The covered software can be used and modified internally and shared without charge under the terms. Selling the covered software, charging for access to it, or including it in a paid bundle requires Ethan’s written commercial licence. Earlier grants and third-party rights remain in force. See [licensing scope](LICENSING.md). FluidAudio uses Apache 2.0, and the Parakeet and Nemotron models use the NVIDIA Open Model License; see [third-party notices](Resources/THIRD-PARTY-NOTICES.txt) and [scope and release policy](LICENSING.md). Hey Mac is not affiliated with OpenAI; Codex and ChatGPT belong to OpenAI.

Requested dictionary additions are shipped defaults for all relevant Hey Mac builds and instances. Explicit custom spellings, empty overrides, aliases and later deletions retain their ownership; private M1 qualification remains separate. Play a video is a stock Play video spelling.

Home groups app controls and custom commands under **Commands**. Listening, the command microphone and the speech model have their own settings. In Codex Voice, Silence Voice sits immediately above Unsilence Voice. Each command keeps its title and shows every configured phrase below it in saved order, including a first phrase that matches the title. Start Voice and End Voice name the existing wake/end settings; their saved triggers are unchanged. During Voice, both “Shush” and “Shut up” silence the speaker. During an active notification reply attempt, the notification’s scoped dismissal control owns those words instead.

Live recognition rejects frames older than its existing input-buffer horizon before decoding and after asynchronous recognition/finalization. Capture clocks also anchor command receipts and expire delayed first effects. Already-started explicit repeat sequences retain their normal lifetime. The capture producer owns progress timestamps; a completed local recovery suppresses a pending redundant restart. These checks prevent stale speech from gaining permission after a long stall, but do not establish which operation caused a historical Mac-wide delay.

Switch audio has its own short default cue after verified routing. Its destinations and alternate phrases share that cue; saved off/override choices and sound-effect gain are retained. Independently defined commands outside PhraseSlot also own typed cue defaults.

Named custom-script commands on Default receive stable, distinct short cues. Their alternate phrases share that cue; editing aliases does not change it. Each saved name and action definition owns a private recipe assignment, retained when other commands are added. Explicit sound choices, Off and cue volume are preserved. The existing CustomScript sound remains available as an explicit choice. Generated cues use the same app-audio channel and never change system volume or routing.

The observed “pie chart” End misrecognition is accepted only as an entire finalized utterance while Voice is active, with alternate spellings enabled and the stock End phrase still configured. It is absent from broad phrase search. Ordinary chart requests, continuations, quotes and mentions stay ordinary speech; a phrase owned by another configured command wins. Canonical End phrases retain their existing timing.
