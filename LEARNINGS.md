# Hey Mac engineering notes

## 21 December 2026 — Preserve both clocks when the recogniser stalls

Exercise the independent mic path with a blocked decoder and a simulated
restart. The video check must still receive the buffers in order, and the
previous capture must be unable to affect a new session. For lower sample
rates test more than one window per buffer. Its oldest window can be over
125 ms behind the newest one even when the speaker delay is unchanged.

When comparing playback, force the callback to arrive while a snapshot is
being copied. Compare that history sample for sample with an uninterrupted
run, then inject actual missing audio and require a fresh history. A quiet
callback still means the feed is alive. — GPT-6.3 Astra

## 20 December 2026 — Run the same website build before pushing

Use `bash docs/type/prepare.sh` and its `--check` mode on the final site. Testing locally with a different FontTools build made a four-byte difference to the typeface and invalidated the native artwork hash on Pages. The shared entry point installs the pinned wheel in isolation, generates the font before its dependent artwork, then checks the resulting site.

## 20 December 2026 — Check the actual release failure before pushing

The hosted Xcode 26.6 compiler timed out on an inferred arithmetic expression in a test that compiled locally on 27.3. Use explicit sample types for complex audio fixtures. Run the full command and control checks on the final inputs and check which Xcode actually built them. A local pass cannot prove another compiler accepts the code.

