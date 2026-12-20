# Notification replies owned by Hey Computer

Hey Computer owns the selected speech listener, microphone, recognition model, finite reply session,
floating feedback, settings, stale-origin checks and single exact-origin relay delivery. The shared
notification-speech skill owns synthesis, its FIFO turn, and any media pause it made. Its client
only connects the existing speaker to this app contract. It starts no recognizer or microphone.

## Version 1 handoff

Use the existing signed app's `--agent-control-v1` JSON-stdin connection. Read capabilities first.
The normal control envelope, request UUID, expiry, response correlation and no-replay policy apply.
Each valid notification lifecycle callback returns `state:confirmed` with its authoritative event
snapshot. This confirms the app applied/read that transition, not physical playback or chat arrival.
The snapshot phase retains preparing/releasing/queued/delivered distinctions. A generic deferred
`accepted` receipt without a confirmed event snapshot is not a successful notification callback.
The protocol below is the notification feature, not the new-Voice startup speech mailbox.

Read the installed integer `HChatNotificationReplyProtocol` (1) as well as the generic control
protocol. Never start the app from the hook. Missing app/protocol returns unavailable and preserves
ordinary speech. All operations after prepare also require the returned `instance` UUID.
If prepare's response is lost and no audioStarted arrives, the app cancels that unsent attempt and
closes its feedback after ten seconds; it does not leave an abandoned microphone session or HUD.
The instance-bound client acknowledges ownership through its existing one-second status polling.
During preparing, each valid status call renews a ten-second liveness lease, within a hard
180-second setup bound. This permits the existing speaker's bounded rendering/bridge startup
without moving the spoken opportunity: that still begins at the actual successful audio exit.

New clients opt into `manualFinish:true` only when their calling queue and all existing watchdogs
support the app-owned composing lease. Missing/false retains the legacy bounded reply policy.
The app echoes `manualFinish`, `ownerLeaseSeconds:10` and `ownerLeaseExpiresUptime` (null outside
manual composition). A genuine timely initial Reply remains visibly confirming through its real
native final decode. Once accepted, ordinary pauses and the legacy idle/total values do not end
manual capture: End reply sends; Cancel reply discards. These controls use the same selected
recognizer, native timed-prefix confirmation and shared spelling editor. The original exact
notification reference remains in every displayed phase, with End/Cancel hints after Reply starts.

The existing instance-bound status requests renew one app lease, never beyond current uptime+10.
The app checks expiry BEFORE renewal; a late call or cached receipt cannot revive an attempt.
The client relays only confirmed exact-event/instance status into its private owner-lease file.
Native hold, metadata watch, visual join and speaker parent consume that same expiry, replacing
the old fixed deadline only after manual composing is observed. Missing owner renewal, genuine
recognition loss, Voice priority, disabled listening, stale origin or dismissal still cancels.
No new listener/poller is introduced. End/Cancel/guard decisions stop renewal and get one finite
seven-second cleanup allowance from that first decision, followed by actual FIFO finalization.
Legacy clients keep their composition deadlines. The initial Reply window lasts seven seconds.

An explicit click can take over the same manual attempt as a typed draft. The app alone owns that draft; recognition cannot edit it or execute words typed inside it. An explicitly spoken notification dismissal can still close the panel when the shared listener is currently available. The panel becomes keyboard-eligible only on the clicked display after synchronous app admission. Return or **Submit reply** sends; Shift–Return adds a new line, and Command–Return remains supported. Input-method confirmation and held-key repeats do not submit. Cancel uses the existing dismissal; submission uses the canonical `end-reply` media/FIFO cleanup and once-only claim. The envelope records `inputKind:typed` and `finish:reply-button` instead of claiming microphone transcription.

Hey Computer offers a new spoken or typed reply only while Notification Replies is enabled, the Mac is connected to power and an external display, and Hey Computer's command listener is running. This uses the same dock condition as automatic Listening. Switching Listening on manually away from the dock does not enable Reply. Neither a notification nor its visual fallback starts the microphone. `notification.read` reports the current readiness for new offers.

