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

`scripts/jimmyos-patch-root.py` edits two Zlyme scripts in place: the CPU
governor (a higher floor for Nintendo DS) and the updater's match rule.
Its docstring has the details.

`driver/` holds the gamepad driver, built from
`package/drivers/miyoo-flip-gamepad` by `scripts/jimmyos-build-gamepad.sh`.
It drops sudden jumps of the left stick to the bottom right corner, which
the stick hardware can report (seen on Miyoo's stock system too); the rules are in
`src/mf_glitch.h` and the host test is `glitch_test.c`. The repack stops
if a Zlyme release brings another driver or kernel: rebuild it then.
