"""Render the aux reactor's shipped sound set: a bed ladder plus cues.

The engine cannot repitch or re-level a sound that is already playing, so
everything that tracks a value is a **ladder of pre-rendered files**, each one
exactly 4.00 s and phase-locked to that period (every partial on the 0.25 Hz
grid, noise shaped with a circular FFT mask).  The Lua picks the nearest rung
and retriggers it at its own length, so a layer can appear or vanish and the
restart lands on the same phase.

Level is baked into each file, not passed at play time: `PlaySoundMix`'s
volume parameter is on the XML's 0..10 scale (a mod in the wild passes 6 for
the `cc_rep_up` whose XML says 5), so the SFX slider keeps governing the bed
and accessibility does not depend on a scale we cannot verify.

Damaged twins exist for every stem, because the mix cannot be distorted after
the fact -- the engine mixes separate files.  The Lua swaps clean for damaged
at the next retrigger; the 4 s boundary is exactly where a swap is free.

    python tools/gen_reactor_bed.py              # everything
    python tools/gen_reactor_bed.py --clean      # skip the damaged twins

Output: audio/waves/effects_lily/lily_aux_*.wav (mono) plus
        data/sounds_bed_generated.xml.append and tools/bed_manifest.json.
"""
import importlib.util
import json
import os
import sys
import zlib

import numpy as np

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.dirname(HERE)
OUT_DIR = os.path.join(ROOT, "audio", "waves", "effects_lily")
SRC_DIR = os.path.join(HERE, "audio_src")
SR_BED = 22050
SND_PREFIX = "lily_aux_"

spec = importlib.util.spec_from_file_location("al", os.path.join(HERE, "audition_layers.py"))
al = importlib.util.module_from_spec(spec)
spec.loader.exec_module(al)
spec = importlib.util.spec_from_file_location("dsp", os.path.join(HERE, "reactor_dsp.py"))
dsp = importlib.util.module_from_spec(spec)
spec.loader.exec_module(dsp)


# ------------------------------------------------------------------ ladders
# One scalar per stem: the core is one "how hard is it working" axis (fission
# drives pitch, heat and load follow it), which keeps the file count sane
# without pretending a core runs hot and cold independently of its output.
def core_rung(i, n=8):
    u = i / (n - 1)
    return dict(fission=10 ** (-2.0 + 4.0 * u), heat=0.12 + 0.88 * u,
                load=0.20 + 0.80 * u)


# Five rungs, not three: an 8 dB step between rungs means up to 4 dB of error on
# a level-only ladder, and the whole point of the bed is that it tracks the
# plant quietly.  4 dB steps are close enough to be heard as a slope.
MAINS_LOADS = (0.20, 0.40, 0.60, 0.80, 1.00)
FLOW_STATES = ((0.20, 0.00), (0.40, 0.25), (0.60, 0.50),
               (0.80, 0.75), (1.00, 1.00))              # coolant, pump rpm
PUMP_RPMS = (0.30, 0.475, 0.65, 0.825, 1.00)
STRAIN_STAB = (55.0, 30.0, 5.0)

# Only the two ladders that carry the failure noise get damaged twins: the core
# (where the failure is) and the bus it is feeding.  The coolant loop and the
# structure sit 20 dB down, and a twin there would be 15 files nobody can hear.
DAMAGE_STEMS = ("core", "mains")

CORE_N = 8
# damage tiers: 0.35 / 0.65 / 1.00 of the approved chain, and what each adds in
# level.  A failing plant gets louder and dirtier, not quieter.
DAMAGE_DB = {1: 1.5, 2: 3.0, 3: 4.5}

# XML volume, i.e. what the mixer multiplies the file by.  The bed is the
# background and stays at the neutral 5; the cues are the ones that have to
# cut through the bed and the music when they fire.
CUES = {"geiger_tick": 4, "geiger_harsh": 4, "breach": 6, "warn": 7, "crit": 8}