Unplugging withdraws an unused offer. Reconnecting does not reopen it. A typed draft already in progress keeps its existing source, desktop, Voice and delivery checks. Ordinary notifications and speech keep their own rules. If the listener is running away from the dock and the speaker negotiated `stopSpeaking`, only the current announcement can accept a spoken dismissal. It opens no panel, grants no chat access and ends without a reply window.

An accepted manual Reply also owns a separate browser-video pause through Agent Flow Bridge.
The initial Say Reply window still lets the original speaker resume video after TTS. At confirmed
composing, the app requires a fresh `replyVideoPauseLeaseV1` capability before acquiring one named
share, for either an audio or visual opportunity. Only the existing confirmed status heartbeat
renews that share; no additional poller or microphone is started. End, Cancel, guard cancellation
and shutdown release that owner once. Other recorders and newer manual playback retain ownership.
An unavailable/older bridge before any acquire does not block an ordinary reply. After an acquire
attempt, exact correlated `leaseConfirmed:true`, `leaseReleased:true`, `leaseActive:false` proof is
required before dispatch. A lease is not proof that playback is currently paused or has resumed.
The bridge's fifteen-second orphan expiry abandons only that share and never starts a video.

Clients may also opt into `stopSpeaking:true` when the app advertises that optional Boolean and
the calling queue, client and native speaker all support the exact-instance stop receipt. The first
supported client requires negotiated manual composition as well, so an old speaker cannot promise
a stop it cannot perform. Missing/false leaves ordinary speech unchanged. Snapshots echo the flag.
The existing configured Shut up control also has the default Go away spelling. During actual
announcing it cancels unsent with `user-stop-speaking`, preserving the negotiated native child-stop
request and immediately dismissing that event's floating panel. In waiting/composing, including an
already typed draft when the existing listener still runs, the same control uses ordinary
`user-dismissed` cancellation. Completed audio cannot manufacture a stopped-child proof.
The Shut up button beside Open chat and the floating panel's Dismiss control use the same exact-event speech-stop request while
its negotiated notification is preparing or speaking. A pre-audio click latches silence for that
exact event, including late start/end callbacks; another notification does not inherit it.
It hides the panel immediately, never creates a spoken
command cue, and leaves Codex Voice untouched. After speech ends, it only dismisses the unsent reply.
Partial recognition requests the existing native final without a post-command quiet wait.
Complete configured forms are literal within the owned timed recognition, including surrounding
speech. Revised-away, discontinuous, stale and future words remain ineligible. Stored notification text cannot identify who spoke a timed command and does not veto a configured form.
The exact event/instance/native-child source checks remain authoritative.
Explicit empty/custom spelling overrides and the global alternate-spelling switch are preserved.
Cross-control spelling/prefix conflicts refuse the attempt before either send or discard.

During a verified active Codex Voice call, a negotiated notification may be admitted for dismissal
only, using the same selected listener and desktop checks. It receives `canSayReply:false`, cannot
begin or submit Reply, and cannot change Voice audio/call state. Pending Voice startup, unavailable
listening and the remaining owner guards are unchanged. If an original chat or question becomes
stale/unavailable while negotiated notification audio is still pending or playing, the app revokes
all spoken/typed Reply permission and retires its origin watchers, but retains this same finite
speech-dismissal owner. Shut up/Go away still stops only that exact notification; no stale reply can
send. Source/capture loss, original setup/announcement bounds and terminal cancellations still
cancel normally. After actual audio exit, origin failure keeps ordinary unsent cancellation.
Ordinary replies continue to
use the independent Voice guard. No second listener, media toggle or call-control fallback is added.

