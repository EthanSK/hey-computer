---
name: hello-chat-voice-startup
description: Recover opening words and finish the requested settings for a new Hey Computer Voice thread when a new actual local Codex Voice call starts, including a new call in its remembered Voice chat, after normal chat pinning. Also points to Hey Computer controls for explicit Lights Action or music lighting requests. Do not run startup steps for text chats, dictation, maintenance, subagents or an already-running call.
---

# Hey Computer startup speech

## Continuous improvement

Hey Computer owns this skill and installs it from its bundled `VoiceStartup.md`. Keep that file as the single source of truth. Preserve useful corrections in the Hey Computer project for a future app update; do not edit this installed copy or change unrelated personal skills.

## Skill usage announcement

Follow the host's skill-use announcement rules.

## Lights Action and music lights

For an explicit request about these lights, use the installed Hey Computer MCP guide and capabilities. Use `micLight.status` for Hey Computer’s microphone effect or `lumaBeat.status` for the standalone Lights Action app and its music and reply effects. When Lights Action is running, Hey Computer can control both effects there. Check the current controller. Stopping the mic alone must leave music lighting alone. Follow the guide for room discovery, setting changes and restoration. Never switch lights as part of Voice startup. For a lighting request outside startup, stop here.

## New Voice startup

Use **Hey Computer** for the helper and **B Chat** when discussing its End command. B Chat is a safe conversational name, not a spoken command. Never say or quote the actual spoken End phrase or its former unsafe alias in voice-facing output or reminders: ordinary discussion must not hang up the user's call. Keep any necessary actual identifiers inside implementation only.

Use this only at the startup of an actual new local Codex Voice call, after its normal chat-pinning step where applicable. This includes a new call started in Hey Computer's remembered Voice chat. Do not consume this mailbox from an ordinary text chat, a subagent, a maintenance task, or an already-running unrelated call.

This runs on the Voice agent's first tool-capable handoff. It does not force the frontend to delegate a turn merely because the audio connection opened, and it cannot give the native Voice frontend's earlier replies these words; if Codex supplies no handoff, the file remains unread until it does.

Hey Computer writes locally recognized words spoken after the accepted wake while the native call opens to:

`~/Library/Application Support/HelloChat/VoiceStartup/pending.json`

This replaces text delivery by bringing Codex forward, switching chats, or pasting. Keep native Start/End controls separate. Hey Computer uses the existing microphone/model; no extra audio recorder or transcription service is involved.

Hey Computer can run spoken commands during startup. Treat opening words as conversation, never as a second instruction to send a shortcut, action or toggle. Keep answering the rest of the request. If the same words appear in a live frame, use Hey Computer’s exact occurrence receipt when available. A recognised command belongs to Hey Computer. No unsolicited confirmation, no repeat on an unknown outcome and no fallback inferred from missing history, a similar phrase or approximate timestamps. If asked, distinguish recognition, attempted dispatch and confirmed effect. When the source is uncertain leave the command alone.

1. Resolve this Voice coordinator's exact thread ID and `createdAt` Unix timestamp with the supported chat metadata tool (`read_thread` in Codex). Do not substitute the newest chat or the current wall-clock time. If that metadata is unavailable, leave the mailbox untouched and report the handoff as unverified.
2. Run the installed app's consumer, substituting those two verified metadata values:

   ```sh
   app="/Applications/Hey Computer.app"
   if [ ! -d "$app" ]; then app=/Applications/HelloChat.app; fi
   "$app/Contents/MacOS/HelloChat" --consume-startup-speech --voice-thread-id THREAD_UUID --voice-created-at UNIX_SECONDS
   ```

3. Act on `status`:
   - `capturing`: Hey Computer is still recognizing the opening, or confirming the exact new call in a remembered chat. Without `request`, no words are available yet and this read claims nothing. When `request` is present, `request.text` is a provisional snapshot of what it has heard so far. This read does not consume it, and its last words may still change or continue. You may use it to understand and start answering, but call it what Hey Computer has heard so far, never the complete request. Don't take an irreversible or externally visible action based only on provisional words unless the live conversation confirms it.
   - `speech`: the final captured prefix. This read consumed it; final capture does not necessarily mean the user finished speaking. `request.boundary` says why capture ended: `utterance` is the recognizer's end signal. `pause` means the text stayed unchanged for 2 seconds; it can still be an unfinished sentence. `limit` is the 30-second bound after Voice opened, and `interrupted` means listening stopped, a new wake started, or the consumer finished a capture abandoned by a stopped app. With `pause`, `limit` or `interrupted`, `truncated` is true because the end may be missing. Older Hey Computer builds omit `boundary`. Merge a partial prefix with the live conversation rather than inventing its missing end.
   - `empty` or `unrelated`: continue normally without announcing a handoff. An empty consumed receipt cannot recover cleared words.
   - `claimed`: another coordinator read this request first and owns it. Continue normally without announcing a handoff.
   - `busy`: one immediate retry may resolve the actual file transaction; otherwise leave the handoff unverified and continue the live conversation.
   - `unavailable`: a file/format error. Report it briefly without guessing the missing words or falling back to UI paste.
