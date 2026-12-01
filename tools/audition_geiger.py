"""Audition the retuned counter: the states she named, mixed as the game mixes them.

The point of this file is that loudness is judged, not claimed.  Each state is
the working bed (core_3 + mains_3 + pump_3 + flow_2, i.e. a plant at nominal
heat with the pump running) plus the counter train the Lua picks, at the gain
the Lua picks, through the same two multipliers the engine applies:

    XML volume 5 on the train  ->  x0.5
    AB.play gain g at dial 10   ->  x0.5 * g

All states go through ONE master gain, so an idle bed and a runaway keep their
relative levels -- per-file peak normalisation would erase the thing being
judged.  A-weighted levels are printed next to the files because the counter
lives at 3 kHz where the bed has almost nothing, so a plain RMS comparison
understates how loud it reads.

    python tools/audition_geiger.py
"""
import os
import shutil
import subprocess
import sys
import wave

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT = os.path.join(HERE, "audition_geiger")
WAV = os.path.join(ROOT, "audio", "waves", "effects_lily")

# fission values she named, plus the two ends of the band
STATES = (1000, 2000, 4000, 6000, 10000, 20000, 50000)
BED = (("lily_aux_core_3", 5), ("lily_aux_mains_3", 5),
       ("lily_aux_pump_3", 5), ("lily_aux_flow_2", 5))
SECONDS = 6.0
SILENCE = 0.8
# the dial's calibrated base at position 10: every layer is scaled by this now
DIAL_REF = 0.05


def read(name):
    with wave.open(os.path.join(WAV, name + ".wav"), "rb") as w:
        sr = w.getframerate()
        nch = w.getnchannels()
        raw = w.readframes(w.getnframes())
    x = np.frombuffer(raw, dtype="<i2").astype(np.float32) / 32768.0
    if nch > 1:
        x = x.reshape(-1, nch).mean(axis=1)
    return x, sr


def curve(fissions):
    """(fission, name, gain) straight out of the module via lua."""
    cmd = ["lua", os.path.join(HERE, "curve_query.lua")] + [str(int(f)) for f in fissions]
    out = subprocess.run(cmd, cwd=ROOT, capture_output=True, text=True, check=True).stdout
    rows = []
    for line in out.strip().splitlines():
        f, name, gain = line.split("\t")
        rows.append((int(f), name, float(gain)))
    return rows


def a_weight(x, sr):
    """A-weighted RMS, FFT domain: what an ear does to a 3 kHz click."""
    spec = np.fft.rfft(x)
    f = np.fft.rfftfreq(len(x), 1.0 / sr)
    f = np.maximum(f, 1.0)
    # IEC 61672 A-curve, analytic
    ra = (12194.0 ** 2 * f ** 4) / ((f ** 2 + 20.6 ** 2)
                                    * np.sqrt((f ** 2 + 107.7 ** 2) * (f ** 2 + 737.9 ** 2))
                                    * (f ** 2 + 12194.0 ** 2))
    w = ra / 0.7943
    y = np.fft.irfft(spec * w, n=len(x))
    return 20.0 * np.log10(np.sqrt(np.mean(y ** 2)) + 1e-12)


def rms_db(x):
    return 20.0 * np.log10(np.sqrt(np.mean(x ** 2)) + 1e-12)


def loop_of(x, n, sr):
    """`n` seconds of a looped file, tiled."""
    need = int(n * sr)
    reps = int(np.ceil(need / len(x)))
    return np.tile(x, reps)[:need]