def build_clean():
    """stem -> [(file_stem, buffer@44100, level_db)] in play-time order."""
    out = {}
    lv = []
    for i in range(CORE_N):
        st = core_rung(i, CORE_N)
        lv.append((f"core_{i:d}", al.stem_core(st["fission"]),
                   al.g_core(st["heat"], st["load"])))
    out["core"] = lv
    out["mains"] = [(f"mains_{i:d}", al.stem_mains(), al.g_mains(load))
                    for i, load in enumerate(MAINS_LOADS)]
    out["flow"] = [(f"flow_{i:d}", al.stem_flow(c, r), al.g_flow(c))
                   for i, (c, r) in enumerate(FLOW_STATES)]
    out["pump"] = [(f"pump_{i:d}", al.stem_pump(r), al.g_pump(r))
                   for i, r in enumerate(PUMP_RPMS)]
    out["strain"] = [(f"strain_{i:d}", al.stem_strain(s), al.g_strain(s))
                     for i, s in enumerate(STRAIN_STAB)]
    return out


REFERENCE_STATES = [
    # fission x, heat, coolant, rpm, load, stability  (the audition states)
    (0.01, 0.10, 0.00, 0.0, 0.15, 100.0),
    (1.00, 0.25, 0.45, 0.0, 0.45, 85.0),
    (8.00, 0.60, 0.85, 0.7, 0.80, 45.0),
    (70.00, 0.98, 1.00, 1.0, 1.00, 15.0),
]


def rung_index(value, marks, mode="nearest"):
    """Which rung the Lua will pick: nearest, or floor for level-only ladders."""
    if not marks:
        return None
    if mode == "floor":
        at = 0
        for i, m in enumerate(marks):
            if value >= m:
                at = i
        return at
    return int(np.argmin([abs(value - m) for m in marks]))


def calibrate(clean):
    """One shared scale, so idle is genuinely quieter than emergency.

    The bed's peak sits at -8 dBFS in its worst state, matching the audition
    she approved; everything else follows from the same number.
    """
    core_marks = [core_rung(i, CORE_N)["fission"] for i in range(CORE_N)]
    peakes = []
    for fission, heat, coolant, rpm, load, stab in REFERENCE_STATES:
        parts = [
            clean["core"][rung_index(fission, core_marks)][1]
            * dsp.db(clean["core"][rung_index(fission, core_marks)][2]),
            clean["mains"][rung_index(load, MAINS_LOADS, "floor")][1]
            * dsp.db(clean["mains"][rung_index(load, MAINS_LOADS, "floor")][2]),
            clean["flow"][rung_index(coolant, [c for c, _ in FLOW_STATES], "floor")][1]
            * dsp.db(clean["flow"][rung_index(coolant, [c for c, _ in FLOW_STATES], "floor")][2]),
            clean["pump"][rung_index(rpm, PUMP_RPMS, "floor")][1]
            * dsp.db(clean["pump"][rung_index(rpm, PUMP_RPMS, "floor")][2]),
        ]
        if stab < 80.0:
            i = rung_index(100.0 - stab, [100.0 - s for s in STRAIN_STAB])
            parts.append(clean["strain"][i][1] * dsp.db(clean["strain"][i][2]))
        total = np.zeros(al.N)
        for p in parts:
            total += p
        peakes.append(np.max(np.abs(total)))
    return -8.0 - 20.0 * np.log10(max(peakes))


# ------------------------------------------------------------------- cues
def cue_geiger(path, voice, grit=True, peak_db=-10.0):
    bank = dsp.click_bank(voice=voice, grit=grit, count=1, seed0=100)
    c = bank[0]
    c = c[: int(dsp.SR * 0.09)]
    fade = int(dsp.SR * 0.004)
    c[-fade:] *= np.linspace(1, 0, fade)
    dsp.write_wav(path, dsp.seat(c, peak_db))
    return c


BREACH_RATES = (3.0, 7.0, 15.0, 33.0)   # clicks/s; the Lua picks by rad activity


def cue_breach(path, rate, seconds=4.0):
    """An external survey meter at a fixed rate, the way a real one clicks.

    The whole point of the ladder is that the rate is the reading: 3/s is a
    crack in a hot but nearly intact core, 33/s is a runaway with the cladding
    gone.  Interval jitter stays well inside one click so the rate reads true.
    """
    rng = np.random.default_rng(int(rate * 7) + 5)
    n = int(dsp.SR * seconds)
    buf = np.zeros(n)
    bank = dsp.click_bank(voice=dsp.HARSH, grit=True, count=4, seed0=200)
    step = 1.0 / rate
    t = 0.0
    k = 0
    while t < seconds:
        c = bank[k % 4]
        i = int(t * dsp.SR)
        seg = c[: max(0, min(len(c), n - i))]
        buf[i:i + len(seg)] += seg * (0.62 + 0.38 * rng.random())
        k += 1
        t += step * rng.uniform(0.9, 1.1)
    dsp.write_wav(path, dsp.seat(buf, -10.0))