Apple timestamp failures can occur on a single nested signature. A network interruption after a notarization upload can also fail the status read. Keep the retry on that component or on the existing submission ID. [The hosted runner](https://github.com/EthanSK/hey-mac/actions/runs/50688473078/job/156409949848) lost its connection twice within a second after an upload. Space out status retries so the connection has time to recover. Cover both with injected failures in `scripts/test-release.py`. Never retry an uncertain upload, relax verification or publish again to fix a download error.

## 20 December 2026 — Keep the two audio histories aligned

Run the microphone-to-video test with forced playback callback loss before publishing. A 150 ms gap or dropped stereo callback restarts the Mac audio filter even when the microphone keeps delivering buffers. Carrying 40 ms of older microphone audio across that boundary mixed two different playback histories, so a video could stay paused. Reset the overlapping samples and the microphone filter together. Count only fresh, observed quiet toward resuming. Keep both the continuous and interrupted cases in the native control check.

## 20 December 2026 — Test playback arriving after the microphone

Test negative callback skew as well as a delayed speaker. With a short acoustic path, a Mac reference 8–32 ms behind the mic produced repeated pauses during recorded dialogue alone. Give it one analysis hop to catch up before comparing, outside recognition. Never use stale history as evidence of a nearby voice. This reproduction does not identify the sound in a particular room.

Keep the Mac comparison and verified Codex audio separate. A global tap cannot say which app spoke. Both triggers count the quiet interval in parallel and share a single browser hold. Check both handover directions, lost callbacks and manual playback before changing either endpoint.

## 19 December 2026 — Automatic video pauses without a recognised word

The earlier word requirement below is historical. Test automatic pauses with no transcript events. Commands still use the recogniser. Measure both the first pause and the last release over simultaneous voices, changing playback delay, steady hum and taps. A close voice can match an unrelated syllable elsewhere in a long playback history. Keep the last confirmed delay separate from that weaker match.

If the reference drops while a clip is paused, waiting for the clip to make sound again can prevent its own release. Require fresh paired frames to finish an existing turn. Require actual playback to arm a new one. Keep manual control and missing frames separate from observed quiet.

## 19 December 2026 — Check both ends of an interruption

A five-second hold renewal can say “none” in Hey Computer while the browser reports “renewed”. Check the original owner’s release and any new acquisition on the same clip. Test the endpoint against continued pitch, repeated partial words and missing frames. Count second pauses too. A delayed recogniser update can split a single speaking turn even if every pause eventually ends.

Home’s Lights Action status read can overlap an accepted spoken request. Test with the read suspended, then verify individual source changes and a follow-up read in order. Keep a newer manual edit authoritative. Removing a source command must also prevent its shorter whole-app prefix from taking over.

## 19 December 2026 — Separating speech from delayed playback

A nearby voiced sound alone can be delayed dialogue from the Mac. A transcript word alone can be that same dialogue. The earlier approach paired nearby speech with a fresh word on the capture clock. Keep the computer reference long enough for delayed outputs. Test the whole path, including the bundled recogniser and very short interruptions. The acoustic detector alone overstates how many short words will pause a video. Distinguish detector activity from a confirmed browser pause in diagnostics.

## 19 December 2026 — Keep Voice failures with their command

After a refused End, check both Last command and the Home warning. Test errors before the final shortcut check separately from uncertain delivery after it. The input counters include software-generated key events, so a change alone cannot identify who typed or clicked.

## 19 December 2026 — Check what a spoken light command changes

Test the selected source and the fields sent to Lights Action. A generic success receipt cannot distinguish resuming every light from enabling just the microphone. Feed the recogniser partial phrases as well as finished sentences. Keep the simulated lights controller on the main actor because Voice presence updates can arrive during another request.

## 18 December 2026 — Verify a native menu when closed and open

The Local speech model pop-up could show a valid list and still look empty when closed. AppKit drew the selected menu item with `usesItemFromMenu` enabled. A detached cell title disappeared in the rendered window. Check the selected title, arrows and availability of each item at compact widths, including a model awaiting download. A menu item count alone misses that failure.

Check the public tour on a server that supports HTTP byte ranges. A local server returned the full file for range requests, so regular playback worked while jumping to another chapter stalled.

## 18 December 2026 — Protect a speaking turn from its own playback

Use a named video hold and require boundReplyVideoV1 for Pause video during voice. A tab alone can move to a new clip. Renew the same share throughout the turn. Never send ordinary Play as cleanup. An old bridge, a silent unproved tap and missing input cannot establish ownership or silence.

Continuous dialogue can trigger an ordinary speech detector before the person interrupts. Compare the stereo reference on the same windows as the command microphone and test the endpoint separately. In the recorded-reader simulation, easing echo rejection during a turn prolonged several pauses after the reader stopped. Keep the stronger echo check while speaking.

## 18 December 2026 — Check the shortest and longest spoken commands together

“Stop Mic Light” and “Stop Mic Light Codex” need one detector. Giving each a separate owner let the rejected prefix consume the longer phrase’s audio. Mark the prefix as accepting a specific target so the detector can wait for a suffix or use the measured quiet tail. Exercise partial and final transcripts with timing on and off. A feedback status check must not occupy the command channel, especially when Resume is the command that needs it.

For Home, the old Form layout put a divider at each code section. Group by dependency and let each command keep one settings control. Check the narrow enlarged view with and without the companion. The site coverage test must accept multiline Swift labels and distinguish a light switch from a whole integration. In a detached rendering, verify the native switch value and inspect the actual text and symbol frames.

## 18 December 2026 — Isolate the offline message test

The EOF test starts a real agent-control mailbox. The offline child used to check that same directory after an attempted cleanup. Leaving an empty directory there reproduced the hosted failure even when the child made no writes. The hosted log could not say who left the directory. Give the offline child its own empty home and check the actual mailbox path inside the child before and after the server runs. A deliberate mailbox creation in that child must still fail.

## 18 December 2026 — Check the notification outline in motion

A shimmer moving inside a stationary edge can look still during the five seconds to start a reply. The two accents follow a single clockwise path with a shared start time, so editing or resizing keeps their place. Use the display-only notification preview to watch the corners turn. The private motion fixture can also sample the actual layer keyframes in both appearances with an `orbit-frames` marker in the capture directory. Check the rounded padding and verify the text and controls stay clear. The still image alone only shows the initial corner positions.

The Pages builder on macOS 15 also compiles HChatAppearance.swift. Its compiler timed out on a single expression mixing a range, integer modulo and CGFloat distances, even though it compiled in 1.4 ms on the M4. Keep the loop index and distances separately typed. Regenerate the website before checking it because its artwork key includes this source file.

## 15 December 2026 — Rewind feedback follows the video

The browser can move less than requested near the start. Use the matching bridge reply’s measured distance for the message. Keep the sound attached to the original phrase even when a spoken five or ten resolves to a fixed bridge action. Play it only after a confirmed move. An unchanged player at the start can satisfy the command without moving.

A command test that stops at dispatch can check the sound selected for a rewind and must hear no playback. Test the one sound after movement with an injected browser reply. Run both the full command regression gate and the rewind integration tests when changing feedback timing. The isolated player tests alone missed the old start-sound expectation in 31 command cases.

## 14 December 2026 — A dictation destination needs time to settle

“Send Agent Flow” can grow into “Send Agent Flow new chat”. Hold the recording request for the optional destination even during video playback. A partial “new”, a busy provider and an unrecognised response must never trigger ordinary Start. The isolated command test advances the recogniser’s speech clock separately from the input buffer clock. Waiting on input time alone does not simulate decoded silence.

For the wave, check the strongest bar position as well as the strongest audio band. Wide interpolation and an absolute level ceiling can make distinct frequencies appear to move together. An offscreen bitmap does not include the compositor’s moving glow. Inspect the presentation layer over time separately.

## 14 December 2026 — Check the row under the pointer as well as the scroll bar

In Home → Extensions, opening Codex Voice used to remove the Agent Flow Bridge rows above it. In a 474-point-wide Home window the clicked header moved 198 points even though the page offset stayed at 2798. Independent expansion keeps both the header and the scroll position steady. The native panel test opens both groups, closes the lower one at the same location and checks that closing the upper one at the bottom clamps to the shorter page. Verified by GPT-6.3 Astra.

## 14 December 2026 — Keep page motion separate from transcript scrolling

On macOS the grouped Form reports its own displacement through onScrollGeometryChange. Add the top inset and clamp to the scrollable range so a bounce does not move the margins past the page. Move both strips together with one extra repeat below the viewport. A native check scrolls an inner view, the page, a full repeat farther and back, measuring the two painted edges after each step. This catches a wrong scroll owner or a blank repeat even if the arithmetic alone passes. Verified by GPT-6.3 Astra.

## 14 December 2026 — Test motion with the window active

Home deliberately stops the decorative motion when its window is hidden. A scroll test in a hidden window missed continuous layout from the floating squares. For a controlled comparison, render the real header and background with the motion source disconnected, connected, then connected with `appearsActive` set. Compare process CPU over the entire interval, including time between meter updates. The time taken by a single meter update can look fine while the animation consumes substantial CPU between updates. Moving drift and opacity to Core Animation removed that recurring layout work in the isolated test. A hidden fixture cannot measure a user's displayed frame rate. Verified by GPT-6.3 Astra.

## 14 December 2026 — Check the whole gradient

The same two points on the gentler blue side gradient differed by 0.198 locally and 0.179 on the hosted Mac. The old check needed 0.18. The reason for the difference between machines was not measured. Use small patches inside both curved ends for the full colour change, then check the intervening rows. A single middle patch can straddle a hard join and make two flat bands look like a gradual fade. The row check rejected a flat fill, a reversal and that hard join in the saved light and dark renders. Verified by GPT-6.3 Astra.

## 13 December 2026 — A late channel name can change the command

A speaker-only submission followed by a combined Chat refusal for the same words exposed an ambiguity. A simulated streaming update reproduced it when the first editable “Unmute” was already behind decoder progress by more than a pause. A competing target needs time to arrive. Count stability of the observed prefix, actual quiet or the existing measured-tail check for that specific timed short form. Keep the original deadline and once-only claim. Replaying a combined toggle after a speaker send would toggle the speaker twice. The historical partial word timings were not recorded.

## 13 December 2026 — Exercise the actual theme

A test can loop through two system appearances while a view or window forces Light in both. Apply the saved setting to the application, let the windows inherit it, then sample the rendered backdrop and the corner under the traffic lights in both themes. Keep the main window open through a change. The native test profile also checks that a fresh install stays light even on a dark Mac. Verified by GPT-6.3 Astra.

## 13 December 2026 — Resolving an app and reopening its window

Check the installed app catalogue as well as the spoken phrase. A recognised Open command can still have no matching app. For Wand Receiver, activation alone can leave its window closed. Use the normal macOS reopen request after checking the running app’s identity and bundle URL, with new instances disabled. The catalogue proves the name resolves. Only the receiver can show whether its window opened.

## 13 December 2026 — Check the native catalogue when adding settings

When adding or removing a native operation, run `testLoadedCommandsInventoryAndPrivacy` with the disposable control profile alongside the feature tests. The Plurals tests passed while the catalogue still expected the old count. Verify each new operation’s name and kind as well as the total. The filtered MCP list has a different scope. Found and fixed by GPT-6.3 Astra.

## 12 December 2026 — Sentence detection and transcript outcomes

Keep a command’s ordered Before and After phrases separate from individual rejection words and the optional sentence timing switch. Use adjacent measured word gaps or a real utterance boundary to split the comparison. Trial must never delay dispatch for future words. The Back fixture checks both word orders, a pause, repeat delivery, revisions, Trial and Off through the normal command owner with isolated effects. These tests exercise known text and timestamps. They cannot establish who spoke or how accurately a live recognizer will time two voices.

A transcript match means Heard until a receipt or a deliberate skip can be tied to the same occurrence. Keep Sent distinct from Confirmed. In saved transcripts store only validated ranges and results alongside the existing text when saving is enabled. Never infer success for an older transcript. Check both native scrollback and the Legend with the same rendering styles. — GPT-6.3 Astra

## 9 December 2026 — Start-only Agent Flow recording

Reuse Agent Flow’s existing NewChatRecording service with its explicitly typed recording-only action. Its original expiry survives async admission; a compatible read-only status probe precedes one start. A missing reply remains uncertain and never authorizes a toggle or retry. Existing app-name/title ownership must protect “Open Agent Flow” and “Show chat Agent Flow” from the shorter recording command. The real GateModel owner fixture reproduced the app-name overlap before the existing app detector’s pending-name protection was reused. The same client serves explicit native reads/actions; reads never cold-launch. Installed provider status confirms protocol support, not a started microphone capture.

## 2026-12-09 — Keep command dispatch independent of the retired intent API

The optional Decisions experiment refused real matched commands on network/response failures. Ethan withdrew that gate and requested direct dispatch. Remove the client, credential reader, Home editor, native control operations and both ambient/notification inference paths together; turning off one UI setting alone does not retire an experiment. Preserve the existing local occurrence/repeat, owner, expiry and target checks. The directional Agent Flow start feature is separate work and must not enter this urgent restoration build.


## 8 December 2026 — Repeated Voice preflight reads can expire a fresh spoken Start

A manual Codex Voice hotkey worked while four spoken starts reported `CancellationError` before `voice.key.prepared` or `voice.shortcut.sent`. The live checks repeatedly returned incomplete controls from a present Codex process. The original lookup plus two retries consumed about two seconds; optional reuse also added another read even when its handler returned no target. The native startup path now retries only a missing process, retains its fresh pre-dispatch call check, and repeats the post-reuse check only after a real preparation effect or an eligible target. Reuse navigation reports its actual effect for manual callers too. No command deadline, keyboard binding, current-call guard or explicit cancellation rule is relaxed.

`WakeReuseDispatchTests` reproduces the slow-read failure with reuse off before the fix, then passes after it. It also covers an existing call appearing during the final check, explicit cancellation and already-expired speech. The wider native Voice suite passes, including 194 combined-audio fake-transport cases. These are inert tests, not proof of an installed spoken start. The live log records cancellation without distinguishing expiry from invalidation, so the fixture establishes the reproducible timing mechanism rather than proving every historical cancellation had that cause. — GPT-6.1 Sol

## 7 December 2026 — Wrapped iPhone and iPad apps need their inner Info.plist

Ethan's “Switch app … v-sync” showed `Switch app · Couldn't run` while VeSync was already running: it had no spelling for “v-sync”. Checking the fix found a second, latent gap. `/Applications/VeSync.app` is an iPhone/iPad app installed on the Mac: the outer bundle has `WrappedBundle -> Wrapper/VeSync.app` and no `Contents/Info.plist`. `InstalledAppCatalog.readBundle` only read `Contents/Info.plist`, so a closed VeSync was missing from the installed catalog and only a running copy could be matched. The reader now falls back to the wrapped app's top-level Info.plist when that link stays inside the outer bundle; Open still launches the outer `.app`. App-name keys drop case, spaces and punctuation, so one built-in “V-sync” covers “V Sync”, “vsync” and “V-Sync”. `VeSyncAppSpellingTests` covers the forms, prefixes, upgrade, a wrapped fixture and an escaping link. These are fixture and read-only checks, not a spoken or live app launch. — Claude Opus 5.5

## 7 December 2026 — Command arguments share one transcript role

Ethan asked for every recognized command parameter (“plus ten”, “minus ten”, units, names, titles, counts) to be shown in one distinct light blue, separate from the command words. `PhraseHighlights.Run.argument` is that role and `TranscriptHighlightStyle` its palette. Each range comes from its owning parser or builder: the volume and speed parsers and the Show Chat title (installed by GateModel as `argumentSpans`), the rewind grammar, the destination builders, the app detector's accepted name and the scheduler's repeat-count rule. Never derive one from text in the highlighter.

- App names are colored from a completed detector occurrence even if no action receipt can be reserved. The accepted name owns nested command words, including a phrase extending past the name, and its location must not accidentally select the same word inside a configured prefix. `CommandRegressionIntegrationTests` verifies the real GateModel glue; `PhraseHighlightTests` compares cached and full overlap rendering. These are controlled recognition/render checks, not installed UI or live app activation proof. — GPT-6.1 Sol
- A punctuation-only revision (“10” to “+10”, or a dangling “10 +”) leaves the word tokens unchanged, so the incremental cache keeps its spans. Derive sign and refusal evidence per text, never from cached spans.
- Offscreen, `NSAppearance(named:)` with an Increase contrast name falls back to its base appearance, so a dynamic colour never reaches its high-contrast branch in a test. Check each palette entry directly and report that limit. A grouped Form section in dark mode is lighter than `textBackgroundColor`; bound the surface (here #3A3A3A) rather than trusting the text background. The worst rendered argument contrast was 4.87:1. — Claude Opus 5.5

## 5 December 2026 — Keep optional input isolation inside the pinned capture path

Ethan's “voice isolation” toggle uses Apple's input-only AUSoundIsolation Standard effect on the existing serial speech-processing path. AUHAL still owns the one selected capture. Do not replace it with VoiceProcessingIO or AVAudioEngine: the former couples output processing/ducking, and the latter previously followed default-input changes. Default off creates no effect, task, capture, timer or model. Explicit device and channel identity stay with the existing capture owner; the raw microphone meter remains raw.

The native effect preserves sample count but delays its signal. Account for its actual reported latency in command/reply host clocks and freshness deadlines; preserve the raw callback identity separately for committed-capture handoff. Reset its state on real gaps and explicit configuration/ownership boundaries, not a continuous recognizer rollover. An effect failure must retire the old recognition context before raw fallback, retain the saved request and avoid frame-by-frame retries. The isolated listener fixtures use generated files and an inert decoder, never a microphone or live command. These checks do not qualify human microphone quality, echo cancellation or talker identification. — GPT-6.1 Sol

- Notification replies use Agent Bridge for relay creation, native delivery and retention. H Chat's signed process still owns notification-origin validation, the event claim and permission to disclose the exact reply. Match the Bridge request and relay in both the authorization and the delivery receipt. A missing dependency leaves the attempt unavailable. Relay chats remain unpinned in history, independently of private payload cleanup.

## 5 December 2026 — Qualify warm handoffs at short uptimes and authenticate both fixture peers

- Release run 47532791207 failed three unchanged-source attempts before publication. The native ticket regression reproduced a real short-uptime rounding defect: `created + 600`, then subtracting `created`, can produce `600.0000000000001`. Ticket validation now compares the forward deadline directly, as the existing service does. Exact ten-minute deadlines at short/long uptimes pass; the next representable deadline beyond that limit is still refused. No expiry budget or authentication policy was relaxed. Found and fixed by GPT-6.1 Sol.
- The adoption fixture returned after authenticating its child, before the child had necessarily authenticated the parent. Closing the socket then could make native `LOCAL_PEERTOKEN` unavailable to the child. The fixture now exchanges an explicit authenticated-ready acknowledgement before returning. This is test-only synchronization, with no sleep, retry or production peer-authentication change. The retained native close/keep-open probe establishes the socket-lifetime mechanism; the hosted log did not record the precise scheduling branch. Found and fixed by GPT-6.1 Sol.
- Reproduce and fix a native failure before another intentional Actions run. Re-running the same source can change which timing-sensitive check fails without repairing it.
- Follow-up run 47544343519 passed the adoption fix but exposed the same peer-token lifetime rule in the service fixture's `recovery-cancel` case: its `defer` was inside an `if`, so the caller closed Cancel before the subsequent retirement check. The fixture now retains that socket through actual worker exit, as production cancellation already does. Authentication, normal exit status, socket cleanup and the three-second limit are unchanged. Found and fixed by GPT-6.1 Sol.
- The regression pauses only its owned inert worker before sending Cancel, then resumes it when the request block ends. Actual unchanged service/peer code fails the old scoped-close fixture and passes the corrected lifetime ten times; no model, microphone or installed app is involved. The provisional exit-monitor detour was removed; its run 47548838395 was cancelled before publication and is not passed qualification. This case reinforces the existing connection-lifetime lesson below, rather than adding a retry or extending a timeout. — GPT-6.1 Sol

## 4 December 2026 — Attribution text must not end Voice; hesitations remain direct requests

At18:40:48 the saved phrase “God, these sent by Chat GBTS from another chat thing …” falsely matched a configured End homophone. H Chat sent its native End at18:40:49 and confirmed the call ended at18:40:50. The same label in the later complaint produced another End detection. A written attribution verb before by/buy/bye/byte now rejects that End match immediately, including the partial text before GPT arrives; an acoustic gap cannot erase the verb. Standalone End aliases, negation and other command families retain their checks. `EndAttributionTests` uses the real End poll flags and configured forms, without a call.

The18:33:24 saved request “Uh, play music” matched the phrase but logged `music.phrase.evaluated rejected_context`; the later “I said …” report was correctly a mention. Complete playback/view/navigation controls now reuse the existing protected hesitation opener. Wake, End, speaker silence, argument prefixes and custom scripts keep their existing rules; no post-keyword wait or media replay was added. The two new regression probes failed against the old source and passed on the corrected source. The older Next-track no-hesitation assertion was a preservation check for the earlier navigation-only change, not a requirement to reject this newly requested playback behavior.

## 4 December 2026 — One click during a slow Voice start lost Ultrafast

The 18:11 UTC voice-started call ran build 1211 (1.10.5), and the own-shortcut fix below worked: `voice.shortcut.input_baseline outcome counted changed none`. Codex then took 15.6 s to confirm the call (`voice.open.confirmed`), and one real left click in that wait made the post-launch step log `physical-input-changed changed left_mouse` at 18:11:37. Any click before the speed step cancelled it for the whole call, so the first turn ran at Standard. The 11:32 call that did reach Ultrafast ran the same build (same process since 02:47), so it was no different version and nothing to roll back to: that start simply had no click. The fix, `ModelBarStartupInputSettle`, waits for input to be quiet for 1 s, then continues on the settled counter baseline only if Codex is still frontmost. The speed step's navigation activates Codex, so a click into another app still cancels. Input that never stops cancels at the original 30 s deadline, which is never extended. After a settled click, `keepManualSpeed` leaves the chat untouched if it is no longer on Standard, so a speed chosen during the click is kept; a hand-picked Standard can't be told apart from the default. Logs: `voice.model_bar.input_settled`, `voice.model_bar.manual_speed_kept`, and a `settle` field on cancelled `after_launch`. Tests: `Tests/ModelBarVoiceSpeedTests.swift`. A live first turn at Ultrafast after a click is still unverified. Ethan explicitly approved this specific one-second startup recovery and its manual-Standard limitation on4December after the existing no-extra-delay rule was raised; keep that consent scoped to H Chat starting a new Voice call.

## 4 December 2026 — Unknown Voice evidence cancelled an ordinary notification Reply

The app's shared spoken/typed notification readiness required a positively inactive native Voice reading. The actual incident reached composing, captured a draft, then cancelled with `voiceUnknown` when End reply was requested. Notification Reply uses the exact originating chat independently of native Voice controls, so unknown evidence alone no longer blocks it. A detected active call or pending H Chat Voice start still blocks; observer state stays unknown, and the listener, desktop, current Codex process, origin and delivery guards remain unchanged. `testAppUnknownVoiceDoesNotDiscardAnOrdinaryReply` exercises the actual app policy through the real coordinator, preserves the draft through inactive/unknown transitions, and rejects detected active/pending-start cases without delivery. The 90 affected app integration checks passed; this is inert proof, not natural spoken or delivered-answer acceptance.

## 4 December 2026 — An unused Reply prompt swallowed a new Voice wake

The notification coordinator intercepted all ordinary commands while waiting for Reply. A standalone wake was archived during that window but never reached the wake detector; normal timeout then discarded its frame. Only a complete, whole-utterance configured wake after the announcement can now release an unaccepted opportunity, retaining that same still-fresh frame for the existing listener callbacks. Partial or accepted Reply, typed drafts, pre-exit audio, mentions and a wake contained in the announcement retain ownership. Do not replay the text or broaden all ambient commands through reply capture. The later new-call dispatch and slow native confirmation are separate evidence; neither proves old-chat reuse.

## 4 December 2026 — Own Start shortcut cancelled the Ultrafast setup

Every voice-started call on 3 December logged `voice.model_bar.after_launch outcome physical-input-changed` in the same second as `voice.shortcut.sent delivery global_hotkey`, so Model Bar never requested Ultrafast. `CodexChatSpeed.physicalInputCounters()` reads `.hidSystemState`, and the global Start shortcut is posted at `.cghidEventTap`. A Mac Mini probe showed one such synthetic keyDown moves that counter by exactly one; `postToPid` and idle do not. `NativeVoice` captured the baseline before posting, so H Chat's own keypress looked like user input. The global-Start route now hands Model Bar the pre-send reading plus one keyDown (`CodexChatSpeed.includingOwnKeyDown`), after a bounded wait for the count, and logs `voice.shortcut.input_baseline` and the `changed` counter kinds. Extra keys or any click still cancel. The existing-chat button route is an AX press and keeps its pre-dispatch baseline. Any new synthetic event posted at the HID tap inside an input-guarded window needs the same treatment. Tests: `Tests/NativeVoiceTests.swift`, `Tests/ModelBarVoiceSpeedTests.swift`. Injected checks do not prove a live call's first turn ran at Ultrafast.

## 3 December 2026 — Highlighted but ignored: courtesy openers

A live “Would you kindly show voice?” highlighted *show voice* but logged `show_voice.phrase.evaluated rejected_context`, so no receipt, cue or navigation followed; a bare “Show voice” nine seconds later worked. Highlighting colours every matcher span, while the shared direct-command filter only accepts left context made of `DirectCommandSequence.polite` words, and “kindly” was missing. That list now also has “kindly”, “will” and “just”, and app-command prefixes reuse it instead of keeping a separate copy. Subjects, negation, mention and plan words still reject (`Tests/PoliteCommandOpenerTests.swift`). When a highlighted command does nothing, check the `*.phrase.evaluated` decision in `~/Library/Logs/HelloChat/events*.jsonl` before suspecting dispatch.

## 2 December 2026 — “No shut up” restores Voice playback

The editable “No shut up” alias belongs to Unsilence Voice and uses its existing speaker toggle. The Voice detector's direct-address rule rejects the contained “Shut up” spelling. The announcement listener also checks the preceding word because it can otherwise accept the same shorter phrase as a suffix. Injected text tests exercise both owners without sending a shortcut or stopping real audio.

## 30 November 2026 — Bounded Voice evidence and native defaults

- Current-call setup must distinguish an incomplete identity read from a proved different active token. Keep all refusals strict, preflight title ownership before focus and let the shared Model Bar flow own the single navigation. Native acceptance and opening-turn backend settings remain separate evidence.
- Moving a native window can refit its old size. Before an absolute grow, require the same owner/input, the new anchor and coherent AX/painted frames rather than demanding the unchanged old width. The injected1720→1710move case reproduced a move-only failure; final width/right edge still require readback. This does not establish a historical native trim's cause.
- A unitless rewind can remain pending during continuous media because the recognizer never ends the whole segment. An existing real word-time boundary can close that command locally; numeric continuations/units, deferred wording, quotations and negation still belong to its protected context. Do not infer a gap from ASR arrival or add a post-keyword timer. Coalesce identical pending diagnostics per recognition revision.

- Window enumeration has its own known/unknown fact. An unreadable, unsupported or malformed AX window list must not become a proven closed last window or authorize a native reopen. Waiting for an already-launching process or existing renderer likewise needs no second open request. Require actual application absence before cold launch or exit recovery; an ambiguous identity refuses before changing defaults. Inert startup and actual-collector fixtures preserve legitimate cold/closed-window recovery, active-call reuse, one Start and older snapshot decoding.
- A detached Accessibility element is an incomplete read, not evidence that Voice is off. The collector may rebuild one negative tree from a fresh application root only within the same two-second and total-node budgets and unchanged process lifetime. Positive Voice controls, mixed failures, timeouts and a second incomplete read remain authoritative. The injected actual collector covers these boundaries without reading Codex.
- Notification preparation may refresh cached unknown Voice evidence through the existing coalesced monitor. Wait for a fresh settled publication, including the existing two-complete-negative rule, then recheck all admission gates. Preserve the original control-request expiry across every await; a fresh read does not extend permission. Typing without a microphone keeps the same shared desktop and Voice checks.
- A collector injected into monitor tests must own its triggers too. Keep those fixtures detached from workspace, Accessibility and database event sources; an inherited `CODEX_HOME` must not reconnect a fake read to native metadata discovery.
- The legacy defaults-recovery path must not create an extra Codex window. If it needs a draft, borrow only one already-existing verified empty draft, preserve its input ownership and never close, move or navigate that user window. Refuse before changing defaults when unavailable or ambiguous. An inherited project's picker says `Change project: …`, while an unselected one says `Choose project`; both forms identify the same new-chat control. Normal Voice setup must not enter this legacy transaction.
- Ethan’s later direct new-Voice request supersedes the earlier model-preserving automatic preset: show the exact created call and use Model Bar’s inspect/apply/verify contract for latest-supported Sol plus optional Ultrafast. Explicit speed commands still preserve model/reasoning. Keep canonical model/effort/speed baselines and one original deadline across phases, cancel on physical input, and never replay uncertain apply. The ordinary native speed control also updates Codex’s remembered speed; a config-file restore alone does not restore the warm custom service-tier state. Do not add an empty-draft requirement to conceal that normal native side effect. This is separate from unverified first-answer backend acceptance.

## 29 November 2026 — Native readback and named-chat commands

- `Bundle.executableURL` can retain a base URL while the running application's URL is absolute. Compare their exact absolute file URLs before rejecting the installed Model Bar. The native read-only reproduction showed unequal raw URLs for the same executable; the guarded endpoint then became available without changing any app or call.
- Accessibility accepting a window size does not mean Electron has published it. Wait for bounded same-owner size readback before the single right-edge position write, then confirm the complete frame. Delayed geometry, identity/input changes and a never-settling window have injected checks; no extra write is a recovery strategy.
- A real background Wide attempt accepted the size write but stopped at the remaining space to the right of its old origin. For growth, move to the final anchor before resizing; shrinking keeps size-before-position. Confirm each step on the same window/input generation, never repeat a write, and keep uncertain geometry unconfirmed. An injected native-edge constraint reproduces the old refusal and verifies the new order plus takeover and missing-position-readback cases.
- The new Video volume alias must retain existing exact custom scripts, including a longer script whose early number looks like a complete volume command. Cache derived ownership with the existing argument reservation path and carry it through dictionary-prefix expansion; neither a partial prefix nor final reservation may steal the script. Rebuilding this cache never rewrites the command file.
- A current Codex Pinned section can wrap its content list beside header/menu controls. Bind that exact native section, inspect every row against the validated local catalogue, and refuse incomplete or ambiguous evidence. Catalogue title uniqueness remains required before navigation or selected-pane confirmation; a deep-link acceptance alone is not selected-chat proof.
- Variable rewind waits for the recognizer's existing final signal when its number or unit is incomplete. Explicit seconds can dispatch immediately. Preserve legacy fixed-distance owners, exact saved scripts and immutable per-occurrence durations rather than changing global silence timing.
- A final named-chat callback must match the pending transcript revision before indexing its saved word range. A shortened callback reproduced an array-bounds crash; shortened and same-length replacement fixtures now refuse without consuming the valid original request.
- Named-chat and incomplete-duration commands deliberately wait for Nemotron's existing finalization pause. Subtract that pause from their word-age cost only on the real final frame, while retaining the captured frame's original freshness deadline. The extracted production clock reproduced premature refusal and verifies that old captured frames and a 26-second stall still cannot dispatch. Keep ordinary commands and other recognition backends on their existing clock.
- Restore an autosaved Home frame directly only while it still fits a current visible screen. Asking AppKit to reinterpret its historical display metadata can relocate a valid multi-display frame; disconnected/resized-display recovery remains native.

## 28 November 2026 — Notification reply controls use command gears

User-requested: Notification Replies keeps its four real controls, Reply, End reply, Cancel reply and Shut up, each in a Home-style row with an info button, its phrase caption and a gear. The gear shows the fixed phrase and opens the existing spelling editor; the spelling-button identifiers and saved dictionary keys moved with it unchanged. No per-control Enabled, sound, repeat or timing setting exists, so none was added. `NotificationReplyGearIntegrationTests` asserts each control's row, gear and Done through hidden renders and accessibility presses, and asserts that no spelling choice is saved. It compiles but hadn't run when this was written.

## 28 November 2026 — Reconcile source before allocating an update

- Public main advanced normally while a local checkout kept a different history. Both signed apps could keep working while showing different commands. Fetch and compare actual Git ancestry and peer work before editing. A public build numbered below an already installed local build is ineligible for Sparkle even when it contains new source.
- Reconcile the runtime first, preserve Mac-local settings, and commit the highest verified local build floor to the common source before triggering a release. The signed build guard exercises stale remote history, uncommitted build inputs, and missing floor cases in an isolated Git fixture. An app's displayed version, its runtime source and the release offered by the updater must each be checked.

## 28 November 2026 — Custom commands are phrases that run a script

- User-requested: Home's Custom Commands is the one normal place to add, edit and remove a custom command; Settings' duplicate Custom Phrases section is gone. `CustomPhrases.json` stays the only store with its five-key schema. Its open/reload controls live in Home's section menu, and an unreadable file keeps commands off, shows why and is never rewritten.
- The editor lists phrases first, then name, script, arguments and folder. `CustomCommandDraft` keeps every untouched field's exact saved text, because the name, executable, arguments and folder form the sound identity and explicit cue key. An open-and-save must round-trip byte-for-byte; only blank rows in a changed list are dropped.
- The launcher is direct `Process` exec: no shell, `~`, quoting or PATH lookup, and each argument row is one literal value. macOS exec also needs execute permission and a `#!` line or Mach-O header, so a `+x` text file without `#!` passed the old save check yet can't start directly. `CustomScriptCheck` mirrors those rules for the editor and `saveCustomCommand`. A `#!` line splits at its first space. `#!/usr/bin/env tool` searches H Chat's inherited PATH, normally launchd's `/usr/bin:/bin:/usr/sbin:/sbin` for a Finder or login launch, not Terminal's profile. The script environment is unchanged; the editor shows the PATH and warns instead.
- Verification boundary: the standalone suite launches only task-owned fixtures (literal arguments, a Bash script in a spaced folder, a PATH-dependent `env` tool). The integration suite uses the disposable profile, hidden renders and accessibility presses. Neither runs a saved script, recognition or Voice. Both compile, but neither had run when this was written.

## 27 November 2026 — Custom script phrases

- macOS attributes Bluetooth access by a custom script to H Chat’s signed app identity. A successful terminal run does not show that H Chat has Bluetooth access. If the first-use prompt is unavailable, add the installed app under Privacy & Security → Bluetooth with native authorization, use H Chat’s call-preserving quit and relaunch, and verify with a read-only controller action before any separately authorized write. A command cue marks script launch. A device acknowledgement and physical motion are separate evidence.
- Custom script phrases match a completed utterance as a whole, using the same case, spacing and punctuation normalization as saved phrases. Keep script execution out of partial recognition, notification replies and recorded checks. Apple finals for the same or overlapping audio can be revised, so only a new audio span is eligible. Configuration is Mac-local. Launch the executable directly with separate arguments and leave retries to a fresh spoken request.
- Nemotron decoded a configured phrase in steady room noise without reporting an utterance end. For custom scripts, use the existing pause duration on real decoded word spans as well as the microphone's quiet boundary. Use the complete group of words, reject quoted and negated requests, and consume each span once. The recorded custom-command check reports matches without launching their scripts.
- Nemotron's word times describe token emission. An offline reproduction put 640 ms between two words of one configured phrase, while the punctuation and the following word shared a frame. Use a separate grouping pause and sentence boundaries for custom commands. Keep the longer end-of-group confirmation and reject references across short gaps. The inert dispatch check uses the normal decoder, grouping, matcher and process launcher with a fixed harmless executable.
- Custom-command highlighting uses the accepted word range from the recognizer with the shared exact-phrase color. Keep mentions of the same alias neutral. Verify that a mark refers to the visible transcript's word prefix so a revised or held transcript cannot inherit a mark for a different occurrence.
- A recording with an 800 ms pause between words produced a 2.48-second token gap. When Nemotron finalizes one whole configured command after quiet, accept the complete final even if token grouping split it. Keep separate sentences, mentions, and matches already emitted from the same context from dispatching again.
- When all recognized words already form one exact custom command, preserve that range in noisy rooms too. Use word gaps to separate nearby speech, not to split an exact command internally. Keep the existing end confirmation, sentence boundaries, and same-audio deduplication.
- Ethan says a command sometimes twice to help recognition. A standalone run made entirely of exact aliases of the same saved command is one attempt. Reserve the full range and highlight its last recognized spelling. A later independent utterance can run again.

## 25 November 2026 — Bind a pending speed handoff before its title is ready

- Bind the first fresh, verified Voice identity before waiting for its exact composer title. A different active identity or a proven inactive result after that binding must retire the request; a transient unknown read may keep the same binding. Otherwise a replacement call in the same desktop process can inherit a prior call's unfinished speed request. The inert regression reproduces the old inheritance and verifies replacement/End retirement plus same-call recovery.
- Retain the typed readiness gate once per transition and at expiry, using only enum/boolean fields. Do not infer the local failure from `voice.peer.checked`: that event logs the other Mac's response. A saved session End proves the call ended, but an `outcome: ended` payload does not establish who ended it or why. A brief naturally ended call without relay success is not positive speed acceptance or proof of a launch regression; never widen a timer or relax identity guards from that alone.

## 27 November 2026 — Short Voice speaker-silence command

Ethan’s “shush with all the spellings” belongs to the existing Voice speaker-silence action, not microphone mute or global Mac audio. Keep its short forms direct-addressed and bounded by the existing editable spelling limits. It does not add an utterance-end wait. Moving the Voice display groups does not change declaration/detection order, command identities, sounds or other rows’ relative order. Injected text/occurrence tests do not establish live ASR or audible speaker silence.


## 27 November 2026 — Command microphone priority order

- Keep the optional order with `MicrophoneInputs`, alongside the existing single UID. Default it off without migration writes, retain disconnected UID/name rows, use the first connected exact UID, and fall back to H Chat's existing system-default rule. Turning it off restores the saved single choice. Agent Flow's list is the reference; its built-in-first and model-UID substitution policies are not H Chat's fallback policy.
- CoreAudio can reuse a numeric device ID for a different permanent UID. Compare both when deciding to restart capture, preserving idempotence for name-only changes. The actual-class inert regression changed UID with ID 2 reused: the old callback count was zero; the corrected count is one. No physical unplug or microphone capture was used.
- An explicit agent microphone selection must take over from priority mode through the same owner. Include the saved priority configuration in the existing settings revision so newer UI edits reject stale agent writes. Actual API tests cover that rejection and a valid single-input selection; the native control operation names and schemas remain unchanged.
- Keep the editor and device-change preview on injected inventories and temporary preferences for display-only checks. Native renders and fake disconnect/reconnect checks establish UI and selection behavior, separately from physical microphone handoff.

## 25 November 2026 — App focus and visible window order are different

- `orderFrontRegardless()` can put Home above an already-active target app without changing keyboard focus. A successful AppKit activation and a matching frontmost PID therefore do not prove the requested app is visibly above Home. After an explicit app switch, order only Home below the verified target's normal window and confirm the resulting WindowServer order. Keep placement, keyboard focus and notification panels unchanged. The opt-in isolated native window test reproduces and corrects this across processes, including a repeated request; WindowServer completion may arrive after the ordering call returns.
- Ethan wants automatic app-name discovery for all installed apps, with editable spelling overrides. Use the existing app catalog, resolver and bundle-keyed spelling store for exact completion during ongoing narration. Demand-load that catalog at a real app prefix, share concurrent lookups with the editor/executor, and recheck unchanged input when it completes. A lookup still in progress must not consume the candidate as an unknown name. Keep ambiguity, mention/negation, bare-Open and command-reservation checks; no second recognizer or new quiet interval.

## 25 November 2026 — Preserve the installed backup's overnight wrapper

The transcript-backup installer can encounter its own saved command behind an existing overnight gate. Parse and preserve that exact prefix, alongside the private Drive configuration and destination, when refreshing the inner backup script. Check both the outer job label and wrapper arguments before accepting ownership; a different job remains refused. This follows the existing saved-route preservation path and leaves the 05:45 calendar intact. The focused transcript-backup suite covers ordinary reinstall, guarded reinstall and wrong-job refusal; no live backup or app restart is needed for this installer-only change.

## 24 November 2026 — Show Home when a phrase is heard

Ethan wants the existing H Chat window brought forward on phrase detection, with a saved default-on Settings toggle. Use the shared spoken-command reservation, including discarded busy commands, plus the already-consumed busy wake branch. Do not raise on every recognition frame, a repeat's execution, manual controls or notification-reply body text. Keep the normal command target: native `orderFrontRegardless()` raises Home without taking keyboard focus, unlike app activation, which can redirect Zoom into H Chat. `unhideWithoutActivation()` restores a hidden app; keep the existing window and its placement. Native offscreen checks verified visibility, retained-window reopening, unchanged frame and unchanged frontmost process. Physical microphone acceptance is separate.

Voice's command-ownership helper requires the integer `HChatCommandReceiptVersion` before invoking the existing `--voice-command-receipt` CLI. A running receipt handler without that bundle marker is undiscoverable to the client. Preserve the marker through version allocation and packaging; checking malformed CLI arguments is safe, whereas live fallback claims need their real current call/frame. Restoring discovery does not prove any historical command was dispatched.

## 24 November 2026 — Explicit Voice audio commands send one toggle

- Ethan replaced the read-first policy with one native key per accepted microphone or speaker command, including repeated mute phrases. `NativeVoice.setAudio` resolves the verified Codex process and uses the existing sender without snapshots, activation, readback waits or retry toggles. Start/End and the call observer are separate.
- A posted key is recorded as submitted with an unverified effect. It must not set cached microphone state or claim a live call. Preserve Ethan's separately requested phrase-to-Spotify behavior through `microphonePhraseSent`, using the existing active-call epoch and volume ownership without requesting a new Voice read. Its input is the requested phrase direction, not confirmed native mute state; the confirmed wake path remains separate.
- The injected tests make every control read, focus request and added wait fail, while checking all four actions, repeated phrases, unavailable Codex, locked desktop, cancellation and rejected posts. Diagnostic tests distinguish attempted, failed and sent keys from a confirmed audio effect. No live Voice key is sent by these tests.


## Commands during continuous playback

- User-requested,17November2026: do not wait for silence or the end of a recognition batch after a complete fixed command. YouTube supplies more words continuously, so such a wait can prevent commands while watching. If Ethan proposes a post-keyword delay again, explain that it was removed for this reason before agreeing on a new policy.
- A zero `commandPauseSeconds` alone did not cover fixed music/zoom commands: `isDirectCommand` also required their trailing sentence to be empty or polite words only. A synthetic first ASR batch containing a complete command followed by narration reproduced rejection. Accept the completed command without that empty-tail condition; retain leading-context, explicit plan/qualification, mention/negation, timing and occurrence protections. Model/reset and startup-file boundaries are separate; no real media or Voice call is used by these tests.

## 2026-11-14 — Keep model download recovery pinned

A release reached a model checksum mismatch after successful tests and compilation. That rejection proves the downloaded bytes differed, not whether the cause was truncation, transport corruption or the upstream response. Keep the existing manifest hashes authoritative: verify response length when supplied, retry transfer/validation failures at most three times, and replace a model file only after its exact checksum passes. Do not retry authentication/rate-limit responses, bypass a server-requested wait, add settling sleeps, or treat a failed download as grounds to change the model pin. Injected corrupt, incomplete and interrupted responses verify recovery and bounded failure without microphone or live-call tests.

A subsequent read-only capture proved a failed large response was a shorter, byte-identical prefix of the trusted model. A separate HTTP range beyond that prefix returned the correct bytes. Use bounded 64 MiB range requests for large files, checking exact offsets, response lengths and a consistent total before the unchanged whole-file checksum. Reject ignored, reordered or inconsistent continuation ranges; never join unchecked pieces or infer that a successful HTTP response delivered the complete model.

Preserve only complete ranges checked in the current invocation when a later transfer is interrupted. Truncate the unfinished range and retry from its boundary within the same three-attempt budget. Do not resume an old process's leftover partial file, discard all completed ranges after a short read, or publish before the whole-file hash passes.


## 2026-11-14 — Local updates precede public qualification

Ethan reaffirmed that local useful installation comes before full testing and public release. The project skill and RELEASE.md now distinguish local installation from public qualification. Preserve compatible signing, entitlements, updater trust and normal detach/flush behavior; a public notarisation or upload delay is not automatically a local-install blocker. Existing local preview support is independent of the release workflow. No app was built, installed or restarted by this documentation audit.

- The 13 November speaker-silence failures occurred before the sound update. Completed background AX scans found the microphone and End controls but no speaker state, and no output shortcut was posted. User-operated tests after bringing Codex forward confirmed both directions, then confirmed commands from Chrome too. This supports a conditional focus recovery when the speaker control is missing. Neither a permanently foreground-only shortcut nor a persistent H Chat cache was established. The speaker readback uses the native control on each request.
- Ethan explicitly requested one best-effort speaker shortcut when output state stays unreadable after recovery. Fresh native microphone or End controls must still establish an active call on the same Codex process. Process-wide audio input alone is insufficient. Keep matching-state requests idempotent, send at most once per accepted command, and reserve the success sound for a confirmed requested state.

- Command sounds belong to the phrase slot, so changing a phrase or speaking a different app name keeps its sound. The two speaker-silence slots share one action and occurrence history. Preserve the matched slot when choosing the confirmed-state cue, and prefer an exact phrase if the other slot's dictionary also covers the same occurrence. Video cues acknowledge a confirmed bridge result (changed or already in the requested state). App and zoom cues acknowledge accepted dispatch. Their status still reports the observed outcome.

- 15 November 2026: pause/play feedback was requested and NSSound returned true at gain 0.35; that did not prove audibility. Use native app-audio playback with completion receipts and one configurable cue gain (default 0.7, the prior Wake level). Do not infer that alert volume or a combined speaker caused the missed cue from later route snapshots. The existing call observer can acknowledge native/tool End as well as spoken/button End; unknown or initial inactive reads stay silent, and call epochs prevent a late End callback from acknowledging the next call.

- Codex can expose only its native window shell after launch while the UI is already loaded. Request `AXEnhancedUserInterface` before scanning Voice controls, then judge readiness from the fresh tree. A measured false-to-true request restored the web area and the installed helper's microphone/readiness detection without restarting either app or sending a key. The setter returned `-25208` even though readback became true; its return code alone cannot decide readiness. Preserve the existing bounded launch polling while web accessibility populates; never replace real controls with a timer-only success.

- App names settle on the audio timeline before Switch or Open can act. Punctuation in a partial transcript is not a speech boundary. Look up Open targets under normal Applications directories, skip staging and rollback paths, and use the system's registered copy only when it is already in the catalog. Keep results ambiguous when two candidates remain close. Recheck cancellation and desktop availability after the asynchronous lookup before opening. Finder's hidden flag can hide the system Safari link from directory enumeration. Keep that exact link with its Cryptex target check. Resolve the conventional Chrome alias to Google's bundle before considering an Automator wrapper with the same display name.

- Pause video and Play video reach the browser only through Agent Flow Bridge (`VideoBridge.swift`, notifications `com.ethansk.hellochat.video.request` / `.reply`). They share the mention, negation and occurrence rules, are consumed whether or not the bridge is available, and never call `beginVoice` or set `busy`. Availability comes only from a compatible reply; replies are matched by request id, and an older reply never overwrites newer availability. Commands are never retried. The reply observer uses `.deliverImmediately` because AppKit suspends distributed delivery while the app is inactive.

- The public display name is **Hello Chat**. The build derives the localized macOS names, and the release and Sparkle feed titles, from `CFBundleName`. Finder requires the base `CFBundleDisplayName` to match the on-disk `HelloChat.app` basename before it applies the localization. Keep that path, executable, signing identifier and data paths because the startup job, updater and speech handoff already use them.

- A slow discontinuity reset can overflow the newest-audio queue again while resetting. Coalesce that episode: discard frames captured before reset completion and rebase sequence tracking on the first fresh frame. Later independent gaps must still reset normally. The 9 November logs showed repeated resets within seconds; the regression covers stale queued frames, fresh continuation and a later separate drop. This does not change queue capacity, phrase timing, model choice or the microphone route.
- Home and Settings share `MicrophoneSettings` and the same observed `MicrophoneInputs`. Do not introduce a second saved selection or change the macOS system default when adding another selection surface.
- Public build allocation must exceed the source's installed preview floor as well as the workflow counter and previous public manifest. Otherwise a locally installed preview can remain ahead of subsequent public updates.

- Spotify's call cap is a shared policy used by new receipts and the UI. Receipt version 2 saves its applied cap so changing the preference does not reinterpret an in-flight restore lease; version 1 remains the historical 30% format. A 50% cap uses checked exact readback with the same bounded compensation as restoration, preserving expected-value checks and the one-point intermediate crash-recovery case.

- A real saved-call End followed by a fresh Start exposed that an active/inactive boolean loses the boundary when the gap is missed or native controls remain stale. Compare the actual active session identifiers on database events, close the previous lease when identities are replaced, and let a known final saved End override stale positive controls until they clear or another saved session starts. Save the opaque call identifier with the receipt so helper downtime cannot carry a previous call's manual override into the next call. Temporary calls still require native control-event acceptance; don't infer it from these saved-call fixtures.

- Native Spotify can report integer 29 after a request to set 30. The original 30% policy recorded that lower readback as the owned cap; retain that ownership for legacy receipts. Exact readback can require one-point compensation, with a fresh ownership check before the second write. An unconfirmed receipt also owns the one-point-lower cap for crash recovery. Keep a manual volume override across helper Quit/restart while the same call remains active; clear it on a real inactive-call observation. Injected tests cover rounding, interrupted writes, racing manual changes and restart preservation; physical cap/restoration acceptance is separate.

- Spotify call-volume control uses fresh positive native Voice controls, not H Chat's own connected flag, thread creation, microphone input alone or process lifetime. The desktop's private `thread_timeline_ledger` can supplement saved-call reconnect handling, but temporary calls can be memory-only. Read only `session-started`/`session-ended` metadata after the current desktop process launch, retain known-active evidence if the private schema/read becomes unavailable, and never mutate that database. AX window/control events and database/WAL file events trigger coalesced reads; unrelated SQLite writes must not trigger full-tree scans. Fixture checks establish state transitions, not live manual-end or temporary-call acceptance.
- Save Spotify's original own-app volume before sending the cap. Keep the receipt through failed writes/restores and helper replacement; restore only if Spotify still has the applied value so a manual adjustment wins. Address the existing Spotify process with non-interactive Apple Events, never launch it or touch playback/system output. A normal helper Quit restores immediately and preserves native Voice; updater preparation transfers the receipt instead. A crashed/non-running helper cannot observe a future End, so recovery happens on its next launch.


## 2026-11-14 — Local updates precede public qualification

Ethan reaffirmed that local useful installation comes before full testing and public release. `scripts/build.sh` already builds and signs a standalone local bundle without requiring the public release workflow. Preserve the installed Developer ID identity, microphone entitlement, updater trust and normal detach/flush behavior; public notarisation and download checks do not automatically gate a local trial. The project skill now distinguishes those stages. No app was built, installed or restarted by this documentation audit.

- Core ML can time out during recognition or during the subsequent model reload. Keep the NSError domain through the listener, retry both paths with one bounded recovery budget, and replenish it only after processed audio. Preserve native Voice and the listening preference during local recovery. After exhaustion, power/display changes or system wake can retry; automatic undock/redock still owns its two-minute delay. Await the old worker's cleanup before loading another; task cancellation cannot forcibly interrupt a Core ML call already in progress.
- Phrase timing belongs to the audio timeline, not the arrival time of an entire transcript. Nemotron exposes live token timings; Parakeet exposes raw token pieces and millisecond timestamps; Apple time-indexed progressive results expose audio ranges. Normalize these into matching word spans. If alignment is unavailable, retain first-observed times across prefix/suffix revisions. Apply proximity to both wake and end matching, including standalone stops during Agent Flow dictation, without delaying valid detections. Text-only dictionary highlighting remains a textual match, not proof that timing allowed a command.

- Superseded by Ethan on 5 November 2026: Agent Flow recording no longer suppresses H Chat phrases or clears pending recognition/startup speech. The former guard allowed only standalone end phrases during dictation; use the ordinary shared wake/end/mention rules now, without a second recognizer.
- Use the configured Codex `realtimeVoice.endCall` for explicit ends. The old unassigned-End toggle fallback was removed; never use Start/Toggle to end a call. Agent Flow's shared F20 command only coordinates microphone mute, not call ending. Sending a complete process-targeted key event is different from physically pressing the component modifiers in sequence.

- Compact dictionary matching can erase meaningful word boundaries: ordinary "high at" becomes `highat`. Exclude the compact ordinary phrase in the shared matcher, as with `highhat` and `hellchat`, so detection and highlighting agree. A reproduced saved-text match identifies a plausible cause, not the exact unsaved intermediate recognition at an earlier event.
- On 7 November Ethan reported saying Bye Chat while recognition saved High Chat and dispatched Start. The default Hello dictionary must reject Hi/High and their joined or spelled-letter forms; preserve explicit custom Hi/High phrases, other existing Hello spellings, and Bye's end-only aliases. Reporting that speech "registered as" a phrase is a mention, like "matched" or "detected", rather than a new direct address. Text cannot recover whether an isolated High Chat was actually spoken as Bye, so never silently map it to End.

- A moving input meter does not prove recognition. Keep recorded-fixture checks separate from physical microphone/Voice acceptance.
- Core ML cpuAndNeuralEngine allows CPU work. Compute-plan estimates do not measure real hardware utilization. Bundle pinned assets and disable model downloads while listening.
- Codex Voice must be established through exact live controls. A microphone process alone can be dictation or a residual stream; an incomplete negative accessibility scan proves nothing.
- Never cache an End control or use a start-capable toggle for cleanup. A stale toggle can reopen a call.
- Keep microphone capture input-only and pinned to the selected device; avoid changing system audio routing.
- Return promptly from AppKit termination callbacks, then clean up asynchronously; blocking the main actor can starve recognition and cleanup.
- Recognition buffers, diagnostics, and transcript contexts are bounded. Tests cannot prove indefinite leak freedom or absence of false wakes.
- Publication rename: HelloChat replaces Hey Chat. Preserve the signing identifier and process lock so privacy grants and single-instance ownership survive the rename. Migrate data without overwriting collisions. Resolve Codex by bundle identity and actual executable, not one developer's installation path.
- Recorded checks should regenerate when the fixture generator changes. A continuous synthesized Hello Chat / Bye Chat recording exercises both commands; a short isolated synthesized Bye Chat was missed. Fixture success must not be presented as proof of quiet-room, isolated-phrase, accent, or real-microphone accuracy.
- The legacy daily-backup format identifier and remote destination remain stable during branding migrations so existing receipts and remote history are preserved.
- Use a fixed local calendar time for the daily transcript backup; an elapsed 24-hour interval drifts with job loading and RunAtLoad also starts uploads during login. Ethan requested overnight backups on 2026-10-31, so the installer uses 05:45 and no login trigger. Preserve the existing dedicated Drive route when installing; calendar jobs missed during sleep run after wake, rather than waking the Mac themselves.
- Generate icons and sharing images in explicit pixel-backed bitmap contexts. NSImage.lockFocus inherits display scale and can silently double the advertised image dimensions.
- The menu-bar H is generated from the `h-mark` path in `Resources/AppIcon.svg`; keep that path as the editable artwork. `make-icon.swift` derives filled/outlined 18-point masks at 1x and 2x. `MenuBarIcon` explicitly loads both native image representations, caches the production pair, and lets template rendering supply contrast; its state still follows the existing Listening enabled flag.
- Test background transcript persistence by waiting for the file with a bounded deadline, without calling flush. A fixed sleep barely longer than the throttle can fail when the utility queue is delayed by other work.
- A failed application-identity snapshot during Voice startup does not prove Codex quit. Correlate process start time and Codex's own window/call logs; a live call can coexist with HelloChat reporting "Codex closed while opening Voice."
- Startup-error cleanup can request End while a native call is successfully opening, and an End request can time out while the call remains responsive. Preserve the failed snapshot and cleanup sequence before reproducing; do not infer call termination from a dispatched request.
- Retry missing application identity within the existing startup deadline without resending Start. Ordinary confirmation errors relinquish pending ownership without sending End; explicit cancellation still uses owned late-call cleanup. Injected-transport checks cover missing initial identity, missing identity after Start, bounded timeout and later adoption, changed process identity, and cancellation during an in-flight Start.
- Large Codex accessibility trees can exhaust the 12,000-node Voice-control scan before it proves Voice is absent. Three capped scans can produce "Couldn't confirm Codex Voice" before any Start shortcut is sent. Treat this as an incomplete control read, not failed phrase recognition or proof that a floating window covered a control.
- Persist the explicit listening choice separately from live capture state. Normal mode restores both On and Off across app restarts without requiring an external display; failures and shutdown must not overwrite that choice. Keep the existing automaticListening key opt-in and preserve its saved docking behavior independently.
- Docking is an automatic trigger, not a prerequisite for manual listening. A saved manual On must bypass both the dock policy and the start guard; dock events must not stop it. An automatic start must not save a manual override, so unplugging still stops capture that was started only by docking.
- Heard transcript highlighting needs both saved phrases and the matcher's ending flag for closing aliases. Keep the end phrase in the view's equality state so editing it refreshes colours; resolve overlapping custom matches without duplicating or changing recognized text.

- Parakeet EOU is an explicit one-shot SDK signal. Arm its debounce only after the first recognized words: silent priming can otherwise latch completion before speech, causing repeated resets in the 160 ms backend. It is re-armed by resetting the recognition context when speech resumes. Feed the latest transcript before marking its revision complete; a later correction invalidates that completion. Nemotron has no EOU output in the pinned local backend, so quiet audio plus stable text is a fallback, not native EOU. Keep end commands immediate and cancel pending wakes. Exercise repeated utterances through the recorded production listener; text-only matcher checks cannot prove endpoint timing. Since 1 Nov the wake no longer waits for EOU or silence, so EOU only feeds diagnostics.
- Window placement is an app preference, separate from agent testing display rules. Persist the selected display UUID locally, preserve it while disconnected, and fall back to an available display without shipping personal monitor identifiers.

- Chromium AX web areas support native AXButtonSearchKey queries. Search those buttons rather than walking thousands of transcript nodes; an exact current microphone control can identify a Voice presentation whose End control is absent. Preserve fresh-tree validation and never retry the start/stop toggle blindly.
- Historical Agent Flow suppression used Core Audio input activity rather than media playback notifications or TTS grants. Ethan removed that suppression on 5 November 2026; the Core Audio monitor now serves only the explicit read-only diagnostic, never a live listening or update gate.
- Fit transcript height against the outer Form viewport only when a readable area remains. Keep its own scroll position independent of the form and stop following when the reader scrolls back; timestamp removal is UI-only, not removal of archive timing.
- New Voice speed belongs to Codex's native launch: the current global shortcut carries no per-call service tier and inherits Codex's saved speed. An unsupported Ultra Fast tier does not imply an automatic Fast fallback. Query the selected model's advertised tiers and apply an explicit tier to the actual new thread before claiming this works; blindly sending a slash-command toggle can instead turn an already enabled tier off. Preserve existing calls and unrelated chat settings.

- The wake sound acknowledges detection, not creation of a new Codex call. Dispatch it synchronously at the detection boundary, including when a previous Voice action is busy; a busy detection must never schedule another call. Manual Start also acknowledges before scheduling Voice work. Keep connection status separate from this cue, and preserve the completed-utterance/mention filters. Rewind reused sounds and log request/play timing, disabled settings and missing resources so silence can be diagnosed. This supersedes the former policy that made busy detections silent.
- An explicit wake retries transient native-control reads, then makes one start attempt if Codex is present and Accessibility is allowed even when controls remain unknown. This is the requested fail-open policy for starting only: an exact existing Voice control still reuses/unmutes that call; no blind toggle retries, End, or cleanup are authorized by uncertainty. Agent Flow recording and phrase-context suppression remain separate gates.

- Swift 6.3 can fail to diagnose a generic async operation whose body only calls fatalError when it is used from Task<Void, Error>. Give that test closure an explicit async throws -> Void result. The Mini test suite then compiles and still verifies that cancellation prevents the operation from running.

- Background sound can keep Nemotron/Apple above the fixed quiet threshold even when the transcript has stopped changing. A trailing direct address stable for 1.2 seconds may complete without silence; preserve mention filters, consumed occurrences, End cancellation and Parakeet native EOU. This intentionally changes the old wait-for-silence timing, and may accept a direct phrase before later words arrive. Log numerical quiet/stable duration and decision only, never recognized words in diagnostics.

- Superseded on 1 Nov 2026 at Ethan's request: a wake fires as soon as the phrase is heard, with no pause or stable-text wait. With constant room noise (`quiet_s` stayed 0 all day), a wake followed by more words never completed, so a second "Hello Chat" at 12:15:29 logged only `waiting_for_completion` and made no sound. Words heard before the phrase still filter mentions; words after it cannot cancel a wake. Separately, phrases are ignored while Agent Flow records, so a test "Hello Chat" said mid-dictation is silent by design.
- The default dictionary only accepts Chat spellings that start with "ch". The sh/cat/hat/that names and unrestricted one-edit names were too lenient: "UI shit" highlighted as Bye Chat, and "by what" matched through the one-edit name "what". Hey/Hay addresses are excluded because Ethan says "Hey Chat" when discussing the app. Keep explicit ordinary-phrase exclusions as a safety net.
- Refresh (2 Nov 2026, Ethan's request) re-reads Codex once on demand so a call opened or closed in Codex no longer leaves HelloChat showing the wrong state. A read that finds no Voice controls counts as off, even when incomplete, matching the fail-open start rule. Don't add background polling for this.
- On 2 Nov 2026 build 58's `realtimeVoice.endCall` shortcut (Ctrl+Option+Shift+V, process-targeted) never ended a call: Codex's log showed one call from 19:25 to 20:18 through five Bye Chat attempts, and the End-button fallback didn't end it either. HelloChat's "still on" reading was correct. Codex registers End as an app-scoped command next to the start toggle, which does work. The cause is still unproven, so test a real key press before changing the End path again.

- Hardened-runtime Developer ID builds require `com.apple.security.device.audio-input` in the signed entitlements; `NSMicrophoneUsageDescription` alone does not permit capture. Keep the original bundle identifier and team to preserve existing privacy identity. Public packaging must verify the actual signed entitlement and notarise/staple the final app before advertising a notarised download.

- New Macs need the global `realtimeVoice` Start shortcut and dedicated app `realtimeVoice.endCall`. Fill only absent, blank or null keys, preserve custom bindings, compare modifier aliases when checking collisions, and reject malformed settings without rewriting them. `composer.startVoiceMode` is the unrelated Toggle setting and must stay untouched. Re-read settings at delivery; writing a binding alone does not prove Codex handled it.
- Layout analysis found that Dvorak - QWERTY Command translates physical key 9 to K without Command and V with Command; plain V is key 47. This did not prove that Codex failed to accept its registered shortcut. Ethan asked to remove the unverified layout-delivery change and first use the dedicated configured Start/End bindings. Keep that delivery unchanged unless a later observed result and current authorization justify a change.
- Normal H Chat Quit must detach local control before cancelling pending Voice work. Cancellation recovery otherwise calls End and can hang up a running or late-opened Codex conversation. Keep explicit End/off cleanup separate, and preserve the wake acknowledgement plus fresh-active-call reuse guard.

- The installed Codex UI labels `realtimeVoice` as Voice chat hotkey and `composer.startVoiceMode` as Toggle voice chat. H Chat must configure/send only the former for Start, with the current approved Command-Control-Shift-V default, and leave Toggle alone. End remains `realtimeVoice.endCall`. The global Start needs macOS global event delivery; process-targeted dispatch remains for app-scoped End/microphone actions. A temporary T binding used to identify the UI setting is not the default.
- Codex's native keybinding update service applies registration side effects that external JSON writes skip. A restart made the saved End binding visible in the reported UI. Track H Chat's writes made while Codex is running and show the restart requirement; file parsing and successful event posting are not live acceptance evidence. Do not restart Codex or interrupt a call merely to clear that status.
- On a wake with Codex closed, prepare shortcuts before launching the bundle-identified installed app, then await finished launch plus an accessible web window. Recheck for a call after activation before one global Start. Tests inject launch/readiness and cancellation; they never launch real Voice.
- The user reported successful End while the helper still showed failure. The captured polls continued to report a microphone control and input activity until timeout. These reads do not establish that the call remained open: retain the working dedicated End action, distinguish an unconfirmed result from failure, and show unknown status when confirmation expires.

- Closing Codex's last window can leave its process running, so absence of a process is not the only launch condition. A wake must request the normal single-instance reopen when there is no usable app window. Keep the previous fail-open behavior for a running app with an incomplete control read; only a real launch or window-open transition needs readiness waiting.
- CGEvent timestamps are nanoseconds, but mach_absolute_time returns hardware ticks. The M1 probe reported a 125/3 timebase. Convert before assigning event timestamps; this fixes a verified unit error but does not by itself prove that a previous Voice failure was caused by it. The earlier successful and later failed End requests used the same dedicated End routine.

- The user changed Start's intended default to Command-Control-Shift-V, omitting Option. Local Agent Flow has a modifier-only Shift-Control-Option recording shortcut (917504), and manually trying the old all-modifier F8 chord triggered recording. This is a possible cross-app modifier conflict; the exact transition that caused it was not captured. Do not assume changing only the function key avoids modifier-only bindings, and do not modify Agent Flow to work around it.
- An isolated F18 event probe reproduced synthetic modifier state remaining after key-up repeated all modifier flags; restoring the original pre-send flags on key-up cleared that state. The probe did not establish successful Carbon hotkey activation, so it is not evidence of live Voice acceptance. Apply the bounded restoration to the new global Start path, retaining End's original PID transport while its acceptance remains under investigation.

- Codex saved the user's tilde choice as `Ctrl+Shift+` followed by a backtick, not as two ordinary keys. Preserve that exact setting; the backtick is physical grave (50), with Shift supplied by the saved modifier. Parse modifier aliases and case separately from the base key, support ordinary punctuation/navigation keys, and never direct users to a bare F17 when their chosen shortcut includes modifiers. This standard-key parser does not change the keyboard layout.

- Chromium's native global accelerator registration maps a base character through the current layout with no modifiers, then registers the full accelerator modifier set. The installed framework contains LayoutAwareGlobalHotkeys. Mirror that separation: do not use a Command-only layout probe or NSEvent control characters to guess the physical key. A fixed QWERTY semicolon was S on the tested Dvorak layout; the user's Ctrl-Shift-colon mapped to key 6. Keep function/navigation keys fixed and read the active character layout at each delivery without changing OS settings. Source: Chromium ui/base/accelerators/global_accelerator_listener/global_accelerator_listener_mac.mm, RegisterHotKey.
- An old Codex process can exit after its reopen request but before window readiness. Track that identity transition and permit one fresh application launch while retaining a single eventual Voice key request. Do not poll a vanished PID until timeout or blindly resend Voice.

- The user confirmed build 70 could start and end a real call with both a punctuation Start binding and the Command-Control-Shift-V binding. Keep active-layout base-key resolution separate from the full saved modifier flags. This live evidence belongs to those tested bindings; it is not proof of every keyboard layout.
- A visible Electron web area can appear before the native Voice shortcut is ready. The user reported early Start after automatic launch and authorized a short launch-only wait. The implementation requires interactive readiness, keeps a five-second minimum for opening/reopening, and bounds each launch attempt at ten seconds. A seven-second web-shell fallback was rejected because it sent before the delayed-ready fixture reached nine seconds. Do not add this wait to an already-ready app or resend Start.
- The optional transcript-backup job is installed separately on each Mac. A blanket Settings claim that Google Drive backup runs daily was false on an installation without that LaunchAgent. Inspect local configuration before describing it; do not enable uploads to repair the text.

- Every pending native Start has a request identity. Environmental capture pauses preserve the call and clear only that request’s pending ownership; positive call reuse also clears completed opening state. Otherwise the first explicit End can incorrectly bypass the fresh microphone-only End path. An old cancelled request must not clear a newer opening’s state.
- Sparkle invokes its postpone callback once. A downloaded update needs pending-only rechecks and coalescing of events received during an async snapshot; stop the checks on abort or installation. Preparation must be reversible if installer IPC fails before app termination. Reattach native control and re-evaluate current listening preferences and device state without changing saved values.
- Launch Services relaunch is outside a custom launchd job. Before taking the instance lock or starting any capture, an updated app can hand off to a matching, already-loaded owned job. Never bootstrap an absent job, change custom arguments, force a nonzero exit, or use kickstart -k. The isolated signed-update fixture verified installation, automatic relaunch under its test job and restart after a deliberate abnormal exit.
- Rebuilding a bundle in place must replace the SwiftPM resource bundle as a unit: its packaged files can be read-only, causing the second ordinary copy to fail. Clear only that owned build output, preserving installed apps and source assets.
- An update's preparation awaits H Chat's cancelled work, so recheck its own operation state afterward. Ethan clarified on 5 November 2026 that an independent Codex Voice call or Agent Flow recording does not block H Chat from closing/restarting: `detachForQuit` preserves the call, while archive/mailbox flushing preserves local text. On abort, preserve the existing dock deadline and restore listening under current preferences; changes to listening settings or docking invalidate the saved delay.

- On 11 November 2026 Ethan removed the Bose playback pause. The earlier music-quality problem came from the Bluetooth microphone opening; the current input-only capture stays bound to the selected microphone. Keep playback output out of listening policy and retain the launch-time dock snapshot independently.
- A wake sound during a pending Start is only another acknowledgement: the 4 Nov 18:51:45 wake arrived ten seconds into an unconfirmed request and emitted no new shortcut. A locked/inactive desktop must fail Start promptly, with session state logged, rather than hold that request until confirmation timeout. Lock, unlock and session switches clear old recognition context and cancel only that opening with call-preserving ownership; unlocking never automatically starts a call. Preserve the active-layout key mapping and dedicated End path.

- A successful Carbon `RegisterEventHotKey` probe does not establish that a shortcut is unregistered. A two-process inert check returned success for an exclusive probe while another process held a nonexclusive registration, but returned `eventHotKeyExistsErr` (-9878) when both were exclusive. An exclusive registration also temporarily suppresses ordinary owners; do not use it during a real shortcut test or infer Codex's registered physical key from success. The harmless character-key receiver must actually receive its callback before its sender is considered tested; F18 alone did not establish that.
- A diagnostic launched from Codex can inherit Codex as its responsible app for macOS privacy checks. For the installed H Chat bundle's own permission context, its read-only `--status` can run once under a temporary GUI LaunchAgent, matching the production launch method. It exits before the instance lock, listener, or Voice commands; remove only that temporary job after reading the result. Build 74 reported both Accessibility and post-event access allowed through this check, while its original listening process stayed running.
- Support the ChatGPT presentation as well as the Codex presentation of the same desktop app without silently switching the user's mode. H Chat already uses their shared dedicated `realtimeVoice` entry point; it has no Codex-mode-only Start branch. Preserve custom per-send bindings, Dvorak base-key lookup, all modifiers, active-call reuse, and dedicated End. Native registration is gated by Voice capability and local session reservation. The capability combines mode-sensitive access policy, rollout gates, and `in_app_voice`; a saved shortcut does not establish availability. Do not bypass these gates or substitute `composer.startVoiceMode`. On 4 November 2026, after successful user-operated Codex Voice, the user also reported that H Chat appeared to trigger in the ChatGPT presentation. Preserve that uncertainty: this is apparent user-observed success, not an isolated native-hotkey test or proof of a new runtime fix. The old pending test request is superseded; do not keep asking for it.
- `desktop.conversationDetailMode` describes turn-detail presentation, not solely the selected product route. Configured prose/commands values feed the editor chooser, but account policy can force the effective value or leave it unresolved. The renderer also has route/presentation and role fallbacks. A manual Start failure followed by a restart, a mode change, and a successful call does not isolate which change restored Voice. Keep those observations separate; do not credit an unchanged sender or keyboard-layout implementation with the recovery.
- Keep update implementation, controlled-fixture acceptance, and production delivery distinct. The isolated Sparkle fixture rejected an invalid signature, postponed a valid update during a simulated active call, installed and relaunched from build 1 to 2 when the block cleared, and retained startup-job ownership. That does not verify the production key, published notarized download, real feed, or an installed user's update. `AppUpdater.start` deliberately leaves automatic checks and Check for Updates disabled without a valid production `SUPublicEDKey`, even when automatic-update defaults are true. A successful source push or local installation is not completion of the release/update system.
- A signing runner's `SessionCreate=true` can isolate it from an unlocked login Keychain: the same notarisation-profile read succeeded interactively and failed with `keychainLocked` in the service. Sharing the logged-in security session made the release credential gate pass without another unlock or exported key. Keep the work-folder path free of spaces too; this runner split a generated script path at the volume-name space. A space-free symlink preserves the real scratch destination.
- Native realtime `appendText` belongs to the App Server that owns the call; starting a second server does not attach to the desktop's private stdio connection. Desktop IPC ordinary-message submission is a different route and requires a functioning exact-thread owner lookup plus Voice acceptance. Connection-only success is insufficient. Likewise, bringing Codex forward does not prove its composer belongs to the newly opened Voice chat. Establish delivery before adding startup speech buffering, retain cancellation and bounded capture, and never substitute blind paste or an installed-app patch.

- Retired UI handoff: commit `411a484` used the `voice_chat` row created about a second after connection, a `codex://threads/<id>?prompt=` link and a focused-composer Return guard. Its URL encoding and AX observations remain in that commit. Ethan replaced this approach on 5 Nov with a local file read by the Voice startup skill; do not restore navigation, composer scanning or Return delivery as a fallback. Nemotron recognition still restarts at pauses, so preserve completed speech pieces and replace partial revisions rather than concatenating them.
- A consumed startup file needs a request-ID receipt: deleting it alone lets a queued recognition write recreate the speech. Keep `pending.json` private and atomically replaced under a cross-process lock; old writers and old cancellation must not touch the next request. Publish only for a new native Start, preserve a prefix when an ordinary confirmation error leaves the call alive, and clear it on explicit End. The app-bundled `VoiceStartup.md` owns the reader contract; the global Voice skill links to it instead of maintaining another parser. Tests of this contract and injected controls do not prove a real Voice agent read/acknowledged it.
- H Chat must install its own discoverable startup skill, not rely solely on a user's personal Voice skill. The bundle's `VoiceStartup.md` is both the canonical contract and the exact installed `SKILL.md`; normal app startup installs it after instance ownership and before listening. A private ownership receipt identifies the app's unchanged copy. Existing unowned directories, symlinks and user edits are conflicts to preserve, not permission to replace personal guidance. Headless speech consumption exits before skill installation and normal app startup.
- On 5 November 2026 Ethan removed H Chat's independent silence-ending timer. There is no inactivity scheduler or timeout selector; normal startup removes only its obsolete `timeout` preference. Preserve the explicit End phrase/button and Codex's own ending controls. Recognition pause, end-of-utterance and startup confirmation timeouts are separate behavior and must not be removed with this preference.
- Native Voice can create a `voice_chat` and converse without a Codex agent turn. A discoverable startup skill therefore does not guarantee file consumption at audio connection. On 5 November 2026 a real opening-message test remained ready and unread while that chat had zero turns; its later first tool-capable turn returned `speech` with 111 characters, cleared the file and acknowledged the test marker. This proves the backend handoff, not automatic availability to Voice's first reply. A consumed receipt alone is insufficient evidence: an earlier call legitimately returned `empty`. Inspect the actual consumer result and distinguish that from the conversational Voice model's context. Keep the native call's owning App Server separate from a newly launched server; SessionStart hook context targets Codex model requests and is not proof of frontend Voice injection.
- Native window confirmation must not seal startup speech: recognition can still be extending its first hypothesis. Keep the buffer through the utterance/context boundary, and return `capturing` without consuming even when it contains words. A recorded Nemotron test simulated connection at `can` and retained the complete following request with no audio gaps. Nemotron's existing two-second onset pause can report completion before the next utterance begins; this does not change Start timing or its reset threshold. Raw resumed speech invalidates an earlier end signal before text catches up. Startup capture outlives the Voice-open task, so the updater must check it as its own operation even after `busy` clears; external Voice calls remain independent. Keep capture verification separate from first-reply delivery into the desktop-owned Voice session.

- A final startup-mailbox write must survive a concurrent reader. Nonblocking writer locks could drop the only ready/cancel update and leave a request capturing indefinitely. Keep Start and consumer reads nonblocking, but let the serialized background writer finish after the reader releases its actual file transaction. A real-lock contention test failed before this change and passed afterward; no timed retry or main-actor wait was added.
- 7 November 2026 (Nemotron 560, build 1018.1): source inspection and isolated measurements proved incremental writes, but the reader returned a bare `capturing`. No utterance-ended signal was logged; capture ended at the 120 s context rollover, 96 s after wake. The exact room sound level and historical per-revision write times were not retained. It then delivered the assistant's spoken replies as part of Ethan's opening.
  - **Reads:** a `capturing` read now returns a labelled, non-consuming snapshot with request id and revision. The first matching coordinator to read owns the request; others get `claimed`.
  - **Capture boundaries:** once Voice has opened and opening words exist, a startup-only boundary ends capture after 2 s without new recognised opening words, or at 30 s of processed audio even when empty. Pause, limit and interrupted ends are marked potentially incomplete; only a recognizer utterance-end signal is stronger. Context resets continue capture, and a reader finalises a capture older than 2 minutes once as `interrupted`.
  - **Review regression:** text stability must not seal an empty opening before delayed recognition arrives. Keep the hard cap, and never label a stable partial sentence as a complete utterance. Metadata-only finalization retains the text revision so consumers can merge without replay.
  - **Rejected alternative:** don't retune the global 0.02 quiet threshold for this. Quiet is `level < threshold`, so lowering it makes quiet harder to reach; raising it risks treating quiet speech as silence.
  - **Limits of the evidence:** these are injected/fixture checks, not live acceptance. Assistant replies starting within 2 s of the last recognised opening word can still enter capture until a pause or the limit.
- 7 November 2026 (build 1018.2): a real startup returned only a repeated wake greeting, sealed at the two-second pause boundary. The same archived recognizer context later contained the missing question; its coarse phrase times do not prove the exact first-recognition instant. Treat leading repetitions of the configured wake as command retries, not opening content eligible for pause/utterance finalization. Preserve their text and the existing 30-second bound. Metadata-only capture, write and consumer events now identify request/revision, alignment, opening-content eligibility and elapsed time; one later recognition event per finished capture helps distinguish late ASR from a late reader. Shared diagnostic append/rotation must hold a cross-process lock because the headless consumer and app both write it. This does not connect the native frontend's earlier replies to backend skills.

## 2026-11-05 — Reuse checksum-verified release signing tools

Release workflows invoke the signing host's versioned Sparkle copy at `~/.local/share/sparkle-tools/2.10.1/bin`, after comparing it with the freshly downloaded, checksum-verified SDK. Provision this directory during signing-host setup; a missing or mismatched copy blocks signing instead of invoking an unverified or disposable helper. Keep per-app Keychain accounts and public-key checks. Reusing identical tool bytes does not promise approval survives a tool upgrade or a changed key.

## 2026-11-06 — Voice model selection

- Model selection (6 Nov 2026): the installed desktop's `global_hotkey_new_thread` request carries no model override and its renderer uses the current new-chat model selection. Adding `activeCollaborationMode` to that request does not override it; only `composer_button_new_thread` consumes that explicit selection. An isolated probe executing the installed controller, selection expression and thread-creation helper with injected transports verified Sol/Terra propagation and the ignored global override. This is source/injected-test evidence, not a live-call acceptance test. H Chat's existing `Speech model` selects local recognition, not the Codex assistant or realtime audio model. Do not present an independent H Chat model picker as working through the existing shortcut, or change shared Codex defaults as though they were H Chat-only settings. Recheck the actual installed desktop before designing a new launch connection.

## Microphone phrase toggles

- Mute Chat, Silent Chat and Silence Chat share one recognition occurrence count and the existing direct-address/timing filter. A revised alias must not toggle twice. Use a fresh, expected-state check and the configured native microphone keyboard shortcut; the legacy `setMicrophone(.muted)` ends Voice and is not a microphone-mute operation. Keep End precedence, earlier-wake consumption, and busy-command consumption so a finished operation cannot replay an old toggle. Injected transport tests cannot prove real Voice acceptance.

## 2026-11-08 — Safe command discussion

- The old UI-name End alias matched ordinary references to an existing user-interface chat. Remove it from the shared expanded dictionary so both detection and highlighting agree; exclude B/Be/Bee discussion spellings after expansion so generated one-letter edits cannot reintroduce them. B Chat names the End command in conversation and is not an added trigger.
- GateModel previously consumed any End match without the direct-address filtering already used for wake and microphone commands. Route End through StandaloneWake with ending-mode matching and negation rejection, retaining timing checks, occurrence consumption, reset/audio boundaries, End precedence and immediate direct-command handling. Regression tests cover inert names, mentions, negations, later direct commands and unchanged native Quit/cancellation controls; this does not establish live microphone acceptance.

- On 8 November 2026 the live microphone phrase recognized an active/listening call, but AXPress did not toggle it; no key-prepared event was emitted. Both explicit microphone toggles and wake-unmute now send `realtimeVoice.toggleMicrophoneMute` through the established key sender. Microphone/input and Voice audio/output shortcuts are distinct; preserve existing F20/custom keys, check collisions before filling missing bindings, and treat external JSON writes as pending until native application is verified.
- A later real microphone test after the Codex restart exposed a second pre-send failure: input was running but the AX scan returned only the native shell, with no microphone labels. An explicit microphone toggle may send the dedicated `controlActive` command with fresh process/access/session and call/input evidence; it must not depend on knowing the prior mute state. The native handler has no Start fallback. Preserve known-state race checks, send once, and report missing post-send state as unconfirmed instead of playing a success cue. H Chat's cached shortcut notice must refresh on its own activation and after microphone actions so an old process receipt cannot keep telling Ethan to restart.
- Transcript highlighting must include the microphone command list from the same source as detection. Preserve the existing palette: exact text green, dictionary variants orange, fuzzy custom matches purple before the 8 November default-only change; edited/custom phrases are now exact-only. Textual highlighting and the neutral recognition cue do not prove execution; descending mute and ascending unmute cues require a confirmed resulting state.
- 7 November 2026: a local update during a live call can use the installed Sparkle updater instead of normal Quit. `prepareForUpdate` preserves the Spotify lease; ordinary Quit restores its volume. Sparkle supports a temporary `SUFeedURL` user-default override: offer only the exact same-key signed candidate over loopback, restore the previous override after the offer is selected, and stop the server after verification. Keep the public release URL guard unchanged. A real1018.2→1018.3 update retained the call identifier, Spotify50 across347 sampled reads, and Agent Flow's PID. This verifies the update path, not a new Voice startup handoff.

## 2026-11-08 — Command pauses and editable microphone phrases

- Ethan superseded the 1 November immediate-trigger preference: every command now requires a 600 ms post-keyword pause. The shared detector uses following-word timestamps and the recogniser’s audio clock, not ASR delivery time, room volume or a stable transcript. Keep pending candidates unconsumed until a pause or a disqualifying revision; poll End on audio frames too. Mention/negation rules remain necessary because a pause cannot establish intent. Neural audio progress excludes samples still buffered inside the SDK; Parakeet uses overlap-shift progress, and Nemotron uses decoded chunk progress.
- Prefer the complete exact spelled-out phrase over its shorter dictionary prefix, so H E L L O C H A T is not treated as H E L L O C H followed by speech.
- The three saved microphone phrases share one toggle action and one occurrence count. Home and Settings edit the same values, and highlighting receives that same list. The default microphone dictionary is deliberately limited to Chat/Chad/Chatt; it never treats unmute as mute. The home transcript comes first, controls follow, and the redundant status/instruction rows are removed.

## 2026-11-08 — Directional microphone and speaker commands

- Ethan corrected the earlier toggle interpretation: Mute/Unmute control microphone input; Silent/Silence and Unsilence control Voice speaker output. Every action is directional and repeated requests must be no-ops. Unknown state must not send a toggle. This supersedes earlier microphone-toggle notes, including the interpretation that all three original phrases control the microphone.
- The installed native output control labels are `Mute speakers` and `Unmute speakers`; they map to outputMuted false/true. Read output specifically without slowing ordinary microphone/Start scans. Keep both channels separate through the command, observed state, highlighting, settings and feedback sounds. Preserve existing microphone and output keyboard bindings.

## 2026-11-24 — Speaker restore phrases

- `Unmute speaker` and `Unmute speakers` were dictionary-only in 1.5.4, so exact-only matching missed them. Seed exact speaker rows alongside the existing spellings and preserve prior phrase ownership. Bare `Unmute` and `Unsilence` use the recognizer's utterance boundary so a partial `Unmute Chat` cannot also restore speaker audio. No command timer or shortcut changed.

## 2026-11-08 — Audio confirmation and scrollback follow-up

- The local recognizer archive recorded `unsilenced chat`; default audio verbs now accept one spelling edit while preserving their first three letters and the narrow Chat/Chad/Chatt address dictionary. Keep mute and unmute in separate directions, and retain exact-only mode, mention/negation checks, the 600 ms pause and occurrence consumption.
- Build 1021 read native state only once after sending. At 14:56:23 UTC it sent microphone mute, read the old listening state and reported unconfirmed; the next command at 14:56:26 read muted. This proves delayed microphone state in that occurrence, not the cause of every output failure. Observe completion for a bounded two-second window without resending or inventing success. The process-targeted sender already addresses Codex; explicit audio commands no longer activate its window. Source and injected tests do not prove live background acceptance.
- No live Voice control evidence means a recognized audio phrase does nothing: no launch, key, activation or action sound. Another app's active microphone alone is not proof of a Voice chat. A known call with an unknown requested channel still cannot authorize a toggle.
- The Heard box's 600-character loss came from `PhraseHighlights.runs`, not the scroll container. Ethan later clarified that only the current recognition batch should remain scrollable; the earlier ongoing-session retention policy is superseded. Keep command detection and startup capture on their original recognition input, and preserve the established reset/quiet boundaries. Scroll position, selection and follow-newest behavior stay owned by `TranscriptPane` within that batch.

## 2026-11-08 — Temporary no-pause trial

- Ethan explicitly asked to turn off the 600 ms delay to try immediate recognition. The default command pause is now zero; retain the configurable detector timing path and its old 600 ms tests for a requested reversal, without restoring the delay unprompted. Wake, End and audio commands all use this default. Mention/negation filtering, directional/no-call safety, occurrence consumption, model utterance boundaries and post-key state observation remain separate and unchanged. Removing the deliberate pause does not remove real model or delivery latency.

## 2026-11-08 — Phrase information and review follow-up

- Home and Settings share the seven phrase fields. The searchable information popover derives known spellings from the same matcher sets and equivalence filter, including custom address aliases in the earlier version; the 8 November default-only change removes those generated custom aliases. Exact mode lists only the saved phrase. Default wake matching is open-ended, so its list explicitly says it contains known spellings rather than every possible match. Keep the info button beside the label as a sibling of the text field: interactive `LabeledContent` labels merged their accessibility identities in the isolated native check.
- Broken-up inverse commands such as `un mute chat` and `un-silence chat` must not also match the positive suffix. Matcher tests cover both spaces and hyphens. The no-pause trial remains in force.
- The earlier completed-segment history policy is superseded by Ethan’s current-batch correction below. Keep the native NSTextView/NSScrollView renderer and attributed-text cache for the current batch. Separate SwiftUI Text views prevented continuous selection, and one large SwiftUI Text still stalled for tens of seconds in a 197,000-character drawing stress check. The native view preserves selection across segments and keeps context highlights separate; 60 simulated live revisions had a maximum main-loop interval of 0.217 s. Keep sizing changes separate from user scrolling and restore the initial bottom position after SwiftUI has laid out the native view. Native isolated checks confirmed scrolling to the first text, holding position during append, selecting text and returning to the newest segment. A diagnostic may keep the current batch visible until fresh recognition replaces it; it must not accumulate earlier batches.
- Counting consumed command occurrences alone misses fresh commands when ASR removes an earlier match. Aligned audio spans now preserve occurrence identity through those revisions and cancellation; retain the count path when usable times are absent. This was reproduced with injected recognition revisions, but is not proof of the cause of any particular live missed phrase.
- Explicit audio actions and wake-unmute use the same bounded post-key observation without activating Codex. Incomplete admission scans retry at most twice; permission denial and unknown state remain errors, while a complete absent-call scan stays a silent no-op. A transient missing process lookup after a key is unknown, not proven exit. Read the requested microphone control even if End appears first in the accessibility order.
- A speech diagnostic refreshes call state before starting, never sends End, and keeps the current batch visible until fresh recognition replaces it when listening resumes. A stale cached connected flag must not permanently disable it. An explicit End during an in-flight audio action cancels and awaits that action before the normal explicit End path; the cancelled task cannot clear the newer busy state or show a cancellation error.

- Follow-up tests cover instantaneous fallback timestamps becoming timed corrections without replay. Explicit End coalesces during teardown; complete empty-shell/windowless no-input reads remain silent audio no-ops. A cancelled speech-check status read clears its progress text.

- Native transcript follow-up: observe both frame and bounds changes. When resizing makes the held document fit, resume pending text instead of waiting for an impossible scroll. Zoom and phrase changes restyle displayed segments immediately while preserving the reader's origin; pending recognized text remains separate until follow-newest resumes. Manual checks covered narrow-to-wide fit, shrinking while following, and zoom/phrase edits while scrolled up.

- Default-only dictionaries belong to the assigned phrase slot, not just a matching string. A custom wake set to another slot’s default must stay exact-only. Explicit per-default overrides replace every built-in alternative (including the open-ended wake rule), retain the base phrase, and remain dormant while that slot is edited. Detection, cancellation and transcript highlighting share the same prepared patterns.
- A missing dictionary and an explicitly empty dictionary are different states: missing selects built-in alternatives; empty selects only the base phrase. Preserve that distinction in the popover task identity so both saving an empty dictionary and restoring built-in refresh the list. Shared-action duplicate ranges must also be counted identically by polling and cancellation.
- Startup speech must use the same wake pattern as the detector. Re-matching only the base phrase drops the opening after an explicit dictionary alias; preserve alias matching in both anchor alignment and repeated-wake-only checks, including aliases longer than the earlier 12-word search window.

- User correction, 8 November 2026: the Heard section must not grow indefinitely. Scrolling and selection apply only within the current recognition batch, preserving the pre-history implementation’s existing reset/quiet rules. The accumulating TranscriptHistory layer added in 976808c was an unintended behavior change and is removed; bind the native reader to GateModel.transcript and reset its held view at listener.onSession. Do not reintroduce cross-batch retention. SpeechOnset’s 2-second quiet boundary, model utterance completion and SpeechRollover’s 120-second / 45-second-plus-0.8-second-quiet thresholds remain recognizer-owned and unchanged. The JSON transcript archive and startup speech mailbox are separate and must retain their own existing boundaries.

## Confirming Voice startup

- The desktop can show an End control and create a provisional thread before starting its Voice transport. A wake on a pending End-only panel must neither confirm the call nor send another Start. Confirm from a readable Voice microphone control, or corroborate End with Codex audio input or an active saved Voice session from the same process. Keep the existing deadline and preserve a late or manually recovered call on timeout. Tests inject the pending panel, a repeated wake, the final pre-send race, and a later connection without dispatching real shortcuts.

## Cross-Mac Voice startup

- Two Macs can each own an independent Codex Voice call and audio route. Switching a system output affects its own Mac. Check both hosts before attributing continued speech or duplicate work to an audio-control regression.
- The shared native call observer detects paired Voice calls opened in Codex or already active when H Chat starts. Either observer can find the overlap. The primary records one resolution instant for the exact pair so simultaneous starts, bridge retries and H Chat restarts use the same scheduled winner. Keep decisions for the current primary session, including replaced secondary sessions that may still have requests in flight.
- When the two sides could choose different calls under old and new arbitration rules, version both the peer receipt and the End request. A mixed pair must leave both calls alone while updates are being installed.
- Keep the command builder, CLI parser, mailbox directory and reply prefix on one protocol version. A valid status reply alone cannot establish that the receiver accepts End. Exercise the outgoing arguments through the real receiver in fixtures. Before pressing, verify the surviving call and the primary's recorded decision, then recheck the losing session and process after the native control scan. Only the exact session's End record confirms dispatch.
- An End may still be in flight when the other Mac starts a replacement call. Advertise the pending End before pressing so its target cannot authorize another hang-up as the supposed survivor. The request's expiry bounds that reservation if the press is inconclusive.
- An SSH command on macOS can read native Accessibility by explicit PID while AppKit application discovery returns no GUI app identity. Have the paired command ask the existing desktop H Chat process to check and act. A missing response is unknown, including while H Chat is stopped or updating.

## Native App Intents and desktop speech boundaries

- SwiftPM compilation alone does not package discoverable App Intents. Extract constants from the actual intent source, run Apple's metadata processor and native phrase compiler, then sign the resulting bundle. Xcode 27 puts archived phrase assets in `Resources/<locale>.lproj/nlu.appintents`, not `Metadata.appintents/nlu`. Keep the packaging assertion tied to the actual native output.
- A long unpunctuated transcript can include both discussion and later desktop commands. For desktop context only, use aligned positive-duration model word spans to recover the existing 0.35-second boundary; app-name completion retains its existing 0.8-second interval. Never treat synthesized zero-duration hypothesis-arrival times as real pauses. Focused regressions preserve discussion/negation rejection, once-only dispatch and the separate wake/End behavior. This mechanism reproduction is not proof of the exact word gaps in a past live recording.
- `NSRunningApplication.activate(options:)` is a request; macOS can refuse background activation. The native Accessibility `AXFrontmost` attribute supplies a bounded fallback for the same verified running PID after a refusal, without opening/relaunching an app. Recheck identity before that fallback and retain actual frontmost confirmation. Record API acceptance and AX error code separately; an `activate-failed` event from older builds alone cannot distinguish an identity guard failure from OS refusal. Live acceptance of the fallback remains distinct from injected routing coverage. [Apple activation behavior](https://developer.apple.com/documentation/appkit/passing-control-from-one-app-to-another-with-cooperative-activation)

## 2026-11-14 — Interchangeable app commands and extra phrases

- Ethan: "open should switch ... make it interchangeable". Switch app and Open app are one launch-or-activate action (`PhraseAction.app`), each keeping its own sound. An exact name or alias among running apps activates without a catalog scan. Otherwise running and installed apps are compared in one pool, with the running copy preferred. Fuzzy matching therefore can't choose a closed lookalike over the open app. The bare "Open X" form stays Open-only and exact/alias-only. This supersedes the running-only Switch contract.
- Activation chain, once each and only after the previous step is refused, with identity rechecked before each step:
  - AppKit `activate`.
  - AX `AXFrontmost`, off the main thread with a 1 s bound.
  - Launch Services `openApplication` of the same running bundle URL.

  Launching is now allowed, so this supersedes the "without opening/relaunching" limit above. The reopen event can open a window in some apps. `desktop.app.activation` records method, accepted, ax_result, trusted, opened_pid and same_process. Injected checks don't prove live acceptance.
- `desktop.app.evaluated` records left_words, name_words, timing (model/arrival/mixed/none), gap_before_s and pause_after_s, never words.
  - The 14 November 21:40–21:41 rejected_context/rejected_name_or_discussion events had no archived word spans, so their cause can't be reconstructed. They're separate from the 21:33 activate-failed event.
  - A 0.35 s pause after the prefix used to bypass the left-context check, and only the latest pause was kept. Recent pauses are now kept (bounded), and the nearest one at or before the prefix applies. This only tightens admission; thresholds are unchanged.
- Extra phrases:
  - Storage: main phrases keep their own defaults keys. Extra rows live under `phraseAliases`. Rows without letters or numbers aren't saved, and keys from other builds are preserved.
  - `PhraseConfiguration` is the one source for detection, highlighting, recognizer hints, cancellation and startup capture.
  - Precedence: main phrases first, then extra rows in section and list order. A repeat for the same action is redundant. A repeat for another action is ignored and its row warns, so a new row can't take over a working command.
  - Matching: extra phrases match exactly. Only a phrase equal to its section's default uses that default's dictionary.
  - Slash entry splits only on Return, focus loss, window deactivation or disappearance. Pieces land directly below the row they were typed in. An extra row left without letters or numbers is removed.

## Spotify volume and microphone phrases

- The earlier microphone-only policy is superseded by Ethan's 25 November "muted or silenced" request: either confirmed native microphone mute or Voice-output silence restores the saved baseline, and the cap returns only after both clear. H Chat's admitted directional commands feed the same receipt without adding control reads or waits to their key dispatch. Agent Flow recording is a separate state. Keep End, a replacement call and a manual slider change distinct from a temporary restore.
- Save the pending restore before writing the original volume. A restart between that write and its readback must recognize both the cap and the original, while a manual change during the restored phase must never reacquire old ownership.

## 2026-11-14 — Call evidence and delayed command hypotheses

- A saved call End must be supported by that exact session's own `session-ended` record. Disappearance from a metadata read is not an End: a too-late cutoff or unresolved application identity can omit an active session. Bind the ledger cutoff to the same verified Codex process as the native controls and treat an unresolved launch date as unknown, never “since now”. The pure tracker tests cover disappearance with live controls, actual End/Start, process replacement/exit, manual Spotify changes and receipt recovery. New reconcile evidence is metadata-only. The initiating transient lookup failure was inferred from the event pattern, not captured by the old diagnostics.
- Reconcile every local session in the affected interval before attributing a Spotify jump to inference: a briefly opened different chat can genuinely end before the original chat resumes. Real recorded boundaries retain prompt restoration; do not add a blanket smoothing delay to hide them.
- Recognition can report an app prefix before its name even after the decoded audio clock has advanced. Keep a valid prefix with an empty current tail unconsumed for a later text revision, without adding a timer or repeatedly reevaluating unchanged text. End cancellation must still consume it. Check task cancellation between activation routes as well as before the overall command.
- Generated one-edit End spellings had joined an ordinary preposition and the safe H Chat discussion name. Exclude that `byh` address family from the shared generated dictionary so detection, export and highlighting agree. Intentional End spellings and explicit custom phrases retain their existing rules. Recorded discussion reproduced the former bug offline; no live call was ended to test it.

## 2026-11-15 — Floating Voice audio controls

- A live Codex floating panel exposed microphone and speaker controls as `AXCheckBox` with `AXToggleButton` subrole. Its speaker action labels were `Mute voice chat` / `Unmute voice chat`, distinct from `Mute microphone`. Map those exact speaker labels alongside the integrated panel's `Mute speakers` / `Unmute speakers`; keep channel separation, existing shortcut identities and directional readback. Native button search already returned the checkboxes; the missing output labels were the confirmed parser defect. The fallback traversal and fresh microphone validation must also accept the observed checkbox role. End validation remains button-only.
- A microphone-only scan stops after finding the microphone, so its absent output field does not establish that a speaker scan failed. Reproduce with `--check-output-controls`, which requests an output scan. The observed control fixture and injected tests preserve the label/role distinction and unchanged microphone; they do not establish audible live silence or restoration.

## 15 November 2026 — App phrase group and bounded dictionaries

- Ethan asked to combine Switch/Open under one setting, preloaded with Switch app, Open app, Switch up, Switch to and Switch. Both legacy main keys and their custom extra rows/dictionaries remain in the existing PhraseConfiguration store. Home and Settings use one field group and Add control; they keep both existing sounds and Open’s strict shorter form. A listed Open/Switch prefix keeps those word-specific parsing rules even when added in the other legacy family.
- Ethan explicitly replaced the earlier enormous dictionary requirement with reasonable real-word speech substitutions. The shipped wake/end dictionaries now list full phrases, with no generated one-letter permutations, arbitrary CH-word suffix, or invented phonetic strings. Audio alternatives are similarly finite and directional. Explicit user dictionaries and custom phrases are never pruned. Normal spacing/case/punctuation and spelled-letter normalization remain.
- Default sections gain editable Hey Chat and Goodbye Chat rows once, alongside the original defaults. Custom primary phrases and all saved rows are preserved. A saved migration marker prevents deleted default rows from reappearing on every launch. This supersedes the old Hey-as-safe-discussion rule; use H Chat and B Chat for safe discussion.


## App-specific spellings and settings locations

- App-name spellings belong to bundle identities, separate from command-prefix dictionaries. Missing overrides use finite defaults; an explicit empty list uses native names only. New/custom aliases compare the full cached catalog before dispatch, so a running alias cannot mask a closed app's exact name. The legacy ordered ChatGPT family and Chrome-browser preference stay intact. Browsing the spelling catalog never opens apps.
- Home owns phrase, dictionary and microphone editing. Settings retains automatic listening, recognition options/checks, resources, sounds, Spotify, archive, updates, diagnostics and appearance, with a navigation link to Home. Both views retain the same GateModel; removing duplicate editors must not migrate or reset their saved values.
- A command’s Phrases panel groups every saved slot for its action, including Silent/Silence, Pause/Play music and Switch/Open. Keep each slot’s Add action, dictionary and sound ownership. Recognized spellings belong visibly to their trigger; custom exact-only rows must not imply that a sibling default’s dictionary applies to them. A default entered in an extra row still needs its dictionary controls. Native checks covered all twelve panels and all fifteen Add/Remove families without changing saved preferences.

## Public references and media toggle

- The website command and Settings tables are generated from README by `scripts/prepare-site.py`. Normal tests check the generator; the Website workflow generates and checks freshness before publishing. Update the canonical tables and regenerate the local preview rather than editing a second reference copy. Runtime resources, including bundled Markdown, still trigger a release even when website-only edits are excluded.
- Hey Computer Display is a website font. Its H comes from the app icon’s existing h-mark, with the bottom of the right stem on the baseline and the left tip below it. Edit the other outlines in `docs/type/make-display.py`. Run the Website workflow’s pinned font build before `scripts/prepare-site.py` so the preload and stylesheet share one content hash. Keep the system font for instructions and the controls in the demos. — GPT-6.3 Astra
- `fetch-speech-models.py` accepts cached input only after its SHA-256 matches `Resources/SpeechModels.json`. Matching files from an installed signed app can seed an owned build cache without changing the pins; check source and copied bytes. Finish seeding before bundling, leave active `.download` files to their downloader, and keep temporary files out of the packaged models tree. Reusing 626 MB of verified inputs avoided redundant release downloads without changing source or model bytes.
- Play music and Pause music intentionally share one hardware Play/Pause action and one recognition occurrence counter. A changed Play/Pause hypothesis must not toggle twice. Keep browser video commands separate, inject the event poster in tests, and describe dispatch as dispatch rather than confirmed playback. Existing phrase ownership, custom dictionaries, extra rows, End cancellation and feedback gain apply to these slots too.

- Background call observations already have verified active-to-inactive evidence. For passive Home cache updates, reuse that observer rather than starting a second Accessibility read or a Voice-busy interval. Timestamp the beginning of each native read with monotonic uptime, defer changes around local Start/End, and let a newer local confirmation or same-frame replacement call supersede an older queued End. Keep the existing manual refresh contract and the optional monitoring/privacy switches.
- A Pages source configured as legacy main/docs serves committed bytes; it does not run a custom README generator. Website publication now uses the dedicated Website workflow to generate canonical references and artwork before uploading the Pages artifact. The repository Pages setting must use workflow deployment. Keep signing credentials out of this hosted website job.

- README-only publishing can intentionally leave the committed website preview stale. App regression tests therefore test the generator itself, while the Website workflow owns generation and artifact freshness. Requiring the committed preview to be fresh in app tests would break the next runtime release after a valid README-only deployment.

## Speaker output commands

- Speaker routing uses the existing local audio-switch helper as the source of protected output names and microphone-restoration policy. Do not offer arbitrary devices as equally protected: the helper recognises its configured speaker microphones and preserves a concurrent ordinary microphone choice. An unavailable helper or output is a reported failure, not a successful switch. Text recognition and a preview do not establish a physical route or a Voice app's actual stream.

- Bluetooth reconnect subprocesses inherit H Chat’s responsible-app privacy identity. Its packaged Info.plist must include NSBluetoothAlwaysUsageDescription before blueutil touches IOBluetooth; otherwise macOS aborts the subprocess before a connection attempt. A connected CoreAudio output can bypass that subprocess, so a successful later route selection does not exercise reconnect permission. Preserve the one-shot shared helper and verify metadata separately from an actual disconnected-speaker command.


## 2026-11-23 — Shared repeat counts and command confirmation

- Repeat counts use one scheduler and one utterance receipt across Voice, media, desktop and physical-output commands. Native steps have separate completion tokens, so a duplicate callback cannot finish the next step. A revised count updates the total rather than adding another batch. A failed/uncertain in-flight action must not become a before-dispatch failure that grants a second fallback.
- Preserve existing explicit numeric meanings: full app names and configured speaker names win over suffix parsing; rewind repetitions include “times” because an unqualified distance remains a distance. No count remains one execution, and each settings group defaults on without an eligibility list.
- The full in-app guide is generated from README by prepare-command-help.py and bundled as CommandRepetitionHelp.json. The website continues to derive its tables from README. Check freshness rather than hand-editing another guide.
- A phrase highlight is only dictionary matching. The strict video admission filter formerly rejected an embedded direct Pause while the UI highlighted it. The regression now covers an interrupting absolute Pause/Play within other speech while retaining mention, quoted/negated and planned-action rejection. Other commands keep their existing admission rules.
- Window-only screenshot capture on this macOS build can omit separately composited SwiftUI controls even when AX exposes them. Compare actual composited screen-region captures before assigning a UI rendering defect. The installed sixteen-pane review used that route, preserved preferences and sent no live media, zoom or Voice actions.
- New Voice configuration preparation does not prove the warm renderer selected it. First-turn model/effort evidence and an exact-turn tier read remain separate requirements. Keep the unverified temporary-window candidate isolated from released call reuse, saved-session and cancellation protections.
- Codex's power-slider announcement can say “Standard” while its live Select model row says “Medium”. Read the row's actual model and reasoning texts; do not infer reasoning from marketing names or slider positions. The M1 native probe verified that exact difference without changing settings.
- An empty temporary composer is not proof that its model button can be read. A real M1 action returned no button while later native replicas found it; the underlying renderer/AX cause remains unverified. Share the existing menu-opening bound across fresh button and popover reads, check ownership throughout, and press once at most. Injected delayed-button/menu and cancellation tests do not replace installed acceptance.

## Absolute values, Dot call ownership and native actions

- An absolute spoken value shares one receipt while recognition completes the number. Do not reclassify the operand as a repeat count. Spotify value repetitions require explicit times; current-call manual ownership is persisted before writing so End or Quit cannot restore over that deliberate choice. Invalid later words stop pending work but cannot safely undo an already-sent value.
- Your dot has a separate native call region and no verified call keyboard command. Its Call controls microphone labels must be excluded from Codex Voice reads, including native button-search results. Hang up never launches or navigates to find a call. A successful AX press is dispatch, not connected-call evidence; uncertain effects never permit a blind replay.
- App Intents declarations and automatic Siri suggestions are distinct lists. Derive packaging expectations from their one Swift source so a new discoverable action does not require a second hand-maintained list or an overlapping automatic phrase.


## 2026-11-24 - Bound complete native control scans

Accessibility messaging timeouts belong to each AX element. Set the timeout before each attribute read, share one monotonic time/node budget across descendant searches, and check cancellation before and after native reads. A truncated or timed-out scan is unknown, never proof that a call is inactive or permission to replay. Dot lookup follows the pre-existing bounded Voice scan and speed-picker wait; deadline, cancellation, depth and shared-node fixtures pass without real call actions.

## Agent Bridge control discovery and delivery

- Older H Chat executables accept unknown arguments and continue into normal app startup. Before invoking the agent control CLI, check the installed bundle's integer `HChatAgentControlProtocol` marker. The CLI exits before app initialization and submits its request to the already-running desktop.
- A GUI action can succeed before its sending CLI receives a reply. The control mailbox binds the original envelope to its UUID, claims it before dispatch and returns the same receipt to a duplicate caller. A restarted receiver leaves an earlier unresolved claim unknown. The private mailbox regression exercises concurrent submission, delayed completion, expiry and process replacement without controlling live Voice.
- Native Voice Start returns no session ID with its shortcut. An agent can withdraw its own pending Start before native dispatch or call reuse by matching the request and current opening generation, then cancelling that task with call preservation. After either boundary, only an explicit End with an independently identified current call can select a target.

## App Intents packaging across Swift toolchains

The Swift 6.3.3 frontend in Xcode 26.6 accepts `-const-gather-protocols-file`. Its driver rejects `-const-gather-protocols-list`. Swift 6.4.2 in Xcode 27.2 also accepts the frontend `-file` spelling. Forward the flag and its protocol-array path separately with `-Xfrontend`. On both toolchains the packaging check extracted ten discoverable intents, eight automatic shortcuts and the English Siri phrase assets from `AppShortcuts.swift`.

## Shared-listener notification replies

- Notification replies use the current `SpeechListener` and selected model/input, not an ambient transcript poller or another capture/transcription worker. The app owns the finite session and exact-origin queue; the speech client owns only TTS/media/FIFO facts. See `docs/notification-replies.md` for the canonical connection contract.
- An accepted notification reply opens its bound Codex chat through the existing `VoiceBridge.openChat` route. Queue acknowledgement can follow saved arrival, so exclude only the digest-matched complete submitted message from newer-input checks during dispatch. Quoted markers, extra content and genuine newer input remain stale; all other cancellation reasons still revoke navigation. Navigation failure never changes queue acceptance or retries the send.
- Neural decoded progress is quantized. Anchor word capture times to the reset-scoped full input timeline, including priming/pending audio; unchanged hypotheses must not move on no-text frames. Only distinct agreeing inference revisions can confirm the initial Reply prefix without a whole-utterance pause. End still needs native finalization. Nemotron has no native EOU and background sound can indefinitely prevent its ordinary quiet fallback; notification End must explicitly finalize the same SDK stream. Serialize that finish between input frames, retain its native text/timings before buffer clearing, validate the unchanged timed candidate prefix, and reset before padding affects subsequent clocks. Later words cannot swallow the requested End boundary; late/revised finals cannot send. The finite End allowance is not a requirement for room silence.
- A confirmed lifecycle callback acknowledges an applied app transition, not playback, queue acceptance or chat arrival. Preserve the immutable request expiry through asynchronous origin validation and both final queue guards. Reserve dispatch durably before IPC; an uncertain submission must never be retried or described as definitely unsent. Cancellation after queue acceptance cannot retract a message.
- The speaker's finish callback runs inside its FIFO turn. Only balanced media cleanup plus actual FIFO finalization can acknowledge release. Frozen pending delivery must be independent from the next admitted notification. A live pre-audio owner renews an instance-bound bounded setup lease; a lost prepare response without an owner still expires promptly. Ethan increased the spoken opportunity to five seconds on 24 November; anchor it to actual successful audio-child exit. An eligible visual-only first opportunity instead starts at the app HUD-ready transition, retaining the real older banner clocks separately.
- Retire heavy text and origin watchers after cancellation/delivery and after bounded queued-arrival observation. Keep the timer alive for the last queued event until that bound; retain only bounded status metadata plus durable once-only claims. Repeated completion tests must inspect watcher/text counts, not only phases.
- Intentional recognition-context disposal filters queued old frames; that is not capture loss. Snapshot the existing producer's next sequence and monotonic capture time atomically, and rebase continuity at that exact cut. Never suppress every gap during a context reset: the first missing post-cut frame must still cancel a notification reply. The shared admission/coordinator regressions cover preparing through visible waiting/composing and genuine loss, without new capture or changed quiet/queue timing. Use `notification_event` in phase diagnostics so the generic logger's `event` name remains intact.
- Bare Unmute/Unsilence speaker forms wait for the native utterance end and reject trailing targets; explicit speaker forms stay immediate. Apple final frames must reach that matcher even when text is unchanged, without altering its separate startup-capture boundary. Final repeat/value bookkeeping must still run. Old saved aliases are part of the compatibility surface.
- A display-only Settings/HUD fixture can verify wrapping, enable/disable and all-screen panel placement without starting `GateModel`, recognition, audio or queue delivery. It is distinct from signed installed and human microphone acceptance.
- A long original notification must remain complete inside a compact scroll area. Native first-mouse handling and a dedicated `performDrag` header allow pointer interaction while the panel refuses keyboard focus. Keep its position across phase updates; dismiss must cancel through the coordinator, hide all event panels and prevent later updates reopening them. A preview's main-window close must also clear its panels, and previews should stay on the task display.
- Do not clamp an `@Published` setting by assigning the same property inside its `didSet`: the wrapper recurses. An exact-class probe reproduced exit139 on a number edit. Clamp before publishing through private storage and verify saved values plus real UI edits; a rendered numeric field alone does not prove editing works.
- Stock spelling display forms also participate in the settings revision. Selecting the first normalized match from a newly constructed Set union randomly alternated "goodbye chat" and "good bye chat", rejecting unchanged settings edits. Sort equivalent source display forms before choosing one; do not change recognized spellings or weaken the revision guard. Repeated unchanged reads must keep the same revision.
- Notification Reply/End reply spellings use the existing phrase dictionary and spelling editor, scoped to a frozen notification attempt rather than ambient command slots. An absent override uses built-ins; an explicit empty override means canonical-only, and disabling alternate spellings must not reinsert a deleted alias. Exact multiword forms retain timed/native-final safeguards; a noncanonical End form continued into ordinary body text must not send. Relevant spelling edits cancel an unsent attempt, while unrelated phrase edits leave it alone. Retained terminal receipts must shed compiled dictionaries and captured word spans as well as body text.

## Home command availability

Home's distinct command groups come from `HomeCommand`, including combined app prefixes and rewind distances and separate directional controls. Store disabled identities rather than emptying phrases or overwriting defaults. Derive matching/highlights from the active subset while retaining configured phrase and speaker ownership for validation, so a hidden command can be re-enabled safely. Explicit buttons, menu actions, Shortcuts and agent controls remain independent.

The command settings sheet belongs to its window rather than the row it edits. One model-owned editor lease keeps the originating row alive until Done and prevents concurrent Home/Settings editors. Disabled Commands uses those same rows and editors. Speaker edits retain their existing Cancel/Done draft transaction, including Enabled; an unchanged invalid speaker configuration can still be disabled. Scoped repeat cancellation stops only unstarted runs of that command, preserves the in-flight result and leaves unrelated queued work intact. Do not cancel pending app work when toggling another command.

## Nemotron encoder compatibility

The original 560 ms encoder graph failed native ANE compilation after macOS 27.2.1 on an M1 Max: the compiler logged allocation/MirInfo propagation failures and Code 22, followed by a nil ANE model. This was a real model-load failure, not merely an unavailable device-cost report. FluidAudio's upstream graph correction in PR 1171 keeps the weights unchanged. SpeechModels.json pins immutable revision 717b9cf and maps its separate encoder-v2 graph into the existing local encoder path so the placement guard and SDK consume the same bytes. Unchanged strict `.cpuAndNeuralEngine` checks and prerecorded positive/negative recognition passed on M1 Max and M5; neither proves live-microphone acceptance. Cold preparation can exceed 45 seconds; retain an installed/preparing outcome while observing actual completion instead of treating one observation deadline as a model failure. Do not clear native caches, relax the placement gate or change compute units to conceal compilation failures.

## 2026-11-24 — Fully hosted signing and fresh-run qualification

Public Release now builds, tests, signs and notarizes on a disposable GitHub Mac, using encrypted Actions inputs and an explicit temporary Keychain. It preserves the existing Developer ID and Sparkle identities; publication uses the scoped job token, and recovery uses a verified GitHub Actions artifact. Do not restore the personal runner, saved CLI login, persistent local Sparkle tools or a personal Keychain profile as a workaround. The earlier `AgentFlowRelease` profile lookup failed in its runner context; the underlying reason that personal profile became unavailable remains unknown.

Fresh qualification exposed two separate compatibility assumptions. The feedback fingerprint's compact tuple-filter expression exceeded the hosted Swift compiler's type-checking limit; an explicit sample-pair loop preserved the thresholds and all 559 sound checks. Selecting a newer compiler alone did not resolve that expression. App compilation then succeeded on Xcode 26.3, but App Intents packaging required a descriptor absent from that toolchain. The verified builder is `macos-26` with Xcode 26.6; check the required descriptor before the expensive build. The app still targets macOS 15.

[Hosted Release 45434014607](https://github.com/EthanSK/hello-chat/actions/runs/45434014607) completed every gate. Its notarization/signing step succeeded at 16:24:58 UTC, publication succeeded and downloaded bytes passed verification at 16:26:33 UTC. Public [v1.5.7](https://github.com/EthanSK/hello-chat/releases/tag/v1.5.7) is bound to the selected source and immutable release receipt. A successful credential setup or unrelated green workflow is not equivalent to this full result.

- 24 November2026: notification Reply may coexist with Agent Flow recording using H Chat’s existing selected listener. TTS suppression remains owned by the speaker. Definitive pre-audio Agent Flow denial or provider-render failure plus exact native delivery can open one first visual opportunity at HUD readiness; retain old delivery clocks separately. Never fabricate audio, reopen a stale/answered origin, or use visual fallback after any audio start. Both routes use the same five-second app-owned limit, native End and real FIFO cleanup; active/unknown Voice and genuine frame loss still cancel.

## CLI run loop

The M1 change helper trapped because `dispatchMain` can move main-queue work off the real thread. Keep that thread alive. A port is used here. The normal app loop is unchanged.

## Native Voice speed tier identity

Codex's displayed Fast selection persisted `service_tier = "priority"` on the M1; lowercasing the label produced the wrong ownership receipt and left the native write unrestored. Resolve the tier ID from the selected model's `service_tiers` catalogue, using the same model-name lookup as model restoration. Standard remains the implicit `default` tier. Isolated fixtures deliberately write literal `priority`, independently of the production mapper, and cover native Fast restoration with both inherited and explicit ordinary defaults. Missing or ambiguous metadata must refuse the action before a native selection.

Keep default cleanup independent of post-Start control confirmation: arm the existing session observer/finite expiry immediately after successful native dispatch. A separate real launch did reach High/Ultrafast, but its restoration attempted an unavailable model button and failed; normal app-owned shutdown recovered the original configuration exactly. That evidence does not establish the underlying AX cause or prove native restoration during a live call. Preserve recovery receipts on failure and qualify the complete native restore separately before promoting the M1 candidate.

## 2026-11-25 — Pending notification start and manual composition

The proximate 718b4db7 event remained waiting then cancelled/no-command; retained phase metadata does not prove the exact spoken Reply or a composing timeout. Initial neural Reply finalization previously called the generic no-op backend hook. Notification Reply, End and Cancel now share the selected SDK's real serialized final decode, preserving native text/times before reset and body words in that final plus later batches. Keep the five-second spoken-time admission and honest finite unconfirmed state; do not make an arbitrary partial an accepted command.

Manual composition is an optional prepare capability. One exact owner status stream renews the app's ten-second lease; expiry is checked before renewal and by recognition, never revived. All four thin/native watchdogs must understand that lease before requesting manual mode; source-swap old workers retain legacy timing. Ordinary pauses no longer cancel manual capture, but actual owner/recognizer/Voice/origin/disabled guards do. Anchor the single finite cleanup allowance to the first End/Cancel/guard decision after a long reply. Exact reference text is copied through the last visible presentation, then retired from terminal heavy state.

The exact requested wake spelling hello cat belongs to the existing wake dictionary, not a second detector. Existing customized dictionaries retain their own entries; the reported M5 dictionary was explicitly updated through the shared settings API.


## 25 November 2026 — Named chat speed uses the existing value-command owner

Share SpotifyVolumePhrase’s occurrence and revision handling for typed speed values rather than adding another recognizer or an independent command journal. Keep the chosen call identity immutable across an asynchronous native/defaults transaction; a revised named value may update that same receipt, while a cancelled/disabled occurrence cannot select in a replacement call. Model Bar61 advertises Standard/Fast/Ultrafast; verify both its exact native selection and same-composer indicator after restoring ordinary defaults. A visible selected tier is separate from backend first-turn speed evidence. Native Settings screenshots need an explicit consistent AppKit/SwiftUI appearance in an isolated offscreen fixture; blank native controls in an alpha bitmap are not a completed visual check.

Ethan's later after-launch instruction preserves model and reasoning: production Start must not apply the older fixed-model/effort preset. Arm the existing exact-call Model Bar handoff immediately after successful native dispatch, independently of delayed control confirmation; the observer still must establish the new call identity. Keep legacy defaults receipts recoverable. A picker catch before its first press does not prove a missing model button: it can also be a physical-input or draft-ownership refusal. Retain only fixed diagnostic classifications, without copying private exception or AX text.

## 26 November 2026 — Stop the current notification through its exact owner

Notification Shut up belongs to the existing reply listener only while its negotiated event is
actually announcing. Reuse native timed-prefix confirmation and the same shared spelling store;
never make generic reply admission failure a playback-stop request. Preserve in-announcement
negation across an ordinary pause and reject quoted, mentioned or revised-away controls. When the
notification itself contains a configured form, conservatively ignore that form without claiming
speaker identification. Derive the visible main-phrase hint from the same echo cache so it cannot
promise a control this event refuses. Terminal recognition tables and cached forms retire together.

The app's explicit cancelled/user-stop-speaking decision never grants reply submission. Its
native speaker must check the exact private app status in the existing playback pump: relaying
only through a metadata worker can stall behind that worker's bounded status IPC. Synthetic timed
recognition, owned inert children and native offscreen rendering qualify those boundaries
separately from physical-microphone recognition or audible stop latency.

## 27 November 2026 — Exact-origin relay and callback ownership

A fresh external stdio app-server cannot steer the Desktop server's active turn. A metadata-only thread/start can return an ID without persisting a rollout. The supported route verified here is ASC first-turn lookup, fork before that first turn, independent empty history/pin/goal checks, orderly creator EOF, one broker prompt and the Desktop wake deep link. Real native host-tool delivery was observed in a busy origin; metadata-only pin inheritance and canonical entity escaping were checked separately. Do not infer Desktop tool inheritance from a generic headless model or queue exit.

The existing three-second mediaReleased request gates durable admission, not an arbitrarily late reuse of that callback. An admitted app-owned sixty-second stage uses a new one-shot claim callback immediately before opaque host-tool send. Broker admission is not target delivery. Keep human/newer-input checks strict and match only the exact native delegation/source/envelope; cache uncertainty must never resend. Defer inherited goals and clear only the owned fork's goal before wake. Archive only its exact terminal turn, keeping private cleanup metadata for interrupted archival.

- A notification cancellation labelled `voiceUnknown` identifies the guard decision, not the underlying native failure or a proven active call. Preserve the existing snapshot's bounded error/numeric metadata at the collector, without another read or transcript logging. A later complete scan cannot explain an earlier incomplete one; keep the genuine unknown/active gate intact and distinguish diagnostic deployment from a verified cancellation repair.

## Requested command defaults — 28 November 2026

22 December 2026. Compare the effective inventory with an empty preferences suite by action, including editable rows and dictionary entries. Audit app integrations separately. Lights Action builds its own command patterns after discovery. Its shorter Start form resumes the whole app, so exercise partial transcripts and check the source that would change. See [the project defaults rule](.agents/skills/hello-chat/SKILL.md#home-and-settings-design).

Ethan: “all the dictionary additions I ask for should become defaults in all app builds/instances”, not only local settings. Ship requested H Chat spellings through the existing shared defaults and one-time additions, preserving custom phrases, explicit spelling overrides, deletions and private M1 qualification boundaries. Do not rewrite unrelated apps’ dictionaries. Shush/Unshush, Play a video and Headset belong to that scope. Normal means the saved pre-Voice Spotify level; Lower/Lowered uses the existing configurable Voice limit. Mac output percentages are separate from Spotify. Next track uses the native Next key (17), not held Fast Forward (19); Back/Forward uses ordinary auxiliary mouse buttons, without an Agentic Mouse integration.


## 28 November 2026: captured-audio age and native observer ordering

A retained natural event measured 25,974 ms between capture and consumption with only 27 ms maximum consume time and no text updates in that summary. It proves backlog, not a stale dispatched command or its initiating cause. Newest-buffer capacity alone cannot expire a frame already handed to a suspended consumer. Recheck its capture age after each await, keep capture/model word age in receipts, and retire stale pending effects without erasing already-sent cleanup. The producer owns capture progress and a coalesced meter update. A pending watchdog restart must recheck actual fresh progress after local recovery; it must not count reset completion as new captured audio.

Remote AX registration/removal belongs off MainActor, but publish already-observed current-generation call evidence BEFORE awaiting registration. Otherwise responsive notification admission can use old inactive state during that new gap. A real first effect such as launching Codex retains its bounded readiness workflow; expiring old speech must not cancel an already-started launch. Private Model Bar startup must show the genuinely identified new chat before awaiting its composer/title, and retain the unique-title safety guard until authoritative selected-thread binding is available.


## Absolute YouTube volume

H Chat sends `setVolume` only after the exact fresh protocol-1 bridge status advertises `youtubeAbsoluteVolume`. The bridge binds one YouTube tab, checks the same 2.5-second expiry at the player, changes only `video.volume`, and confirms the percentage with unchanged playing/paused/mute state. Preserve recording ownership and avoid the mouse volume-up helper, which deliberately unmutes. Unknown or failed delivery must never try another target or replay the value. Older bridge versions stay unavailable. Source, inert player tests, native installation and Chrome Reload are separate qualification boundaries. — GPT-6.1 Sol, 2026-11-28

## 26 November 2026 — Stop the current notification through its exact owner

Notification Shut up belongs to the existing reply listener only while its negotiated event is
actually announcing. Reuse native timed-prefix confirmation and the same shared spelling store;
never make generic reply admission failure a playback-stop request. Preserve in-announcement
negation across an ordinary pause and reject quoted, mentioned or revised-away controls. When the
notification itself contains a configured form, conservatively ignore that form without claiming
speaker identification. Derive the visible main-phrase hint from the same echo cache so it cannot
promise a control this event refuses. Terminal recognition tables and cached forms retire together.

The app's explicit cancelled/user-stop-speaking decision never grants reply submission. Its
native speaker must check the exact private app status in the existing playback pump: relaying
only through a metadata worker can stall behind that worker's bounded status IPC. Synthetic timed
recognition, owned inert children and native offscreen rendering qualify those boundaries
separately from physical-microphone recognition or audible stop latency.


## 2026-11-28 — Incomplete origin log appends are pending only for observation

A JSONL file watcher may fire after a writer has begun its next row but before the terminating newline. Splitting complete rows as bytes before UTF-8 decoding avoids treating partial JSON or a partial multibyte character as an invalid completed record. Capture keeps both the completed-newline cursor and the full originally observed size, so truncating just the partial suffix still fails validation. The existing watcher can defer that unfinished suffix while validating all preceding complete rows, including cancelling immediately for a newer human input. Reservation, send claims and direct arrival checks remain strict; no extra timer or retry is needed. Origin74, native-arrival72 and actual coordinator/protocol52 checks covered this correction, including real file notifications. This class does not explain a separate required Voice-state read failure.


## Relative volume, named cue ownership and bounded output verification — 2026-11-28

- Relative Spotify/Mac amounts are percentage points resolved by the existing serial owner from a fresh current value. Preserve absolute/preset behavior and manual restoration policy. A revised relative value must not compound an already dispatched effect; keep the same once-only receipt and retire that occurrence.
- Named custom scripts need their own Default cue, rather than all inheriting CustomScript.wav. Aliases share a saved name/action identity; explicit per-name overrides and Off retain their existing keys. Private monotonic recipe assignments preserve old cues when new commands are added. Generate the bounded waveform away from recognition/UI and invalidate delayed feedback after newer commands or shutdown.
- The shared output helper was reading an already-preserved mic/alert route twice, consuming its existing4s recovery budget before final confirmation. Reuse that initial preservation read when already correct, but retain all three fresh final verifications. A fake-clock regression failed on the old source and passed after removing the duplicate reads; no deadline or routing retry changed. This does not establish physical audibility or eliminate genuinely unreadable results.
- The observed chart-sounding End spelling must only enter the existing detector on a real finalized, entire utterance in active Voice. A general dictionary entry would permit premature or embedded chart requests. Canonical End timing stays unchanged. Inert fixtures cover literal chart requests, quotes, continuations, disabled/custom End, alternate-spellings off and duplicate finals.

## Explicit transcription reveal and preserved-call evidence — 2026-11-28

- Show live transcription uses the same singleton Home scene opener as normal app controls, with a pending scroll request consumed by the actual Home Form. It is independent of passive phrase feedback, keeps the transcript identity and does not move windows or change a call. An offscreen native Home fixture scrolls the real long Form down, requests the reveal and verifies its scroll position returns to the top without showing the window.
- A live call preserved across a helper restart does not set NativeVoice.connected, which describes this helper's own control session. The narrow finalized End spelling must use the existing monitor's active presence and call identifier, keeping unknown and missing identity closed. This does not alter canonical End or add another observer.
- Fresh-user verification must separate local recognition, cues, Home and native volume operations from optional external integrations. Physical speaker switching still requires the separately installed routing helper; a locally working private helper is not a portable default-user dependency proof.

## Connected-output setup and exact model labels — 28 November 2026

- A clean H Chat profile must not require Ethan’s private routing helper or Homebrew to list connected audio outputs. Native Core Audio inventory and the ordinary-default-output property provide the bundled connected-only route. Keep an already installed reconnect helper on its existing path; never retry its uncertain result through native routing. Freeze exact ID/UID, protect current input/alert choices, check expiry immediately before one output write, and report unconfirmed readback truthfully without corrective route retries. Injected boundary cases and read-only native inventory passed; physical fresh-profile switching was not exercised. This supersedes the former current helper-dependency limitation above.
- Keep vendor checkpoint identity separate from Core ML conversion names and latency tiers. The pinned English 0.6B model is Nemotron Speech Streaming EN, not Nemotron3.5; encoder-v2 is a conversion graph name. Explicit saved model IDs and compute policy remain unchanged by labels.

## Optional model management and recognition-time hints — 29 November 2026

- Keep the saved, requested and current recognition model separate. A verified download may finish during a held notification reply; adopt it from actual completion publications after the media lease is released, with no periodic switch timer. Complete startup cache cleanup before allowing a new staging writer.
- The release catalog owns immutable model pins, measured file sizes and the default-only bundled set. A migrated optional choice stays saved; a missing download uses the bundled fallback. An unsupported OS-owned Apple choice must not be treated as runnable or as an app download. Preserve older pinned optional assets through the explicit verified installer import, without changing selections.
- FluidAudio 0.18.4's multilingual manager consumes 3.5 word hints during decoding. Derive them from enabled canonical command owners, including applicable custom and notification commands, excluding spelling dictionaries and variable arguments. Additional saved phrases are opt-in. Keep the language prompt independent of the vocabulary, including an empty list. When forwarding a speech request to an adopted worker, change only its sequence ID. Rebuilding fields individually dropped the English choice despite the local path passing. Check the decoded worker request with US English and hints off. Unified's separate CTC segment correction is a different capability. Both SDK and actual NeuralSpeech comparisons on the same 21 synthetic clips found no overall command-match gain over the English default; retain the default and expose the qualified hint path as optional. This is one local synthetic corpus, not microphone accuracy proof.
- The optional 3.5 Latin 560 ms tier also needs the publisher's encoder-v2 graph and header. The earlier graph's compute plan preferred CPU for every reported operation on M1 Max and provided no costs, so the unchanged ANE admission gate refused it before inference. The same pinned revision's v2 bundle passed that gate and all 21 synthetic-file checks on M1 Max and M5, with unchanged weights and compute policy. Remap both `model.mil` and `coremldata.bin` in the catalog, as with the English encoder; the SDK's automatic downloader cannot correct an explicit directory that H Chat supplies. Keep the existing receipt invalidation and bundled fallback for a stale optional download. This qualifies compatibility, not physical ANE utilization or live-microphone accuracy.
- Exercise actual NeuralSpeech word clocks and notification finalization when upgrading the SDK. The 320 ms Parakeet stock recording can fail the strict final-word alignment check with both the installed 0.17.7 adapter and 0.18.4; that retained refusal is not permission to fabricate word times. Keep text-only intent candidates distinct from actual guarded command dispatch.
- FluidAudio 0.18.4's Swift 6.2 manifest gives its ASR-only target no resource bundle. A reused local build retained the obsolete 0.17.7 `FluidAudio_FluidAudio.bundle`, hiding the unconditional copy failure on a clean hosted builder. Remove that stale owned app resource instead of copying it; retain the SDK license and the separately pinned speech-model assets. The real packaging-fragment regression covers clean and reused outputs, including a read-only stale file and an unrelated resource.
- A never-shown SwiftUI hosting window can render correctly without exposing interactive accessibility children. Offscreen render and settings-preservation checks do not prove Cancel, Done or gear clicks; keep the signed app's manual interaction check separate.
- A custom script path can name an executable FIFO. Check regular-file identity before reading its first line, use nonblocking open plus descriptor validation for a replacement race, and retain ordinary executable symlinks. Darwin test fixtures must use a native shebang interpreter, not another script. An unchanged editor must preserve a manually formatted backing file as well as its decoded fields.

## Codex Voice Clarity first pass — 28 November 2026

- Codex's audio isn't in the main app process or identifiable by bundle ID: "Codex (Service)" and "Codex (GPU)" share `com.openai.codex.helper`. The exact owner is the direct child of the verified Codex PID, inside that bundle's `Contents/`, whose arguments include `--utility-sub-type=audio.mojom.AudioService`. Require exactly one such helper with `IsRunningOutput` on exactly one device; anything else leaves Voice native.
- There is no public preflight for system audio recording permission, so each engagement starts with an unmuted tap and silent replay. Require real samples on the current route before rebuilding the tap with `mutedWhenTapped`. The helper and output identity are checked again before creation.
- A private aggregate of an interface with inputs, such as a Scarlett, exposes the device's own inputs before the tap. Use input-scope `kAudioDevicePropertyIOProcStreamUsage` to leave only the tap on and read it back, so this never opens the microphones; disabled streams arrive with NULL data.
- Release in order: IO stop, IOProc, aggregate, then tap. HAL retains the renderer through its callback block. The serial engine keeps partial ownership on an unconfirmed release, checks the generated UIDs before touching native handles, and retries the unresolved step without opening a replacement session. Quit schedules release first and bounds the wait for confirmation. Injected failures cover each step, recovery, repeated bypass, replacement, and a stalled stop. Physical release under those failures still needs hardware checks.
- The final curve improved speech presence by 2.36–2.65 dB over generated accompaniment in two synthetic system voices. Integrated loudness changed by +0.1 and 0.0 LUFS. The original, deeper low-mid cut made both examples quieter. Core Audio routing latency and listener acceptance need hardware checks.
- A Spotify output stream isn't proof of audible music. Require Spotify's own `player state` (pPlS) as playing, `sound volume` above 0, and Spotify's process running output on Voice's device. Read with `authorize(ask: false)` and `.neverInteract`; Settings offers the existing Allow Spotify control step.
- A new tap requires the call observer's verified live identity. Testing a saved-only call, unknown call state and replacement call exercises the same policy. Read-only discovery on the M5 resolved the separate Codex and Spotify streams to the Scarlett's single eight-channel, 48 kHz, interleaved Float32 output. First macOS consent and actual redirected playback remain separate checks.
- “Command microphone slider” referred to the live **Microphone level** indicator below the microphone picker on Home. In the offscreen fixture the old fill jumped directly from quiet to 87%. The display-only meter eases toward each 100 ms sample and resets on capture stop. Command detection still reads its raw levels.

## Existing Voice chat reuse — 29 November 2026

- In inspected Codex build 30866, both Voice keyboard shortcuts use the new-thread route. The composer Voice button has the existing-thread route, gated by Voice-created thread metadata or the account feature. Its label alone does not prove which route ran. Keep the unique catalogue-title/native selected-pane binding and verify the resulting call's exact thread, session, process and start time. Native existing-thread call acceptance remains a separate live check.
- Read-only native inspection found Pinned's header followed by an AXContentList, with each row's title, Unpin chat and Archive chat buttons in its application group. The private global/account pin lists disagreed, so those lists cannot authorize current-account reuse. Unknown native pin evidence is ineligible with pinned-only on.
- A remembered chat is only adopted after H Chat's own new-chat dispatch, fresh native call identity and newly created Voice-thread metadata. A delayed catalogue row must retain the first call binding; physical input, replacement, explicit End or the finite launch expiry retires it. Metadata reads and later handoffs must recheck the launch ID after suspension.
- A new call in an old chat cannot use that chat's creation timestamp to release opening speech. Producer-bound call identity is required. The exact pre-reuse format-1 reader ignored unknown identity keys and consumed a reused opening for a different nearby chat in an inert fixture. Reused openings therefore need format 2, which old readers refuse; ordinary format-1 openings remain compatible.

## First-run recovery and Home destinations — 29 November 2026

- Check Model Bar's existing unique-process, executable and minimum-build requirements before speed-related navigation, reads or a temporary defaults transaction. Recheck at the existing send boundary too. This does not replace Show Voice for the genuine new call, weaken the unique-title binding or prove a backend tier. The before-flow fixture failed the two new dependency assertions; all 51 current exact-call handoff checks and the native speed neighbour passed without a live endpoint.
- Home navigation uses one retained request with an explicit destination and matching acknowledgement. Settings' Speech Models and phrase links must reveal the model picker and Commands, not reuse an old bottom scroll position. The actual long offscreen Home scroll view verified all three destinations and kept the transcript; no duplicate scene or timed navigation delay is needed.
- A denied local listening start must refresh permission UI immediately while retaining the user's On intent. Only an observed denied-to-authorized transition can admit one recovery, gated by current listening intent and existing work. Off or Quit retires it; a capture failure must not loop or send End to an independent Voice call. Cancelled starts also refuse before changing state or requesting permission; the lower-level capture cancellation check remains. Four injected permission/start cases and ten command-availability/Home cases passed without TCC, microphone or live call actions. Native consent acceptance remains separate.
- App spelling/catalog fixtures must inject their desktop session as well as their app operations. Two otherwise inert fixtures inherited the real locked Mac and failed at the correct production safety guard. Injecting the intended interactive test state made all 340 desktop checks pass on that locked host; the separate simulated lock/refusal cases and production gate remain unchanged.

## Navigation hesitations and Home order — 29 November 2026

- A recorded “um Forward” exposed a matcher gap: the direct-command filter accepted the bare direction but rejected a leading hesitation. Navigation alone now accepts a polite/hesitation-only sentence prefix. Check the complete written sentence before accepting it, so an acoustic gap cannot erase a preceding mention or negation. Keep the bare direction's continuation checks and shared occurrence reservation. This correction does not establish why separate bare navigation attempts failed or prove a receiving app acted on a submitted mouse event.
- Home puts Show Voice after Start/End and moves Dot's commands lower, using display-only slot lists. Keep the matching inventory, saved slot keys, sound identities and Silence/Unsilence pairing independent from that display order.
- README owns the requested tagline; the website generator derives its copy and refuses missing, duplicate or empty source. Preserve the nearby description of H Chat's local detection and Codex's conversation role.

## Notification control cues — 29 November 2026

- Independently defined notification controls also fall under the every-command sound request. Keep their one identity enum with the core, and record accepted controls at the existing finalized transitions. Do not infer a spoken command from a cancellation reason string. A valid nonempty End acknowledges a submission request, separately from delivery.
- Reply keeps its original cue bytes and sound-override key. End, Cancel and stop own distinct quiet defaults through the same typed dedicated-command mapping and shared Sound picker. Explicit None/override/gain choices remain authoritative. All 33 older sound assets stayed byte-identical when the three new cues were generated; no audio was played by the checks.

## First-open Speech Models destination — 29 November 2026

- A Home model gear request can reach a new Settings Form before usable window geometry. The first native-background correction passed offset/layout tests but still landed above Speech Models in the installed app; the native background's converted frame was insufficient evidence of the painted destination. Keep one current request, and verify that both the actual section heading and the first model row fit the viewport before acknowledging it. Do not add a settling timer or a second model selector.
- Exercise a cold, initially detached Settings view, repeated requests, ordinary opening and manual scrolling after acknowledgement. Retain and inspect the rendered heading and model rows at normal and enlarged zoom; a nonzero scroll offset alone can pass while the heading is clipped or another section remains visible. Installed first-click acceptance is still a separate artifact check, and an offscreen pass must never supersede a contrary installed result.
- A notification stop cue waits for its exact speaker's positive cleanup acknowledgement. An expired callback, unconfirmed cleanup, changed readiness or newer active attempt cannot play it; the original immediate stop signal and all reply/forwarding timers stay separate. Mark each accepted control before its callback so repeated status/lifecycle facts cannot duplicate cues.
- A file watcher may legitimately report the same unfinished append more than once. Integration expectations that wait until a state has been observed must allow repeated fulfilment; a one-callback assertion can abort the suite even though command and delivery deduplication remain correct. Keep those actual once-only assertions separate.
- A model catalog's legacy top-level ID need not be the bundled default. Artifact verifiers must select the model by its bundled ID before comparing pins. The app's catalog/store and fetcher already do this; comparing Nemotron files against the top-level Parakeet entry was a checker error, not evidence of changed model bytes.

## Recorded recognition and model preparation diagnostics — 29 November 2026

- Keep raw recognition, finalized command matching and process execution as separate observations. A short recorded phrase can decode correctly without supplying the quiet interval required by the normal whole-utterance command guard. Preserve the original samples and append explicit silent PCM to the fixture; do not weaken live timing or manufacture an end-of-utterance event at EOF. Signed recording checks with sufficient trailing quiet accepted both a main phrase and its second configured phrase exactly once, using only the fixed inert executable.
- Changing `CFFIXED_USER_HOME` also changes the Core ML loading environment. The same model files and CPU-plus-Neural-Engine policy loaded promptly with the normal home, while an isolated home made even a direct Core ML encoder load substantially slower before any SDK inference or recorded audio. Compare compute-plan loading, direct model loading and the actual SDK preparation separately before attributing a timeout to recognition. Keep OS-managed caches in their native location; this comparison does not identify which cache or other home-dependent mechanism caused the difference, or qualify a new macOS user's cold first run.

- Native Back/Forward (29 November): Agentic Mouse posts auxiliary buttons3/4 at `cghidEventTap`, not `postToPid`. Match both the event pair and the delivery route. Keep exact foreground checks and report submission separately from receiving-app navigation. Go-prefixed stock phrases replace bare navigation; preserve custom edits and existing cue/repeat identities.

## Typed replies and native window checks — 30 November 2026

- Notification reply readiness depends on the admitted input mode. A typed-only visual opportunity must use the same independent typing readiness as its audio route; an unrelated microphone failure cannot reject it. Voice, source, desktop and owner checks remain shared. Home must name actual typed composition rather than promise listening.
- Native send acceptance and saved destination arrival are separate facts. Keep the original action deadline, publish the observation deadline only after real acceptance, sample observation time after the receipt read, and retain an established acceptance if archival cleanup fails. Observe the existing send rather than replaying an accepted body.
- A supplied GateModel coordinator retains its live HUD callback. Isolated coordinator fixtures must replace that callback before preparing an attempt; a temporary home alone does not stop native windows from being ordered onto the real desktop.
- Window input event counters can lag a physical button-down level. Keep the same-window/process/display and counter guards, and freshly check native button/modifier levels at each write boundary. The physical Wide check reached its exact saved geometry, but an overlapping click correctly prevents claiming a clean controller pass. Test the delayed-counter boundary with injected states, without another live resize.
- A shipped speaker alias is not a saved device selection. Upgrade an already configured destination without inserting the developer's hardware into a fresh profile. Keep other users' mappings and later deletions intact; a missing destination must not consume the alias migration before a real mapping exists. Check both fresh and existing profiles without sending an audio-route command.

## Previous music state on explicit video resume — 30 November 2026

- The browser bridge owns the exact video's earlier co-play choice. Same-source music changes while that video is paused update current evidence without replacing that choice. Changes while the video plays establish the next choice; uncertain history or a replaced source stays unknown. Allow leaves current music alone and never restarts an old track.
- H Chat consumes only the same confirmed Play's bounded context and freshly verifies Spotify's process lifetime, track fingerprint and playing state before one directional Pause. Passive snapshots and this write share the existing native reader and serial owner; provider changes invalidate already-issued work without adding a poller or a second Automation permission.
- Agent Flow's portable protocol files are the editable wire and identity originals. Import their explicit commit and hash with `scripts/sync-video-music-contract.py`; generated Swift constants and synthetic fixtures are derived inputs, not separate editable specifications. Actual injected app/control checks cover the common speech/Home/control owner, legacy/off behavior, dead bridge and one Pause; they do not prove physical playback acceptance.

## Voice Clarity: broader concurrent playback — 30 November 2026

- The user's original music condition also includes audio from other players. Core Audio's running-output property proves IO activity, not actual samples; keep Spotify's state/volume/route proof and use a separate unmuted same-output level check for other playback. Exclude the verified Codex helper and H Chat so Voice or the app's replay cannot prove its own background condition. The callback writes silence, never replays the other sources, and keeps only anonymous recent nonzero-level evidence.
- Reuse the existing engine's exact object ownership, callback watchdog, physical-input exclusion and staged cleanup for both purposes. The level-only purpose refuses a processing route and is never muted; the processing purpose refuses exclusions. Bind their reports to independent revisions and expire both stale route evidence and older level evidence.
- A silent check does not establish denied permission. Carry the existing conditional system-audio hint and setup/cleanup outcomes through Settings, including cleanup while switched off. Physical permission and playback acceptance remain separate from injected engine/controller checks.
- Date nonzero samples in the actual IO callback using the bounded Core Audio host clock and retain that timestamp atomically. A delayed watchdog must not renew old samples by dating a consumed counter; the focused delayed-consumption fixture reproduced that bug before correction. The clock-domain check and future/stale/fresh callback cases run without opening audio IO.

- Pointer-based history and phrase feedback (30 November): `reserveSpeech` raises Home without activation before Back/Forward posts the Mouse auxiliary-button pair. Keyboard-frontmost therefore does not exclude Home covering the pointer. Reuse `PhraseWindowPresentation.yield` through the existing desktop reveal owner before that same expected-PID HID pair; preserve frame/focus, and never activate another app as fallback. The injected missing-yield counterfactual reproduced the source-level failure; the original receiving window was not retained, so this does not prove that old live command's target or effect.
- Recheck the existing speech/control permission after Home preparation and immediately before input posting. A reveal can cross an immutable action deadline even when the original admission was valid. The inert expired-during-preparation counterfactual must post nothing; no deadline, retry or recognizer timing extension is needed.

- Reused native reveal gates must preserve the running-app inventory's PID-only identity: an unbundled `pid:N` candidate is valid only when native bundle identity is absent, its explicit expected PID equals that same positive foreground PID, and any required URL still matches. A different/missing PID or present bundle cannot use that fallback. Keep this matcher in the real Home owner and test it in native app plus standalone contracts; do not restrict previously process-bound history to bundled apps.
- Pointer-based commands can reach any normal window of the verified foreground app. Yield Home below that app's backmost eligible window, and require readback below every current eligible window before sending; checking only its top window leaves a second window covered. Keep this in the existing Home owner, with exact PID, visible normal-window filtering and a post-order check for newly appeared windows. Do not move, activate or resize a target window to hide this ordering defect.

## Home priority and partial width completion — 1 December 2026

- Home has both a fixed SwiftUI section layout and the `HomeCommand` catalogue. Move a command in both, retaining its existing renderer, identity and editor. Ethan asked to raise his frequently used Switch audio and Switch app commands; the rotating diagnostic log is only a short sample, not a reliable long-term usage ranking.
- A successful width resize can be followed by an unreadable AX sample before the right-edge position write. Keep only a classified AX cannot-complete read pending within the same existing readback deadline; unknown samples, changed identity/input and revoked permission still refuse. The final positive pre-position read shares that deadline, and a native read returning late cannot authorize another write. Keep both setters one-shot. Injected regressions prove this failure path, not the original incident's exact triggering guard.
- Width diagnostics log the first native attribute error and a total count, plus numeric AX/painted frames and distinct input/owner/permission refusal stages. Do not let a transient read flood the bounded diagnostic history or infer a precise cause from a generic unconfirmed result.

## Successive commands inside one recognition context — 30 November 2026

- Text highlighting proves a phrase match, not direct-command admission, a durable receipt, event submission or a played cue. Preserve these separate boundaries in diagnostics and tests. A retained transcript is the final context, not the original sequence of recognition updates or word timings.
- An earlier complete direct command must not become ordinary prose blocking the next one. Derive command-chain boundaries from the current enabled phrase configuration and actual argument parsers; commas alone cannot clear negation, quoted examples, incomplete arguments or chat-title ownership. Preserve once-only occurrence/revision identity and the existing native action-time guards, without adding silence or retry delays. Fixed Voice commands belong to these boundaries too: excluding Start made the first Show Live Transcription request in a saved opening fail direct-context admission. A Half/Wide preset can end at a validated next command, while “half baked” and qualified prose still fail. Resolve chained preset candidates backwards against existing complete matches, not punctuation or a new timer. Include a validated repeat count in the completed boundary, so “two times” cannot become unrelated left context for the following command.
- A caller taking one boolean result can discard later occurrences already consumed by its detector. Next Track, music, Show Voice and Show Live Transcription must use the existing collected occurrences, retaining the matching phrase index and range for each receipt. A hesitation in earlier speech must not poison a later navigation request, while a real speech gap must not erase its quoted or negated lead-in.
- Apply that hesitation guard after the latest validated complete-command boundary too. A configured earlier phrase can itself contain a reference word, such as Next Track configured as `Say next`; its completed words must not turn `um go forward` into a quotation. Keep the actual `I said um go forward` negative in both pure and full callback-pipeline fixtures.
- Test the real listener callback through GateModel admission, receipt, injected native event posting and injected sound playback. Native sender-only checks do not cover speech admission. Use an isolated app profile and inert transports; never replay a user's historical navigation to prove the fix.

## 2 December 2026 — Transcript match reuse and capture-first meter

- Keep phrase match results independent of accepted-command colouring. A mark-only update needs no new matching. A changed transcript can reuse each pattern's unchanged prefix, resuming with that matcher's own maximum span plus following-word context, before a crossing greedy match. Whole-suffix argument/width filters and custom whole-utterance ownership retain full scans. Full-rescan parity covers append, rewrite, deletion, punctuation, dictionary/config changes and accepted prefixes.
- The 4096-frame recognizer input chunk takes256ms at16kHz. Meter the existing raw first-channel callback before that unchanged batching; keep the same accumulator/one pending latest-value UI task. Synthetic16k/48k checks proved100ms publication and byte-equivalent recognizer buffers. Native NSAnimation can smooth a short display fall locally; direct attacks and explicit cancellation preserve new peaks. A zero-duration animator proxy still deferred the immediate setter in the actual native fixture. No live-input latency or CPU claim follows from offscreen timing alone.


## 2 December 2026 — Preserve command outcomes and native notification stops

An expired captured command must retain the existing deadline and stay unsent/silent, but its accepted occurrence still needs the normal failed-before-dispatch receipt and Last Command result. Keep the claim durable so a later revision with a fresher clock cannot replay that old occurrence. Exercise the actual listener callbacks, journal and inert sender, rather than only the matching highlight.

The shared phrase scan can grow each candidate once while preserving a full exact spelling before a shorter dictionary alias. An exact match that fails acoustic timing must not fall back to that shorter alias. Compare complete match ranges against the original scanner, including custom dictionaries, inverse prefixes, changed-span bounds and timing negatives, before treating a performance result as behavior-preserving.

A negotiated, accepted notification speech-stop is a terminal request to its exact native speaker. Later generic client/owner cleanup must not overwrite cancelled/user-stop-speaking before that reader sees it. Preserve only that accepted stop outcome; ordinary cancellation remains a hold release and never becomes a new playback-stop authority. Test the serialized original status after canonical client cancellation as well as late audio completion.


## 2 December 2026 — Retry release transport without weakening published-byte checks

A published package can be intact even when a later download fails with curl HTTP/2 protocol error 92. A subsequent green workflow does not itself prove that transport path was repaired. Keep GitHub downloads on HTTP/1.1 with bounded all-error retries, and retain the existing pinned digest, checksum and byte-equality gates. A tiny loopback server can prove recovery after a truncated response, bounded refusal for persistent truncation and rejection of complete but corrupted bytes without publishing or downloading a real release.


## 2 December 2026 — Paged transcript history and explicit origin navigation

Ethan now wants to scroll back through earlier saved transcripts to the beginning. This supersedes the 8 November current-batch-only display restriction; recognizer reset/quiet boundaries remain unchanged. Page the existing archive rather than creating another history store. Share each recognizer context’s UUID/start with the existing writer only when its first words arrive, so an in-flight saved replacement and the live view cannot become duplicate contexts. Preserve the Save transcripts setting and existing archive protocol.

Keep one contiguous native reading window. A truncated live tail cannot retain an earlier context before its missing prefix, because that internal gap would be unreachable by edge paging. Protect visible character positions, not every chunk in their document; a long context must still allow trimming its opposite edge. Preserve selected text and a mapped plain keyboard position, but a plain caret must not retain offscreen pages. A cancelled read may retire only its own task identity.

Native reflow can precede frame notifications. Retain the last real character/screen anchor and guard layout notification re-entry; compare the same character at its attainable scroll position, rather than demanding the same first word after line wrapping or an offset beyond the new bounds. Real offscreen NSTextView/NSScrollView tests cover prepend, selection, keyboard position, near-bottom following, delayed reads, resize, oldest/newest pages and long Unicode contexts. They do not establish installed physical interaction or microphone latency.

The notification panel may outlive the coordinator’s shown pointer during its finite ending display. An explicit Open chat click therefore binds the rendered event to the existing retained Session.thread, independently of reply/send authority. Reuse the verified current Codex owner and exact deep-link opener. Keep display-event identity separate from automatic-arrival navigation, and test that clicking changes neither the typed draft/status nor send count, including after heavy reply state retires.


## 3 December 2026 — Measure the meter without changing its drawing path

Keep the first existing microphone callback clock for each RMS window, its completed reading clock, the MainActor publication clock and the native bar display pass separate. A late retained frame after window reveal cannot by itself prove a renderer stall; retain it in an explicit separate summary. These timings do not establish physical device or screen latency.

Observe AppKit's normal `viewWillDraw` while preserving NSLevelIndicator's native drawing method. Keep fixed scalar summaries on the existing meter and expose them only through the existing diagnostics read; add no capture, publisher, poller, timer or parallel log. Synthetic clock/native tests, exact numerical RMS parity and a full isolated app read-only diagnostics round trip qualify this instrumentation, not real focused/unfocused responsiveness.


## 3 December 2026 — Bound the meter window and native fall together

Installed passive measurements separated about89ms accumulating the meter's100ms RMS window from about15ms delivering its reading to the unfocused native bar. Shorten only that meter window to50ms, sharing one interval with its finite native fall; retain immediate attack, peak hold,48dB/second release and the unchanged4096-frame recognition path. Actual16k/48k synthetic callbacks prove the earlier meter update and byte-equivalent speech chunks.

Qualify the GUI cost separately from audio capture: the bounded M1 offscreen native bar/transcript fixture measured about2.84%ofonecore at10Hz and4.43%at20Hz. That is a small measured UI cost, not zero extra CPU or proof of live M4 foreground/background latency. Keep installed measurements and physical-screen limitations explicit.


## 3 December 2026 — Temporary scrollback and an explicit live reset

Ethan clarified that scrolling back is temporary. Retain active scroll/selection and the existing paged archive, then return to the newest words after ten seconds without reader activity only when new transcription is waiting. No new words means no forced return. Keep one cancellable check, reject retired page/timer callbacks, and trim the returned view to the newest whole-piece tail; recognition and archive retention keep their existing owners.

Home Refresh first resets the transcript view and returns to its actual bottom, then composes the existing guarded Voice-status refresh. A busy Voice action may refuse its status read without disabling this view-only reset. The native reader and meter remain independent of command admission and capture.

The actual native fixture drives the return clock rather than sleeping: 182 reader checks, 922 policy assertions and 70 native checks passed, with 184 isolated app methods and the complete maintained script separately passing. Installed 1.9.51/1201 manual checks observed a natural idle return plus an isolated 2.729-second older-pages→Refresh sequence; the app's reason=refresh event confirmed 37,180→13,180 UTF16 with the native scrollbar at 1. An earlier reduction was correctly attributed to an idle return before the first click; do not infer a button's effect solely from before/after text when another path can reset the view.


## 3 December 2026 — Suspend optional hidden rendering, retain listening and bounded history

Use AppKit's actual window occlusion and hide/minimise lifecycle for Home's optional display work. App focus is a different fact: a visible unfocused meter must remain responsive. One event-driven window observer can gate both the existing meter subscription and native transcript rendering without a timer, another capture path, or a process-sleep override. Keep the current real meter value and lightweight unsaved transcript contexts; skip hidden styling, layout, history reads and idle checks, then catch up once when shown. Retain hidden Refresh intent until reveal.

A frozen native character anchor cannot protect a hidden follower's old context indefinitely. Its ordinary bounded newest window must still trim; an actual native many-context regression reproduced115059UTF16 before correction. Reuse the unprotected newest-tail update for a hidden follower and retain anchor protection for an actual reader. Parent transcript/status publications also must not rebuild the hidden meter snapshot; the existing Home Equatable boundary is part of that regression.

The first actual native/app run passed184selected app methods and48hidden checks; final affected native checks passed49hidden plus70history checks after the bound correction. These qualify source behavior, not installed CPU savings. Natural-input CPU intervals must retain their visibility and workload limits; a2-second stack sample cannot attribute the entire process cost to a visible meter or rule out recognition work.


The signed1203 installed check verified398normal input-level publications with no foreground or background native bar display pass while Home was hidden. A visible unfocused interval recorded354background display passes, and the same Home caught up on reveal. Keep those native display-pass counters distinct from physical screen latency. Finite natural-input CPU intervals were23.82%ofonecore visible and8.13%hidden; do not turn unmatched speech workloads into a guaranteed percentage saving.

Native AXRaise of the exact existing H Chat window can show it without changing the selected Codex chat or app focus. For a hidden app, a supported Home open may activate H Chat; normal Hide followed by owned-window AXRaise restored the same nonhidden Home with the original foreground and geometry. Verify the actual before/after lifetime/window/input/focus rather than assuming an open dispatch was harmless.

### 3 December 2026 — Mac input command configuration

The spoken Switch input command selects the native default-input property. Its destination follows the existing Command microphone by default; an optional separate choice and priority list reuse MicrophoneInputs, its UI and its existing device notifications. Do not hardcode personal hardware or change the command-capture choice when editing this destination. Explicit disconnected devices refuse; priority entries use the existing first-connected/system-default fallback. Native write success requires the same device UID plus readback, and an already-selected input is a no-op. Keep call-specific microphone overrides separate from the Mac default.

## 4 December 2026 — Personal window commands

- Ethan explicitly wanted the Codex width presets as personal Custom Commands. A request to configure his own spoken script must not become a new built-in Home command for everyone. The 29 November request already said custom commands; the later built-in implementation lost that scope.
- Preserve existing native window ownership, physical-input and final-frame checks when exposing them to a personal script. Width and height are independent: full height fills the usable screen outside the menu bar and Dock, while tall uses three quarters. Retired built-in phrases must no longer reserve the same custom phrases.


## 4 December 2026 — Reply expiry and missing volume words

- Preserve only fresh unclaimed configured wake-prefix recognition at the unused Reply timeout. The timer still expires normally; the unchanged command detector decides any later completed wake. Actual/pending/typed Reply, pre-announcement words, echo and every other cancellation retain their reset. Opus identified the timeout edge and the misleading warning on an intentional wake handoff; the latter now shares the quiet No reply outcome.
- The actual missed volume recognition was “I got volume plus fifteen”, with the configured Set prefix absent. Do not silently add that past-tense wording as execution authority or replay the old relative change. A finalized unclaimed volume amount can show Not run and a fixed-label diagnostic without a command receipt or cue. This improves feedback only; it is not proof that recognition of the natural command was repaired.

## 4 December 2026 — Qualify signing access separately from native compilation

The immutable startup/context batch compiled on the M1 MacBook Pro in127.01s, but its first nested Developer ID signing operation returned errSecInternalComponent. A listed valid identity was not proof of usable signing access. No Keychain change or retry followed. The existing normal local pipeline then compiled the same source in140.81s and signed/installed1.10.7/build1214; capture resumed, the same observed active Voice call and all saved routes/settings/Home were preserved. Keep compiler, signature, installed readiness and natural command/new-call acceptance separate.

## 4 December 2026 — Named microphone pairs and successive custom scripts

Switch input now owns a prefix and a saved list of spoken names bound to exact microphone UIDs. Keep bare input’s existing command-microphone/priority setting separate; an unknown, incomplete, conflicting or disconnected name must never fall back to it. Opening/editing the list does not select a route. Home starts with Start Voice Phrase; the latest user correction puts audio/input/app lower.

A completed custom command previously suppressed a later quiet-final command in the same recognition context, and a running script dropped a distinct second command. Keep acoustic final identities and unemitted ranges, then use the existing durable speech reservation/scheduler with one serial custom-process group. Recheck the saved script and original first-dispatch expiry at execution; do not raise Home before a window script. Exit zero is Finished/Sent, not proof of its external effect. Keep built-in repeat totals distinct from custom feedback. Full portable checks and99 actual isolated app cases passed, including ordered harmless processes, stale/no-launch, nonzero exits, existing video-repeat totals, input persistence and dark/light/narrow UI renders. Real saved-script/window and microphone acceptance remain separate.

## Bambu Studio spoken-name resolution (4 December 2026)

A direct Show/Open request must resolve an exact installed name or app spelling. Bambu Studio can be transcribed as Bamboo Studio; its bundle identity is com.bambulab.bambu-studio. Add portable names through the existing append-only AppNameSpellings upgrade, retaining explicit empty/deleted overrides and alias conflicts. The detector/resolver fixture reproduces the old refusal and covers both names, Show/Open/Switch forms and mention/negation guards without native app actions. Managed Mini:17 focused,340 desktop and190 spelling checks passed. Real native activation remains a separate acceptance check.


### 2026-12-04 — Named input fallbacks, plural forms and agent startup

- Keep per-name microphone fallbacks in the existing device phrase pairing, with exact UIDs and the shared MicrophonePriority editing rules. A USB dongle and a Bluetooth headset with the same marketing name remain separate devices. Editing never changes the live route. — Claude Opus 5.5
- Generated plurals are derived spellings, not another saved phrase store. Respect explicit spellings/deletions, global alternate-spelling choice, other command owners and exact custom-script phrases. Their editor caption must use those same conflicts. — Claude Opus 5.5; caption reconciliation GPT-6.1 Sol
- An MCP client closing stdin must not erase the response to already-submitted work. The initial two-second EOF grace ended before the existing mailbox's accepted-receipt boundary; an actual stdio/private-mailbox fixture reproduced a completed handler with no client receipt. Drain admitted bounded requests through their existing boundary, without a new grace timer or retry. Found and fixed by GPT-6.1 Sol.
- Bundle agent guidance from its canonical resource and the public project AGENTS.md from its own source. Include the full public AGENTS text in startup/discovery and expose it separately; never read private global instructions for an MCP client. Startup text is offered to the client, which decides what reaches its model. — GPT-6.1 Sol

- The named-microphone validator must preserve both word-prefix conflicts between names and compact-prefix conflicts between expanded commands. A sorted active-prefix chain replaces both quadratic scans without changing their destination ownership rule; retain the original all-pairs implementation only as an offline parity oracle. The supported 2,000-name case exposed the cost on a worker, rather than attributing ordinary runtime CPU to it. Found and fixed by GPT-6.1 Sol.


## 2026-12-04 — Preserve unfinished device phrases over a measured recognizer pause

- The neural recognizer can re-prime between words while the microphone remains continuous. Resetting every phrase detector at that boundary discarded an unfinished configured device command, even though line breaks inside one recognition context already worked. Carry only an exact, direct, unclaimed speaker or named-input command prefix into the next fragment, using aligned word times and the actual capture clock. Discontinuities, Reply, source/device/model changes and configuration changes still invalidate it.
- Waive only the measured quiet at that one junction, capped at the recognizer's existing threshold; retain the command's overall duration budget, negation/mention rules, fresh-fragment receipt and once-only ownership. Already accepted bare input commands cannot later become a second named command. Other command families and resets retain their existing behavior. Pure and actual app fixtures qualify matching/admission; they do not establish acoustic recognition or a physical route change.

## 5 December 2026 — Completed custom-command admission owns its finalization credit

- The listener publishes ordinary `onFrame` before completed custom utterances. That ordinary callback consumes `finalValueFrame`, so using the shared flag to grant a completed custom utterance its existing Nemotron finishing pause can expire fresh commands. The reported width-script receipt failed before launch with2.04seconds of word age and zero credited pause; no native resize was attempted.
- Retain that same existing pause credit for completed timed custom utterances independently of the already-consumed general flag. Keep the captured-frame horizon, excess word-age rejection, exact script/phrase ownership, Reply guards and serial scheduler. No new wait, live deadline extension or historical replay is needed. Exercise the actual TimedCustomSpeech emission owner before the listener/GateModel callbacks in fixtures; directly injecting a second completed utterance bypasses the real once-only producer. Harmless app fixtures qualify admission, not the user's actual window effect. Found and fixed by GPT-6.1 Sol.

## 5 December 2026 — Plural speaker and microphone names

- “Switch audio headsets” was recognised with no command because Plurals covered only the prefix’s last word and deliberately excluded destination names. A later singular success is not evidence that the plural works. Derive regular plurals of saved speaker and named-microphone names behind the existing per-command Plurals flag and alternate-spellings switch. Add them only to derived copies, never to saved names, after exact names, other owners, Custom Command phrases and ambiguity checks. App names stay exact. Found and fixed by Claude Opus 5.5.
- Default-on choices must read a missing value as on: use a tri-state read, or an opt-out ID set for a growing command catalogue. Never use a plain boolean read that turns missing into off, and never store both forms. Added Codable fields need `decodeIfPresent`, because synthesized decoding ignores property defaults. — Claude Opus 5.5
- Extra exact phrases multiply the matcher's per-update scan cost. For exact, plain-ASCII phrases, stopping once the candidate is no longer a byte prefix gives the same result, with a full-scan parity oracle in the tests. Measure the detector hot path before adding generated forms. — Claude Opus 5.5

## 5 December 2026 — Complete timed speaker restore before its short alias

- A recognizer frame with word times let bare Unmute reject the trailing speaker word, consume that audio span, and suppress the complete Unmute speaker request. Untimed detector tests passed because their occurrence identity did not overlap audio spans. Prefer a complete already-matched speaker restore over its own bare prefix within the same update; retain earlier consumed audio, negation, mentions, final-only bare forms and the direct-toggle policy. Add word-time, revised-frame, actual app receipt/handler/status checks rather than relying on dictionary/highlight membership alone. Found and fixed by GPT-6.1 Sol.
- New Custom Commands may own a generated plural, as existing saved commands already do. Save-time validation must still reject literal built-in phrases, saved spellings and device names, including the existing generic Switch app prefix. Compare against non-generated forms only at save time while retaining normal reservation/argument ownership and cached recognition. Found by Claude Opus 5.5; fixed by GPT-6.1 Sol.

## 5 December 2026 — Explicit warm local updates

- Prepare the selected neural model only for an explicit update, in the verified staged helper that will be renamed into place. The existing GUI remains the sole microphone owner; the helper receives frames only after the old GUI's actual kernel exit and authenticated adoption. Ordinary startup keeps its direct backend when no valid ticket exists. Standard Sparkle updates remain separate.
- Keep a cancellation connection alive through authenticated consumption, EOF and native process-exit confirmation. Sending Cancel then immediately closing can make Darwin's peer token unavailable before the receiver authenticates it, leaving a reserved helper alive until its lease expires. A deterministic native probe and the signed helper/controller fixtures reproduce and cover this. Unconfirmed retirement retains the owner, receipt and executable; normal Quit refuses before capture cleanup. Found and fixed by GPT-6.1 Sol.
- Claim the capture boundary atomically only after all captured audio has completed its command callbacks, with no unfinished device phrase or owned action. Record native uptime at handoff and the new first buffer to measure the callback gap precisely. Whole-second diagnostic timestamps cannot support millisecond gap claims. Component RPC/model parity and efficiency measurements do not replace signed whole-app handoff, capture-owner and normal-operation measurements.
- `HControlMailbox.submit` deliberately returns a claimed, intermediate `accepted` without a result after three seconds. A longer request expiry does not change that boundary. Reuse the canonical read-only MCP `hchat_result` for the exact existing request and native mailbox events, rather than treating progress as failure or submitting another preparation. Native pending/final, lost-wake, expiry and ownership fixtures cover the installer transport. Found during installed preparation by Codex.
- Reservation does not stop the microphone. Keep its model/transaction/trust checks separate from actual Quit's quiet, fully committed capture claim. An input buffer can invalidate a readiness snapshot while an async reserve completes; observe existing commit callbacks under the original Quit expiry and make the claim plus quitting admission synchronously there. Stop/cancellation/expiry must release the waiter without capture; normal listening has no pending observer or expiry task. The historical arm refusal did not record its exact failed predicate, so the timing mechanism is a source-level risk, not a proven attribution of that event. Found and implemented by Codex.
- Installed M4 Max acceptance exercised an armed `canHandoff=false` advisory followed by one successful event-owned Quit. The same prepared worker and executable inode survived the staged rename, the old GUI exited, and the H Chat capture gap measured3.050seconds from native handoff uptime to the new first buffer. A quiet30-second visible/unfocused interval measured7.79%ofonecore for GUI+worker versus6.45%in the earlier direct-backend interval; the natural workload was uncontrolled, so this is an observed comparison, not a causal overhead guarantee. The GUI's neural allocation was zero, the worker retained the selected model, and it owned no active microphone. Hidden/active-speech CPU and natural spoken acceptance were not measured.
- After the staged helper is renamed into the installed app, `ps` can retain its old launch-path text while native `proc_pidpath` resolves the installed executable. Bind mapped source/retirement to the native path, incarnation and inode, not cached command text. The real installed handoff verified both representations. — Codex

## 5 December 2026 — Sparkle can replace the app during a local Quit

- An older H Chat returned `waitingToInstall=false` while its Sparkle Autoupdate process was still running. Normal app Quit completed, then Sparkle changed the installed bundle from build 1186 to signed build 1187 before the local swap. Check the installed bundle's own Sparkle installation helper before Quit and keep the post-Quit bundle identity check. If the bundle changes independently, verify and launch the signed app that actually landed, then take a fresh baseline before retrying the intended update. Never replace the new bundle using the old transaction's assumptions. — Codex


## 5 December 2026 — Recognition boundaries apply to the full command inventory

The 4 December request covered phrase commands generally. Its shipped implementation and accepted tests preserved only speaker and named-microphone prefixes during a measured pause. A subsequent two-minute model rollover separated an observed Spotify prefix from its amount. The first attempted repair covered value commands only. Both approaches left other command owners outside their tests.

Keep recognition text and archived batches faithful to the provider. A bounded command-only view can retain qualified unfinished words, direct-context protection and once-only reservations across a continuous provider reset. Use the actual captured input clock and fresh final word for receipts. Protect quoted speech, notification ownership, real data gaps and completed relative actions. Leave history alone when the provider omitted a required word.

Qualify internal word splits against the active Home inventory, saved phrases, names, value arguments, custom finals and notification controls. Compare identical unsplit and split inputs through actual owners. A detector match, an isolated scheduled action, an installed running build and naturally recognized speech are separate observations.

Before classifying a scheduled rotation as continuous, drain the provider’s actual buffered audio and publish its old-generation words and timings. FluidAudio’s Nemotron variants expose a timed finish. Parakeet’s destructive finish clears token timings, so complete its final overlap window through its non-clearing SDK drain and read the real tokens. Decoder padding cannot extend the capture clock or create an utterance end. A standalone recording listener still resets its custom grouping when its own provider batch changes.

When bounding long recognition batches, keep the nearby words that ordinary command detectors use for negation, quotation and direct address. Never silence the fresh side of a rollover merely because earlier unrelated narration was trimmed. A verified Show chat title keeps its own real prefix and at least its first over-limit word. Preserve the actual latest capture time across empty rotations, and release that title after a genuine utterance end.


Configured commands share the phrase matcher’s compact spelling and saved-dictionary rules across a reset. Keep owners’ hesitation and mixed-command decisions intact. When trimming a long clause, retain whether its omitted lead contained a protected reference, and release that reference at the next genuine sentence boundary.

A fresh value or repeat suffix may revise the original receipt under its existing policy. Keep the actual acoustic gap for repeat counts and retire a changed relative amount without applying it twice. Quiet after rotation can still complete an unclaimed pending command on its original clock. The special End spelling belongs to a whole genuinely finalized utterance, including its verified start and Apple’s real final segments.

Parakeet can report a genuine word at a single timestamp. Preserve that native timing through a reset and use it to measure repeat gaps. A transcript arrival estimate of the same shape supplies no acoustic evidence for joining generations. Native fixtures exercised the common dispatch path and an in-memory Spotify player. They cannot establish physical speech recognition or playback on an installed computer.

A failed continuation keeps the old utterance start unknown until an actual native end proves where the next one begins. Retain the punctuation following an Apple final, including an opening quote before split “pie chart.” An expired captured frame also breaks utterance-start authority even when the next sequence number is consecutive.

For a native-EOU Parakeet custom command whose last word preceded rotation, require a fully aligned stable retired decode and the original measured quiet. Resumed speech cancels that quiet completion. The provider's artificial flush never creates a native utterance end.

Treat word positions inside an editable hypothesis as a fallback for occurrence ownership. When both observations have real word times, compare their original capture ranges. A transcription edit can move a genuinely fresh custom command onto the old positions of an earlier built-in. Qualification compares identical partial updates, since a single coalesced result can legitimately differ from an earlier incomplete hypothesis followed by the final result.

The same native point provenance reaches each fixed, app and value detector’s occurrence memory when long context is cropped. Count attachment always uses the original capture spans across each rotation. A measured quiet waiver for matching the command cannot shorten the scheduler’s repeat-count gap.

Apple can finish a generation with exactly the words it already displayed. Publish their native spans at retirement. A genuine earlier segment final only closes the aggregate when it covers the current tail. A one-word repeatable command can occupy one native timestamp. Preserve that timestamp to relocate the same scheduler request after old words are cropped.

A command that was already pending when recognition rotated can earn its original two-second quiet allowance at any live sample rate. Charge excess word age against the current frame deadline, and cancel quiet settlement if speech resumes before fresh words arrive. Store native final punctuation in the same newline-normalized form used by the logical command text so the following utterance keeps its verified start and opening quotes.

## 6 December 2026 — Natural pauses inside unfinished commands

The earlier all-family reset repair retained the ordinary 1.5-second internal word limit. A requested one-to-two-second pause therefore needs a shared physical-gap rule as well as reset continuation. `CommandPhraseTiming` now supplies that rule to the ordinary matcher and notification controls. Exclude only the extra measured silence from the existing articulation budget; never add natural-pause and reset credits together or extend the captured-frame deadline. Completed commands, optional repeat counts and the ordinary bare-app settle retain their own completion rules.

A real provider utterance end can arrive before a required value. Only an unanswered, uncancelled prefix with a trustworthy original endpoint can reopen for fresh words within the physical gap. Test the actual end callback for each backend, not an equivalent-looking text update. Apple custom segments similarly need the whole saved literal and original acoustic ranges; a suffix alias, earlier completed segment or claimed word must not replace or replay it.

App names can contain another command's words. Reuse the same app detector for provisional ownership and actual dispatch, including saved spellings, compact names, physical gaps and direct-address checks. Reserve a conflicting prefix only at the same start. Keep pending installed-name lookup distinct from selecting a running alternate: an installed exact primary still wins. Verify the actual selected bundle identity, not just an `app` receipt. An accepted app word cannot later seed a chat-title command; an independent fresh title remains eligible. An unknown explicit app name must retain the same bounded ownership during the existing settle as afterward, so an early provider final cannot turn it into chat navigation; share the actual fallback eligibility checks, while preserving bare-name misses.

Native tests cover the Home inventory, actual provider callbacks, once-only dispatch, custom aliases, app/title arbitration and original admission deadlines with injected effects. Use an internal-disk disposable profile for small clock-sensitive test files even when compilation uses external scratch: slow fixture file I/O can consume real deadlines. Synchronous fixture clocks do not alone prove asynchronous expiry; retain separate production-deadline checks and report physical recognition as unverified until observed.

## 2026-12-06 — Output commands, repeat ownership and unavailable audio features

A saved per-output executable replaces native selection unless the destination explicitly requests a follow-up. Keep its literal arguments, bounded process result and optional exact JSON state separate from physical audio verification. Reject the initial expired request before launching; after an admitted executable succeeds, complete its explicit route under that route's own bound instead of reusing the initial speech deadline between two effects. A failed command never permits a fallback route. Queue the saved command definition with the occurrence, and serialize typed and spoken output requests through the existing owner.

Repeat revision checks belong to the accepted occurrence, including its original alias policy. A later detector match can expire before creating another scheduler record, so a mutable last-admitted alias is insufficient. While Show Chat protects its title, preserve the earlier punctuation-bearing prefix for the preceding repeat's eligibility check; empty text incorrectly cancels it, while skipping every recheck misses revised negation. Keep real occurrence clocks and exclude the protected title.

Unavailable audio features require an effective owner gate as well as a hidden view. Retain saved choices without allowing old true values or programmatic assignments to create processing while the build flag is off. The input Sound Isolation effect, Codex output Voice Clarity equalizer and external audio relay are separate owners. Native process taps do not inherently require a driver, but an unexpected physical-input callback must still fail closed; existing metadata does not establish a safe HAL repair.

A global Start key can remain uncounted by the input-event counter. In that specific no-change case, hand off the actual reading instead of an assumed extra key. Keep all subsequent input comparisons strict: forgiving a one-key shortfall can admit real typing during speed inspection. A genuinely late own key is still indistinguishable from new user input and follows the existing interruption path.

Background tooltip visibility uses NSWindow.allowsToolTipsWhenApplicationIsInactive on H Chat's own windows. A finite invisible-window check proves the native flag and preserves focus, not a real hover or the historical cause of missing help. Keep ordinary settings controls' help coverage separate from rendered and installed interaction acceptance.

## 2026-12-06 — Literal music phrase matching, first local batch

Ethan explicitly rejected sentence, opener and surrounding-word inference for matching commands. The first local batch applies that literal policy only to the shared Play/Pause Music detector. An immutable StandaloneWake policy survives resets and count revisions; other command owners remain unchanged for the broader repair. Configured phrases in quotation, negation, ordinary discussion or captured playback can therefore issue the same single hardware media action. Do not silently retain old music mention/negation expectations as safety requirements.

Keep configured matching, real timing within a phrase, original occurrence identity, duplicate recognition revisions, title/Reply ownership, complete counts and unknown-delivery refusal separate from sentence inference. Tests/PoliteCommandOpenerTests.swift drives the actual combined ordered music matcher and inert scheduler. The same compiled fixture reproduces the former behavior with ORIGINAL_SOURCE; no real key, microphone, route, app or Voice operation is a test prerequisite.

## 2026-12-07 — Literal matching across command owners

The all-command repair supersedes the music-only policy seam above. Match complete configured phrases throughout the recognized stream; sentence punctuation, opener lists, quotation, negation and surrounding conversation are not intent filters. Preserve explicit title/Reply ownership, complete parameters, real required-word timing and occurrence identity. Tests/CommandRegressionTests.swift and Tests/AgentControlIntegration/CommandRegressionIntegrationTests.swift own the registry-derived pure and isolated native coverage; scripts/test-command-regressions.sh validates the native zero-effect receipt rather than treating process exit alone as proof.

Longer complete claims own overlapping shorter commands; aliases for the same action or exact device target must not introduce a wait. Preserve measured audio provenance across revisions: genuine native point timestamps are valid, fabricated arrival times are not. Decode progress can release an unfinished competing phrase without adding a wall-clock timer, but its existing finalization credit must reach the original scheduler frame rather than silently expiring an otherwise accepted command.

App names and saved custom commands need their own ownership and finality rules. Clip shared sequence boundaries to the receiving detector's scan, resolve a real catalogue name before consuming embedded command words, and retain the original app-name settling interval. A custom script awaiting its genuine final result must not delay a separate ready built-in command. Tests/DesktopCommandTests.swift, Tests/ValueOwnershipTests.swift and the native registry fixtures cover these boundaries with inert handlers; they do not prove real window, media or Voice effects.

## 2026-12-07 — Native test-product layouts across Swift builders

The hosted Swift 6.3.3 native builder compiled the command tests successfully but emitted HelloChatPackageTests.xctest without Info.plist. The local SwiftBuild engine emits AgentControlIntegrationTests.xctest with matching metadata. Requiring the latter layout for both stopped the release before any native case executed; this was a launcher failure, not a failing command test.

scripts/command-test-product.py accepts those two exact real owned arm64 Mach-O bundle layouts, with missing metadata allowed only for the package-named native product. It refuses malformed metadata, symlinks, app executables, multiple known products and unknown fallbacks. The same four-method disposable-profile gate passed all 199 fixtures through both actual local builders. scripts/test-command-test-product.py keeps the layout checks in the normal pure suite; neither selecting a bundle nor these metadata tests proves an installed app outcome.

## 2026-12-07 — Preserve argument roles across recognition resets

The displayed transcript is only the current raw suffix. Resolve parameter roles using the command context's existing measured, eligible prefix, then clip the finished styled runs back to that exact suffix. Keep this presentation-only: never extend admission, retain an ineligible prefix or infer a parameter from its text. Accepted app names and custom literals carry only their proven hidden words, validated against the joined prefix; a revoked or mismatched join removes those partial marks. An app name containing Show Chat owns that data before title parsing, so it cannot suppress a genuinely later command or its title. Custom literal words keep exact-phrase colour, including literal numbers.

The final pure highlight suite passed 1,121 checks. The isolated native gate passed all 205 inventory cases plus eight measured continuation rows, with required receipt counts and missing/wrong-count refusal checks; six speaker-owner and eleven combined Voice-owner methods also passed. Supplemental rows check start/cue/sink/outcome, fake-player equality and clean teardown. These are controlled text/clock/port checks, not installed UI or microphone acceptance.

A new neural-final fixture initially set utteranceEnded without the completed hypothesis that NeuralSpeech supplies in a real ended result. Correct that fixture's callback payload; do not relax production finality or add a timeout to make it pass. Retain earlier failures and bind qualification to the exact final source.

## 2026-12-07 — Installation date belongs to the installed folder

Last updated is a confirmed installation minute, never launch time, upstream build time or an old Quit timestamp. InstalledBuildRecord binds a private handover and confirmed record to the host, path, version, build, signed code and the app folder's volume UUID and file ID. A same-code replacement is a different installation; a restart keeps its identity. A disposable Developer ID-signed self-inspection bundle verified both cases without launching H Chat or touching a live session. An uninstrumented older build cannot originate the first handover, so its first replacement truthfully shows Unavailable.

Both the admitted warm-update target and Sparkle's own installation lifecycle supply the intended newer build. An early Download/Install selection is separate from an update already scheduled for Quit; a canceled download must not leave or replace that install intent. The next process still validates the actual replacement and timing evidence. On local APFS, incoming directory ctime is a measured filesystem event inside rename or swap, not independent proof after the syscall returns. The sleep-inclusive Darwin monotonic clock supports a fixed sample-skew check; elapsed days do not justify accumulating minutes of clock tolerance. Missing, inconsistent or cross-minute evidence stays unavailable. Tests/InstalledBuildRecordTests.swift runs in the normal test script; actual updater/UI acceptance remains distinct from the pure clock and signed-folder probes.

## 2026-12-07 — Pair fixture speech and call clocks before owner construction

The hosted combined Voice-owner gate caught a fixture that sampled its fake call start before filesystem-backed owner construction but sampled the supposed older speech afterward. Setup taking half a second could make that call genuinely older than the speech; the production newer-call guard correctly allowed it. Freeze the paired host and wall samples before construction, pass the captured host time through the existing speech fixture, and assert the actual timestamp ordering as well as the no-post outcome. One- and two-second delayed-delivery cases exercise the boundary without sleeping. The maintained eleven-method isolated Chat-owner gate passed after this test-only correction; no production guard or deadline changed.

## 2026-12-08 — A confirmed observation is not the first physical effect

An already-selected speaker can truthfully finish Confirmed without changing anything. Retiring its original dispatch deadline at that success let a later count revision make its first write after expiry and overwrite a newer output. Keep the existing success receipt and completed count, but carry the authority's actual launch state through `GateModel.finishCommand` to `RepeatedCommands.finish`. Real writes still retire capture age; cancellation and other command owners keep their existing handling.

The actual speaker-owner fixture retains the same measured occurrence, advances its injected clock past the original deadline, changes the fake route and appends a count. An observed-only success must preserve that changed route; a paired genuine first write must still permit its intentional repeat. Reverting only the three production propagation lines reproduced five failures. The maintained gate covers seventeen speaker methods and twenty-seven receipts, including independent lifecycle, cue and native-write counts. Running-message updates are progress, not start counts. No live routing is needed for this regression.

## 2026-12-08 — Native exit, restoration and recovery evidence

A local update committed the speech handoff and exited the original GUI normally, then failed before swapping the app. Its recovery reopened the unchanged old build. An obsolete original-PID check during preparation retirement then hid the earlier error. The first failed predicate was not retained; the observed sequence supports an exit-observation race without proving its exact internal error.

Keep exact-incarnation exit observation separate from the full strict process census. The latter remains necessary after exit and immediately before a swap. A recovery launch is an attempt until the restored signed app's new identity is verified; that identity may retire the old reservation without becoming the original or candidate owner. Retain the original error when recovery also fails. Wrapped subprocess messages can contain arguments even inside an ordinary RuntimeError, so new diagnostic rows and formatting fallbacks must not stringify arbitrary messages. Derive allowed fixed diagnostics from pinned runtime literals and retain only bounded type, phase, code site and numeric OS/process metadata for unknown errors.

Recheck the same own-operation timestamp after the final census: a bounded three-second read can otherwise carry a valid 14.9-second check beyond its unchanged fifteen-second limit. Injected tests cover the exact limit, late refusal and post-launch candidate failure through the maintained staging rollback. A separate two-child native kqueue check qualifies the kernel port only; it does not establish real GUI unregister/relaunch timing or installed warm adoption.

## 2026-12-08 — Small displays and shared-account native fixtures

AppKit can relocate a titled window requested far offscreen and fit it again on first show. A presenter non-repositioning test must start inside the real visible area, retain its ordinary NSWindow, and prove AppKit accepts the starting frame. A transparent, click-through fixture preserves focus while the same frame assertions still detect an actual presenter move.

Typed Reply's percentage height cap left a one-line editor when video and error rows shared a short display. Size its existing fixed rows, two-line editor and one scrollable reference line within the compact/display bounds. Deterministic short/laptop areas exercise the same layout owner; old sizing reproduces the clipped editor, while unmodified spoken and offer layouts remain separate.

Concurrent native H Chat XCTest jobs on one shared account exhibited carried preference rows and missing fake cues. Identical source passed with Fleet's exclusive admission, including the unchanged older-source counterfactual. This does not prove the interference mechanism. Preserve failed receipts, obtain exclusive native qualification before attributing these failures to production code, and do not weaken assertions merely to make a shared run pass. Pure checks remain independently parallelizable.

## 2026-12-08 — Keep prepared code available through failed-swap retirement

A real post-swap refusal left the prepared helper running while the original GUI was absent. Deleting the incoming bundle before restoring the original would remove the helper's recorded source before authenticated retirement. Reverse the exact incoming rename into its vacant journal-owned staging slot, restore the original, verify its fresh owner, and retire the exact ticket before cleanup. A temporarily busy restored app is a pre-dispatch refusal, not a sent cancellation; a separate retirement-only continuation must forbid another launch or swap.

The maintained staging tests check the same helper inode during resume and retirement, occupied and symlinked stage refusal, interrupted reverse rename, and preservation after uncertain retirement. The former deletion order fails those tests. The actual recovery restored the original signed build, retired the helper, closed the same journal and removed the transaction's temporary staging. It did not qualify the attempted newer build.

## 2026-12-08 — Process invocation and kernel image location differ after rename

Existing metadata-only CLI processes kept their original canonical invocation and full arguments when an app update moved the executable's inode into outgoing staging. The kernel-reported image path followed that rename. After unlink, an owned signed fixture kept running with a missing kernel path while its invocation remained readable. Requiring both paths to stay canonical after a controlled rename falsely rejects these processes and can also obstruct recovery.

The public `task_name_for_pid` and `task_info(TASK_AUDIT_TOKEN)` APIs allow fresh process-version observations. Native fixtures verified that the version stayed unchanged across rename, replacement and unlink, but changed on same-PID exec. Reacquire the task name for every observation, bind the boot identity, UID, start time, complete allowlisted role and independently verified signed code, and keep actual path failures explicit. Missing files alone never establish a trusted CLI or successful installation. The producer qualification is separate from integration of these facts into the installation policy.

## 2026-12-09 — Optional AX values and original recognition clocks

An ordinary Codex AXButton can expose a valid exact directional label and a successful empty AXValue string. Treat that secondary empty string as absent only for AXButton; retain contradictory value, checkbox, native owner and deadline checks. The exact native-shape fixture failed the old reader, and the corrected passive reader could read both channels without sending a key. A readable state is separate from a verified spoken mute effect.

Decisions needs the recognizer's original word times, not the command matcher's host rebasing or estimated pause credits. Carry the provider times separately through context rollover and notification adaptation, with distinct clock identities after reset. Missing native timing stays missing. Expired candidates must be refused before HTTP; a test should not require a request body for that case. Keep configuration samples explicitly free of audio/timestamp claims and command effects.

## 2026-12-09 — Typed drafts and uncertain spoken dismissal proof

A keyboard draft does not depend on continuous room-speech recognition. Bound the existing typed-mode dismissal context to the longest control phrase plus one context word while preserving native indices and pending revisions. Long ordinary speech must not cancel the draft. Malformed timing or a changed stable room word retires uncertain control proof and refuses its old words; it preserves typed text and permits a genuinely fresh confirmed Stop. Real owner, desktop, Voice and source guards still cancel as before. Test both long-context and invalid-recognition regressions at the actual coordinator as well as the pure Core.

An explicit panel Dismiss must stop that event's negotiated, currently announcing speaker as well as hide its UI. Keep this native stop request separate from accepted spoken controls, so a click creates neither a phrase cue nor a Reply. Preserve the request through native cleanup, but keep completed audio, generic cancellation and an already-claimed send separate; never cancel an in-flight delivery before its authoritative receipt. Found and fixed by GPT-6.1 Sol.


## 9 December 2026 — Zoom occurrence ownership and local-update readback

- Relative percentage zoom must use the factor the occurrence first inspected. A confirmed own successor supplies the last expected factor without changing the original factor, native proof or expiry. Serialize chained zoom commands through the existing scheduler so the next occurrence inspects after its predecessor settles. Missing or uncertain replies never authorize a retry.
- Bare numeric zoom arguments and explicit repeat counts have different owners. Preserve the command's saved Repeat count choice; turning counts off must not disable its percentage argument. Preserve existing custom-script and fixed-command priority when adding short stock aliases.
- A new continuation fixture also changes the strict receipt oracle: the nine actual argument-continuation cases must all run, and an eight-case mutation must fail. Keep general native and strict owner gates separate; default skips are not passed owner tests.
- `CommandVerification.revision` is an in-memory UUID created for each process. Installed-state comparisons must exclude that ephemeral identifier while still comparing enabled, configured and credential-unavailable fields and every persisted preference. A changed runtime UUID is not evidence that the Keychain key changed. Keep failed transactions and normal recovery evidence; never promote an unverified journal or replay its Quit.
- Before local version allocation, compare the real public build floor as well as the source and installed floors. An installed local build can be older than the public build from the same runtime. Record the public floor in source before signing its replacement.
- A fresh build cache need not redownload unchanged bundled models: verify the installed model with the maintained fetcher's `--verify-only`, populate the task-owned cache with those exact files, then let the normal fetcher verify the cache and package it. Keep all original pins and signing checks.

## 10 December 2026 — Adjacent command exclusions and existing ownership

- Per-command rejection words add a condition to the existing detector's revision authority; they must not replace the scheduler's fallback ownership check. A Forward occurrence later incorporated into a chat-title argument cannot gain extra repeats. Bare Back is separately an unfinished rewind prefix until its real completion, so it is not a valid unfinalized first-step fixture for that revision witness. Opus found the wrapper defect; the actual-owner Forward fixture passes after the shared-owner correction.
- Notification control finalization proves native stable words, not a genuine speech ending. Preserve that provenance through the existing timing adapter. Optional following-word exclusions may close on actual next words, genuine aggregate ending or the existing decoded-progress plus PCM quiet evidence, within the original command opportunity. No new recognizer, listener or timer is required.
- A pending Reply that becomes definitely excluded must retire its own pending confirmation/finalization request; otherwise its obsolete timer cancels the still-valid notification opportunity. Keep later independent controls eligible and preserve the typed-draft and spoken-body limits. The actual core and coordinator fixtures cover this lifecycle without live audio or a reply send.


## Relay playback volume targets

A playback relay can leave the default output on its loopback source while rendering to another device. Resolve an explicitly configured known provider's actual CoreAudio process input/output route for the existing volume writer; do not infer a route from its command name, a cached mode or process presence. Filter inactive and unrelated sources before requiring active-route identity. Freeze the process object/PID/lifetime and source/destination identity, and recheck them before property writes and readback. Keep the original first-write expiry and honest post-write uncertainty; native metadata is not atomic compare-and-set. Scoped injected native-reader cases and real-writer cases must stay distinct from a real active relay or audible effect. — GPT-6.1 Sol


## Notification command reuse — 10 December 2026

Keep the immutable Unicode token regex shared. Derive notification forms and ambient open-chat patterns in GateModel’s existing phrase-update path, with the same dictionary, alternate-spelling, enabled and custom-literal owners. Attempts retain their frozen command value. Test repeated reads without recompilation and immediate settings/custom reloads, including invalid files. The isolated constructor benchmark measures this work only; it does not establish total app CPU savings. — GPT-6.1 Sol


## 10 December 2026 — timing feedback belongs before admission

A complete saved custom phrase can be heard while its real ending is still pending. Rendering it only from `runCustomOccurrence` after timing admission hides that interval and every timing refusal. Derive current-frame marks from the existing compiled custom registry and actual `CommandEnding` decision, without adding those presentation matches to execution boundaries. Pending stays heard; measured continuing/preceding speech may show the existing orange refusal. A missing leading clock is not proof of a short gap. Once an occurrence is claimed, later speech cannot turn its dispatch into a skip. Retain exact occurrence/revision checks and the argument renderer; never let display work create a cue, receipt or replay. The affected native admission fixtures cover early custom text, both timing refusals, ASR/settings replacement, playing-video evidence and already-dispatched ownership.


## 10 December 2026 — complete chains and native word freshness

The20:47 incident held complete media commands inside the local ending rule until later complete commands or quiet arrived. The original8–11-second-old words then failed their unchanged dispatch horizon. Audio processing stayed live; this was not evidence of an effect queue or an intent-API request. The connected browser worker lacked actual playback-state support, so it could not grant the video exception. Do not infer playing from connection health or widen expiry to execute the old speech.

Ethan’s10December refinement releases an adjacent chain’s complete tail without waiting for silence; the chain still shares a genuine measured beginning outside confirmed playback. The same validated owner carries its actual repeat count/percentage/duration, exact winning phrase and authoritative native clock. A protected Show Chat title stays data while its complete owner may close the preceding command. An embedded or stale predecessor, unmeasured/changed clock, invalid amount or disabled repeat cannot supply chain authority. GPT-6.2 Sol reproduced the former behavior and fixed the count/title/owner cases; old source failed7 focused assertions and final pure221 checks passed. Actual native integration and installed qualification are recorded separately, never inferred from this source note. End decisions use the existing bounded per-revision diagnostic callback; no transcript is logged.


## 10 December 2026 — exercise the default timed path for every complete owner

A literal-mode fixture cannot qualify default-on sentence timing. The affected owner checks must explicitly turn timing on and cover both native-segment and decoded-word delivery. Install the inert dispatch sink before arming fixture isolation and require its actual non-nil boundary; never assume an ignored optional arm call provides isolation. The same final-source pass covered complete custom/built-in chains in both orders, two distinct/repeated customs, saved-distance rewind closed by a real next owner or a final, malformed/longer arguments, measured leading gaps, real expiry and later-callback deduplication. All110 selected native methods passed, separately from4,611 selected pure checks; these are inert owner results, not natural speech or physical effects. — GPT-6.2 Sol and GPT-6.1 Sol

Reuse the cached exact custom occurrence scan for complete-owner metadata as well as presentation. A late final callback cannot be the only way a custom joins a chain, and a current-frame highlight alone grants no execution. Reuse the existing receipt/scheduler and real leading/adjacency proof; retain longer saved owners, title/app argument protection and standalone finalization. Bare saved-distance rewind still needs its actual grammar closure, not a fabricated duration. Chained trailing prose must not change behavior merely because the recognizer includes it in the same update. — Found by Claude Opus5.5 and GPT-6.2 Sol; fixed by GPT-6.2 Sol

The new early custom route must carry its actual finalization origin into the existing admission helper: an early partial never borrows the model-final pause allowance. Genuine classic finalized callbacks retain that allowance. A timed-model fixture must distinguish those routes using measured stale word times. This candidate-only mistake was caught and corrected before canonical application or installation. — GPT-6.1 Sol

A streaming continued-speech judgment can later become a complete chain. It is provisional, so it stays heard/pending rather than orange. Show timing-orange only with a real finalized refusal; actual typed expiry/rejection receipts keep immediate orange and the existing Last Command reason. This refines the earlier current-frame presentation note above. A long named-chat query remains incomplete until its final, and original predecessor expiry still applies; do not widen deadlines or treat an unfinished title as a complete successor. — Found by Claude Opus5.5; fixed by GPT-6.2 Sol

Add optional articles as explicit finite stock spelling pairs in their existing owners. Never strip articles from arbitrary authored phrases, names, titles or arguments. Preserve saved empty/replaced dictionaries, Similar phrases off, exact custom priority and notification phase ownership. The additional stock video/notification forms were tested through their actual matching/highlight/control paths. — GPT-6.2 Sol


## 10 December 2026 — the trailing 0.3 s is a speech gap, not room silence

A shared gate reproduced the delayed-then-expired pattern in synthetic tests. A lone complete command at the end of the transcript needed 0.3 s of decoded progress after its last word AND 0.3 s of whole-room RMS quiet (`StandaloneWake.audio`: level < 0.02 ≈ −52 dBFS). In a room that is never that quiet (fan, music, other people), the second condition never came. The command waited for later speech to measure the gap, and by then the original deadline had passed (22:41 Play video: `command.admission.expired`, `model_age_ms` 6829). Nemotron end-of-utterance also depends on 2 s below that level. Exact native word frames, RMS levels and the particular held gate were not retained for the historical incidents, so the room-noise explanation remains inferred rather than an acoustic causal proof. The bounded new wait reasons preserve that distinction for future real decisions.

Nemotron's `currentAudioTime` advances only through whole decoded chunks, on the same clock as its word times, and `SpeechListener` delivers that progress before the same chunk's text. Any word still to come therefore starts at or after that progress. So `CommandEnding.hasDecodedProgress` (`SpeechModel.hasDecodedSpeechProgress`) lets decoded progress alone measure the trailing speech gap. Apple and Parakeet keep the measured-quiet requirement. Leading gaps, chains, After-words, playback, owners, deadlines and once-guards are unchanged.

Held detector decisions now log a fixed reason (`waiting_for_leading_gap`, `waiting_for_trailing_gap`, `waiting_for_ending`, `waiting_for_longer_phrase`, `waiting_for_owner`, `held_by_rejection_word`). Rewind-argument and required-pause waits keep `waiting_for_pause`.

This refines the finals-only note above. A streaming timing refusal (`.continued`, leading gap, or a pending ending) also turns orange once progress has passed its original admission horizon (frame horizon + 2 s). No later evidence can run it then. This is presentation only, and it refreshes on the next owner update. Pure probe: 235 checks, 0 failures. Native rows were written but are not yet run, and there is no natural acceptance. — Claude Opus 5.5

A complete unique custom phrase must reach that same boundary check before a model final, not only when it belongs to a chain. Reused the existing early exact custom route and original partial-origin admission, preserving longer saved owners, suffix context, title/app protection, original expiry and occurrence claims. Native coverage includes the chain-only counterfactual, 299/300ms endings, leading/continued/longer-owner negatives, stale-first-partial refusal and later-final no replay. These are synthetic fixture shapes, not natural commands. — GPT-6.1 Sol

An expired pending custom final must consume its still-identical same-scope audio occurrence before its proof is dropped. Otherwise a newly broadened early scan can reconsider it against a newer frame. The uninstalled candidate failed the retained original250ms-final/300ms-callback regression; the correction reuses the existing occurrence claim and does not claim replacement clocks/settings. Fixture decoded progress and input time must also remain separate: input backlog must not manufacture a modeled final. — GPT-6.1 Sol

Use the same measured-overlap identity as existing occurrence claims when retiring an expired final after a timestamp revision. Exact endpoint equality alone can lose that original deadline. The native original-proof test includes a same-word+10ms revision and a separate later occurrence, so a refusal cannot become a phrase blacklist. — GPT-6.1 Sol


## 11 December 2026 — distinct chains and busy ownership

A second heard Start during the same opening joins that opening instead of reporting an unrelated busy-command skip; it does not post another shortcut or claim that the call has already opened. Collect every distinct Wake occurrence before consuming the detector frame, retaining same-audio revision claims. The actual 00:00 incident showed one Start key and a later confirmed call, not a proved failed overlapping player command.

Distinct opposite Pause/Play commands must each reach admission. Their independent availability reads can complete backwards, so order outgoing posts on those existing bounded probe settlements without waiting for effect replies. Keep each original action deadline and result; this proves caller post order, not atomic cross-process effects.

Voice audio may run alongside an unrelated busy action only for its known existing call. Keep its task and cleanup separate from the unrelated owner; cancellation, a changed or unknown native call, physical input and expiry still refuse a post. Source-only and injected qualification do not establish a physical Voice effect.

## 11 December 2026 — Per-app native-name exclusions

App spelling aliases alone cannot remove a native bundle name: exact native-name matching precedes aliases, and fuzzy matching also used native names. Whole-name exclusions now belong to the existing per-app spelling owner and constrain immediate cached admission, running/installed resolution and exact/alias/fuzzy matching. An explicit empty exclusion list restores normal native names for that app; exclusions do not remove another app or a dedicated command containing the same word.

Freeze this same settings value through async catalogue lookup, and refuse the old request if it changed before native admission. The original source reproduced the unwanted Live-to-Ableton resolution; the repaired resolver and all four affected pure owners passed with the normal default, explicit-empty and cross-app cases.


## 11 December 2026 — notification stop before audio admission

A panel can be dismissed while the notification is still preparing. Keep a negotiated exact-event stop sticky through late audio callbacks and generic cleanup; the native speaker must read it before child creation and again before releasing a parked child, as well as during playback. Distinguish balanced prevention with no audio admitted from termination of an admitted child. Do not manufacture audio-start times, replay the notification, or extend the stop to other events or Codex Voice. The prelaunch and parked admission fixtures failed the original shared speaker, and the pure Core fixture failed the original preparing-phase cancellation.

## 11 December 2026 — stale reply origin must not remove notification stopping

A real reply-origin watcher cancelled before the speaker's actual audio-start marker. Ordinary TTS correctly continued under its existing policy, but the app had retired the notification listener, so the spoken stop fell through to ambient Voice audio control. Keep the negotiated pending/playing notification as dismissal-only when its chat/question permission becomes invalid: revoke Reply/typing/send authority and origin watches without retiring the exact speaker's Stop owner. Preserve current capture, instance, setup/announcement and terminal-state bounds; audio already ended and unnegotiated speakers keep ordinary cancellation. Do not interpret a requested stop or a passing silent fixture as physical audible acceptance. Found and fixed by GPT-6.1 Sol.


## 11 December 2026 — cue work is not command admission

A retained accepted output request spent 2,259 ms inside cached AVAudioPlayer.play before its sender was called. The same original first-dispatch horizon then expired; no route request was sent, but a generic failed transfer incorrectly reported Superseded. A separate retry requested the route and completed after 7.6 seconds, showing that this freshness boundary did not limit completion time. Keep native cue stop/reset/play on the one serial feedback executor, with latest-cue ownership, master-off checks and real playback diagnostics; the command caller never waits for that audio-device work. Preserve the existing stale-word/first-effect checks and report actual admission expiry separately from genuine supersession. Silent blocked-player and actual inert GateModel-owner fixtures cover the causal seam, not physical audibility. — GPT-6.1 Sol

## 11 December 2026 — recover authored intent before preserving a test assumption

The earlier complete-chain leading-gap condition recorded above was an agent interpretation. Ethan explicitly exempted complete chains from timing on 8 December and reiterated it on 10 December. A complete adjacent chain therefore needs no gaps before, between or after its commands; a standalone timed command still needs both boundaries outside confirmed video playback. Complete enabled owners, arguments, repeat grammar, explicit rejection words, native word continuity, once-only claims and true stale-speech refusal remain separate requirements. Test the old source against the recovered requirement, rather than treating an old assertion or an agent-authored learning as proof of user intent. The original CommandEnding source failed the no-leading-chain case; the corrected pure suite passed. This does not establish the cause of every natural orange-to-green report or missing media effect. — GPT-6.1 Sol

## 12 December 2026 — logical speakers and physical outputs

A relay can leave the Mac on its original output while owning monitor mute. Stopping it before a failed destination check can make another speaker audible without changing the default device. Check the connected target and its read-only preflight first, then verify a strict relay Stop. Keep reconnectable favourites and arbitrary scripts distinct from that preflight. Recover a failed handoff only on an unchanged route with a matching, stopped provider. Never replay source preparation during recovery.

A physical Previous output cannot encode whether the relay was running. The speaker helper still owns physical restoration. H Chat can resume the live session's logical mode only after a matching return, discarding that association if another output intervenes. Test missing outputs, refusal, late failure, route changes and successful return with fake devices and transports.

### 13 December 2026 — Home layout, extensions and lighting

- Home scrolling moved the transcript through named coordinates on every step. Publish the effective pane height only when it changes. A 48-step isolated Home run took about 1.1 ms per scroll step after this and the static side artwork, down from 2.1 ms. Window resizing still costs considerably more. Avoid extrapolating these timings to frame rate on a user's machine.
- Sample flat panel insets away from variable text in appearance tests. Profiles and bitmap rounding can each move a channel by a step. Check the colour change and direction at both appearances separately.
- A live light session can predate H Chat. Room discovery uses pre-effect colours, the same room IDs back Home and speech, and a change of controller during discovery cancels the request. Verify restoration before handing off. A successful level read alone says nothing about the user's lamps, transcription or call delivery.

### 14 December 2026 — Shared lighting controls and command timing tests

- Mic Light can drive speech and music together. When its signed app is running, send only the requested setting and read back both switches. Starting H Chat’s local mic effect first can leave no lamps available to the other app. Preserve any active owner until explicitly stopped.
- A test sleeping 360 ms after delivering a phrase can finish before a 300 ms ending timer starts and completes on a busy main actor. A 140 ms delay before the task started reproduced missed assertions for all four complete lighting phrases. Await the real ending task in the isolated test home. Keep original timestamps, expiry, cancellation and once-only assertions.

- The site artwork digest includes all drawing and meter sources listed in `artwork_revision` in `scripts/prepare-site.py`. Native display changes can invalidate the CSS header and every page’s cache key even when the resting PNGs are identical. Both Website and Release test the committed files before generation. For these inputs, run `python3 scripts/prepare-site.py`, then its `--check` and `python3 scripts/test-prepare-site.py` before pushing. Verified on 15 December 2026 after Website 49448144521 failed on the artwork revision.

## Spoken music requests and skip evidence — 15 December 2026

- A working Next Track can sound broken when a later Play music toggles the new song off. Compare the player's item changes, playback transitions and commands separately. One submitted key alone proves neither advancement nor playback.
- Spoken Play now preserves a running Spotify or Apple Music session when readable. The existing media-key transport still chooses the system player, and the explicit agent toggle stays a toggle. Keep the shared occurrence detector, ordered dispatch, no permission prompts and no automatic retries. Verify a Spotify skip only against a different playing track on the same process and launch. Never retain track identifiers in diagnostics.

## 16 December 2026 · Standalone call detection

The [detector package](Sources/CodexVoiceChangeDetector) owns call transitions and change events.
The host still scopes native controls and owns action permissions. A saved replacement start
cannot inherit the previous call's active state. A Steer composer can establish presence
without granting control identity. The package tests and VoiceTimelineTests cover these cases.

## 16 December 2026 · Reply panel placement

The native macOS completion banner and H Chat’s movable Reply panel have separate owners.
Skydive can retain hidden panel frames and full-display drawing layers. Use only its visible
overlay bounds and flip Quartz coordinates once against the primary screen, even on displays
above it. A temporary offset must never become the user’s saved drag position. The offscreen
NotificationReplyPlacementTests cover both geometry and native panel updates.

### Run the native settings and command suites separately

On the same Mac login, run `scripts/test-control-integration.sh` and `scripts/test-command-regressions.sh`
one at a time. Their disposable homes isolate files, but XCTest still wrote fixture keys into the
same `com.apple.dt.xctest.tool` preferences. Overlapping suites lost aliases, cues and command
settings. Alone, the unchanged alias check and all 253 command cases passed. Keep the receipt
checks and deadlines intact. — GPT-6.3 Astra

## 17 December 2026 — One place for a Voice command failure

The spoken speaker shortcut could put its failure in Last command and also set a
persistent Home warning. The warning stayed even after a different command took
over the row. Keep the reason on the command receipt. An unidentified Voice
call should still fail for shortcut callers without occupying a second Home row.

Exercise the real command owner before and after the shortcut guard. Before it,
check zero posts. After it, preserve uncertain delivery and never retry. Check
that an independent command can own the next result. — GPT-6.3 Astra

## 17 December 2026 — Separate visibility, focus and command work

A visible Home window can lose focus while someone reads another app. The side
layers should keep rising there. Use the window visibility signal and Reduce
Motion to decide whether to run them. Keep pointer work tied to focus. Check
the actual presentation positions on both sides after scrolling down and back.

Measure speech matching and scrolling together as well as separately. Repeated
phrase splitting and spelling lookups on the main thread cost more here than
the animated edges. Derive them from the immutable phrase pattern so settings
edits replace the whole snapshot. A starting-byte shortcut must handle every
accepted spelling and fall back to full matching for Unicode. Keep the meter
read-only and check the real level bar in both appearances.

The recording interval added a settings operation. A fixed catalogue count
then rejected a working app in CI. Compare the complete advertised key set to
the registered handlers and check new operations by name and kind. — GPT-6.3 Astra

## 17 December 2026 — Keep the side shapes in order

Independent upward speeds let a shape catch its neighbour even when the page
stays still. Different unbounded scroll rates cause the same problem on a long
page. Use one rising layer for each edge. Keep the relative movement bounded
and continuous at the repeat seam. Test the gap on both sides of every copy
with the largest swell, pointer offset, speech movement and vertical surge.
Check the running app as the next shape enters. — GPT-6.3 Astra

## 18 December 2026 — Speaker direction and new Voice reasoning

Keep requests for opposite actions separate, even when the current app offers
one toggle. Carry the intended direction through recognition, controls, history
and dispatch. A future directional control then replaces only the last step.
The editable speaker restore spelling owns the complete phrase. Check partial
and final speech, spaced prefixes and the notification stop matcher, which
can otherwise take the shorter opposite action. Distinguish a missing or
misheard prefix from a match inside a correctly recognised phrase.

New-call model and reasoning can be read from the closed model button.
Negotiate that narrower check with Model Bar when speed belongs to the
per-chat startup handoff. Never infer a speed from missing data. Keep the
original contract for older helpers, explicit speed and manual changes.
Reading back a choice after opening a chat cannot establish the first
response's settings. — GPT-6.3 Astra

## 18 December 2026 — Keep Back protected during video playback

A playback reply can arrive after the recogniser has already seen speech
continue. Re-evaluate the same words with that late reply in the command owner
test. Back must still skip the embedded command. Check the ordinary and
longer playback gaps against a following word, decoded progress and measured
quiet. A count extends the tail, while playback evidence belongs to the
original command. Use the remaining delay on the same one-shot task when
the playback answer arrives. Preserve the original recognition deadline.

A legacy zero-pause diagnostic cannot explain a separate sentence-timing
decision. Log a trailing gap or complete chain for Back when that was what
allowed it. Avoid inferring the speaker from a recognised phrase. — GPT-6.3 Astra


## 18 December 2026 — Automatic downloads must enter the relaunch guard

An always-running helper can be configured for automatic checks/downloads and still stay old after successfully downloading a signed update. Sparkle2.10.1's default automatic driver schedules noncritical downloads for installation on Quit. Returning false from `willInstallUpdateOnQuit` accepts that default. Its resumable-update scheduler then uses the larger of regular and impatient check intervals, so a cached update can also postpone the next ordinary feed check. `waitingToInstall` only described H Chat's separate relaunch coordinator and did not prove no Sparkle on-quit installer existed.

With automatic restarts enabled (the default), return true and invoke Sparkle's documented immediate-install handler once. `SPUAutomaticUpdateDriver` dispatches it on the main queue. `SPUInstallerDriver.installWithToolAndRelaunch` then calls the existing `shouldPostponeRelaunchForUpdate` delegate before installation. Keep preparation in that existing guard. Preserve the automatic-download switch and external Voice/recording independence.

An explicit restart opt-out returns false and leaves the update for normal Quit. Sparkle can already have queued the second callback when the preference changes. Check the live choice again in the existing coordinator, including after asynchronous preparation. A manual restart for one download still uses the safety checks and leaves the saved preference alone. The delegate, Settings and coordination tests cover both choices, late changes and cancellation without starting Sparkle. Run XCTest integration in Debug because fixture-only GateModel members are excluded from Release.

## Offscreen clicks can require a release during tracking

Release run 50432398049 last logged the start of testEveryHeadingAddsToItselfWithoutChangingItsSwitch. No stack was available from that runner. In isolation a control polling for mouse-up inside mouseDown cannot return to the test to get the next event. Posting up before every down also breaks ordinary SwiftUI buttons. Use the fixture's process-local event-tracking timer only for a nested tracking loop and deliver up directly otherwise. Keep the forced tracking case, real group clicks, and a wall-clock failure bound independent of the main thread. Never inject a click into the user's session.

Run 50446503953 passed both click paths, then the test process exited 139 after the next asynchronous case started. The log had no crash trace. The same four cases passed together three times on M4 Max. Keep event tracking in its own XCTest process, with a separate profile and a checked partition of the discovered tests. This isolates queued AppKit events without attributing the crash to the next test or suppressing any assertion.

### New Voice chat ownership and settings windows · 19 Dec 2026

- Keep creation tracking and Model Bar on the same settled input snapshot. Observing creation before settling discarded a real new thread while Model Bar later reported ready. Accept a single key change only when both the thread and the call postdate the settle. Keep input after creation, replacements and reused threads protected. A first Voice tool handoff can arrive after the native launch deadline. Only a speed-only grant after model and effort confirmation may use that later clock.
- For settings inside the palette, put the editor stack inside the content and the native drag area outside it. Test AppKit hit testing on the title with an editor open, nested dismissal, the narrowest window and scrolling after resize. An offscreen test can intercept performDrag without moving the user's pointer.

## 19 December 2026 — Automatic video pauses follow the command microphone

Codex call presence and mute state excluded ordinary speech even with working command audio. Bind the live frame callback to the listening lifecycle and both video gates. Use a real playback signal to establish the Mac reference before making filtered decisions. A live raw meter alone proves neither reference availability nor a successful browser pause. Exercise the actual listener callback, worker, detector and hold/release path with injected audio and a fake bridge. Check the installed app's live levels independently of call state.

## 20 December 2026 — A dock rule can be configured while a manual choice takes priority

Check listening intent, the live input route and model readiness separately. A manual Off survived a reconnect as designed. After manual On, the selected input had already returned but model preparation took 24.3 seconds. The old meter displayed Off throughout that wait. Keep both manual choices persistent and expose the existing return to automatic listening on Home.

Use the same pinned input for the meter and recognition. During a cold neural start, take the recognition admission snapshot before rendering each buffer. A render already in progress must never become part of the first command. Recheck the selected device, running state and format before admitting audio. File checks, including recorded-live fixtures, must still never open a microphone. Test startup at 16 and 48 kHz and test route changes separately from recognition readiness.

## 21 December 2026 — Alternate spellings for a named window

The complete right-half suffix has one editable dictionary in GateCore. Window sizing resolves the running app separately. Both ordinary detection and continuation after a recognizer reset read the same suffix patterns. A compact command listing by itself does not establish the active spellings. Check the effective spellings in the JSON inventory and exercise an app name plus suffix through the frame handler with effects intercepted. The rollover fixture starts with spelling recognition disabled, so exercise both values explicitly. An exact custom command still owns its entire phrase.

## 25 December 2026 — First words after a scheduled recognition reset

A phrase join and a sentence start answer different questions. A long measured gap can rule out continuing the old phrase and qualify the first new command at the same time. Preserve that evidence on the capture clock through a quiet re-prime. Never use delivery delay, the new word index or a forced decoder finish as a substitute for measured speech boundaries. Exercise the actual admission callbacks with playback both present and absent.

Use the same quiet-only rotation policy for the local providers. Continuous sound can extend a batch beyond two minutes. The opt-in SpeechRotationBackendTests take HCHAT_ROLLOVER_TEST_RESOURCES pointing to a built app's Contents/Resources directory. They process the bundled test recording through the local English model, including a long uninterrupted stretch and the next quiet gaps, without opening a microphone.
