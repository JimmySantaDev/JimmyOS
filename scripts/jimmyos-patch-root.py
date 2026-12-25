#!/usr/bin/env python3
"""JimmyOS edits to scripts inside an unpacked Zlyme root.

    jimmyos-patch-root.py ROOTDIR

Each edit names the exact upstream text it replaces. If a later Zlyme
release changes that text, this stops with an error instead of
guessing, so the repack fails loudly and nothing half-patched ships.

Speed and battery (usr/sbin/zlyme-governor, usr/share/nextui/bin/governor.sh):
  Zlyme gives each system a CPU floor on the in-game profile, from
  SpruceOS. JimmyOS moves only Nintendo DS from 816 to 1104 MHz, the
  floor Zlyme uses for N64, PSP and Dreamcast: DS emulation keeps the
  CPU busy the whole time, so the higher floor removes ramp-up stutter
  for very little extra power. Every other floor, the 1800 MHz ceiling
  and the memory clock stay as Zlyme ships them, because battery life
  matters as much as speed on this device. The heavy 3D ports pick
  their own profile in their launchers.

Updates (usr/share/zlyme/github-release.py):
  Settings -> Update called a release "already installed" when its
  Zlyme version matched, even when the system image differed. A JimmyOS
  change on the same Zlyme version is a different image, so when both
  image hashes are known and differ, it is now offered as an update.

TV output (usr/sbin/nextui-session):
  Zlyme has a 720p TV mode behind ZLYME_HDMI_720P=1, unset on a normal
  boot. JimmyOS leaves it off, because RetroArch failed with it on an
  October build and the fix has no recorded retest. To try it, put an
  empty file named jimmyos-tv-720p in /storage/.config/zlyme. The mode is
  then set each time the menu starts while a TV is connected, and cleared
  otherwise. The menu restarts when the cable is plugged in or pulled, so
  it follows. Deleting the file goes back to Zlyme's normal output.

32-bit graphics (usr/sbin/gpudriver):
  On the libmali setting gpudriver also runs jimmyos-armhf-gpu bind,
  which gives 32-bit programs the matching 32-bit Mali blob, and on
  Panfrost it runs jimmyos-armhf-gpu unbind. See that script.
"""
import sys
from pathlib import Path

GOVERNORS = ("usr/sbin/zlyme-governor", "usr/share/nextui/bin/governor.sh")
UPDATER = "usr/share/zlyme/github-release.py"
SESSION = "usr/sbin/nextui-session"
GPUDRIVER = "usr/sbin/gpudriver"

GOVERNOR_EDITS = (
    (
        "\t\tgba|sfc|vb|dos|pico|nds|scummvm|fbneo|mame|amiga|32x|sgx|tic) printf '%s\\n' 816000 ;;\n",
        "\t\tgba|sfc|vb|dos|pico|scummvm|fbneo|mame|amiga|32x|sgx|tic) printf '%s\\n' 816000 ;;\n",
    ),
    (
        "\t\tps|psp|n64|dc|saturn|openbor|neocd) printf '%s\\n' 1008000 ;;\n",
        "\t\tps|psp|n64|dc|saturn|openbor|neocd) printf '%s\\n' 1008000 ;;\n"
        "\t\t# JimmyOS: DS emulation is heavy the whole time it runs.\n"
        "\t\tnds) printf '%s\\n' 1104000 ;;\n",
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

SESSION_EDITS = (
    (
        "\t_hdmi_sh=${ZLYME_HDMI_SESSION:-/usr/share/zlyme/hdmi-session.sh}\n",
        "\t# JimmyOS: 720p trial while a TV is connected, off by default.\n"
        "\tunset ZLYME_HDMI_720P\n"
        "\tif [ -e /storage/.config/zlyme/jimmyos-tv-720p ] &&\n"
        "\t\tcat /sys/class/drm/card*-HDMI-A-*/status 2>/dev/null | grep -qx connected; then\n"
        "\t\texport ZLYME_HDMI_720P=1\n"
        "\tfi\n"
        "\t_hdmi_sh=${ZLYME_HDMI_SESSION:-/usr/share/zlyme/hdmi-session.sh}\n",
    ),
)

GPUDRIVER_EDITS = (
    (
        "\t\tmodprobe mali_kbase 2>/dev/null || true\n"
        "\t\tbind_mali_libs\n"
        "\t\techo libmali\n",
        "\t\tmodprobe mali_kbase 2>/dev/null || true\n"
        "\t\tbind_mali_libs\n"
        "\t\t# JimmyOS: 32-bit programs get the matching 32-bit blob.\n"
        "\t\t[ -x /usr/sbin/jimmyos-armhf-gpu ] && /usr/sbin/jimmyos-armhf-gpu bind\n"
        "\t\techo libmali\n",
    ),
    (
        "\t\tunbind_mali_libs\n"
        "\t\tmodprobe -r mali_kbase 2>/dev/null || true\n",
        "\t\tunbind_mali_libs\n"
        "\t\t[ -x /usr/sbin/jimmyos-armhf-gpu ] && /usr/sbin/jimmyos-armhf-gpu unbind\n"
        "\t\tmodprobe -r mali_kbase 2>/dev/null || true\n",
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
    path = root / SESSION
    path.write_text(apply(path, SESSION_EDITS), encoding="utf-8")
    path = root / GPUDRIVER
    path.write_text(apply(path, GPUDRIVER_EDITS), encoding="utf-8")
    print("patch-root: DS governor floor, updater match rule, TV trial switch and 32-bit GPU hook patched")


if __name__ == "__main__":
    main()
