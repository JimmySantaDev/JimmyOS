#!/bin/sh
# JimmyOS: PortMaster as its own entry on the main menu.
#
# The main menu lists Roms folders. "Roms/PortMaster (PORTMASTER)" holds
# "PortMaster (PORTMASTER).cue", and NextUI opens a folder that holds a
# .cue with the folder's own name by launching that file, so one press
# on the main menu starts this pak. tool-launch.sh is Zlyme's own
# PortMaster Tool launcher, copied in by the repack.
ROM=${1:-}
here=$(dirname "$0")
status=0
sh "$here/tool-launch.sh" || status=$?
# Come back to the main menu with PortMaster selected, not to the
# folder that holds its launcher file.
if [ -n "$ROM" ]; then
	printf '%s' "${ROM%/*}" > /tmp/last.txt
fi
exit "$status"
