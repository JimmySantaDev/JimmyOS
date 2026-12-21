#!/usr/bin/env python3
"""Swap the boot still frames inside a released Zlyme kernel.

    jimmyos-patch-kernel.py IN_Image.gz OUT_Image.gz SPLASH.rgb565 PROGRESS.rgb565

The kernel carries its initramfs built in: a gzip stream holding a newc
cpio, followed by the 64-bit __initramfs_size. splash.rgb565 and
progress.rgb565 in that cpio are the full-screen frames painted before
the animation starts (and around it), so a repack that only swaps
splash.anim leaves the old frame visible behind the new animation.

The replacement frames have the same size as the old ones, so they are
written over the old bytes inside the cpio: headers, owners, modes and
every other member stay as built. The cpio is recompressed with zopfli
(gzip format) so it fits in the space the build reserved; the rest of
that space is zeroed and __initramfs_size is set to the new length.
"""
import gzip
import os
import struct
import subprocess
import sys
import tempfile
import zlib

FRAME = 640 * 480 * 2
GZ = b"\x1f\x8b\x08"


def die(msg):
    sys.stderr.write("patch-kernel: %s\n" % msg)
    sys.exit(1)


def find_initramfs(img):
    start = 0
    while True:
        o = img.find(GZ, start)
        if o < 0:
            die("no built-in initramfs found")
        start = o + 1
        z = zlib.decompressobj(31)
        try:
            out = z.decompress(img[o:o + 64 * 1024 * 1024])
        except zlib.error:
            continue
        if not z.eof or not out.startswith(b"070701") or b"splash.rgb565" not in out:
            continue
        clen = len(img[o:o + 64 * 1024 * 1024]) - len(z.unused_data)
        # __initramfs_size follows the data, 8-byte aligned (arm64), after
        # any zero padding (a patched, shorter stream leaves some).
        p = (o + clen + 7) & ~7
        while p + 8 <= len(img) and img[p:p + 8] == b"\0" * 8:
            p += 8
        if p + 8 <= len(img) and struct.unpack_from("<Q", img, p)[0] == clen:
            return o, clen, p, out
        die("initramfs size field not found after stream at %d" % o)


def member(cpio, name):
    """Return (offset, size) of a regular file's data in a newc cpio."""
    pos = 0
    while pos + 110 <= len(cpio):
        h = cpio[pos:pos + 110]
        if h[:6] not in (b"070701", b"070702"):
            die("bad cpio header at %d" % pos)
        size = int(h[54:62], 16)
        nlen = int(h[94:102], 16)
        fname = cpio[pos + 110:pos + 110 + nlen - 1].decode()
        data = (pos + 110 + nlen + 3) & ~3
        if fname == "TRAILER!!!":
            break
        if fname.lstrip("./") == name:
            return data, size
        pos = (data + size + 3) & ~3
    die("%s not in initramfs" % name)


def main():
    if len(sys.argv) != 5:
        die("usage: IN_Image.gz OUT_Image.gz SPLASH.rgb565 PROGRESS.rgb565")
    src, dest, splash, progress = sys.argv[1:]
    with gzip.open(src, "rb") as f:
        img = bytearray(f.read())
    o, clen, sizep, cpio = find_initramfs(img)
    room = sizep - o
    cpio = bytearray(cpio)
    for name, path in (("splash.rgb565", splash), ("progress.rgb565", progress)):
        new = open(path, "rb").read()
        if len(new) != FRAME:
            die("%s is %d bytes, want %d" % (path, len(new), FRAME))
        off, size = member(cpio, name)
        if size != FRAME:
            die("initramfs %s is %d bytes, want %d" % (name, size, FRAME))
        cpio[off:off + size] = new
    with tempfile.TemporaryDirectory() as tmp:
        raw_cpio = os.path.join(tmp, "initramfs.cpio")
        open(raw_cpio, "wb").write(cpio)
        packed = subprocess.run(["zopfli", "-c", "--i15", raw_cpio],
                                stdout=subprocess.PIPE, check=True).stdout
    if len(packed) > room:
        die("new initramfs is %d bytes, only %d fit" % (len(packed), room))
    img[o:sizep] = packed + b"\0" * (room - len(packed))
    struct.pack_into("<Q", img, sizep, len(packed))

    # Read it back the way the kernel will.
    o2, clen2, sizep2, cpio2 = find_initramfs(img)
    if (o2, clen2, sizep2) != (o, len(packed), sizep) or cpio2 != cpio:
        die("readback of the patched initramfs differs")
    for name, path in (("splash.rgb565", splash), ("progress.rgb565", progress)):
        off, size = member(cpio2, name)
        if cpio2[off:off + size] != open(path, "rb").read():
            die("readback of %s differs" % name)

    raw = subprocess.run(["gzip", "-9", "-n", "-c"], input=bytes(img),
                         stdout=subprocess.PIPE, check=True).stdout
    open(dest, "wb").write(raw)
    print("patch-kernel: initramfs %d -> %d of %d bytes; Image.gz %d bytes"
          % (clen, len(packed), room, len(raw)))


if __name__ == "__main__":
    main()
