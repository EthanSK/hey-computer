#!/usr/bin/env python3
"""Reproduce HelloChat's short original cues. No speech synthesis or playback.

Usage: make-feedback-sounds.py [output-directory]   (default: Resources/Sounds)
Every phrase has a cue (PhraseSlot.cue in FeedbackSounds.swift). The original chimes below are
unchanged; command cues use deliberately different, playful shapes so each can be learned by ear.
"""
import math
from pathlib import Path
import struct
import sys
import wave

root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent / "Resources" / "Sounds"
root.mkdir(parents=True, exist_ok=True)
rate = 44100
for name, notes in [("Wake", (659.25, 987.77)), ("Ended", (659.25, 439.99)),
                    ("MicrophoneDetected", (784.0,)),
                    ("MicrophoneMuted", (523.25, 349.23)),
                    ("MicrophoneUnmuted", (349.23, 523.25)),
                    ("SpeakersMuted", (440.0, 293.66)),
                    ("SpeakersUnmuted", (293.66, 440.0))]:
    values = []
    for index in range(int(rate * 0.36)):
        t = index / rate
        value = 0.0
        for offset, frequency in zip((0.0, 0.105), notes):
            age = t - offset
            if age >= 0:
                envelope = min(1, age / 0.008) * math.exp(-age * 18)
                value += 0.22 * envelope * (math.sin(2 * math.pi * frequency * age) + 0.15 * math.sin(2 * math.pi * frequency * 2 * age))
        # A short tail fade keeps the end click-free.
        value *= min(1, (0.36 - t) / 0.025)
        values.append(struct.pack('<h', round(max(-1, min(1, value)) * 32767)))
    with wave.open(str(root / f"{name}.wav"), 'wb') as out:
        out.setparams((1, 2, rate, 0, 'NONE', 'not compressed'))
        out.writeframes(b''.join(values))

# Command cues ---------------------------------------------------------------------------------
SQUAREISH = ((1, 1.0), (3, 0.3), (5, 0.12))  # Soft retro square: video.
WOOD = ((1, 1.0), (2.76, 0.45), (5.4, 0.15))  # Inharmonic knock: switching.
SPRING = ((1, 1.0), (2, 0.35), (3, 0.1))     # Springy: opening.
SWEEP = ((1, 1.0), (2, 0.2))                 # Smooth glide: zoom.
BUBBLE = ((1, 1.0), (1.5, 0.24))             # Hollow bubble: alternate speaker silence.


