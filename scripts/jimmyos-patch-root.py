#!/usr/bin/env python3
"""JimmyOS edits to scripts inside an unpacked Zlyme root.

    jimmyos-patch-root.py ROOTDIR

Each edit names the exact upstream text it replaces. If a later Zlyme
release changes that text, this stops with an error instead of
guessing, so the repack fails loudly and nothing half-patched ships.

Speed (usr/sbin/zlyme-governor, usr/share/nextui/bin/governor.sh):
  Zlyme gives each system a CPU floor on the in-game profile, from
  SpruceOS. JimmyOS raises the demanding ones to 1104 MHz, the floor
  Zlyme already uses for N64, PSP and Dreamcast: PortMaster ports,
  RPG Maker XP, Nintendo DS, DOS, arcade (MAME, FBNeo), Amiga and 32X.
  A higher floor means the CPU does not have to ramp up mid-frame, which
  is where stutter comes from. The ceiling stays at Zlyme's 1800 MHz.
  Profiles with a 1104 MHz floor, and the heavy profile, also keep
  the memory clock at 780 MHz or above (Zlyme: 528), which helps 3D
  ports and emulators that move a lot of textures. Battery life in
  those systems is somewhat shorter; light systems are unchanged.

Updates (usr/share/zlyme/github-release.py):
  Settings -> Update called a release "already installed" when its
  Zlyme version matched, even when the system image differed. A JimmyOS
  change on the same Zlyme version is a different image, so when both
  image hashes are known and differ, it is now offered as an update.
"""
import sys
from pathlib import Path

GOVERNORS = ("usr/sbin/zlyme-governor", "usr/share/nextui/bin/governor.sh")
UPDATER = "usr/share/zlyme/github-release.py"

GOVERNOR_EDITS = (
    (
        "\t\tmd|ws|mkxpz|ports) printf '%s\\n' 648000 ;;\n",
        "\t\tmd|ws) printf '%s\\n' 648000 ;;\n",
    ),
    (
        "\t\tgba|sfc|vb|dos|pico|nds|scummvm|fbneo|mame|amiga|32x|sgx|tic) printf '%s\\n' 816000 ;;\n",
        "\t\tgba|sfc|vb|pico|scummvm|sgx|tic) printf '%s\\n' 816000 ;;\n",
    ),
    (
        "\t\tps|psp|n64|dc|saturn|openbor|neocd) printf '%s\\n' 1008000 ;;\n",
        "\t\tps|psp|n64|dc|saturn|openbor|neocd) printf '%s\\n' 1008000 ;;\n"
        "\t\t# JimmyOS: demanding systems get the 1104 MHz floor.\n"
        "\t\tports|mkxpz|nds|dos|fbneo|mame|amiga|32x) printf '%s\\n' 1104000 ;;\n",
    ),
    (
        # profile_play: memory floor follows the CPU floor.
        "\tset_cpu_minmax \"$min\" \"$max\"\n"
        "\tset_cpu_gov schedutil\n"
        "\tset_dmc simple_ondemand 528000000 1056000000\n",
        "\tset_cpu_minmax \"$min\" \"$max\"\n"
        "\tset_cpu_gov schedutil\n"
        "\t# JimmyOS: demanding systems keep memory at 780 MHz or above.\n"
        "\tdmc_min=528000000\n"
        "\t[ \"$min\" -ge 1104000 ] 2>/dev/null && dmc_min=780000000\n"
        "\tset_dmc simple_ondemand \"$dmc_min\" 1056000000\n",
    ),
    (
        # profile_heavy.
        "\tset_cpu_minmax 1104000 1800000\n"
        "\tset_cpu_gov schedutil\n"
        "\tset_dmc simple_ondemand 528000000 1056000000\n",
        "\tset_cpu_minmax 1104000 1800000\n"
        "\tset_cpu_gov schedutil\n"
        "\tset_dmc simple_ondemand 780000000 1056000000\n",
    ),
)

UPDATER_EDITS = (
    (
        "    if _HEX64.match(root) and _HEX64.match(have) and root == have:\n"
        "        return \"exact-root\"\n",
        "    if _HEX64.match(root) and _HEX64.match(have) and root == have:\n"
        "        return \"exact-root\"\n"
        "    # JimmyOS: a known, different image is an update even when the\n"
        "    # Zlyme version is the same (a JimmyOS-only change).\n"
        "    if _HEX64.match(root) and _HEX64.match(have):\n"
        "        return \"different\"\n",
    ),
)


def die(msg):
    sys.stderr.write("patch-root: %s\n" % msg)
    sys.exit(1)


def apply(path, edits):
    text = path.read_text(encoding="utf-8")
    for old, new in edits:
        n = text.count(old)
        if n != 1:
            die("%s: expected 1 copy of the text to replace, found %d:\n%s" % (path, n, old))
        text = text.replace(old, new)
    return text


def main():
    if len(sys.argv) != 2:
        die("usage: jimmyos-patch-root.py ROOTDIR")
    root = Path(sys.argv[1])
    texts = {}
    for rel in GOVERNORS:
        texts[rel] = (root / rel).read_text(encoding="utf-8")
    if len(set(texts.values())) != 1:
        die("the two governor copies differ; refusing to guess")
    for rel in GOVERNORS:
        path = root / rel
        path.write_text(apply(path, GOVERNOR_EDITS), encoding="utf-8")
    path = root / UPDATER
    path.write_text(apply(path, UPDATER_EDITS), encoding="utf-8")
    print("patch-root: governor floors and updater match rule patched")


if __name__ == "__main__":
    main()