The existing private app status carries the exact event/instance and this explicit reason.
Only its negotiated native speaker checks that authoritative file during the existing playback
pump and terminates its own admitted child, even if a status IPC call is still waiting. The derived
release receipt remains the hold/cleanup signal. Generic cancellation or unavailable reply
admission never stops ordinary TTS.
The speaker then follows its existing bounded reap, balanced media cleanup and FIFO finalizer.
Its private `stoppedSpeaking` proof confirms only that cleanup. Before child creation and before
admitting a parked child, the speaker checks the same original stop decision. A separate
`preventedSpeaking` proof records balanced cleanup with no audio admitted, not a fabricated
audio start or interrupted child. The app's terminal cancelled state
can never grant body-send permission. Physical detection and audible-stop latency need separate
acceptance evidence; a requested stop alone is not proof that playback stopped.

Operations, all scoped to one notification UUID:

- `notificationReply.prepare`: `eventID`, `threadID`, `turnID`, `questionID`, `spokenText`, optional Booleans `manualFinish` and `stopSpeaking`.
  IDs are strings; optional turn/question IDs use an empty string. The thread UUID is mandatory.
  Hey Computer captures the exact origin's new-user-message boundary and validates an open question.
  It returns its authoritative settings, maximum post-audio hold, current disposition, app-instance
  token, and a private status-file path. An unavailable reply attempt must not fail ordinary TTS.
- `notificationReply.audioStarted`: `eventID`, `startedUptime`, `startedWall` from the actual
  parked audio child's admission/unpark, not synthesis completion or process launch. This is not
  verified physical speaker/DAC onset; command opportunity is anchored to actual child exit below.
- `notificationReply.audioEnded`: `eventID`, `endedUptime`, `endedWall`, `completed` from that
  same audio child's exit. A failed, stale or discontinuous-clock exit cancels without sending.
  The spoken command must start in the following seven seconds. Recognition can arrive later;
  Hey Computer uses the captured audio/word timeline and bounded recognition confirmation.
- `notificationReply.fallbackReady`: `eventID`, `instance`, `deliveredUptime`, `deliveredWall`,
  `skipReason`. This optional capability opens a visual-only opportunity for intended speech that
  definitively never started. The supported classifications are `agent-flow-speech-denied`: the
  speaker's Agent Flow admission refused before any audio child launch. Initial denial happens
  before media coordination; a final refresh can instead be refused after bridge setup.
  That later route requires an explicit `refresh-before-child` stage, `audioChildLaunched:false`
  and `audioAdmitted:false` in both skip and cleanup receipts, followed by balanced cleanup
  classified as no-media, acknowledged or disconnected. It must finish media cleanup before
  opening this first fallback opportunity; the same FIFO stays held until the app's decision.
  Do not call an earlier bridge pause no-media. A parked/failed child or unknown cleanup cannot
  fall back, even if no audio-start receipt exists. After actual audio exits, the speaker balances its browser-video pause before waiting for Reply.
  The same FIFO and reply lease stay owned through End or Cancel; the final acknowledgement still
  follows actual cleanup and FIFO release.
  This classification includes unavailable recording admission; it is not proof of actual capture. `audio-unavailable-before-start` is the other eligible refusal: neither provider rendered audio, with no interruption, lease, media pause or child admission.
  A forced kill, unknown outcome, Voice refusal or started/failed audio is
  not eligible. The client must prove the exact native notification was delivered and bind its
  native ID/origin/turn/question to this event. No latest-notification lookup or banner resend.
  Both original delivery clocks must be finite, agree with the continuous app clock, and be no
  older than the existing 180-second setup bound. The current exact session must still be
  preparing, with a valid origin and no audio start or prior opportunity. After revalidation,
  the app synchronously presents Say Reply and anchors its first seven-second window to that
  readiness transition. An older banner timestamp is retained separately, never called fresh.
  Audio exit and visual readiness are mutually exclusive; an identical duplicate returns the
  original anchor, while conflicting facts are invalid. Cancelled/stale sessions never reopen.
- `notificationReply.cancel`: `eventID`, `reason`. Idempotent cancellation never sends.
- `notificationReply.mediaReleased`: `eventID`, `released`. Call only after the original speaker
  has actually completed its balanced media/FIFO cleanup. A false/unknown release cancels.
  Hey Computer also waits for its named composing-video owner to finish; this never extends the original
  callback expiry. Missing cleanup or expiry cannot send later when a delayed receipt arrives.
  This acknowledges release; it is not permission to submit arbitrary text. Only an app-owned,
  nonempty capture finished by End reply can proceed to dispatch.