def loudness(samples):
    """Loudest 100 ms RMS, so short and long cues sit at the same level as the chimes."""
    window = int(rate * 0.1)
    return max(math.sqrt(sum(v * v for v in samples[start:start + window]) / window)
               for start in range(0, max(1, len(samples) - window + 1), window // 4))


with wave.open(str(root / "MicrophoneMuted.wav"), 'rb') as reference:
    data = reference.readframes(reference.getnframes())
target = loudness([v / 32767 for v in struct.unpack(f'<{len(data) // 2}h', data)])


def voice(duration, frequency, partials, envelope):
    """frequency(t) and envelope(t) shape one voice; phase is accumulated so glides stay smooth."""
    phase, samples = 0.0, []
    for index in range(int(rate * duration)):
        t = index / rate
        phase += frequency(t) / rate
        samples.append(envelope(t) * sum(level * math.sin(2 * math.pi * multiple * phase) for multiple, level in partials))
    return samples


def hits(duration, starts, frequencies, partials, decay, length):
    """Short separate notes, such as the two pause bars or a tick-tock."""
    samples = []
    for index in range(int(rate * duration)):
        t, value = index / rate, 0.0
        for start, frequency in zip(starts, frequencies):
            age = t - start
            if 0 <= age < length:
                shape = min(1, age / 0.002, (length - age) / 0.012) * math.exp(-age * decay)
                value += shape * sum(level * math.sin(2 * math.pi * frequency * multiple * age) for multiple, level in partials)
        samples.append(value)
    return samples


def write(name, samples, gain=1.0):
    duration = len(samples) / rate
    faded = [v * min(1, (i / rate) / 0.003, (duration - i / rate) / 0.02) for i, v in enumerate(samples)]
    scale = min(target / loudness(faded), 0.6 / max(abs(v) for v in faded)) * gain
    with wave.open(str(root / f"{name}.wav"), 'wb') as out:
        out.setparams((1, 2, rate, 0, 'NONE', 'not compressed'))
        out.writeframes(b''.join(struct.pack('<h', round(max(-1, min(1, v * scale)) * 32767)) for v in faded))


# Pause video: two identical blips, like the two bars of a pause symbol.
write("VideoPaused", hits(0.22, (0.0, 0.12), (587.33, 587.33), SQUAREISH, 6, 0.07))
# Play video: one retro note that bends up a fifth and holds, like pressing play.
write("VideoPlayed", voice(0.3, lambda t: 392.0 * 1.5 ** min(1, t / 0.08), SQUAREISH,
                           lambda t: math.exp(-max(0.0, t - 0.1) * 10)))
# Music phrases acknowledge a hardware toggle, not a confirmed playing/paused state.
# A short mellow double tap and rising three-note pluck distinguish them from video cues.
write("MusicPause", hits(0.28, (0.0, 0.14), (261.63, 261.63), SPRING, 14, 0.12))
write("MusicPlay", hits(0.32, (0.0, 0.08, 0.16), (261.63, 329.63, 392.0), SPRING, 16, 0.14))
# Switch app: a high-low wooden tick-tock, flipping from one app to another.
write("SwitchApp", hits(0.22, (0.0, 0.085), (1318.51, 987.77), WOOD, 50, 0.13))
# Open app: a springy boing that pops up and wobbles.
write("OpenApp", voice(0.4, lambda t: 392.0 * (0.6 + 0.4 * min(1, t / 0.03)) * (1 + 0.18 * math.exp(-t * 7) * math.sin(2 * math.pi * 15 * t)),
                       SPRING, lambda t: math.exp(-t * 6)))
# Zoom in / out: a smooth whoop sweeping up or down more than two octaves.
write("ZoomIn", voice(0.34, lambda t: 300.0 * 5 ** (t / 0.34), SWEEP, lambda t: math.sin(math.pi * t / 0.34) ** 0.7))
write("ZoomOut", voice(0.34, lambda t: 1500.0 / 5 ** (t / 0.34), SWEEP, lambda t: math.sin(math.pi * t / 0.34) ** 0.7))
# Silent is a bubble that drops, then jumps up and pops. Silence keeps its original chime.
write("Silent", voice(0.26, lambda t: (1050.0 / 4 ** (t / 0.085)) if t < 0.085 else (760.0 * 2 ** ((t - 0.085) / 0.175)),
                      BUBBLE, lambda t: math.exp(-10 * t)))

# A rising two-note bell acknowledges opening the active Voice conversation.
write("ShowVoice", hits(0.31, (0.035, 0.09, 0.205), (1746, 1556, 2093), WOOD, 43, 0.06))
# Separate command identity; keep every older cue byte-identical. — GPT-6.1 Sol
write("ShowTranscription", hits(0.36, (0.0, 0.11, 0.24), (932.33, 1396.91, 622.25), SPRING, 29, 0.08))
# Show chat owns a new cue; alternate titles/phrases share this command identity. — GPT-6.1 Sol
write("ShowChat", hits(0.34, (0.0, 0.07, 0.21), (698.46, 1046.50, 830.61), BUBBLE, 24, 0.09))
write("SpotifyVolume", hits(0.28, (0.0, 0.06, 0.15), (660, 880, 1100), BUBBLE, 35, 0.08))
# Mac output volume has its own cue; no route, mute or live playback change. — GPT-6.1 Sol
write("YouTubeVolume", hits(0.25, (0.0, 0.085), (659.25, 1318.5), WOOD, 30, 0.1))
write("OutputVolume", hits(0.25, (0.0, 0.095), (784, 1174.66), WOOD, 30, 0.1))
# A low/high/low hollow triplet distinguishes physical output switching from volume and Voice.
# The default belongs to SpeakerOutput, including every saved destination. — GPT-6.1 Sol
write("SpeakerOutput", hits(0.43, (0.0, 0.17, 0.32), (110, 1760, 220), BUBBLE, 8, 0.07))
# Input selection owns a distinct cue; this generator never changes audio routes. — GPT-6.1 Sol
write("SwitchInput", hits(0.31, (0.0, 0.09, 0.19), (349.23, 698.46, 523.25), WOOD, 23, 0.085))

write("Rewind", hits(0.37, (0.0, 0.085, 0.185), (1397, 932, 740), SQUAREISH, 40, 0.1))
write("RewindFive", hits(0.39, (0.0, 0.065, 0.23), (880, 698, 523), SQUAREISH, 38, 0.1))
write("RewindTen", hits(0.39, (0.0, 0.155, 0.21, 0.29), (1568, 1175, 880, 659), SQUAREISH, 38, 0.1))


# Reply keeps its original quiet cue. Ethan's later every-command sound request adds
# distinct cues for the other accepted controls; ordinary pauses stay silent. — GPT-6.1 Sol
write("NotificationReplyAccepted", hits(0.18, (0.0,), (1046.5,), SPRING, 35, 0.14), gain=0.35)
write("NotificationReplyEnded", hits(0.24, (0.0, 0.13), (1396.91, 2093.0), WOOD, 27, 0.08), gain=0.35)
write("NotificationReplyCancelled", hits(0.29, (0.0, 0.075, 0.21), (415.30, 311.13, 207.65), BUBBLE, 26, 0.065), gain=0.35)
write("NotificationSpeakingStopped", hits(0.16, (0.0,), (196.0,), WOOD, 22, 0.13), gain=0.35)
write("NotificationChatOpened", hits(0.28, (0.0, 0.12), (587.33, 1174.66), BUBBLE, 25, 0.08), gain=0.35)

# A distinct ascending three-note cue after the requested chat speed is confirmed. — GPT-6.1 Sol
write("SetSpeed", hits(0.24, (0.0, 0.065, 0.13), (493.88, 739.99, 1108.73), WOOD, 28, 0.09))
write("CustomScript", hits(0.31, (0.0, 0.045, 0.17), (1568, 659.25, 1046.5), SPRING, 38, 0.095))

# Separate native output/navigation/media commands, generated without playing anything. — GPT-6.1 Sol
write("NextTrack", hits(0.24, (0.0, 0.065, 0.13), (523, 784, 1046), SPRING, 30, 0.08))
write("Back", hits(0.23, (0.0, 0.1), (1174.66, 784), WOOD, 35, 0.09))
write("Forward", hits(0.23, (0.0, 0.1), (784, 1174.66), WOOD, 35, 0.09))

# Codex horizontal presets: two distinct wooden expansion patterns. — GPT-6.1 Sol
write("CodexWidthHalf", hits(0.30, (0.0, 0.10), (698.46, 1046.50), WOOD, 24, 0.16))
write("SnapLeft", hits(0.28, (0.0, 0.11), (987.77, 659.25), WOOD, 74, 0.14))
write("SnapRight", hits(0.28, (0.0, 0.11), (659.25, 987.77), WOOD, 75, 0.14))
write("SnapFull", hits(0.34, (0.0, 0.085, 0.17), (659.25, 987.77, 1318.51), WOOD, 76, 0.13))
write("CodexWide", hits(0.38, (0.0, 0.08, 0.20), (523.25, 783.99, 1174.66), WOOD, 20, 0.17))

# OI-187 combined Mute Chat / Unmute Chat: a low hollow three-step fall or rise, unlike the
# two-note microphone and speaker chimes. Older cues stay byte-identical. — Claude Opus 5.5
write("ChatMuted", hits(0.33, (0.0, 0.09, 0.18), (622.25, 466.16, 311.13), BUBBLE, 22, 0.08))
write("ChatUnmuted", hits(0.33, (0.0, 0.09, 0.18), (311.13, 466.16, 622.25), BUBBLE, 22, 0.08))

# OI-178/OI-186 absolute Set zoom ("Set zoom 150"): the zoom family's smooth glide, but short and
# landing on one held note with a wooden tick where it lands, so it sounds like "zoom to exactly
# here" rather than the open-ended ZoomIn/ZoomOut sweeps. Appended last so every older cue's
# recipe, and therefore its bytes, stay unchanged. — Claude Opus 5.5
set_zoom_glide = voice(0.32, lambda t: 440.0 * 2 ** min(1, t / 0.1), SWEEP,
                       lambda t: min(1, t / 0.01) * math.exp(-max(0.0, t - 0.1) * 9))
set_zoom_tick = hits(0.32, (0.1,), (1760.0,), WOOD, 40, 0.06)
write("SetZoom", [glide + 0.5 * tick for glide, tick in zip(set_zoom_glide, set_zoom_tick)])

# Agent Flow recording: three soft rising taps, distinct from launching an app.
write("AgentFlowRecording", hits(0.3, (0.0, 0.09, 0.18), (440.0, 554.37, 659.25), WOOD, 23, 0.1))
# Stop Agent Flow answers the rising Start cue with a short falling pair.
write("AgentFlowStopped", hits(0.27, (0.0, 0.12), (659.25, 440.0), WOOD, 23, 0.1))
# “Send Agent Flow” has its own short pickup and high final tap. The cue
# signals the recording request. It cannot imply that the message was sent.
write("AgentFlowSend", hits(0.31, (0.0, 0.055, 0.19), (587.33, 493.88, 987.77), WOOD, 24, 0.085))
