#!/usr/bin/env bash
# Build the JimmyOS gamepad driver for a released Zlyme kernel, without
# a firmware build. Run by hand when package/drivers/miyoo-flip-gamepad
# changes or a new Zlyme release has a new driver or kernel; the repack
# only installs the result.
#
#   jimmyos-build-gamepad.sh KERNEL_SOURCE ROOT Image.gz
#
# KERNEL_SOURCE is a clean tree of the released version with the patches
# in board/my355/linux/patches applied. ROOT is the unpacked root squashfs
# and Image.gz the kernel of the same release. The configuration comes
# from that kernel. Needs an aarch64-linux-gnu- cross compiler.
#
# Writes jimmyos/driver/miyoo-flip-gamepad.ko, and the sha256 of the
# Zlyme driver it replaces to jimmyos/driver/replaces.sha256.
set -euo pipefail

src=$(cd "${1:?kernel source}" && pwd)
root=$(cd "${2:?unpacked root}" && pwd)
image=$(realpath "${3:?Image.gz}")
ROOT=$(cd "$(dirname "$0")/.." && pwd)
dest=$ROOT/jimmyos/driver
export ARCH=arm64 CROSS_COMPILE=${CROSS_COMPILE:-aarch64-linux-gnu-}

old=$(find "$root/lib/modules" -name miyoo-flip-gamepad.ko)
[ -f "$old" ] || { echo "build-gamepad: no single Zlyme driver in $root" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
gzip -dc "$image" > "$work/Image"
"$src/scripts/extract-ikconfig" "$work/Image" > "$src/.config"
make -s -C "$src" olddefconfig
make -s -C "$src" -j"$(nproc)" modules_prepare
cp -r "$ROOT/package/drivers/miyoo-flip-gamepad/src" "$work/mod"
# The kernel is not built, so there is no Module.symvers to check against.
# The import list is compared with the Zlyme driver's below instead.
make -s -C "$src" M="$work/mod" KBUILD_MODPOST_WARN=1 modules 2> "$work/log" || {
	cat "$work/log" >&2; exit 1; }
new=$work/mod/miyoo-flip-gamepad.ko
"${CROSS_COMPILE}strip" --strip-debug "$new"

facts() {
	"${CROSS_COMPILE}nm" -u "$1" | awk '{print $2}' | LC_ALL=C sort
	strings -a "$1" | grep '^vermagic='
	"${CROSS_COMPILE}readelf" -SW "$1" | grep -o 'gnu.linkonce.this_module *PROGBITS *[0-9a-f]* [0-9a-f]* [0-9a-f]*' | awk '{print $1, $NF}'
}
diff <(facts "$old") <(facts "$new") || {
	echo "build-gamepad: imports, vermagic or struct module differ from the Zlyme driver" >&2; exit 1; }
mkdir -p "$dest"
install -m 0644 "$new" "$dest/miyoo-flip-gamepad.ko"
sha256sum < "$old" | cut -d' ' -f1 > "$dest/replaces.sha256"
echo "build-gamepad: $(sha256sum < "$new" | cut -c1-16) replaces $(cut -c1-16 "$dest/replaces.sha256")"
