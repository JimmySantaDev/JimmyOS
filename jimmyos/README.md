# JimmyOS changes on top of Zlyme

`scripts/jimmyos-repack.sh` applies these to each published Zlyme
release. Nothing here needs a firmware build.

- `rootfs/` is copied into the root squashfs as root-owned files.
- `usr/share/nextui/res/palettes/JimmyOS.txt`: the menu colors, from the
  logo (lavender selection, snow-white text, icy-blue hints, deep navy).
- `usr/sbin/jimmyos-session`: run by `nextui-session` before the menu
  (the repack adds the call after `ensure_tools_map`). It:
  - puts Ports first among the systems on the main menu (a hidden
    `000) ` alias in `Roms/map.txt`);
  - once, removes the PortMaster main-menu entry that releases before
    2026-12-25 made, and makes sure the PortMaster Tool is back;
  - selects the JimmyOS palette once;
  - sets the gift-ready defaults once (America/Toronto, 12-hour clock,
    Recently Played and box art on);
  - sets the battery defaults once (screen off after 1 minute, deep sleep
    2 minutes later, Wi-Fi off until it is switched on in Settings);
  - holds the menu until the boot animation has played half a loop.
  Settings changed later stay.

- `usr/share/inputplumber/`: button maps for external controllers, so each
  button does what the Flip button in the same place does, and ZL/ZR work
  on a Switch Pro Controller.
- `usr/sbin/jimmyos-armhf-gpu`: 32-bit ports on the default libmali GPU
  setting. Zlyme's 32-bit graphics are Mesa/Panfrost only, so on libmali
  a 32-bit port gets no EGL. On libmali, gpudriver now also bind-mounts
  the matching 32-bit Mali blob over the files behind the 32-bit
  `libEGL.so.1`, `libGLESv1_CM.so.1`, `libGLESv2.so.2` and `libgbm.so.1`,
  the way Zlyme does for 64-bit programs. Panfrost mode and 64-bit
  programs are unchanged. A card file `.config/zlyme/armhf-gpu` that
  says `mesa` turns it off at the next start.

The repack downloads that blob from the same JeffyCN/mirrors commit as
Zlyme's 64-bit one (checked by SHA-256) and puts it, with ARM's licence,
in `/usr/lib/zlyme-armhf/mali/`. What gets bind-mounted is
`mali/libjimmyos-mali.so`, built by the repack from
`jimmyos/armhf-mali/mali-gap.c`: it needs the unchanged blob as
`libmali.so.1`, so every EGL, GLES and GBM symbol comes from the blob, and
it makes readable the gap the loader leaves between the blob's code and
data. The blob is laid out for 64K pages, the Flip's kernel uses 4K, and
the blob's shader compiler reads into that gap: Hollow Knight and Shovel
Knight crashed there. ROCKNIX fixes the same gap in its libmali hook;
ARM's licence does not allow changing the blob itself.

The repack also adds tools PortMaster ports expect the OS to have and
Zlyme does not ship: `zip` and `rsync` (port patch scripts call them;
AM2R's needs both) and a 32-bit `libpng16.so.16` in
`/usr/lib/zlyme-armhf/` (AM2R's gmloader links it). They are unchanged
binaries from pinned Ubuntu 26.04 packages (checked by SHA-256), with
rsync's two libraries Zlyme lacks (`libacl.so.1`, `libxxhash.so.0`) in
`/usr/lib`. Each package's copyright file, and where its source package
is, are in `/usr/share/licenses/jimmyos-port-tools/`. A file Zlyme
already ships is left alone.

`scripts/jimmyos-patch-root.py` edits Zlyme scripts in place: the CPU
governor (a higher floor for Nintendo DS), the updater's match rule,
`nextui-session` (an optional 720p TV mode, off unless switched on), and
gpudriver (the 32-bit GPU hook). Its docstring has the details.

`driver/` holds the gamepad driver, built from
`package/drivers/miyoo-flip-gamepad` by `scripts/jimmyos-build-gamepad.sh`.
It drops sudden jumps of the left stick to the bottom right corner, which
the stick hardware can report (seen on Miyoo's stock system too); the rules are in
`src/mf_glitch.h` and the host test is `glitch_test.c`. The repack stops
if a Zlyme release brings another driver or kernel: rebuild it then.

The filter is on unless the card file `.config/zlyme/stick-filter` says
`off`; `jimmyos-session` reads it at every start.
