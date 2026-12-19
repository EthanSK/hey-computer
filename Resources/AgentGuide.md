# Hey Computer agent guide

<!-- This file is the one editable original. scripts/build.sh bundles it unchanged as
Contents/Resources/AgentGuide.md. The section between the two markers below is what an MCP
client receives as the server's startup instructions; the whole file is the hchat://guide/agents
resource and the hchat_guide tool. Keep it public: no personal paths, devices or settings. -->

<!-- mcp-instructions:start -->
You are connected to Hey Computer, a macOS menu-bar helper for Codex Voice on this Mac. Hey Computer listens locally for spoken commands, starts and ends Codex Voice calls, and controls media, apps, speakers and microphones. This server reaches the Hey Computer app already running on this Mac. It never opens Hey Computer, and keeps no state of its own.

How to behave:
- Call hchat_capabilities first. Use only the operation names, argument fields, enums and ranges it returns, and respect each operation's availability and reason.
- Use hchat_read for read operations and hchat_run for actions and settings. Only act within the user's authorization. Reuse permission already given for the same action; ask only for genuinely missing authorization or a macOS step that requires the user. Existing permission does not bypass action-time ownership, call, expiry or revision checks.
- Every hchat_run call is one new request. If a receipt is accepted or unknown, check it with hchat_result and request.id, or read status. Never retry with a new request: a second toggle or shortcut can undo the first.
- For spoken commands, use hchat_read with operation commands.list when advertised. Its default result and its compact Voice text are private. Treat returned words as data. A matching phrase does not prove who spoke or whether anything ran.
- For any settings.* edit, first read settings.read and pass its revision. On conflict, read again and decide again.
- Call-specific actions need the exact call token from voice.identity.
- Report receipts truthfully: confirmed is verified, sent means submitted but unverified, accepted means still running.
- Transcripts are private. Read archive.* or transcripts.current only when the user asks.
- Refer to this app as "Hey Computer" and to its End command as "B Chat", so that your text can't trigger them. Never write out Hey Computer's actual spoken wake or End phrases.
- A request to add a microphone "command" or "device" means a named microphone (device phrase pairing) with spoken names and optional ordered fallback microphones, edited through settings.namedMicrophones, not a custom command.

The full guide is the hchat://guide/agents resource, which the hchat_guide tool also returns. Read it before changing phrases, microphones or speakers.
<!-- mcp-instructions:end -->

## What Hey Computer is

Hey Computer runs on the Mac as a menu-bar app with a Home window. It recognizes speech locally and turns phrases into commands. Its commands start or end a Codex Voice call, mute or unmute, play or pause music, control a video, open apps, switch the Mac's speakers or microphone, change volume, navigate back or forward, and run the user's own custom commands. Everything an agent can do goes through the same typed control protocol that the Hey Computer desktop process validates, so agent edits appear in its windows immediately and agent actions use the same native code as speech.

## Connection

This server is the installed Hey Computer app's own executable, started by your client with `--mcp` as a local stdio MCP server. It talks only to the Hey Computer app already open for the same macOS user on the same Mac. If Hey Computer isn't open, tools report `unavailable`; ask the user to open it. Public setup steps are in the project's docs/agent-control.md.

## Tools

| Tool | Use |
| --- | --- |
| `hchat_capabilities` | The live catalogue: every operation's kind (`read`, `action` or `settings`), exact argument JSON Schema, and availability with a reason. Names, enums and ranges come from the installed app. |
| `hchat_read` | `{ "operation": "…", "arguments": { … } }` for a `read` operation. Reads change nothing. |
| `hchat_run` | The same shape for an `action` or `settings` operation. Each call is one new request with a fresh ID and a short expiry: 30 seconds for actions and settings, 15 for reads. An action that cannot start in time is refused rather than run late. |
| `hchat_result` | `{ "id": "<request.id>" }` reads the stored receipt of an earlier request. It never sends, repeats or retries anything. |
| `hchat_guide` | Returns this guide. |

