#!/usr/bin/env python3
"""Writes the four rabbit notification chimes into Sources/OpenIslandApp/Resources.

Run from anywhere: python3 scripts/generate-rabbit-chimes.py
The output is deterministic; the noise in the thump uses a fixed seed.
"""
import math, pathlib, random, struct, wave

SR = 44100
OUT = pathlib.Path(__file__).resolve().parent.parent / "Sources/OpenIslandApp/Resources"
random.seed(7)

def buf(sec): return [0.0] * int(SR * sec)

def add(b, start, samples, gain=1.0):
    i0 = int(start * SR)
    for i, s in enumerate(samples):
        if i0 + i < len(b): b[i0 + i] += s * gain

def note(freq, dur, bend=0.0, decay=18.0, harm=((1, 1.0), (4, 0.25), (10, 0.06)), attack=0.003):
    n = int(SR * dur); o = []; ph = [0.0] * len(harm)
    for i in range(n):
        t = i / SR
        f = freq * (1 + bend * math.exp(-t * 40))
        s = 0.0
        for k, (m, a) in enumerate(harm):
            ph[k] += 2 * math.pi * f * m / SR
            s += a * math.sin(ph[k]) * math.exp(-t * decay * (1 + 0.6 * k))
        env = min(1.0, t / attack) * min(1.0, (dur - t) / 0.01)
        o.append(s * env)
    return o

def thump(dur=0.09, f0=140, f1=55):
    n = int(SR * dur); o = []; ph = 0.0
    for i in range(n):
        t = i / SR
        f = f1 + (f0 - f1) * math.exp(-t * 45)
        ph += 2 * math.pi * f / SR
        noise = (random.random() * 2 - 1) * math.exp(-t * 300) * 0.3
        o.append((math.sin(ph) + noise) * math.exp(-t * 38) * min(1, t / 0.002))
    return o

def boing(dur=0.45, f0=220, f1=520):
    n = int(SR * dur); o = []; ph = 0.0
    for i in range(n):
        t = i / SR; x = t / dur
        f = f0 + (f1 - f0) * x ** 0.6
        f *= 1 + 0.12 * math.sin(2 * math.pi * 22 * t) * (1 - x)
        ph += 2 * math.pi * f / SR
        s = math.sin(ph) + 0.35 * math.sin(2 * ph) + 0.15 * math.sin(3 * ph)
        o.append(s * math.exp(-t * 6) * min(1, t / 0.004) * min(1, (dur - t) / 0.02))
    return o

def squeak(dur, f0, f1):
    n = int(SR * dur); o = []; ph = 0.0
    for i in range(n):
        t = i / SR; x = t / dur
        f = f0 + (f1 - f0) * math.sin(math.pi * x) ** 0.7
        ph += 2 * math.pi * f / SR
        s = math.sin(ph) + 0.5 * math.sin(2 * ph) + 0.3 * math.sin(3 * ph)
        o.append(s * math.sin(math.pi * x) ** 0.5)
    return o

G5, C6, E6, G6 = 783.99, 1046.5, 1318.51, 1567.98
MAR = ((1, 1.0), (4, 0.25), (10, 0.06))
KAL = ((1, 1.0), (2, 0.12), (5.4, 0.18))

def v_hop3():
    b = buf(0.75); add(b, 0.0, thump(), 0.5)
    for k, f in enumerate((G5, C6, E6)):
        add(b, 0.05 + k * 0.105, note(f, 0.4, bend=-0.06, decay=16, harm=MAR), 0.6)
    return b

def v_hop2():
    b = buf(0.7)
    add(b, 0.0, note(C6, 0.45, bend=-0.08, decay=11, harm=KAL), 0.6)
    add(b, 0.13, note(G6, 0.55, bend=-0.08, decay=9, harm=KAL), 0.55)
    return b

def v_boing():
    b = buf(0.55); add(b, 0.0, thump(0.06), 0.4); add(b, 0.02, boing(), 0.55); return b

def v_squeaky_hop():
    b = buf(0.6)
    add(b, 0.0, squeak(0.09, 900, 1500), 0.5)
    add(b, 0.14, squeak(0.09, 1100, 1800), 0.5)
    add(b, 0.28, squeak(0.16, 1300, 2400), 0.55)
    return b

def write(name, b):
    peak = max(1e-9, max(abs(x) for x in b)); g = min(1.0, 0.8 / peak)
    with wave.open(str(OUT / f"{name}.wav"), "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(SR)
        w.writeframes(b"".join(struct.pack("<h", int(x * g * 32767)) for x in b))

# Order matters: v_hop3 and v_boing draw from the seeded generator in turn.
for name, fn in (("rabbit-hop", v_hop3), ("rabbit-kalimba", v_hop2), ("rabbit-boing", v_boing), ("rabbit-squeak", v_squeaky_hop)):
    write(name, fn())