def resample(x, sr_from, sr_to):
    """FFT resample.  The stems ship at 22050 and the clicks at 44100; a box
    decimation would fold 8-22 kHz straight onto the click's own band."""
    if sr_from == sr_to:
        return x
    n_to = int(round(len(x) * sr_to / sr_from))
    spec = np.fft.rfft(x)
    out = np.fft.irfft(spec[: n_to // 2 + 1], n=n_to)
    return out * (len(out) / max(len(x), 1))


def main():
    os.makedirs(OUT, exist_ok=True)
    rows = curve(STATES)

    bed = None
    for name, xmlvol in BED:
        x, sr = read(name)
        seg = loop_of(x, SECONDS + SILENCE, sr) * (xmlvol / 10.0)
        bed = seg if bed is None else bed + seg
    bed = bed[: int((SECONDS + SILENCE) * sr)] * DIAL_REF   # the dial applies to the bed too

    states = []
    for fission, name, gain in rows:
        c, csr = read(name)
        click = loop_of(c, SECONDS, csr) * (DIAL_REF * gain)   # the dial, then the ladder gain
        click = resample(click, csr, sr)
        mix = bed.copy()
        n = len(click)
        mix[:n] += click
        states.append((fission, name, gain, click, mix))

    peak = max(np.max(np.abs(s)) for _, _, _, _, s in states) or 1.0
    master = 0.89 / peak
    print("master gain %.2f dB, one gain for every state" % (20 * np.log10(master)))
    bed_a = a_weight(bed, sr)
    print("bed alone (A-weighted): %.1f dB   -- every level below is pre-master,"
          " so it can be compared with this" % bed_a)
    print("%-8s %-22s %-7s %-11s %-11s %-9s %-6s" %
          ("fission", "train", "gain", "counter B", "counter A", "mix A", "vs bed"))

    montage = []
    for fission, name, gain, click, mix in states:
        m = mix * master
        path = os.path.join(OUT, "g_%05d_%s.wav" % (fission, name.replace("lily_aux_geiger_r", "r")))
        with wave.open(path, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(sr)
            w.writeframes((np.clip(m, -1, 1) * 32767).astype("<i2").tobytes())
        montage.append(m)
        print("%-8d %-22s %-7.2f %-11.1f %-11.1f %-9.1f %+.1f"
              % (fission, name, gain,
                 rms_db(click), a_weight(click, sr), a_weight(mix, sr),
                 a_weight(mix, sr) - bed_a))

    # one montage, silence-separated, bed-only first as the reference
    gap = np.zeros(int(SILENCE * sr), dtype=np.float32)
    parts = [bed * master, gap]
    for m in montage:
        parts.append(m)
        parts.append(gap)
    cat = np.concatenate(parts)
    mp = np.clip(cat, -1, 1)
    wav_path = os.path.join(OUT, "c00_geiger_states.wav")
    with wave.open(wav_path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(sr)
        w.writeframes((mp * 32767).astype("<i2").tobytes())
    mp3 = wav_path.replace(".wav", ".mp3")
    to_mp3(wav_path, mp3)
    print("\nmontage: %s" % mp3)
    print("order: bed only, then " + ", ".join("%d F" % f for f, _, _, _, _ in states))

    # ---- the one judgement the numbers cannot make: how loud the working band
    # should be.  Three mixes of the same 2000 F state, differing only by the
    # gain on the counter (-6 / shipped / +5 dB), all through the same master.
    want = [s for s in states if s[0] == 2000]
    if want:
        _, name, gain, click, mix = want[0]
        variants = [("quiet", -6.0), ("shipped", 0.0), ("loud", 5.0)]
        parts = []
        print("\nworking-band level (2000 F), A-weighted mix:")
        for label, offset in variants:
            k = 10.0 ** (offset / 20.0)
            m = bed.copy()
            m[:len(click)] += click * k
            m = m * master
            parts.append(m)
            parts.append(np.zeros(int(SILENCE * sr), dtype=np.float32))
            path = os.path.join(OUT, "l_%s_%+d_db.wav" % (label, int(offset)))
            with wave.open(path, "wb") as w:
                w.setnchannels(1)
                w.setsampwidth(2)
                w.setframerate(sr)
                w.writeframes((np.clip(m, -1, 1) * 32767).astype("<i2").tobytes())
            print("  %-8s %+4.0f dB on the counter   mix A %.1f dB (%+.1f vs bed)   %s"
                  % (label, offset, a_weight(m / master, sr),
                     a_weight(m / master, sr) - bed_a, os.path.basename(path)))
        lw = os.path.join(OUT, "c01_working_level.wav")
        with wave.open(lw, "wb") as w:
            w.setnchannels(1)
            w.setsampwidth(2)
            w.setframerate(sr)
            w.writeframes((np.clip(np.concatenate(parts), -1, 1) * 32767).astype("<i2").tobytes())
        lm = lw.replace(".wav", ".mp3")
        to_mp3(lw, lm)
        print("  montage: %s  (quiet, shipped, loud)" % lm)


def to_mp3(wav_path, mp3_path):
    exe = shutil.which("ffmpeg")
    if not exe:
        print("  (ffmpeg not on PATH; wav kept)")
        return
    exe = exe.replace("/c/", "C:/").replace("/h/", "H:/")
    subprocess.run([exe, "-y", "-loglevel", "error", "-i", wav_path, "-b:a", "160k", mp3_path],
                   check=True)


if __name__ == "__main__":
    main()
