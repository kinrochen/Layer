"""Original 120 BPM score and foley for Layer. All sounds are synthesized here."""

import sys
from pathlib import Path

import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, fftconvolve, sosfilt

RATE = 48_000
DURATION = 24
TAU = 2 * np.pi
rng = np.random.default_rng(142)
music = np.zeros((DURATION * RATE, 2))
rhythm = np.zeros_like(music)


def clock(seconds):
    return np.arange(round(seconds * RATE)) / RATE


def tone(note, t):
    return TAU * (440 * 2 ** ((note - 69) / 12)) * t


def air(t, low, high):
    band = butter(2, [low, high], btype="bandpass", fs=RATE, output="sos")
    x = sosfilt(band, rng.standard_normal(len(t)))
    return x / x.std()


def play(track, start, x, gain, pan=0):
    i = round(start * RATE)
    dest = track[i:i + len(x)]
    fade = np.minimum(1, np.arange(len(x), 0, -1) / (RATE * 0.015))
    dest += (x * fade)[:len(dest), None] * gain * np.sqrt([1 - pan, 1 + pan])


def key(start, note, gain, pan=0, length=1.5):
    # Felt attack, a slightly inharmonic tine, then a round, sustained body.
    t = clock(length)
    p = tone(note, t + 0.00005 * np.sin(17 * t))
    x = np.sin(p + 0.65 * np.exp(-12*t) * np.sin(2.012*p))
    x += 0.27 * np.sin(2.003*p) * np.exp(-5*t) + 0.12 * np.sin(4.02*p) * np.exp(-9*t)
    env = (1 - np.exp(-450*t)) * np.exp(-3.2*t) * np.minimum(1, (length-t)*6)
    play(music, start, x * env, gain, pan)


def harmony(start, length, root, notes):
    t = clock(length + 0.48)
    env = (1 - np.exp(-10*t)) * np.exp(-4*np.maximum(t-length+0.13, 0))
    for i, note in enumerate(notes):
        key(start + i*0.014, note, 0.076, (-1)**i * 0.35, length)
        for side in (-1, 1):
            p = tone(note + 0.045*side, t) + 0.31*np.sin(7*t + i)
            play(music, start, (np.sin(p) + 0.19*np.sin(2*p)) * env, 0.027, side)
    # Leave space around the departure chime and the final two chords.
    sustained = start in (0, 10, 12, 20, 21)
    if not sustained:
        key(start+0.77, notes[-2], 0.075, -0.5, 0.4)
        key(start+1.26, notes[-1], 0.061, 0.48, 0.6)
    pulses = [(0, length)] if sustained else [(0, 0.7), (0.76, 0.5), (1.36, 0.57)]
    for offset, duration in pulses:
        t = clock(duration)
        p = tone(root, t)
        bass = np.sin(p) + 0.38*np.sin(2*p) + 0.17*np.sin(3*p)
        env = (1 - np.exp(-22*t)) * np.exp(-1.35*t) * np.minimum(1, (duration-t)*10)
        play(rhythm, start+offset, bass * env, 0.17 if start == 0 else 0.29)


# A two-bar break for the train, then the reprise and logo cadence.
for chord in [
    (0, 2, 31, [50, 54, 59, 69]), (2, 2, 33, [52, 57, 61, 71]),
    (4, 2, 35, [54, 57, 62, 69]), (6, 2, 30, [50, 57, 62, 64]),
    (8, 2, 31, [50, 54, 59, 69]), (10, 2, 33, [52, 57, 61, 71]),
    (12, 2, 35, [54, 57, 62, 73]), (14, 2, 33, [52, 57, 61, 71]),
    (16, 2, 30, [50, 57, 61, 64]), (18, 2, 31, [50, 54, 59, 66]),
    (20, 1, 33, [52, 57, 62, 71]), (21, 3, 38, [54, 57, 64, 69]),
]:
    harmony(*chord)

for start, note in [
    (0.04, 74), (0.405, 78), (1, 71), (1.75, 69),
    (2, 76), (2.5, 71), (3, 73), (3.5, 76), (4, 78),
    (4.75, 74), (5.13, 73), (5.5, 71), (6, 69), (6.38, 76), (7, 74),
    (7.76, 69), (8, 74), (8.38, 78), (9, 71), (9.75, 69),
    (10, 76), (10.75, 73), (11, 71), (12, 78), (12.76, 74), (13.5, 69),
    (14, 76), (14.38, 73), (15, 71), (15.5, 73), (16, 69),
    (16.76, 66), (17.38, 69), (17.75, 71), (18, 74), (18.38, 78), (19, 71),
    (19.75, 74), (20, 76), (20.5, 73), (21, 74), (21.375, 81),
]:
    key(start, note, 0.173 if start % 1 == 0 else 0.137, 0.1*np.cos(4*start))