- `notificationReply.status`: `eventID`. Metadata only; no recognized reply body.

The private status file is an app-published view, not another settings store or command input.
It contains protocol version, event/thread/instance identity, phase, reason and `releaseRequested`;
it never contains notification or reply text. The client watches it to release its existing hold
once. The status path and limits come from prepare; do not maintain independent capture settings.

When release is requested, the thin client writes the existing speaker's release receipt once.
After the speaker exits and its cleanup is complete AND the original FIFO turn has been finalized,
the client sends mediaReleased once. The existing speech hook's finish callback is inside that FIFO
turn, so finish alone cannot acknowledge release. Register the acknowledgement with the existing
FIFO finalizer. A forced kill or a still-live original child cannot report released:true. Hey Computer
then revalidates origin, question, desktop and Voice priority before reserving one durable event
handoff. The original three-second callback must still be valid at that reservation. The admitted
relay then owns the existing sixty-second arrival bound and gets a fresh guarded send request;
it does not reuse an expired client callback.

Hey Computer submits the exact reply to the local Agent Bridge CLI after this reservation. Notification
delivery requires Agent Bridge 4.17.1 or later. When the CLI or its local notification protocol is
unavailable, Hey Computer reports the attempted delivery as unavailable. There is no second delivery
route or automatic retry.

Agent Bridge owns the empty, unpinned Sol relay and background Desktop wake. It asks the signed
running Hey Computer app for fresh authorization before review and again at the native send boundary using
`notificationReply.authorizeBridgeSend`. The request binds `eventID`, `instance`,
`bridgeRequestID` and `relayThreadID`. Hey Computer checks the final FIFO acknowledgement, End-finished
body, current Voice/readiness, lease, dismissal, Desktop PID/executable, expiry, question and
newer-user boundary. A durable event claim refuses a duplicate. Agent Bridge correlates the
returned request, relay, recipient, exact message digest and deadline before invoking Codex's native
messaging tool once.

Saved arrival requires ONLY the expected native `response_item/function_call_output` from
`codex_app/send_message_to_thread`, the exact registered relay UUID and the complete canonically
escaped envelope's byte length/digest. Human copies, quoted markers, extra text and mixed content
remain newer input. Actual arrival can open the exact originating chat once through its existing
native deep link, bound to the same Desktop process. New input, dismissal, process replacement or
revoked readiness suppresses navigation. A navigation failure never resends or changes delivery.
Delivery may arrive between the origin agent's actions; this cannot cancel an in-flight tool or
promise zero latency.

The private snapshot additionally advertises `outcomeProtocolVersion:1`, exact `turnID` (UUID or empty string), `questionID`, `releaseAcknowledged`, `replyAccepted` and `delivery`. Delivery contains `state` (`not-submitted`, `pending`, `arrived` or `unconfirmed`), `sendClaimed`, original immutable `sendBeforeWall`, and `observeBeforeWall`. Observation is null until exact native acceptance, then one immutable accepted-time plus the existing sixty-second arrival allowance. Action/claim expiry is never extended. Native acceptance requires the exact owned source/turn/tool/local target, complete envelope digest, success result and valid action timestamps, not model prose. A delayed receipt is compared with the actual read-time clock.

A question producer observes only this original private status after literal FIFO finalization, while yielding its own tool so arrival can reach the busy source. It never renews status, claims, sends, retries or interprets metadata as permission. Missing state and observation uncertainty do not mean No or prove no reply. Authoritative closed-unsent or terminal-unconfirmed outcomes can inform the still-needed question workflow, after checking newer input.

Both Agent Bridge follow-ups and Hey Computer notification replies keep their completed helpers
unpinned in the normal Codex chat history. The helper transcript retains its reviewed message.
Agent Bridge removes the temporary private send payload after claim or expiry, independently of
the chat's retention. Live microphone acceptance remains separate from transport fixtures.

