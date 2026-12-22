# JimmyOS changes on top of Zlyme

`scripts/jimmyos-repack.sh` applies these to each published Zlyme
release. Nothing here needs a firmware build.

- `rootfs/` is copied into the root squashfs as root-owned files.
- `usr/share/nextui/res/palettes/JimmyOS.txt`: the menu colors, from the
  logo (lavender selection, snow-white text, icy-blue hints, deep navy).
- `usr/sbin/jimmyos-session`: run by `nextui-session` before the menu.
  Selects the JimmyOS palette once, puts PortMaster on the main menu, and
  sets the gift-ready defaults once (America/Toronto, 12-hour clock,
  Recently Played and box art on), and the battery defaults once (screen
  off after 1 minute, deep sleep 2 minutes later, Wi-Fi off until it is
  switched on in Settings).
- `usr/share/nextui/paks/Emus/PORTMASTER.pak`: the main-menu PortMaster
  entry. The repack copies Zlyme's PortMaster Tool launcher in as
  `tool-launch.sh`, removes the Tool, and gives the entry the Tool's
  picture (`artbook/system/(PORTMASTER).png`).

`scripts/jimmyos-patch-root.py` edits two Zlyme scripts in place: the CPU
governor (higher floors for demanding systems and ports) and the
updater's match rule. Its docstring has the details.
