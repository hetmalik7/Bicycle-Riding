#!/usr/bin/env python3
"""Generate the project's original Phase D audio (SFX, loops and calm ambient
music) with only the Python standard library + ffmpeg (libvorbis).

Everything written here is project-owned (no third-party samples). The CC0
world ambience beds live in assets/audio/ambience and are fetched separately by
tools/fetch_ambience.sh.

Run from anywhere:
    python3 tools/gen_audio.py            # writes assets/audio/sfx and assets/audio/music
    python3 tools/gen_audio.py --sfx      # only SFX / loops
    python3 tools/gen_audio.py --music    # only music
"""
from __future__ import annotations

import math
import random
import struct
import subprocess
import sys
import time
import wave
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SFX_DIR = ROOT / "assets" / "audio" / "sfx"
MUSIC_DIR = ROOT / "assets" / "audio" / "music"
SR = 22050
TAU = math.tau


# ---------------------------------------------------------------------------
# WAV / OGG output
# ---------------------------------------------------------------------------
def _clip(v: float) -> float:
    return -1.0 if v < -1.0 else (1.0 if v > 1.0 else v)


def write_channels(path: Path, channels: list[list[float]], rate: int = SR) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    n = len(channels[0])
    ch = len(channels)
    data = bytearray()
    for i in range(n):
        for c in channels:
            data += struct.pack("<h", int(round(_clip(c[i]) * 32767.0)))
    with wave.open(str(path), "wb") as w:
        w.setnchannels(ch)
        w.setsampwidth(2)
        w.setframerate(rate)
        w.writeframes(bytes(data))


def write_wav(name: str, samples: list[float], rate: int = SR, peak: float = 0.85) -> None:
    normalize(samples, peak)
    write_channels(SFX_DIR / name, [samples], rate)


def write_ogg(path: Path, samples: list[float], rate: int = SR, quality: int = 4, peak: float = 0.55) -> None:
    path.parent.mkdir(parents=True, exist_ok=True)
    normalize(samples, peak)
    tmp = path.with_suffix(".tmp.wav")
    write_channels(tmp, [samples], rate)
    try:
        subprocess.run(
            ["ffmpeg", "-y", "-loglevel", "error", "-i", str(tmp),
             "-c:a", "libvorbis", "-q:a", str(quality), str(path)],
            check=True,
        )
    finally:
        if tmp.exists():
            tmp.unlink()


def normalize(samples: list[float], peak: float) -> None:
    m = max((abs(v) for v in samples), default=0.0)
    if m <= 1e-9:
        return
    gain = peak / m
    for i in range(len(samples)):
        samples[i] *= gain


# ---------------------------------------------------------------------------
# Small DSP helpers
# ---------------------------------------------------------------------------
def zeros(seconds: float, rate: int = SR) -> list[float]:
    return [0.0] * int(round(seconds * rate))


def lowpass(x: list[float], fc: float, rate: int = SR) -> list[float]:
    a = 1.0 - math.exp(-TAU * fc / rate)
    y = 0.0
    out = [0.0] * len(x)
    for i, v in enumerate(x):
        y += a * (v - y)
        out[i] = y
    return out


def highpass(x: list[float], fc: float, rate: int = SR) -> list[float]:
    lp = lowpass(x, fc, rate)
    return [v - l for v, l in zip(x, lp)]


def bandpass(x: list[float], lo: float, hi: float, rate: int = SR) -> list[float]:
    return highpass(lowpass(x, hi, rate), lo, rate)


def white(n: int, rng: random.Random) -> list[float]:
    return [rng.uniform(-1.0, 1.0) for _ in range(n)]


def mix_into(dst: list[float], src: list[float], start: int, gain: float = 1.0, wrap: bool = False) -> None:
    n = len(dst)
    m = len(src)
    if wrap:
        for i in range(m):
            dst[(start + i) % n] += src[i] * gain
        return
    end = min(n, start + m)
    if start >= n:
        return
    for i in range(max(0, start), end):
        dst[i] += src[i - start] * gain