Hey Computer admits at most one listening/composing notification at a time. After its decision, it freezes
the old event's body/origin and stops feeding it speech; the old event may await release acknowledgement
while the next FIFO owner's prepare is admitted. The new attempt cannot overwrite the old event's
token, body, status or dispatch reservation. This small pending-delivery record is not another listener.
Thus an acknowledgement racing the next prepare after FIFO unlock does not lose either event.
The acknowledgement establishes cleanup completion, not proof that playback audibly resumed.

The prepare response's normal control `result` contains `protocolVersion:1`, `eventID`, `threadID`,
`instance`, `statusFile`, `phase`, `reason`, `releaseRequested`, `maxSetupSeconds`,
`maxAnnouncementSeconds`, `maxHoldSeconds`, and `limits`.
Setup is bounded by the app's 180 seconds, announcement playback by 45 seconds from audio start,
and the existing post-audio hold from actual audio exit. The metadata worker and feature-enabled
speaker parent use the sum of these returned allowances; the ordinary no-feature speaker keeps
its existing deadline. A late valid setup/announcement cannot shorten the permitted reply.
`limits` contains `commandSeconds`, `idleSeconds`, `replySeconds`, `confirmationSeconds`,
`commandDrainSeconds`, and `maxHoldSeconds`, plus `endConfirmationSeconds` for native End finalization.
Initial confirmation stays 1.5 seconds and initial drain 2.1 seconds; only End has a 3.5-second
confirmation allowance for the selected recognizer's actual native final result. Nemotron explicitly finishes its existing SDK stream between input frames; it does not wait for whole-room quiet. An unchanged timed End prefix completes before any later captured words, while changed or late results cannot send. The maximum
hold is 196.6 seconds with a 180-second reply. These are read from the app, not settings imported
from the temporarily disabled standalone pilot. The corresponding status result/file repeats the
identity and phase/reason/releaseRequested fields. Status never returns captured text.

## Recognition and lifecycle

Hey Computer's current SpeechListener supplies both commands and reply text. Existing model and input
choices are unchanged. Disabled listening is unavailable, not silently enabled. Codex Voice and
Agent Flow recording have separate policies. Active Codex Voice prevents Reply capture and submission; a negotiated notification may retain only its dismissal control. An unknown Voice reading alone does not cancel an ordinary reply. Agent Flow recording may continue while Hey Computer uses its existing selected listener for Reply; notification speech remains suppressed by the speaker’s existing guard. Ordinary Hey Computer commands remain available outside the bounded reply attempt. During an admitted finite attempt, its speech is consumed before ambient
command matching, so a dictated reply cannot launch apps, switch audio or start/end a call. A complete configured wake can yield an unused waiting opportunity, preserving the same fresh recognition frame for normal command admission. At a no-command expiry, only a fresh unclaimed configured wake prefix may retain its context. Neither path extends the reply window, replays stored speech or releases an accepted or typed reply.

Reply starts composition; End reply sends and Cancel reply discards. Pauses never submit.
Negotiated manual composition stays until End/Cancel while its owner lease remains valid.
The legacy bounded route retains its saved idle/total limits. No command, empty content, cancellation, stale origin, listener failure or a safety
limit sends nothing. Remove only the timed control words, preserving a genuine body-leading reply.