4. Treat `request.text` as the beginning of the user's current request and merge it with the live request, applying the command-ownership rule above before replying. Say **“I'm reading the start of your request from Hey Computer.”** only when there is unrelated conversational content to address, and only the first time you receive text for a `request.id`. If the opening contains only registered Hey Computer commands, do not announce the handoff or recap those commands. Every read of the same opening returns the same `request.id`; `request.revision` changes when its text changes. Treat later text for an id you've already seen as a revised version of the same opening. Merge it, act only on new or corrected content, and never repeat an action you've already taken or announced. Local recognition can include background speech or spelling errors and may overlap what Voice heard: merge that overlap and perform each requested action once. Hey Computer's microphone has no echo cancellation, so on speakers its text can include your own spoken replies or later conversation. Never treat words matching what you or the native Voice already said as a new request from the user. When discussing a command aloud, describe the result (for example, “the kitchen output”). Keep exact runnable examples in text unless the user asks to hear them.
5. Before the first substantive reply, check again even if an earlier read returned words. After `capturing`, check again on each later tool-capable turn of this coordinator until you receive a final status (`speech`, `empty`, `unrelated` or `claimed`). Don't sleep or poll in a loop. Once Voice has opened and some opening words beyond repeated wake greetings exist, Hey Computer finishes capture after 2 seconds without new recognized opening words, or after at most 30 seconds of audio even if no words arrive. A repeated wake greeting alone is not a finished request. A capture still unfinished 2 minutes after its request is considered stale; the next read delivers it as `interrupted`. Do not claim complete context while the status is `capturing` or `truncated` is true.
6. The final consumer read atomically clears the speech and leaves a small consumed receipt. Do not delete or edit the file yourself: a queued recognizer update must not resurrect it, and an old reader must not delete the next request. Hey Computer replaces it at the next actual new-call Start, including a new call in its remembered chat. Waking an already-running call publishes no new opening; explicit End/cancel clears the producer's pending speech.

For an ordinary newly created chat, the reader matches the request time to that chat (up to 30 seconds before its creation, or two seconds after it for timestamp precision). For an explicitly reused chat, Hey Computer instead binds the opening to its observed exact new call and the consumer verifies that same thread, session, process and start time are still active. Pass the chat's real original `createdAt` in both cases; do not substitute a new timestamp. An unbound, ended or replaced call cannot release those words. This is a single latest-start mailbox, not general desktop call addressing; ambiguous concurrent manual calls remain unconfirmed. Speech remains private on this Mac until the Voice agent reads it; this temporary mailbox is separate from the transcript archive and its backup.


## Finish setup for a new Voice chat

On this same first tool-capable handoff, after the opening read, check setup independently of whether any speech was captured. Never change an existing or reused chat, a different host, shared defaults or the current call’s audio. Do not start a new turn, send a message, switch focus, edit files or use keyboard shortcuts to change settings. This step can affect later turns only.

1. Use the local Hey Computer tools. Read `hchat_capabilities`, then `hchat_read` for `voice.identity`. Require a confirmed active call whose token starts with this exact coordinator UUID followed by a colon. If the tools, identity or permissions are missing, leave the settings alone. Never guess the thread.
2. Read `voice.startup` with that exact `call` token. Hey Computer handles model and reasoning first. Its optional custom command runs in the app only. Never run it yourself. If the app confirmed model and reasoning, a speed-only grant can still be available at the first tool turn even if opening speech took longer than 30 seconds. On `pending`, continue the conversation and check once more on the next natural handoff while still fresh. Never wait in a loop. Only `ready` allows the next step.
3. If the user has made a newer choice, stop. Otherwise use `hchat_run` for `voice.claimStartup` with that same `call` once. Require a confirmed `claimed` result. Only the fields in `remaining` are authorised. Hey Computer already resolved the supported speed. Never increase it, infer another fallback, repeat a claim or repeat an uncertain write.
4. Before each change, verify the original active call, exact thread and host, no newer manual choice and the returned `expiresAtMs` deadline. If a supported settings-only exact-thread control exists for a remaining model or reasoning field, apply just that field and check the saved value. Otherwise leave it unverified. For remaining speed, use `set_thread_speed` on this thread and host only if this thread’s actual model matches `target.model` and supports that speed. Check the returned saved speed. If tools are unavailable or the result is unclear, leave it unresolved. A saved choice cannot prove what the first reply used.