def add_tone(dst: list[float], start_s: float, dur_s: float, f0: float, f1: float | None,
             amp: float, attack: float = 0.005, decay: float = 6.0, harmonics: tuple[float, ...] = (1.0,),
             rate: int = SR, wrap: bool = False) -> None:
    n = int(round(dur_s * rate))
    if n <= 0:
        return
    f1 = f0 if f1 is None else f1
    parts = [0.0] * n
    phase = 0.0
    atk = max(attack, 1e-4)
    for i in range(n):
        t = i / rate
        phase += TAU * (f0 + (f1 - f0) * (i / max(1, n - 1))) / rate
        env = (1.0 - math.exp(-t / atk * 4.0)) * math.exp(-t * decay)
        v = 0.0
        for h, hg in enumerate(harmonics, start=1):
            v += hg * math.sin(phase * h)
        parts[i] = v * env * amp
    mix_into(dst, parts, int(round(start_s * rate)), 1.0, wrap)


def add_noise_burst(dst: list[float], start_s: float, dur_s: float, rng: random.Random,
                    amp: float, decay: float, lo: float = 100.0, hi: float = 6000.0,
                    attack: float = 0.003, rate: int = SR) -> None:
    n = int(round(dur_s * rate))
    if n <= 0:
        return
    raw = white(n, rng)
    if lo > 20.0:
        raw = highpass(raw, lo, rate)
    if hi < rate * 0.45:
        raw = lowpass(raw, hi, rate)
    atk = max(attack, 1e-4)
    out = [0.0] * n
    for i in range(n):
        t = i / rate
        env = (1.0 - math.exp(-t / atk * 4.0)) * math.exp(-t * decay)
        out[i] = raw[i] * env * amp
    mix_into(dst, out, int(round(start_s * rate)))


def seamless(src: list[float], loop_len: int, fade_len: int) -> list[float]:
    """Turn raw length loop_len+fade_len into a seamless loop of loop_len.

    The tail (src[loop_len:]) crossfades into the start; the seam then runs from
    src[loop_len-1] to src[loop_len] which are adjacent in the source.
    """
    if len(src) < loop_len + fade_len:
        raise ValueError("seamless source too short")
    out = [0.0] * loop_len
    for i in range(fade_len):
        w = 0.5 - 0.5 * math.cos(math.pi * i / max(1, fade_len - 1))
        out[i] = src[loop_len + i] * (1.0 - w) + src[i] * w
    out[fade_len:] = src[fade_len:loop_len]
    return out


# ---------------------------------------------------------------------------
# One-shot SFX
# ---------------------------------------------------------------------------
def make_ui_tap() -> list[float]:
    n = int(0.075 * SR)
    out = [0.0] * n
    phase = 0.0
    for i in range(n):
        t = i / SR
        f = 1080.0 - 420.0 * (i / n)
        phase += TAU * f / SR
        env = (1.0 - math.exp(-t * 1600.0)) * math.exp(-t * 58.0)
        out[i] = math.sin(phase) * env * 0.8
    add_noise_burst(out, 0.0, 0.012, random.Random(101), 0.35, 160.0, 1800.0, 7000.0)
    return out


def make_pickup() -> list[float]:
    out = zeros(0.42)
    for k, (f, start, amp) in enumerate([(659.25, 0.0, 0.55), (830.61, 0.065, 0.48), (1046.5, 0.13, 0.58)]):
        add_tone(out, start, 0.28, f, f, amp, 0.004, 11.0, (1.0, 0.34, 0.12))
        add_tone(out, start, 0.22, f * 2.0, f * 2.0, amp * 0.14, 0.002, 20.0, (1.0,))
    return out


def make_toast() -> list[float]:
    out = zeros(0.32)
    add_tone(out, 0.0, 0.22, 523.25, 523.25, 0.45, 0.012, 13.0, (1.0, 0.22))
    add_tone(out, 0.075, 0.24, 659.25, 659.25, 0.42, 0.012, 12.0, (1.0, 0.2))
    return out


def make_bike_select() -> list[float]:
    out = zeros(0.85)
    add_noise_burst(out, 0.0, 0.025, random.Random(102), 0.22, 90.0, 1500.0, 6000.0)
    for i, f in enumerate([523.25, 659.25, 783.99, 1046.5]):
        add_tone(out, 0.03 + 0.06 * i, 0.55, f, f, 0.42, 0.006, 5.5, (1.0, 0.28, 0.1))
    return out