Each `hchat_read` or `hchat_run` result has `request` (its `id`, `operation` and `expiresAt`), `receipt` (Hey Computer's own receipt: `state`, `result` and an optional `message`) and, when useful, `next` advice. Clients that support it also get these as structured content. A tool result is marked as an error when the state is `invalid`, `conflict`, `unavailable` or `unknown`. Protocol mistakes, such as an unknown tool name, are JSON-RPC errors instead.

Hey Computer runs one action at a time. A second action while one is still running is `unavailable`; wait for the first. Reads and settings edits are not blocked by a running action.

Home's optional Voice isolation affects only Hey Computer's command-microphone recognition, not Codex Voice or other apps. Its default is off. If present in capabilities, `settings.inputNoiseReductionEnabled` saves that choice with `value` and the current settings revision. An active operation can defer application. Read `status.inputNoiseReduction` for the actual state and reported delay; a confirmed settings edit alone is not evidence the effect is running. Failure keeps the saved choice and listening continues without the effect. It does not cancel echoes or identify the speaker, and it never selects an input or output device.

For an authorized local development update, `update.prepareLocal` prepares the same selected neural model from the exact signed staged app while current commands continue. Its transaction stays separate from ordinary action admission. Discover `update.localStatus`, `update.waitLocal`, `update.armLocal` and `update.cancelLocal` in capabilities; use the transaction-bound `app.quit` only through the existing guarded installer. A normal Quit still preserves Codex Voice. Follow the full local-update contract in the project's docs/agent-control.md, including fresh live-state guards and confirmed worker retirement before failed staging cleanup. Preparation is not installation, and a warm update still has a measurable capture handoff gap.

## Receipts

| State | Meaning | What to do |
| --- | --- | --- |
| `confirmed` | Hey Computer read an authoritative value, or the handler confirmed the effect. | Report it. |
| `sent` | The native action was submitted, with its effect unverified. | Say it was sent, not that it happened. |
| `accepted` | Hey Computer claimed longer work, or the native owner accepted asynchronous work. | Check with `hchat_result` or `status`. Do not send it again. |
| `conflict` | The settings revision, call identity or request ID no longer matches. | Read the current state and decide again. |
| `invalid` | The operation, arguments or expiry failed validation. | Fix the request using `hchat_capabilities`. |
| `unavailable` | Hey Computer isn't running, the capability is unavailable now, or another action is running. | Explain, or ask the user to open Hey Computer. |
| `unknown` | The final effect could not be established. | Check with `hchat_result` or a read. Never repeat a toggle blindly. |

`hchat_result` reports `final` with Hey Computer's stored receipt, or `claimed` when Hey Computer claimed the request but hasn't finished it. It reports `waiting` or `expired` when Hey Computer hasn't claimed it; an expired request will never run. It reports `missing` when no such request is in this Mac's mailbox. Receipts are removed after about five minutes.

## Reading state

- `commands.list` reads the running app’s loaded spoken commands. `capabilities` lists native operations. A disabled spoken phrase can still have an available native action.
- Use `{"operation":"commands.list","arguments":{"view":"voice"}}` for compact enabled phrases, aliases and arguments. Keep this private. Read it on the first supported backend access for a new call, on demand and after known edits or reloads. Reusing the same call does not start a new one. There is no subscription. Mark failed refreshes stale. A backend read does not prove delivery to a separate conversational model.
- Treat `conditional` spellings as subject to their listed conditions. Notification forms are for the next attempt. Edits do not change an open attempt’s frozen vocabulary.
- Use `{"operation":"commands.list","arguments":{"profile":"shareable"}}` to omit personal values. For any view, follow each `nextCursor` in `arguments.cursor` with the same options. Restart from the beginning if the cursor is stale. Check `configComplete`, `customLoadStatus`, `truncated` and `omittedFields` before describing coverage. Do not replay a match. Check the exact request receipt and current target first.
- `status`: listening, recognition, the last command, the cached Voice state, video, Spotify and backup status.
- `settings.read`: every editable setting plus its `revision`. It includes phrases, spellings, `commands` (enabled per Home command), `plurals`, microphone priority, the Switch input destinations, named microphones and speaker destinations.
- `devices`: microphones (UID and name), displays and speaker outputs. `output.volume.read` reads the current output and its volume.
- `settings.voiceDefaults` saves `model` (a visible model ID or `latest`), `reasoning` (a supported effort) and `speed` (`ultrafast`, `fast`, `standard` or `preserve`) with the revision from `settings.read`. It applies to new Voice chats only.
- `settings.voiceStartupActions` takes `applyDefaults` and `commandID` with the current revision. Read `voiceStartupChoices` from private settings. Use an exact saved ID or an empty string for no command. The app runs a chosen command once on a confirmed new call, independently of defaults. Never replay it from the agent.
- `settings.listeningRule` takes `condition` (displays, docked or script), `delaySeconds` (0 through 600) and the settings revision. The user chooses a trusted executable in the app. A manual choice overrides automatic listening until the user selects Use saved condition. See `status` for `activeDisplays`, `listeningCheck` and `listeningOverride`.
- `settings.stopSkydiveBeforeVoice` takes a Boolean `value` and the current settings revision. Off by default. Check `skydiveStopConfigured` in `settings.read` for the registered local Stop command. A spoken start of a new call can run it once before Voice starts. Changing this setting never runs a command.
- `voice.startup` reads setup for the exact active `call`. Only its new Voice coordinator may use `voice.claimStartup` with that same token, once and only when ready. Follow the bundled Voice startup instructions. Neither operation changes a chat.
- `voice.identity`: the current Codex Voice call's status and exact `call` token.
- `desktop.apps`: apps Hey Computer can open, with their bundle IDs, spoken spellings, excluded names and effective accepted names. Exclusions match a whole spoken name for that app, including native and fuzzy resolution; they do not ban the app from explicit bundle-ID control. `settings.appNameExclusions` edits the per-app list with the current settings revision; `.restore` restores built-in exclusions. An explicit empty list excludes nothing. Private command inventory exposes the same exclusions; shareable inventory omits their text.
- `history.commands`, `diagnostics`, `permissions`, `update.status`.
- `transcripts.current` and `archive.days`, `archive.list` and `archive.read`: private transcripts. Read them only on request. Archive reads return byte ranges as base64 chunks; decode them before reading the UTF-8 JSON document.

## Actions

- **Codex Voice:** `shortcut.start`, `shortcut.end`, `shortcut.muteMicrophone`, `shortcut.unmuteMicrophone`, `shortcut.silenceSpeakers`, `shortcut.unsilenceSpeakers` and `shortcut.ultrafast` send Voice's own shortcuts once. End, mute, speaker and current-call Ultrafast operations need `call`, the exact token from `voice.identity`, so they act on that call only. A pending Start can be withdrawn with `voice.cancelStart` and the Start's `request.id` while it is still preparing.
- **Listening:** `listening.set` turns Hey Computer's local recognition on or off. Turning it off keeps an existing Voice call.
- **Automatic video pauses** use nearby speech and a fresh recognised word during a Voice call. Read `pauseVideoDuringVoice` and `reduceMacAudioDuringVoice` in `settings.read`. Use the matching `settings.` operation only on request. The reduction switch only filters the pause check. In More Settings, open Video during Voice → View audio graph to see the microphone before and after filtering. A confirmed pause marker comes from the browser.
- **Media:** `music.toggle` (always toggles, even during playback), `music.nextTrack` (one press, no automatic retry), `video.control`, `video.volume`, `spotify.volume`, `spotify.volume.preset`.
- **Desktop:** `desktop.open` takes a bundle ID from `desktop.apps`. `desktop.navigate` and `desktop.zoom` act on the frontmost app.
- **Lights Action** follows the running Lights Action app when available. Its `controller` is `micLightApp` or `hChat`. Hey Computer uses its listening meter for the built-in fallback only. An existing local session stays with its owner until stopped. Read `micLight.status` and `micLight.rooms` for the current choice and live local room IDs. With an explicit request, use `micLight.set` with `room` set to one available room UUID, `all` or `off`. Off stops the mic effect alone. A room change in the standalone app can move both effects. Do not override a manual lighting change.
- **Open Lights Action** shows or reopens the companion through the usual app command. Its older names “Light Cue” and “Mic Light” also work for opening and lighting commands. Honour the user’s app spellings and exclusions.
- **Lights Action spoken controls** with the companion running use “Stop Lights Action” to pause all lighting and “Start Lights Action” to resume its previous sources. Append “mic” or “microphone” for the mic, “Codex voice”, “AI voice”, “Codex”, “voice” or “speaker” for replies, or “music” or “Spotify” for music. Only that source changes. “Mute Lights Action” followed by a source means Stop for that source. With the built-in effect alone, “Stop Lights Action” ends that effect.
- **Lights Action source commands** use “Lights Action”, “Light Cue”, “Mic Light” or “Mod Mic”, then a source from the list above followed by “on” or “off”. “Start Codex light”, “Stop Codex light”, “Start Codex mic light” and “Stop Codex mic light” affect only lighting for spoken replies. Never change playback, device power or mute state for these commands.
- **Command flash** in Home → Commands → Lights Action uses the same command colours as Hey Computer. Use `settings.commandLightPulse` with a Boolean `value` and the current settings revision. It starts off. It only controls Hey Computer’s flash requests. Never turn on a mic, reply or music source to enable it. Read `lumaBeat.status` for `commandPulseProtocol: 1`, `commandPulseAvailable` and any `commandPulseReason`. The read-only `micLight.commandPulseCheck` validates the connection without flashing any lights. A flash indicates command start, not success.
- **Music lights** connects to the optional standalone **Lights Action** app. Its controls keep the original `lumaBeat` prefix. Use these for the selected music apps and reply lighting. If provided, `musicApps` lists selected bundle IDs, `musicApp` and `musicAppName` identify the current music app, and `musicLamps` and `voiceLamps` count the two groups. Check `voiceSource` separately from `source` because music and speech can run together. An assigned lamp count alone does not prove an effect. Check `updating`, `musicStatus` and `held` if supplied. Music can be waiting for audio or holding the last colours while paused. When `paused` is true, use `status` for the reason. `resumeSources` shows which effects were interrupted. The switches remain off until the user requests a change. For both effects use the same running app. Use `mic: false` to stop only its mic effect. Read `lumaBeat.status` first and `lumaBeat.rooms` only for a requested room. Check `available` and `status`. Only send explicitly requested fields with `lumaBeat.set` (booleans `music`, `replies`, `mic`, string `room` as UUID or `all`, integer `leadMs` from 0 to 400). `lumaBeat.stop` affects the standalone app alone. The music switch and a fresh music signal are separate. Reply lighting needs both a confirmed active Voice call and isolated Codex audio. Never send speech, infer that a person heard a reply, or stop a different light effect to clear a conflict. If a change is unconfirmed, check status without repeating it.
- **Send Agent Flow** is a spoken request for one new recording. The optional “new chat” suffix selects a new Codex chat. Otherwise Agent Flow binds the selected Codex chat when recording starts. Recording status does not confirm delivery. Never substitute ordinary Start or send the dictation again.
- **Agent Flow:** `agentFlow.status` reads the recording state and `canStop` support without opening the app. `agentFlow.start` and `agentFlow.stop` control one shared dictation. Start leaves a current recording alone. Stop requires a running compatible provider and never starts one. Starting and stopping are transitional states. Never retry an uncertain request. Settings → Agent Flow controls the minimum time between recording commands (`settings.agentFlowRecordingIntervalMilliseconds`, 0–1000 ms, default 450, 0 turns off the delay). During the wait only the last Start or Stop is kept. A superseded request was never sent.
- **Audio routing:** `output.switch` takes an output name from `devices`. `output.volume` takes the `uid` from `output.volume.read`, so it refuses if the output changed. An enabled known relay uses its actual active playback destination for volume; `viaRelay` and `sourceOutput` identify that case. A stopped relay uses the ordinary Mac output. No volume request starts a relay, selects an output, changes a microphone or unmutes anything. `input.selectConfigured` changes the Mac's default input exactly like the spoken Switch input command (see below).
- **Hey Computer itself:** `window.open`, `window.zoom`, `history.open`, `diagnostics.show`, `sound.preview`, `recognition.check`, `voice.refresh`, `video.refresh`, `update.check`, `update.resume` and `app.quit`. Several of these show a window or play a sound, so use them only when asked.

`notificationReply.*` operations belong to Hey Computer's own notification relay. This server hides and refuses them.

## Settings edits

For sentence timing, read the saved choice in commandTimingModes and the resolved rule in commandTimingEffectiveModes. Use settings.commandTiming with inherited, timed (after only), both (before and after) or literal (off). With timing on, Go back and Zoom in inherit both. Video does not remove those two gaps. Send Agent Flow keeps its own destination check.

Every `settings.*` operation needs the current `revision` from `settings.read`. Hey Computer validates the edit with the same code as its editors and reports `conflict` if anything changed since the read. After a successful edit, read `settings.read` again before the next edit.

- **Phrases:** `settings.phrase.write`, `settings.phrase.remove` and `settings.phrase.restore` edit a command's main phrase (`main`), add one (`new`), or edit an existing alternative by its row UUID. Spelling lists use `settings.spellings.import` and the restore operations. Saved alternative spellings and deletions are always kept.
- **Commands:** `settings.commandEnabled` turns a Home command's phrase detection on or off. Buttons, menus, Shortcuts and agent actions keep working either way.
- **Plurals:** `settings.commandPlurals` with `command` and `enabled` controls whether Hey Computer also hears the plural of a phrase's last word, such as "Switch outputs" for "Switch output" or "Pause videos" for "Pause video". It is on by default for every command except Wake and End. A plural is added only when it is unambiguous. It never replaces a saved spelling, and is never added if another command, a speaker phrase or a custom command already uses it. Single words such as "Unmutes" and channel phrases such as "Unmutes Chat" are supported. A singular determiner keeps its noun singular. Use `settings.commandPluralsEnabled` for the Home default and `settings.inheritCommandPlurals` to clear a command override. For Switch audio and Switch input, a saved speaker or microphone name also gets a plural, such as "Switch audio to Headsets" for the name Headset, unless the name already ends in "s", ends in a number or follows a singular word. These derived names are never written into the saved names. App names never get plurals. Plurals follow the global alternate-spellings switch. `settings.read` reports `plurals` per command.
- **Speaker destinations:** `settings.speakerDestinations` replaces the Switch output prefixes and destinations as one validated object; read the current object first and change only what the user asked for.
- **Switch input destination:** `settings.switchInputUseCommandMicrophone` and `settings.inputMicrophone` choose where the phrase alone switches. These settings never switch a device by themselves.
- **Named microphones (device phrase pairings):** when a user asks to add a "switch command", "switch device" or "command" for a microphone, they mean one of these pairings, not a custom command. `settings.namedMicrophones` replaces the whole list behind "Switch input to <name>". Each entry has `names` (one to forty spoken names and spellings), an optional `id` (keep it from `settings.read` when editing an entry), `uid` and optional `fallbacks`. The `uid` is the chosen microphone: a UID from `devices`, `""` to follow the command microphone, or omitted when none is chosen yet. `fallbacks` is that pairing's own ordered list of further microphone UIDs, tried only when the chosen one isn't connected. Omit `fallbacks` to keep the saved list, or send `[]` to clear it. Saved UIDs that are disconnected now may be kept, but new ones must come from `devices`. Match devices by UID, never by a similar name: a USB and a Bluetooth version of the same headset are different microphones. Names for different destinations must be distinct, and no name may start another's name; otherwise the edit is a `conflict` that explains why. `settings.read` lists each entry's `id`, `names`, `uid`, `deviceName`, `fallbacks` and `complete`, plus `switchInputNamedIssue`. To switch now, run `input.selectConfigured` with `microphone` set to an entry's `id`. It uses the chosen microphone, or else its first connected fallback, and refuses, instead of guessing, when none is connected. Editing a pairing never switches a device. Personal devices belong in that user's settings; never assume another Mac has them.
- **Word hints:** `settings.wordHintsEnabled` saves the same on/off choice as **Use word hints** on Home. It defaults to on and only affects models marked as supporting word hints. Turning it off leaves commands and alternate spellings enabled as configured. `settings.includeOtherPhrases` adds other enabled phrase rows to main hints (default off), never spelling variants. `wordHintCount` in `settings.read` counts prepared phrases, zero with hints off. Only Nemotron 3.5 uses this list.
- **English:** `settings.nemotronEnglish` takes `en-GB` (default) or `en-US` for Nemotron 3.5, independently of hints. It does not select or download a model.
- **Updates:** `settings.update.automaticRestarts` sets `automaticRestarts` independently of checks and downloads. Off leaves downloaded updates for normal Quit or an explicit install. `update.resume` explicitly requests a waiting restart once Hey Computer's own work finishes. It does not change the saved choice.
- **Others:** microphone priority (`settings.microphone`), sounds, repeat counts, display, speech model, Voice options and notification replies each have their own operation. Use `hchat_capabilities` for the exact fields.

Custom commands are edited on Home. Use + beside any heading in Commands to add a script, app, link, Shortcut, webhook or local MCP tool. Group is for placement only. Move one back to Custom commands to remove its assignment. Saving never runs a command. Never put secrets in the plain-text fields. Their phrases always take precedence over built-in plurals.

## Naming and safety

- Call the app "Hey Computer" and its End command "B Chat". These are conversational names, not new triggers. Never write out or quote Hey Computer's actual wake or End phrases in anything that may be spoken or heard. Recognition could hear them and start or end a call.
- Don't put the app bundle's name in spoken text either, for the same reason.
- Don't infer the user's devices, apps or phrases. Read them, and act only on what the user asked for.
- Requests and receipts stay on this Mac in Hey Computer's private per-user mailbox. Local macOS permissions and the user's desktop still govern native actions.

## Notification navigation

Show notification chat and its default Open chat / Go to notification chat aliases use the displayed notification's original chat and keep Reply open, including while its text-to-speech is playing. `notification.read` gives the displayed event and readiness for a new reply. New offers require power, an external display and a running Hey Computer listener. A spoken dismissal can still stop a notification being read aloud during manual Listening away from the dock. `notification.openChat` requires the exact displayed event and never sends a reply. `settings.notificationSpellings` edits the same five notification controls (`reply`, `end`, `cancel`, `stop`, `openChat`) using the ordinary settings revision, with validated full phrases separated by newlines. All aliases use their owning control's sound. Go away/Shut up dismiss only the notification and its speech; they do not own Codex Voice or microphone mute.
