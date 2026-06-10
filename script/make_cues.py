#!/usr/bin/env python3
"""Regenerates Resources/cue-*.wav, the cues played when recording starts.

Five short, soft sounds the user can pick between in Settings > Sound:

  pop      two quick rising sine tones, like the macOS dictation chime
  marimba  warm mallet strike with inharmonic bar partials
  droplet  water-drop bloop with an upward pitch chirp
  glass    quiet FM bell shimmer
  wood     soft woodblock knock (resonated noise plus a low thump)

Crackle avoidance, learned from the old blip.wav: raised-cosine attacks,
exponential decays, no feedback delay lines, a gentle global lowpass, and
peak normalization with headroom plus a cosine fade-out at the end.
"""
import math
import random
import struct
import wave
from pathlib import Path

SAMPLE_RATE = 48000


def envelope(t, attack, hold, tau):
    """Raised-cosine attack, optional hold, then exponential decay."""
    if t < 0:
        return 0.0
    if t < attack:
        return 0.5 - 0.5 * math.cos(math.pi * t / attack)
    if t < attack + hold:
        return 1.0
    return math.exp(-(t - attack - hold) / tau)


def lowpass(samples, cutoff_hz):
    k = 1.0 - math.exp(-2.0 * math.pi * cutoff_hz / SAMPLE_RATE)
    out, y = [], 0.0
    for x in samples:
        y += k * (x - y)
        out.append(y)
    return out


def resonator(excitation, freq, bandwidth_hz):
    """Two-pole bandpass: rings the excitation at freq, like a struck body."""
    r = math.exp(-math.pi * bandwidth_hz / SAMPLE_RATE)
    a1 = -2.0 * r * math.cos(2.0 * math.pi * freq / SAMPLE_RATE)
    a2 = r * r
    out, y1, y2 = [], 0.0, 0.0
    for x in excitation:
        y = (1.0 - r) * x - a1 * y1 - a2 * y2
        out.append(y)
        y1, y2 = y, y1
    return out


def render(duration, voices):
    """Mix (start, freq_fn, amp_fn) voices with phase-continuous oscillators."""
    count = int(SAMPLE_RATE * duration)
    out = [0.0] * count
    for start, freq_fn, amp_fn in voices:
        phase = 0.0
        for i in range(count):
            t = i / SAMPLE_RATE - start
            if t < 0:
                continue
            phase += 2.0 * math.pi * freq_fn(t) / SAMPLE_RATE
            out[i] += amp_fn(t) * math.sin(phase)
    return out


def cue_pop():
    """Two quick rising tones (D5 then A5), each with a touch of 2nd harmonic."""
    voices = []
    for start, freq, hold, tau, amp in ((0.0, 587.33, 0.030, 0.050, 1.00),
                                        (0.085, 880.00, 0.030, 0.090, 0.95)):
        for mult, level in ((1.0, 1.0), (2.0, 0.16)):
            voices.append((
                start,
                lambda t, f=freq * mult: f,
                lambda t, a=amp * level, h=hold, k=tau: a * envelope(t, 0.006, h, k),
            ))
    return lowpass(render(0.34, voices), 7000.0)


def cue_marimba():
    """C5 mallet strike: bar partials at ~1 : 3.9 : 9.2 with a tiny pitch settle."""
    base = 523.25
    voices = []
    for mult, amp, tau in ((1.0, 1.00, 0.160), (3.93, 0.30, 0.055), (9.20, 0.06, 0.020)):
        voices.append((
            0.0,
            lambda t, m=mult: base * m * (1.0 + 0.015 * math.exp(-t / 0.018)),
            lambda t, a=amp, k=tau: a * envelope(t, 0.004, 0.0, k),
        ))
    dry = render(0.50, voices)
    # Two fixed lowpassed echoes stand in for a room; no feedback, no metal.
    echo = lowpass(dry, 2800.0)
    for delay_s, gain in ((0.055, 0.14), (0.110, 0.07)):
        d = int(delay_s * SAMPLE_RATE)
        for i in range(d, len(dry)):
            dry[i] += gain * echo[i - d]
    return lowpass(dry, 6500.0)


def cue_droplet():
    """Impact tick, then the classic rising bloop chirp."""
    voices = [
        (0.0, lambda t: 1500.0, lambda t: 0.35 * envelope(t, 0.002, 0.0, 0.012)),
        (0.020,
         lambda t: 620.0 * (1250.0 / 620.0) ** min(t / 0.20, 1.0),
         lambda t: envelope(t, 0.008, 0.0, 0.110)),
    ]
    return lowpass(render(0.32, voices), 6000.0)


def cue_glass():
    """FM bell on D6: inharmonic modulator with a decaying index, very quiet."""
    carrier, ratio = 1174.66, 3.47
    count = int(SAMPLE_RATE * 0.45)
    out, phase_c, phase_m = [], 0.0, 0.0
    for i in range(count):
        t = i / SAMPLE_RATE
        phase_m += 2.0 * math.pi * carrier * ratio / SAMPLE_RATE
        index = 0.9 * math.exp(-t / 0.080)
        phase_c += 2.0 * math.pi * carrier / SAMPLE_RATE
        out.append(envelope(t, 0.003, 0.0, 0.150) * math.sin(phase_c + index * math.sin(phase_m)))
    return lowpass(out, 9000.0)


def cue_wood():
    """Soft knock: 1.1 kHz resonated noise burst over a 196 Hz thump."""
    rng = random.Random(7)
    count = int(SAMPLE_RATE * 0.20)
    burst = [
        (rng.random() * 2.0 - 1.0) * envelope(i / SAMPLE_RATE, 0.0005, 0.0, 0.0015)
        for i in range(count)
    ]
    knock = resonator(burst, 1100.0, 220.0)
    knock = [12.0 * k for k in knock]
    thump = render(0.20, [
        (0.0, lambda t: 196.0, lambda t: 0.55 * envelope(t, 0.003, 0.0, 0.045)),
    ])
    return lowpass([knock[i] + thump[i] for i in range(count)], 5500.0)


# Per-cue peak targets, nudged so brighter sounds don't feel louder.
CUES = {
    "pop": (cue_pop, 0.42),
    "marimba": (cue_marimba, 0.40),
    "droplet": (cue_droplet, 0.42),
    "glass": (cue_glass, 0.32),
    "wood": (cue_wood, 0.45),
}


def write(name, samples, peak):
    fade = int(0.030 * SAMPLE_RATE)
    for i in range(fade):
        samples[len(samples) - fade + i] *= 0.5 + 0.5 * math.cos(math.pi * i / fade)
    gain = peak / max(abs(s) for s in samples)
    samples = [max(-1.0, min(1.0, s * gain)) for s in samples]
    click = max(abs(samples[i] - samples[i - 1]) for i in range(1, len(samples)))
    path = Path(__file__).resolve().parent.parent / "Resources" / f"cue-{name}.wav"
    with wave.open(str(path), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(SAMPLE_RATE)
        out.writeframes(b"".join(struct.pack("<h", round(s * 32767)) for s in samples))
    print(f"wrote {path.name}  peak={peak:.2f}  max_step={click:.3f}")


def main():
    for name, (build, peak) in CUES.items():
        write(name, build(), peak)


if __name__ == "__main__":
    main()