def cue_alarms(warn_path, crit_path):
    """The two library samples, cut to the game's own cue lengths.

    Warning 1.52 s = three beeps of the 0.5 s pattern.  Critical 4.00 s =
    four klaxon bursts of the library loop's 0.50 on / 0.50 off, with the beep
    laid 9 dB under the wall.  Both cut on cycle boundaries: 3.4 s sliced the
    fourth burst in half, which she heard immediately.
    """
    warn_src = os.path.join(SRC_DIR, "mixkit_classic_alarm.mp3")
    crit_src = os.path.join(SRC_DIR, "factory_alarm.mp3")
    warn = decode(warn_src)[: int(44100 * 1.52)]
    fac = decode(crit_src)[: int(44100 * 4.00)]

    def release(x, ms, edge):
        k = int(44100 * ms / 1000)
        y = x.copy()
        y[-k:] *= np.linspace(1, 0, k) ** 1.5
        fi = int(44100 * edge / 1000)
        y[:fi] *= np.linspace(0, 1, fi)
        return y

    dsp.write_wav(warn_path, dsp.seat(release(warn, 60, 0), -12.0))
    beep = np.zeros(len(fac))
    b = dsp.seat(warn, -12.0) * np.max(np.abs(fac))
    beep[: len(b)] = b[: len(fac)] * dsp.db(-9.0)
    mix = fac + beep
    dsp.write_wav(crit_path, dsp.seat(release(mix, 120, 12), -12.0))


def decode(path):
    """mp3 -> mono float.  ffmpeg, because numpy cannot read a VBR mp3."""
    import subprocess
    import tempfile
    ff = os.environ.get("FFMPEG") or r"C:\Users\Lily\AppData\Local\hermes\tools\ffmpeg-9.0.1-win32-x64\bin\ffmpeg.exe"
    tmp = os.path.join(tempfile.gettempdir(), "bed_decode.wav")
    subprocess.run([ff, "-y", "-loglevel", "error", "-i", path, "-ac", "1",
                    "-ar", "44100", tmp], check=True)
    import wave
    with wave.open(tmp, "rb") as w:
        n = w.getnframes()
        return np.frombuffer(w.readframes(n), dtype="<i2").astype(np.float64) / 32768.0


# ------------------------------------------------------------------ writer
def main(argv):
    if "--xml-only" in argv:
        with open(os.path.join(HERE, "bed_manifest.json")) as f:
            m = json.load(f)
        names = [e["name"] for r in m["stems"].values() for e in r]
        write_xml(names + list(m["cues"]), names)
        print("rewrote %d xml entries" % (len(names) + len(m["cues"])))
        return

    os.makedirs(OUT_DIR, exist_ok=True)
    clean = build_clean()
    scale_db = calibrate(clean)
    print("bed peak at -8 dBFS in the worst reference state -> scale %+.1f dB" % scale_db)

    manifest = {"scale_db": scale_db, "stems": {}, "cues": {}}
    if "--clean" not in argv:
        pass
    else:
        DAMAGE_DB.clear()

    for stem, rungs in clean.items():
        entry = []
        for name, buf, gain in rungs:
            lvl = gain + scale_db
            bed = dsp.resample(dsp.seat(buf, lvl), al.SR, SR_BED)
            # the engine loops the whole decoded sample, so the wrap has to be
            # sample-continuous on its own: several rungs (every mains rung, the
            # flow ladder) were measured jumping 5-12% of peak at the seam, which
            # is a tick every four seconds once loop="true" is set
            bed = dsp.crossfade_loop(bed, sr=SR_BED, stretch=False)
            dsp.write_wav(os.path.join(OUT_DIR, f"{SND_PREFIX}{name}.wav"), bed, SR_BED)
            entry.append({"name": name, "level_db": round(lvl, 2), "damage": 0})
            if stem not in DAMAGE_STEMS:
                continue
            for tier, extra in DAMAGE_DB.items():
                dmg = dsp.degrade(buf, dsp.DAMAGE_TIERS[tier - 1], seed=zlib.crc32(name.encode()) % 997 + tier)
                dmg = dsp.resample(dsp.seat(dmg, lvl + extra), al.SR, SR_BED)
                dmg = dsp.crossfade_loop(dmg, sr=SR_BED, stretch=False)
                dname = f"{name}_d{tier}"
                dsp.write_wav(os.path.join(OUT_DIR, f"{SND_PREFIX}{dname}.wav"), dmg, SR_BED)
                entry.append({"name": dname, "level_db": round(lvl + extra, 2),
                              "damage": tier})
        manifest["stems"][stem] = entry
        print(f"{stem:8s} {len(entry):2d} files")

    cue_geiger(os.path.join(OUT_DIR, f"{SND_PREFIX}geiger_tick.wav"), dsp.VEILED)
    cue_geiger(os.path.join(OUT_DIR, f"{SND_PREFIX}geiger_harsh.wav"), dsp.HARSH)
    breach_names = []
    for i, rate in enumerate(BREACH_RATES):
        name = f"breach_{i}"
        cue_breach(os.path.join(OUT_DIR, f"{SND_PREFIX}{name}.wav"), rate)
        breach_names.append(name)
    cue_alarms(os.path.join(OUT_DIR, f"{SND_PREFIX}warn.wav"),
               os.path.join(OUT_DIR, f"{SND_PREFIX}crit.wav"))
    manifest["cues"] = {"geiger_tick": "geiger_tick", "geiger_harsh": "geiger_harsh",
                        "warn": "warn", "crit": "crit"}
    for name in breach_names:
        manifest["cues"][name] = name

    with open(os.path.join(HERE, "bed_manifest.json"), "w") as f:
        json.dump(manifest, f, indent=1)

    names = [e["name"] for r in manifest["stems"].values() for e in r]
    names += list(manifest["cues"])
    stems = [e["name"] for r in manifest["stems"].values() for e in r]
    write_xml(names, stems)
    print("wrote %d sound files, %d xml entries" % (len(names), len(names)))


