"""check_pack.py -- is the pack she will actually play complete?

The repo is not the artifact.  FTL plays the mod archive in ftlman/mods, and a
sounds.xml entry whose .wav never made it into that archive is not a warning:
the engine is asked for a sound that does not exist and plays nothing, which
reads in game as "the geiger counter goes silent at high fission".  That is a
deployment gap, invisible in the source tree, so check the artifact.

    python tools/check_pack.py                 # the deployed ftlman archive
    python tools/check_pack.py build/x.ftl     # or a build without deploying

Exit 1 and list the holes; exit 0 when every sound the reactor can ask for is
present, with the file to back it.
"""
import os
import re
import sys
import zipfile

HERE = os.path.dirname(os.path.abspath(__file__))
SRC = os.path.dirname(HERE)
DEFAULT_PACK = os.path.join(os.environ.get("FTL_DIR", r"H:\SteamLibrary\steamapps\common\FTL Faster Than Light"),
                            "ftlman", "mods", "lilys-innovations.ftl")
PREFIX = "lily_aux_"
AUDIO_DIR = "audio/waves/effects_lily"


def names_the_module_asks_for(src=SRC):
    """Every sound this module can name: the ladder rungs plus the literals."""
    lua = open(os.path.join(src, "data/scripts_lily/lily_aux_reactor_audio.lua"),
               encoding="utf-8").read()
    wanted = set()
    rungs = re.search(r"local GEIGER_RUNGS = \{(.*?)\n\}", lua, re.S).group(1)
    for i, _ in enumerate(re.findall(r"\{\s*\d+\s*,\s*[\d.]+\s*\}", rungs)):
        wanted.add("geiger_r%d" % i)
    wanted.add("geiger_tick")
    for stem, body in re.findall(r"^\s*(\w+) = \{(.*?)\},?\s*$", lua, re.S | re.M):
        for name in re.findall(r'"(lily_aux_[a-z0-9_]+)"', body):
            wanted.add(name[len(PREFIX):])
    for lit in re.findall(r'AB\.play\(\s*"([a-z0-9_]+)"', lua):
        wanted.add(lit)
    for lit in re.findall(r'sound\(\s*"([a-z0-9_]+)"', lua):
        wanted.add(lit)
    return wanted


def main(argv):
    pack = argv[1] if len(argv) > 1 else DEFAULT_PACK
    if not os.path.exists(pack):
        print("pack not found: %s" % pack)
        return 2
    z = zipfile.ZipFile(pack)
    entries = set(z.namelist())
    xml = "".join(z.read(n).decode("utf-8", "replace")
                  for n in entries if n.endswith("sounds.xml.append"))
    holes = []
    wanted = sorted(names_the_module_asks_for())
    for name in wanted:
        full = PREFIX + name
        declared = ("<%s " % full) in xml
        wav = "%s/%s.wav" % (AUDIO_DIR, full)
        if not declared:
            holes.append("no <%s> entry in the packed sounds.xml" % full)
        if wav not in entries:
            holes.append("declared but missing from the pack: %s" % wav)
    print("%s: %d files, %d sounds the module can ask for"
          % (os.path.basename(pack), len(entries), len(wanted)))
    if holes:
        print("\n".join("  HOLE  " + h for h in holes))
        print("%d hole(s): this pack cannot play every sound it declares" % len(holes))
        return 1
    print("every declared sound has its file in the pack")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