# A short, pitched kick, dry rim and shuffled brushed hats.
for start in [0, 2, 2.75, 3.5, 4, 4.75, 5.25, 6, 7.5, 8, 8.75, 9.5,
              10, 11.25, 12, 13.5, 14, 14.75, 15.25, 16, 17, 18, 18.75, 19.25, 20, 21]:
    t = clock(0.38)
    kick = np.sin(TAU * (52*t + 1.95*(1-np.exp(-65*t))))
    play(rhythm, start, kick * (1-np.exp(-1200*t)) * np.exp(-13*t), 0.28 if start == 0 else 0.5)

for beat in range(4, 40):
    start = beat*0.5
    if 10 <= start < 13.5:
        continue  # The keyboard and wheels carry the beat.
    if beat % 2 and beat not in (13, 33):
        t = clock(0.18)
        snap = np.sin(TAU*208*t) * np.exp(-43*t)
        snap += 0.43*air(t, 950, 7200) * np.exp(-25*t)
        play(rhythm, start+0.009, snap, 0.157)
    if beat not in (12, 32, 39):
        for offset, gain in [(0.25, 0.048), (0.39, 0.019)]:
            t = clock(0.1)
            hat = air(t, 5900, 13200) * (1-np.exp(-850*t)) * np.exp(-58*t)
            play(rhythm, start+offset, hat, gain, (-1)**beat * 0.43)

# Soft mouse detents, from Finder to the last drop in Mail.
for i, hit in enumerate([1, 2.5, 5, 7.75, 8.5, 9, 11.25, 14, 14.72, 16, 17, 17.75]):
    t = clock(0.12)
    pop = np.sin(TAU * ((370 + (i%5)*47)*t + 1.55*(1-np.exp(-114*t))))
    tap = pop*np.exp(-53*t) + 0.64*air(t, 850, 6100)*np.exp(-168*t)
    play(rhythm, hit, tap, 0.19, 0.3*np.sin(2*i))

# A spacebar press and release, then six lighter keystrokes for 写影展邀请函.
for i, hit in enumerate([5.5, 7, 9.90, 10.04, 10.19, 10.33, 10.48, 10.62]):
    t = clock(0.075)
    f = (260 if i < 2 else 475) * rng.uniform(0.93, 1.07)
    for offset, strength in [(0, 0.13), (0.057, 0.049)]:
        clack = np.sin(TAU*f*t) * np.exp(-104*t)
        clack += 0.62*air(t, 1300, 7400) * np.exp(-168*t)
        play(rhythm, hit+offset, clack, strength, (-1)**i * 0.16)
        f *= 1.52

# The train's two-note door chime hands the melody back to the piano on beat one.
for hit, note in [(11.375, 81), (11.75, 76)]:
    t = clock(1.3)
    p = tone(note, t)
    bell = np.sin(p) + 0.42*np.sin(1.004*p) + 0.2*np.sin(2.71*p)*np.exp(-9*t)
    env = (1-np.exp(-115*t)) * np.exp(-3.9*t)
    play(music, hit, bell*env, 0.16)

# Paired wheel impacts approach each other as the carriage accelerates.
for hit, spacing in [(11.95, 0.16), (12.48, 0.14), (12.91, 0.12), (13.26, 0.1), (13.56, 0.09)]:
    t = clock(0.2)
    for offset, gain in [(0, 0.08), (spacing, 0.057)]:
        wheel = np.sin(TAU*129*t) * np.exp(-25*t) + 0.6*air(t, 360, 1800)*np.exp(-48*t)
        play(rhythm, hit+offset, wheel, gain, (hit-12.8)*0.4)

for side in (-1, 1):
    t = clock(2.48)
    roll = air(t, 78, 360) + 0.31*air(t, 690, 2000)
    play(music, 11.37, roll*np.sin(np.pi*t/2.48)**1.7, 0.031, side)
    t = clock(DURATION)
    surf = air(t, 190, 1700) * (0.55 + 0.45*np.cos(1.89*t+side*0.21))
    play(music, 0, surf, 0.009, side)
    for hit in [3.5, 5.5, 7, 9, 11.52, 15, 16.46, 18.1, 20.5, 21]:
        t = clock(0.82)
        env = np.exp(-((t-0.43-side*0.044)/0.14)**2)
        swish = air(t, 145, 980) + 0.34*air(t, 1400, 5200)
        play(music, hit-0.43, swish*env, 0.053 if hit in (3.5, 20.5) else 0.032, side)

# Ping-pong echo and a diffuse stereo tail. Keep low end and drums centered.
delay = int(RATE * 0.375)
music[delay:] += music[:-delay, ::-1] * 0.17
t = clock(1.65)
for side in (0, 1):
    ir = air(t, 280, 6300) * np.exp(-4*t) * (1-np.exp(-40*t))
    ir /= np.linalg.norm(ir)
    music[:, side] += fftconvolve(music[:, side], ir)[:len(music)] * 0.105

t = clock(DURATION)
mix = 0.81 * np.tanh(1.23 * (music + rhythm))
mix *= (np.minimum(1, t*100) * np.clip((DURATION-t)/1.5, 0, 1)**2)[:, None]
out = Path(sys.argv[1])
out.parent.mkdir(parents=True, exist_ok=True)
wavfile.write(out, RATE, np.round(mix * 32767).astype(np.int16))