def make_bike_swap() -> list[float]:
    out = zeros(0.9)
    rng = random.Random(103)
    for i in range(4):
        add_noise_burst(out, 0.0 + 0.045 * i, 0.02, rng, 0.3 + 0.04 * i, 110.0, 1800.0, 6500.0)
    add_tone(out, 0.2, 0.28, 120.0, 62.0, 0.75, 0.004, 16.0, (1.0, 0.28))
    add_noise_burst(out, 0.2, 0.12, rng, 0.35, 28.0, 200.0, 1600.0)
    for f, start in [(659.25, 0.3), (987.77, 0.38), (1318.5, 0.46)]:
        add_tone(out, start, 0.36, f, f, 0.36, 0.008, 8.5, (1.0, 0.24, 0.08))
    return out


def make_eat() -> list[float]:
    out = zeros(0.52)
    rng = random.Random(104)
    for i, start in enumerate([0.0, 0.15, 0.3]):
        add_noise_burst(out, start, 0.12, rng, 0.7, 24.0, 750.0, 2600.0, 0.004)
        add_tone(out, start, 0.08, 170.0 - 12.0 * i, 130.0, 0.35, 0.004, 30.0, (1.0, 0.25))
    return out


def make_drink() -> list[float]:
    out = zeros(0.62)
    rng = random.Random(105)
    for i, start in enumerate([0.0, 0.17, 0.34]):
        add_tone(out, start, 0.15, 250.0 - 14.0 * i, 155.0, 0.6, 0.008, 17.0, (1.0, 0.25))
        add_noise_burst(out, start, 0.1, rng, 0.14, 22.0, 250.0, 1300.0, 0.01)
    return out


def make_bottle_fill() -> list[float]:
    out = zeros(1.0)
    rng = random.Random(106)
    n = len(out)
    raw = bandpass(white(n, rng), 650.0, 3800.0)
    for i in range(n):
        t = i / SR
        env = min(1.0, t / 0.14) * math.exp(-max(0.0, t - 0.14) * 2.4)
        out[i] += raw[i] * env * 0.55
    for i in range(9):
        start = 0.06 + 0.09 * i + rng.uniform(-0.02, 0.02)
        f = rng.uniform(420.0, 900.0)
        add_tone(out, max(0.0, start), 0.06, f, f * 1.35, 0.22, 0.003, 32.0, (1.0, 0.2))
    return out


def make_repair_success() -> list[float]:
    out = zeros(1.0)
    rng = random.Random(107)
    for i in range(3):
        add_noise_burst(out, 0.02 + 0.055 * i, 0.018, rng, 0.3, 120.0, 1700.0, 6500.0)
    for i, f in enumerate([523.25, 659.25, 783.99, 1046.5]):
        add_tone(out, 0.22 + 0.075 * i, 0.55, f, f, 0.44, 0.006, 5.2, (1.0, 0.3, 0.12))
    return out


def make_repair_fail() -> list[float]:
    out = zeros(0.42)
    add_tone(out, 0.0, 0.14, 233.08, 220.0, 0.5, 0.006, 15.0, (1.0, 0.25, 0.12))
    add_tone(out, 0.15, 0.2, 196.0, 174.61, 0.46, 0.006, 13.0, (1.0, 0.25, 0.12))
    return out


def make_rest() -> list[float]:
    out = zeros(1.6)
    rng = random.Random(108)
    n = len(out)
    raw = bandpass(white(n, rng), 280.0, 1600.0)
    for i in range(n):
        t = i / SR
        env = math.exp(-((t - 0.42) / 0.4) ** 2)
        out[i] += raw[i] * env * 0.28
    for i, f in enumerate([174.61, 261.63, 349.23, 440.0, 523.25]):
        add_tone(out, 0.15 + 0.05 * i, 1.25, f, f, 0.24, 0.25, 1.7, (1.0, 0.22, 0.08))
    return out


