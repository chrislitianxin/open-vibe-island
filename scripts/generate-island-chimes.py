#!/usr/bin/env python3
"""Writes the Island notification chimes to Sources/OpenIslandApp/Resources.

Run from the repo root: python3 scripts/generate-island-chimes.py
"""

import math
import struct
import wave
from pathlib import Path

RATE = 44_100
# A -17 dBFS peak puts the chimes' RMS near Bottle's (about -29 dBFS).
PEAK = 10 ** (-17 / 20)

E5 = 659.26
B5 = 987.77

# Soft mallet: a fundamental with quiet 2nd and 4th partials that die out
# faster than the fundamental, so the tail stays a pure tone.
PARTIALS = [(1.0, 1.0, 1.0), (2.0, 0.22, 0.45), (4.0, 0.06, 0.25)]


def note(freq, start, length, decay, gain, buffer):
    attack = 0.006
    first = int(start * RATE)
    for i in range(int(length * RATE)):
        t = i / RATE
        sample = sum(
            amp * math.exp(-t / (decay * speed)) * math.sin(2 * math.pi * freq * ratio * t)
            for ratio, amp, speed in PARTIALS
        )
        index = first + i
        if 0 <= index < len(buffer):
            buffer[index] += gain * min(1.0, t / attack) * sample


def chime(notes, duration):
    buffer = [0.0] * int(duration * RATE)
    for freq, start, gain in notes:
        note(freq, start, duration - start, 0.22, gain, buffer)
    fade = int(0.04 * RATE)
    for i in range(fade):
        buffer[-1 - i] *= i / fade
    scale = PEAK / max(abs(s) for s in buffer)
    return [s * scale for s in buffer]


def write(path, samples):
    with wave.open(str(path), "wb") as out:
        out.setnchannels(1)
        out.setsampwidth(2)
        out.setframerate(RATE)
        out.writeframes(b"".join(struct.pack("<h", round(s * 32767)) for s in samples))


resources = Path(__file__).resolve().parent.parent / "Sources/OpenIslandApp/Resources"
write(resources / "island-attention.wav", chime([(E5, 0.0, 0.8), (B5, 0.11, 1.0)], 0.75))
write(resources / "island-done.wav", chime([(B5, 0.0, 0.9), (E5, 0.12, 1.0)], 0.75))