MARK_BEGIN = "<!-- BEGIN reactor bed: generated by tools/gen_reactor_bed.py, do not edit -->"
MARK_END = "<!-- END reactor bed -->"


def xml_block(names, loops=()):
    """Our entries.

    The bed stems carry `loop="true"`, which is where the engine decides: the
    flag is read once, at load, and sets BASS_SAMPLE_LOOP on the decoded sample,
    after which every channel taken from it wraps sample-accurately.  The `loop`
    argument of PlaySoundMix is dead code in this build, so this attribute is the
    only way to get a gapless bed.  Cues (ticks, alarms) stay one-shots.
    """
    loops = set(loops)
    lines = [MARK_BEGIN]
    for n in names:
        if n in loops:
            # count="2": a rung change starts the new file while the old one is
            # still fading, and the same file can be restarted by a volume change
            lines.append('<%s%s count="2" loop="true" volume="%d">effects_lily/%s%s.wav</%s%s>'
                         % (SND_PREFIX, n, CUES.get(n, 5), SND_PREFIX, n, SND_PREFIX, n))
        else:
            lines.append('<%s%s volume="%d">effects_lily/%s%s.wav</%s%s>'
                         % (SND_PREFIX, n, CUES.get(n, 5), SND_PREFIX, n, SND_PREFIX, n))
    lines.append(MARK_END)
    return "\n".join(lines)


def write_xml(names, loops=()):
    """Rewrite our own block inside data/sounds.xml.append, leaving the rest alone.

    The file is a <FTL> root that patches sounds.xml, so entries for the bed
    belong in it; a second .append file would only work if it were named
    sounds.xml.append, and there can be one of those.
    """
    path = os.path.join(ROOT, "data", "sounds.xml.append")
    with open(path, newline="", encoding="utf-8") as f:
        text = f.read()
    block = xml_block(names, loops)
    i = text.find(MARK_BEGIN)
    if i >= 0:
        j = text.find(MARK_END, i)
        j = text.find("\n", j) + 1 if j >= 0 else len(text)
        text = text[:i] + block + "\n" + text[j:]
    else:
        # inside the root, not after it: the block is a sibling of the entries
        close = text.rfind("</FTL>")
        if close < 0:
            text = text.rstrip("\r\n") + "\n" + block + "\n"
        else:
            text = text[:close] + block + "\n" + text[close:]
    with open(path, "w", newline="", encoding="utf-8") as f:
        f.write(text)


if __name__ == "__main__":
    main(sys.argv[1:])