def make_mount() -> list[float]:
    out = zeros(0.4)
    rng = random.Random(109)
    add_noise_burst(out, 0.0, 0.022, rng, 0.32, 100.0, 1200.0, 5000.0)
    add_tone(out, 0.02, 0.16, 560.0, 300.0, 0.22, 0.01, 16.0, (1.0, 0.3))
    add_tone(out, 0.045, 0.25, 98.0, 62.0, 0.7, 0.006, 19.0, (1.0, 0.25))
    return out


def make_dismount() -> list[float]:
    out = zeros(0.42)
    rng = random.Random(110)
    add_noise_burst(out, 0.0, 0.02, rng, 0.3, 120.0, 1100.0, 4500.0)
    add_tone(out, 0.03, 0.3, 82.0, 54.0, 0.75, 0.006, 17.0, (1.0, 0.25))
    add_noise_burst(out, 0.03, 0.07, rng, 0.25, 36.0, 150.0, 1200.0)
    return out


def make_footstep_grass(seed: int, dur: float) -> list[float]:
    out = zeros(dur)
    rng = random.Random(seed)
    n = len(out)
    raw = bandpass(white(n, rng), 650.0, 3200.0)
    grain = lowpass(white(n, rng), 85.0)
    for i in range(n):
        t = i / SR
        env = (1.0 - math.exp(-t * 500.0)) * math.exp(-t * 17.0)
        out[i] = raw[i] * env * (0.72 + 0.5 * grain[i]) * 0.8
    return out


def make_footstep_road(seed: int, dur: float) -> list[float]:
    out = zeros(dur)
    rng = random.Random(seed)
    add_noise_burst(out, 0.0, dur, rng, 0.6, 30.0, 140.0, 1900.0, 0.002)
    add_tone(out, 0.0, dur * 0.8, 102.0, 74.0, 0.55, 0.003, 44.0, (1.0, 0.2))
    return out


def make_footstep_mud(seed: int, dur: float) -> list[float]:
    out = zeros(dur)
    rng = random.Random(seed)
    n = len(out)
    raw = bandpass(white(n, rng), 180.0, 1050.0)
    for i in range(n):
        t = i / SR
        env = (1.0 - math.exp(-t * 280.0)) * math.exp(-t * 12.0)
        out[i] += raw[i] * env * 0.95
    add_tone(out, 0.01, min(0.18, dur), 175.0, 105.0, 0.36, 0.008, 19.0, (1.0, 0.2))
    return out


def make_wade_splash() -> list[float]:
    out = zeros(0.55)
    rng = random.Random(120)
    n = len(out)
    raw = bandpass(white(n, rng), 520.0, 4600.0)
    for i in range(n):
        t = i / SR
        env = min(1.0, t / 0.025) * (math.exp(-t * 7.5) + 0.45 * math.exp(-((t - 0.13) / 0.06) ** 2))
        out[i] += raw[i] * env * 0.85
    for i in range(5):
        start = 0.04 + 0.07 * i + rng.uniform(-0.02, 0.02)
        f = rng.uniform(450.0, 950.0)
        add_tone(out, max(0.0, start), 0.055, f, f * 1.3, 0.24, 0.003, 34.0, (1.0, 0.2))
    return out


def make_gear_click() -> list[float]:
    out = zeros(0.11)
    rng = random.Random(121)
    for start in (0.0, 0.026):
        add_noise_burst(out, start, 0.009, rng, 0.65, 190.0, 2400.0, 8000.0, 0.0008)
        add_tone(out, start, 0.045, 2350.0, 2100.0, 0.24, 0.001, 95.0, (1.0, 0.3))
    add_tone(out, 0.026, 0.075, 1420.0, 1380.0, 0.16, 0.002, 55.0, (1.0, 0.2))
    return out


def make_impact() -> list[float]:
    out = zeros(0.75)
    rng = random.Random(122)
    add_tone(out, 0.0, 0.55, 138.0, 42.0, 0.95, 0.004, 8.5, (1.0, 0.3, 0.12))
    add_noise_burst(out, 0.0, 0.42, rng, 0.8, 22.0, 90.0, 2300.0, 0.003)
    for i, f in enumerate([520.0, 790.0, 1210.0, 1730.0]):
        add_tone(out, 0.02 + 0.014 * i, 0.42, f, f * 0.97, 0.18, 0.002, 11.0, (1.0, 0.25))
    return out


