# JimmyOS changes on top of Zlyme

`scripts/jimmyos-repack.sh` applies these to each published Zlyme
release. Nothing here needs a firmware build.

- `rootfs/` is copied into the root squashfs as root-owned files.
- `usr/share/nextui/res/palettes/JimmyOS.txt`: the menu colors, from the
  logo (lavender selection, snow-white text, icy-blue hints, deep navy).
- `usr/sbin/jimmyos-session`: run by `nextui-session` before the menu.
  Selects the JimmyOS palette once, and puts PortMaster on the main menu.
- `usr/share/nextui/paks/Emus/PORTMASTER.pak`: the main-menu PortMaster
  entry. The repack copies Zlyme's PortMaster Tool launcher in as
  `tool-launch.sh`, removes the Tool, and gives the entry the Tool's
  picture (`artbook/system/(PORTMASTER).png`).