Notification control spellings reuse the existing phrase dictionary store and global alternate-spelling
choice. Preparation freezes the exact configured forms for that attempt. The editing, built-in and
empty-list behavior is documented in [Notification replies](../README.md#notification-replies).

Native nonactivating feedback is visible throughout preparation, announcement, waiting and
composition on every display/Space. The live reply words derive from the same capture state and appear while composing. The exact original spoken text remains available beneath them; neither is added to metadata status files.
A heard Reply, End reply or Cancel reply that isn't natively final yet shows Confirming… until the
session accepts or refuses it. Manual composition says pauses keep listening. Sending shows the
exact words being sent. An accepted reply's first outcome stays on the panel that showed it, even
after the speaker releases: Reply sent, Delivery unconfirmed or Reply interrupted with its cause.
Endings name the reason the session recorded; an unknown reason names none. Nothing sent appears
only when no send was claimed; after a claim the panel says to check the original chat.
An interrupted or unconfirmed reply keeps its last shown words in the panel's memory only. An
accepted Cancel or dismissal discards them. Failed Cancel confirmation remains an interruption.
The panel names a paused video only from the corresponding playback receipt; a renewal confirms
ownership rather than physical playback, so it removes that historical paused label.
The native header can be dragged without taking keyboard focus. Each display remembers its own
position; phase/text updates preserve that placement. Short content fits its actual size; longer reply and original text scroll inside a compact panel
instead of growing across the working screen. The visible close control cancels an unsent attempt
and releases its hold, hiding every panel for that event; it cannot retract a queued message.
Cancelled/unavailable feedback clears after three seconds, or ten for an interrupted or
unconfirmed reply; Reply sent clears after four. Its outcome stays in Last command.
Display-only previews are confined to the built-in display and clear every owned panel on window
close or their finite expiry. They start no recognizer, microphone, audio or queue message.
Each control has its own quiet cue and a Sound choice in its gear. Reply acknowledges acceptance;
End reply acknowledges a nonempty reply accepted for sending, and Cancel reply acknowledges discard.
The stop cue plays once when stop speaking is accepted; that speaker's cleanup is reported
separately. Partial controls, guard cancellations and ordinary pauses stay silent. A cue
acknowledges the control; the delivery status reports whether the original chat received the reply.
An offered notification no longer replaces Last command; an accepted control does.
Closing Hey Computer cancels unsent work and releases the existing
speaker's hold; it never ends an external Voice call or stops Agent Flow.

The panel’s explicit **Open chat** button reports only the rendered event UUID. The coordinator resolves its existing Session.thread, rechecks the current native Codex process, then uses the same exact-UUID deep link as accepted-reply navigation. The button remains available on the panel’s finite retained result. It does not edit or send a draft, cancel a reply, renew a reply lease, or change automatic post-arrival navigation. A replaced or dismissed event, missing process identity or unavailable desktop refuses navigation; concurrent clicks cannot start competing opens. Native foreground confirmation is separate from selected-pane or live human acceptance.

## Reuse and verification boundary

The earlier `speak-action-reminder/reply-companion/handsfree_core.py`, `reply_context.py` and
`handsfree_reply.py` provide command-time, stale-origin and exact-target delivery behavior to preserve.
The Hey Computer integration replaces their standalone capture/command recognizer and cloud transcription.
Old tests and HUD screenshots are historical evidence, not verification of this new shared pipeline.

## Visual fallback response and cleanup

The original lifecycle callback schemas and notification protocol integer remain 1. New clients discover
`fallbackReady` before using this extension. Every event snapshot additionally exposes:

```json
{"opportunityKind":"visual","opportunityUptime":120.0,
 "visualDeliveredUptime":100.0,"visualDeliveredWall":1795500100.0}
```

The example numbers are synthetic. Before a window opens, kind is `none` and the three clocks are
null. Successful speech uses kind `audio`, its real exit as opportunityUptime, and null visual clocks.
Metadata contains no notification or reply body. The two-second wording in old receipts is historical;
current app-owned `limits.commandSeconds` is 7, with unchanged initial confirmation/drain and End-only
allowance. Settings and the visible prompt compose that same bound. Maximum hold is 196.6 seconds.

A visual-only notification owns no audio child or initial speaker pause. Its accepted manual Reply
uses the same separate composing-video owner as an audio reply. The explicit initial refusal receipt and
balanced `no-media` cleanup preserve the ordinary speech failure result; they do not fabricate spoken
success. The metadata client retains its original FIFO turn through the app decision, then acknowledges
`mediaReleased` only from actual FIFO finalization. All normal origin, instance, final native End,
expiry, real recognition-frame-loss, durable once-only claim and exact-chat delivery checks still apply.
No client may relax private status reads, replay a skipped notice, or launch a second listener.