# ---------------------------------------------------------------------------
# Seamless loops
# ---------------------------------------------------------------------------
def loop_tire_grass() -> list[float]:
    """Soft rubber/grass swish: airy hiss with gentle grain, no low rumble."""
    loop_n = int(2.0 * SR)
    fade = int(0.25 * SR)
    n = loop_n + fade
    rng = random.Random(201)
    swish = bandpass(white(n, rng), 900.0, 4200.0)
    grain = bandpass(white(n, rng), 2200.0, 5600.0)
    src = [0.0] * n
    for i in range(n):
        t = i / SR
        # 2 s loop -> 3, 5 and 7 Hz are whole cycles at the seam.
        mod = 0.68 + 0.22 * math.sin(TAU * 3.0 * t) + 0.10 * math.sin(TAU * 5.0 * t + 1.1)
        crunch = 0.7 + 0.3 * math.sin(TAU * 7.0 * t + 0.4)
        src[i] = swish[i] * 0.9 * mod + grain[i] * 0.28 * mod * crunch
    return seamless(highpass(src, 600.0), loop_n, fade)


def loop_tire_road() -> list[float]:
    """Smooth road-tire sizzle: fine high hiss and light tread grain."""
    loop_n = int(2.0 * SR)
    fade = int(0.25 * SR)
    n = loop_n + fade
    rng = random.Random(202)
    sizzle = bandpass(white(n, rng), 1400.0, 5600.0)
    tread = bandpass(white(n, rng), 2400.0, 6800.0)
    src = [0.0] * n
    for i in range(n):
        t = i / SR
        # 2 s loop -> 6, 10 and 18 Hz are whole cycles at the seam.
        mod = 0.74 + 0.16 * math.sin(TAU * 6.0 * t) + 0.10 * math.sin(TAU * 10.0 * t + 0.7)
        roll = 0.72 + 0.28 * math.sin(TAU * 18.0 * t)
        src[i] = sizzle[i] * 0.95 * mod + tread[i] * 0.22 * mod * roll
    return seamless(highpass(src, 900.0), loop_n, fade)


def loop_tire_mud() -> list[float]:
    """Wet mud slap: squelchy mid hiss and splatter, no engine-like low drone."""
    loop_n = int(2.0 * SR)
    fade = int(0.25 * SR)
    n = loop_n + fade
    rng = random.Random(203)
    wet = bandpass(white(n, rng), 420.0, 2600.0)
    splatter = bandpass(white(n, rng), 1800.0, 5200.0)
    src = [0.0] * n
    for i in range(n):
        t = i / SR
        # 2 s loop -> 5 and 8 Hz whole cycles at the seam.
        squish = 0.58 + 0.28 * math.sin(TAU * 2.5 * t) + 0.14 * math.sin(TAU * 4.0 * t + 0.8)
        splat = 0.7 + 0.3 * math.sin(TAU * 6.0 * t + 0.3)
        src[i] = wet[i] * 0.9 * squish + splatter[i] * 0.34 * squish * splat
    return seamless(highpass(src, 320.0), loop_n, fade)


def loop_chain_whir() -> list[float]:
    """Bicycle drivetrain: dry link/pawl ticking plus fine metallic hiss."""
    loop_n = int(1.2 * SR)
    fade = int(0.12 * SR)
    n = loop_n + fade
    rng = random.Random(204)
    # Fine chain-roller hiss (high and thin, no low-frequency tone).
    hiss = bandpass(white(n, rng), 2600.0, 7200.0)
    src = [hiss[i] * 0.16 for i in range(n)]
    # 24 short pawl ticks per 1.2 s (20 clicks/s); integer count keeps the seam clean.
    tick_count = 24
    for k in range(tick_count):
        start = int(round(k * loop_n / tick_count))
        dur = int(0.006 * SR)
        # Short bright metallic click: decaying high-passed noise + a tiny ping.
        click = highpass(white(dur, rng), 1800.0)
        ping_f = rng.uniform(3200.0, 4600.0)
        amp = rng.uniform(0.55, 0.95) * (1.0 if k % 2 == 0 else 0.72)
        for j in range(dur):
            t = j / SR
            env = math.exp(-t * 720.0)
            ping = math.sin(TAU * ping_f * t) * math.exp(-t * 1100.0)
            v = (click[j] * 0.8 + ping * 0.55) * env * amp
            w = (start + j) % n
            src[w] += v
    # Smooth the loop tail with the same seamless crossfade as other loops.
    return seamless(src, loop_n, fade)


def loop_wind() -> list[float]:
    """Airy wind rush past the ears: bright band-limited noise with soft gusts."""
    loop_n = int(3.0 * SR)
    fade = int(0.6 * SR)
    n = loop_n + fade
    rng = random.Random(205)
    air = bandpass(white(n, rng), 650.0, 4200.0)
    wisp = bandpass(white(n, rng), 1800.0, 5600.0)
    src = [0.0] * n
    for i in range(n):
        t = i / SR
        # Three seconds -> 1 and 2 cycles are integer at the loop length.
        gust = 0.52 + 0.26 * math.sin(TAU * t / 3.0) + 0.16 * math.sin(TAU * 2.0 * t / 3.0 + 1.3)
        wisp_mod = 0.65 + 0.35 * math.sin(TAU * t / 3.0 + 0.9)
        src[i] = air[i] * 0.9 * gust + wisp[i] * 0.28 * gust * wisp_mod
    return seamless(highpass(src, 450.0), loop_n, fade)


def loop_brake_scrub() -> list[float]:
    """Brake pad/rim scrub: dry friction hiss with a light metallic shiver."""
    loop_n = int(1.5 * SR)
    fade = int(0.2 * SR)
    n = loop_n + fade
    rng = random.Random(206)
    hiss = bandpass(white(n, rng), 2200.0, 6500.0)
    src = [0.0] * n
    for i in range(n):
        t = i / SR
        # 1.5 s loop -> 20 and 14 Hz whole cycles at the seam.
        wobble = 0.8 + 0.2 * math.sin(TAU * 20.0 * t)
        squeal = 0.12 * math.sin(TAU * 1750.0 * t) + 0.05 * math.sin(TAU * 2620.0 * t + 0.5)
        src[i] = hiss[i] * 0.9 * wobble + squeal * wobble * (0.7 + 0.3 * math.sin(TAU * 14.0 * t))
    return seamless(highpass(src, 1200.0), loop_n, fade)


# ---------------------------------------------------------------------------
# Calm ambient music (32 s day, 32 s night, 24 s picker) — seamless loops
# ---------------------------------------------------------------------------
def add_pad(buf: list[float], start_s: float, dur_s: float, freqs: list[float], gain: float,
            attack_s: float, release_s: float, rng: random.Random, rate: int = SR) -> None:
    n = len(buf)
    total = int(round(dur_s * rate))
    start = int(round(start_s * rate))
    for fi, freq in enumerate(freqs):
        phase0 = rng.uniform(0.0, TAU)
        det = 1.0 + (0.0025 if fi % 2 == 0 else -0.0022)
        amp = gain / max(1.0, math.sqrt(len(freqs)))
        for i in range(total):
            t = i / rate
            a = min(1.0, t / attack_s) if attack_s > 0 else 1.0
            r = min(1.0, (dur_s - t) / release_s) if release_s > 0 else 1.0
            env = (0.5 - 0.5 * math.cos(math.pi * a)) * (0.5 - 0.5 * math.cos(math.pi * max(0.0, r)))
            p = TAU * freq * t + phase0
            p2 = TAU * freq * det * t + phase0 * 0.5
            v = math.sin(p) + 0.26 * math.sin(2.0 * p + 0.4) + 0.10 * math.sin(3.0 * p + 1.1) + 0.34 * math.sin(p2)
            buf[(start + i) % n] += v * env * amp


def add_pluck(buf: list[float], start_s: float, freq: float, dur_s: float, gain: float,
              decay: float = 3.4, wrap: bool = True, rate: int = SR) -> None:
    n = len(buf)
    total = int(round(dur_s * rate))
    start = int(round(start_s * rate))
    for i in range(total):
        t = i / rate
        env = (1.0 - math.exp(-t * 420.0)) * math.exp(-t * decay)
        p = TAU * freq * t
        v = math.sin(p) + 0.38 * math.sin(2.0 * p + 0.25) + 0.16 * math.sin(3.0 * p + 0.5) + 0.06 * math.sin(4.0 * p)
        idx = (start + i) % n if wrap else start + i
        if 0 <= idx < n:
            buf[idx] += v * env * gain


def make_music_day() -> list[float]:
    rng = random.Random(301)
    length_s = 32.0
    buf = zeros(length_s)
    chords = [
        [73.42, 110.00, 185.00, 277.18, 329.63],   # Dmaj9
        [61.74, 92.50, 110.00, 146.83, 185.00],    # Bm7
        [49.00, 73.42, 123.47, 164.81, 220.00],    # G6/9
        [55.00, 82.41, 123.47, 138.59, 164.81],    # Aadd9
        [92.50, 146.83, 220.00, 277.18, 329.63],   # D/F#
        [49.00, 73.42, 123.47, 185.00, 220.00],    # Gmaj7
        [82.41, 123.47, 196.00, 293.66, 369.99],   # Em9
        [55.00, 82.41, 146.83, 164.81, 246.94],    # Asus
    ]
    arps = [
        [0, 2, 3, 4, 2, 3], [0, 1, 2, 3, 1, 2], [0, 2, 3, 4, 3, 2], [0, 1, 2, 3, 2, 1],
        [0, 2, 3, 4, 3, 2], [0, 1, 2, 3, 2, 1], [0, 2, 3, 4, 3, 2], [0, 1, 2, 3, 2, 1],
    ]
    arp_times = [0.0, 0.5, 1.0, 1.75, 2.25, 3.0]
    for bar, chord in enumerate(chords):
        t0 = bar * 4.0
        add_pad(buf, t0 - 0.55, 5.0, chord, 0.26, 1.35, 1.6, rng)
        for step, idx in enumerate(arps[bar]):
            note = chord[idx] * 2.0
            ts = t0 + arp_times[step]
            add_pluck(buf, ts, note, 1.8, 0.155, 3.2)
            if step in (2, 4):
                add_pluck(buf, ts + 0.75, note, 1.4, 0.052, 4.2)
    return buf


def make_music_night() -> list[float]:
    rng = random.Random(302)
    length_s = 32.0
    buf = zeros(length_s)
    chords = [
        [73.42, 110.00, 130.81, 164.81, 174.61],   # Dm add9
        [58.27, 87.31, 110.00, 146.83, 174.61],    # Bbmaj7
        [49.00, 73.42, 116.54, 174.61, 220.00],    # Gm9
        [55.00, 82.41, 116.54, 146.83, 164.81],    # Asus
        [73.42, 110.00, 130.81, 174.61, 220.00],   # Dm
        [58.27, 87.31, 116.54, 146.83, 220.00],    # Bbmaj9
        [49.00, 73.42, 116.54, 146.83, 196.00],    # Gm7
        [55.00, 82.41, 110.00, 146.83, 196.00],    # A7sus
    ]
    for bar, chord in enumerate(chords):
        t0 = bar * 4.0
        add_pad(buf, t0 - 0.7, 5.3, chord, 0.25, 1.7, 1.8, rng)
        add_tone(buf, t0, 2.8, chord[0] * 0.5, chord[0] * 0.5, 0.13, 0.5, 1.4,
                 (1.0, 0.2), SR, True)
        bell = chord[3] * 2.0
        add_pluck(buf, t0 + 1.0, bell, 2.6, 0.075, 2.3)
        add_pluck(buf, t0 + 2.0, chord[4] * 2.0, 2.4, 0.06, 2.5)
        add_pluck(buf, t0 + 3.0, bell * 1.5, 2.2, 0.036, 3.1)
    return buf


def make_music_picker() -> list[float]:
    rng = random.Random(303)
    length_s = 24.0
    buf = zeros(length_s)
    chords = [
        [65.41, 98.00, 123.47, 146.83, 164.81],    # Cmaj9
        [55.00, 82.41, 98.00, 130.81, 164.81],     # Am7
        [43.65, 65.41, 82.41, 110.00, 130.81],     # Fmaj7
        [49.00, 73.42, 82.41, 123.47, 146.83],     # G6
    ]
    motif = [
        (0.0, 329.63), (1.25, 392.00), (2.5, 523.25), (3.75, 493.88), (5.0, 392.00),
        (6.0, 329.63),
    ]
    for bar, chord in enumerate(chords):
        t0 = bar * 6.0
        add_pad(buf, t0 - 0.7, 7.3, chord, 0.26, 1.9, 2.0, rng)
        for offset, freq in motif:
            add_pluck(buf, t0 + offset, freq, 2.0, 0.085, 2.8)
    return buf


# ---------------------------------------------------------------------------
# Build all
# ---------------------------------------------------------------------------
def build_sfx() -> None:
    t0 = time.time()
    sfx: dict[str, list[float]] = {
        "ui_tap.wav": make_ui_tap(),
        "pickup.wav": make_pickup(),
        "toast.wav": make_toast(),
        "bike_select.wav": make_bike_select(),
        "bike_swap.wav": make_bike_swap(),
        "eat.wav": make_eat(),
        "drink.wav": make_drink(),
        "bottle_fill.wav": make_bottle_fill(),
        "repair_success.wav": make_repair_success(),
        "repair_fail.wav": make_repair_fail(),
        "rest.wav": make_rest(),
        "mount.wav": make_mount(),
        "dismount.wav": make_dismount(),
        "wade_splash.wav": make_wade_splash(),
        "gear_click.wav": make_gear_click(),
        "impact.wav": make_impact(),
        "tire_grass.wav": loop_tire_grass(),
        "tire_road.wav": loop_tire_road(),
        "tire_mud.wav": loop_tire_mud(),
        "chain_whir.wav": loop_chain_whir(),
        "wind_loop.wav": loop_wind(),
        "brake_scrub.wav": loop_brake_scrub(),
    }
    for i in range(3):
        sfx[f"footstep_grass_{i + 1}.wav"] = make_footstep_grass(400 + i, 0.2)
        sfx[f"footstep_road_{i + 1}.wav"] = make_footstep_road(410 + i, 0.14)
        sfx[f"footstep_mud_{i + 1}.wav"] = make_footstep_mud(420 + i, 0.24)
    peaks = {
        "ui_tap.wav": 0.55, "pickup.wav": 0.78, "toast.wav": 0.5, "bike_select.wav": 0.78,
        "bike_swap.wav": 0.82, "eat.wav": 0.6, "drink.wav": 0.6, "bottle_fill.wav": 0.68,
        "repair_success.wav": 0.8, "repair_fail.wav": 0.55, "rest.wav": 0.62,
        "mount.wav": 0.68, "dismount.wav": 0.7, "wade_splash.wav": 0.68,
        "gear_click.wav": 0.72, "impact.wav": 0.92,
        "tire_grass.wav": 0.5, "tire_road.wav": 0.52, "tire_mud.wav": 0.52,
        "chain_whir.wav": 0.5, "wind_loop.wav": 0.52, "brake_scrub.wav": 0.48,
    }
    for name, samples in sfx.items():
        peak = peaks.get(name, 0.48)
        write_wav(name, samples, SR, peak)
    print(f"wrote {len(sfx)} SFX/loops to {SFX_DIR} in {time.time() - t0:.1f}s")


def build_music() -> None:
    t0 = time.time()
    tracks = [
        ("music_day.ogg", make_music_day(), 4, 0.58),
        ("music_night.ogg", make_music_night(), 4, 0.52),
        ("music_picker.ogg", make_music_picker(), 4, 0.48),
    ]
    for name, samples, q, peak in tracks:
        t1 = time.time()
        write_ogg(MUSIC_DIR / name, samples, SR, q, peak)
        print(f"wrote {name} ({len(samples) / SR:.1f}s) in {time.time() - t1:.1f}s")
    print(f"music done in {time.time() - t0:.1f}s")


def main() -> None:
    args = sys.argv[1:]
    do_sfx = not args or "--sfx" in args
    do_music = not args or "--music" in args
    if do_sfx:
        build_sfx()
    if do_music:
        build_music()


if __name__ == "__main__":
    main()
