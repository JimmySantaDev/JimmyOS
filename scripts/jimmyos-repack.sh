#!/usr/bin/env bash
# Repack a published upstream Zlyme release as JimmyOS, without a build.
#
#   jimmyos-repack.sh UPSTREAM_DIR OUT_DIR OWNER/REPO
#
# UPSTREAM_DIR holds the upstream release files: the full OTA
# zlyme-my355-*.tar and its .sha256, zlyme.img and its .sha256,
# release-manifest.json, and the miyoo355_fw*.img helpers.
#
# Only branding and the update source change:
#   - splash.anim and progress.anim (boot and update animations) are
#     replaced with the ones in package/boot/zlyme-initramfs/
#   - the full-screen still frames painted behind those animations
#     (splash.rgb565, progress.rgb565) are replaced in the kernel's
#     built-in initramfs (scripts/jimmyos-patch-kernel.py) and in
#     /usr/share/zlyme, and NextUI's background.png and
#     charging-640-480.png are replaced in /usr/share/nextui/res
#   - /usr/share/zlyme/github-repo in the root squashfs names OWNER/REPO,
#     so Settings -> Update installs this repository's releases
#   - the JimmyOS menu changes in jimmyos/ (colors, Ports first on the
#     main menu, gift-ready and battery defaults); see jimmyos/README.md
#   - scripts/jimmyos-patch-root.py: higher CPU and memory floors for
#     demanding systems and ports, Settings -> Update offering a
#     JimmyOS-only change on the same Zlyme version, and the 32-bit GPU
#     hook in gpudriver
#   - the 32-bit Mali blob that hook uses, from the same JeffyCN/mirrors
#     commit as Zlyme's 64-bit one, with its ARM licence, in
#     /usr/lib/zlyme-armhf/mali/ (jimmyos/README.md)
#   - tools PortMaster ports expect from the OS and Zlyme does not ship:
#     zip and rsync (port patch scripts) and a 32-bit libpng16 (32-bit
#     ports), from pinned Ubuntu packages with their copyright files
#   - the gamepad driver is replaced with jimmyos/driver/, which drops
#     false jumps of the left stick
#   - the OTA tar, its sha256, release-manifest.json, zlyme.img and
#     zlyme.img.sha256 are rewritten to match
set -euo pipefail

up=$(cd "${1:?upstream dir}" && pwd)
mkdir -p "${2:?out dir}"
out=$(cd "$2" && pwd)
repo=${3:?owner/repo}
case "$repo" in */*) ;; *) echo "repack: repo must be owner/name" >&2; exit 1 ;; esac
ROOT=$(cd "$(dirname "$0")/.." && pwd)
splash=$ROOT/package/boot/zlyme-initramfs/splash.anim
progress=$ROOT/package/boot/zlyme-initramfs/progress.anim
still=$ROOT/package/boot/zlyme-initramfs/splash.rgb565
pstill=$ROOT/package/boot/zlyme-initramfs/progress.rgb565
res=$ROOT/package/system/nextui/res
for f in "$still" "$pstill" "$res/background.png" "$res/charging-640-480.png"; do
	[ -s "$f" ] || { echo "repack: missing $f" >&2; exit 1; }
done
for f in "$splash" "$progress"; do
	[ -s "$f" ] || { echo "repack: missing $f" >&2; exit 1; }
	[ "$(head -c 4 "$f")" = ZLYA ] || { echo "repack: $f is not a ZLYA animation" >&2; exit 1; }
done

work=$(mktemp -d)
trap 'sudo rm -rf "$work"' EXIT

cd "$up"
shopt -s nullglob
for s in *.sha256; do
	[ -e "${s%.sha256}" ] || continue
	sha256sum -c "$s"
done
tars=()
for t in zlyme-my355-*.tar; do
	case "$t" in *-delta-*) ;; *) tars+=("$t") ;; esac
done
[ "${#tars[@]}" -eq 1 ] || { echo "repack: expected one full OTA tar, found ${#tars[@]}" >&2; exit 1; }
tar_in=${tars[0]}
[ -s zlyme.img ] || { echo "repack: zlyme.img missing" >&2; exit 1; }
[ -s release-manifest.json ] || { echo "repack: release-manifest.json missing" >&2; exit 1; }

# --- OTA tree ---------------------------------------------------------
ota=$work/ota
mkdir -p "$ota"
tar -C "$ota" -xf "$tar_in"
# Same top-level members, same order as upstream.
mapfile -t members < <(tar -tf "$tar_in" | cut -d/ -f1 | awk '!seen[$0]++')
for m in zlyme splash.anim progress.anim Image.gz; do
	case " ${members[*]} " in
		*" $m "*) ;;
		*) echo "repack: OTA has no $m" >&2; exit 1 ;;
	esac
done
install -m 0644 "$splash" "$ota/splash.anim"
install -m 0644 "$progress" "$ota/progress.anim"
python3 "$ROOT/scripts/jimmyos-patch-kernel.py" "$ota/Image.gz" "$work/Image.gz" "$still" "$pstill"
install -m 0644 "$work/Image.gz" "$ota/Image.gz"

# --- root squashfs ----------------------------------------------------
sb=$(unsquashfs -s "$ota/zlyme")
comp=$(printf '%s\n' "$sb" | sed -n 's/^Compression \([a-z0-9]*\).*/\1/p' | head -n 1)
block=$(printf '%s\n' "$sb" | sed -n 's/^Block size \([0-9]*\).*/\1/p' | head -n 1)
[ "$comp" = zstd ] || { echo "repack: expected zstd squashfs, got '$comp'" >&2; exit 1; }
[ -n "$block" ] || { echo "repack: no block size in superblock" >&2; exit 1; }
level=$(printf '%s\n' "$sb" | sed -n 's/.*[Cc]ompression-level \([0-9]*\).*/\1/p' | head -n 1)
level=${level:-22}
sudo unsquashfs -q -n -d "$work/root" "$ota/zlyme"
gr=$work/root/usr/share/zlyme/github-repo
sudo test -f "$gr" || { echo "repack: squashfs has no usr/share/zlyme/github-repo" >&2; exit 1; }
printf '%s\n' "$repo" | sudo tee "$gr" >/dev/null
for pair in "$still:usr/share/zlyme/splash.rgb565" "$pstill:usr/share/zlyme/progress.rgb565" \
	"$res/background.png:usr/share/nextui/res/background.png" \
	"$res/charging-640-480.png:usr/share/nextui/res/charging-640-480.png"; do
	src=${pair%%:*} dst=$work/root/${pair#*:}
	sudo test -f "$dst" || { echo "repack: squashfs has no ${pair#*:}" >&2; exit 1; }
	sudo cp --no-preserve=all "$src" "$dst.new"
	sudo chmod --reference="$dst" "$dst.new"
	sudo chown --reference="$dst" "$dst.new"
	sudo mv "$dst.new" "$dst"
done
# JimmyOS menu changes (jimmyos/README.md).
jroot=$ROOT/jimmyos/rootfs
nui=$work/root/usr/share/nextui
sudo test -f "$nui/paks/Tools/PortMaster.pak/launch.sh" || {
	echo "repack: squashfs has no PortMaster Tool" >&2; exit 1; }
(cd "$jroot" && find . -type f) | while IFS= read -r f; do
	sudo install -D -o 0 -g 0 -m "$(stat -c %a "$jroot/$f")" "$jroot/$f" "$work/root/${f#./}"
done
# 32-bit Mali blob for jimmyos-armhf-gpu. Same commit, DDK and ARM
# licence as the 64-bit blob in Zlyme's libmali recipe. The licence asks
# that a copy of it go with any redistribution, so it sits next to it.
mali_commit=4233031d818e97a19e8a9cdbbd5c15795ededd93
mali_url=https://raw.githubusercontent.com/JeffyCN/mirrors/$mali_commit
mali_dir=$work/root/usr/lib/zlyme-armhf/mali
sudo test -d "$work/root/usr/lib/zlyme-armhf" || {
	echo "repack: squashfs has no usr/lib/zlyme-armhf" >&2; exit 1; }
curl -fsSL --retry 3 -o "$work/libmali-armhf.so" \
	"$mali_url/lib/arm-linux-gnueabihf/libmali-bifrost-g52-g29p1.so"
curl -fsSL --retry 3 -o "$work/mali-eula.txt" "$mali_url/END_USER_LICENCE_AGREEMENT.txt"
(cd "$work" && sha256sum -c --quiet - <<'SUMS'
6c7ac4257032ade760091164d4957b248ebcd64dd1ef4ac4b51a8985333f504c  libmali-armhf.so
a78acc73de9909efb879800d4daa4640c4aaa55cd751238a133954aba15e4285  mali-eula.txt
SUMS
) || { echo "repack: 32-bit Mali blob or its licence did not match" >&2; exit 1; }
sudo install -D -o 0 -g 0 -m 0755 "$work/libmali-armhf.so" "$mali_dir/libmali-bifrost-g52-g29p1.so"
sudo install -D -o 0 -g 0 -m 0644 "$work/mali-eula.txt" "$mali_dir/END_USER_LICENCE_AGREEMENT.txt"
rm -f "$work/libmali-armhf.so" "$work/mali-eula.txt"
# The library jimmyos-armhf-gpu binds over the 32-bit EGL/GLES/GBM files
# (jimmyos/armhf-mali/mali-gap.c). Linked against a stub with the blob's
# SONAME, so it needs libmali.so.1, found through its RUNPATH.
gap=$work/mali-gap
mkdir -p "$gap"
echo 'int jimmyos_mali_stub;' > "$gap/stub.c"
arm-linux-gnueabihf-gcc -shared -fPIC -o "$gap/libmali.so.1" -Wl,-soname,libmali.so.1 "$gap/stub.c"
arm-linux-gnueabihf-gcc -shared -fPIC -O2 -Wall -Werror -o "$gap/libjimmyos-mali.so" \
	"$ROOT/jimmyos/armhf-mali/mali-gap.c" -Wl,--no-as-needed -L"$gap" -l:libmali.so.1 \
	-Wl,-rpath,/usr/lib/zlyme-armhf/mali -Wl,--enable-new-dtags
readelf -dW "$gap/libjimmyos-mali.so" > "$gap/dyn"
grep -q 'NEEDED.*\[libmali\.so\.1\]' "$gap/dyn" && grep -q 'RUNPATH.*\[/usr/lib/zlyme-armhf/mali\]' "$gap/dyn" || {
	echo "repack: libjimmyos-mali.so does not need libmali.so.1 through its RUNPATH" >&2; exit 1; }
sudo install -D -o 0 -g 0 -m 0755 "$gap/libjimmyos-mali.so" "$mali_dir/libjimmyos-mali.so"
sudo ln -sfn libmali-bifrost-g52-g29p1.so "$mali_dir/libmali.so.1"
rm -rf "$gap"
# Tools PortMaster ports expect from the OS (jimmyos/README.md): zip and
# rsync for port patch scripts, and the 32-bit libpng16 that 32-bit ports
# such as AM2R's gmloader link. Ubuntu 26.04 (resolute) release pocket,
# which does not change after release; Zlyme's glibc is newer than the
# 2.38 they need. rsync also needs libacl and libxxhash, which Zlyme
# lacks; its other libraries are in Zlyme. A file Zlyme already ships is
# kept. Each package's copyright file goes in /usr/share/licenses, with
# SOURCES.txt naming the matching Ubuntu source packages.
deb_url=http://ports.ubuntu.com/ubuntu-ports/pool/main
debs=$work/debs
mkdir -p "$debs"
for p in z/zip/zip_3.0-15ubuntu3_arm64.deb r/rsync/rsync_3.4.1+ds1-7_arm64.deb \
	a/acl/libacl1_2.3.2-2_arm64.deb x/xxhash/libxxhash0_0.8.3-2build1_arm64.deb \
	libp/libpng1.6/libpng16-16t64_1.6.57-1_armhf.deb; do
	curl -fsSL --retry 3 -o "$debs/${p##*/}" "$deb_url/$p"
done
(cd "$debs" && sha256sum -c --quiet - <<'SUMS'
aaabbddbc9921c51de56dd221c36d3f32a36e755bffac1caff4c9e6a7c035c8b  zip_3.0-15ubuntu3_arm64.deb
f283ac0ccba8ef66095640f62cff1ac512486aec7fd47217c84b530596e67370  rsync_3.4.1+ds1-7_arm64.deb
ac01c2baa155198aec7431e774c6101249969f0df444943fa2c9e6be63893e13  libacl1_2.3.2-2_arm64.deb
f42050b57b43fdccb5ce91684cf7dafd01a2d9e38119c2643c718b3fb3607efd  libxxhash0_0.8.3-2build1_arm64.deb
6da39c1fe524165856e8cbbe4e24a2672dc49fb065d7a07df125084cd5e57481  libpng16-16t64_1.6.57-1_armhf.deb
SUMS
) || { echo "repack: a port tool package did not match" >&2; exit 1; }
for d in "$debs"/*.deb; do
	n=${d##*/}; n=${n%%_*}
	mkdir -p "$debs/$n"
	dpkg-deb -x "$d" "$debs/$n"
done
# put SRC DST [LINK]: install unless Zlyme has the file; LINK is the SONAME.
put() {
	if sudo test -e "$work/root/${3:-$2}"; then
		echo "repack: Zlyme already has /${3:-$2}, keeping it"
		return 0
	fi
	sudo install -D -o 0 -g 0 -m 0755 "$debs/$1" "$work/root/$2"
	[ -z "${3:-}" ] || sudo ln -s "${2##*/}" "$work/root/$3"
	printf '%s %s %s\n' "$(sha256sum < "$debs/$1" | cut -d' ' -f1)" "$2" "${3:--}" >> "$work/tools"
}
: > "$work/tools"
put zip/usr/bin/zip usr/bin/zip
put rsync/usr/bin/rsync usr/bin/rsync
put libacl1/usr/lib/aarch64-linux-gnu/libacl.so.1.1.2302 usr/lib/libacl.so.1.1.2302 usr/lib/libacl.so.1
put libxxhash0/usr/lib/aarch64-linux-gnu/libxxhash.so.0.8.3 usr/lib/libxxhash.so.0.8.3 usr/lib/libxxhash.so.0
put libpng16-16t64/usr/lib/arm-linux-gnueabihf/libpng16.so.16.57.0 \
	usr/lib/zlyme-armhf/libpng16.so.16.57.0 usr/lib/zlyme-armhf/libpng16.so.16
lic=$work/root/usr/share/licenses/jimmyos-port-tools
for n in zip rsync libacl1 libxxhash0 libpng16-16t64; do
	sudo install -D -o 0 -g 0 -m 0644 "$debs/$n/usr/share/doc/$n/copyright" "$lic/$n/copyright"
done
sudo tee "$lic/SOURCES.txt" >/dev/null <<'SRC'
These programs and libraries are unchanged Ubuntu 26.04 (resolute) binary
packages. Each one's licence is in its folder here. The matching source
packages, under http://archive.ubuntu.com/ubuntu/pool/main/ and on
https://launchpad.net/ubuntu/+source/<name>/<version>:

  /usr/bin/zip                             zip 3.0-15ubuntu3 (z/zip/)
  /usr/bin/rsync                           rsync 3.4.1+ds1-7 (r/rsync/)
  /usr/lib/libacl.so.1                     acl 2.3.2-2 (a/acl/)
  /usr/lib/libxxhash.so.0                  xxhash 0.8.3-2build1 (x/xxhash/)
  /usr/lib/zlyme-armhf/libpng16.so.16      libpng1.6 1.6.57-1 (libp/libpng1.6/)
SRC
sudo rm -rf "$debs"
sudo python3 "$ROOT/scripts/jimmyos-patch-root.py" "$work/root"
# Gamepad driver without the false left stick jumps. It fits one kernel
# build only, so it replaces exactly the Zlyme driver it was made from.
pad=$(sudo find "$work/root/lib/modules" -name miyoo-flip-gamepad.ko)
sudo test -f "$pad" || { echo "repack: squashfs has no single miyoo-flip-gamepad.ko" >&2; exit 1; }
[ "$(sudo sha256sum "$pad" | cut -d' ' -f1)" = "$(cat "$ROOT/jimmyos/driver/replaces.sha256")" ] || {
	echo "repack: this Zlyme release has another gamepad driver; run scripts/jimmyos-build-gamepad.sh" >&2; exit 1; }
sudo cp --no-preserve=all "$ROOT/jimmyos/driver/miyoo-flip-gamepad.ko" "$pad.new"
sudo chmod --reference="$pad" "$pad.new"
sudo chown --reference="$pad" "$pad.new"
sudo mv "$pad.new" "$pad"
sudo test -f "$work/root/usr/share/zoneinfo/America/Toronto" || {
	echo "repack: squashfs has no America/Toronto zone for the default clock" >&2; exit 1; }
session=$work/root/usr/sbin/nextui-session
[ "$(sudo grep -c '^ensure_tools_map$' "$session")" = 1 ] || {
	echo "repack: nextui-session has no single ensure_tools_map call to hook" >&2; exit 1; }
sudo sed -i '/^ensure_tools_map$/a [ -x /usr/sbin/jimmyos-session ] \&\& /usr/sbin/jimmyos-session || true' "$session"
# A new stock pak set makes cards that already ran copy the paks again.
pv=$nui/paks-version.txt
if sudo test -f "$pv"; then
	jhash=$(cd "$ROOT/jimmyos" && find . -type f | LC_ALL=C sort | xargs -d '\n' sha256sum | sha256sum | cut -c1-8)
	printf '%s+jimmyos-%s\n' "$(sudo cat "$pv")" "$jhash" | sudo tee "$pv.new" >/dev/null
	sudo chmod --reference="$pv" "$pv.new"
	sudo mv "$pv.new" "$pv"
fi
sudo mksquashfs "$work/root" "$work/zlyme.new" -noappend -quiet -no-progress \
	-comp zstd -Xcompression-level "$level" -b "$block"
sudo chown "$(id -u):$(id -g)" "$work/zlyme.new"
chmod 0644 "$work/zlyme.new"
# Each check reads a whole output saved first. grep -q, and GNU grep
# writing to /dev/null, stop at the first match, and under pipefail the
# SIGPIPE that then ends unsquashfs would fail a check that passed.
chk=$work/check
mkdir -p "$chk"
unsquashfs -s "$work/zlyme.new" > "$chk/super"
unsquashfs -l "$work/zlyme.new" > "$chk/list"
unsquashfs -cat "$work/zlyme.new" usr/share/zlyme/github-repo > "$chk/github-repo"
unsquashfs -cat "$work/zlyme.new" usr/share/zlyme/splash.rgb565 > "$chk/splash.rgb565"
unsquashfs -cat "$work/zlyme.new" usr/sbin/nextui-session > "$chk/nextui-session"
unsquashfs -cat "$work/zlyme.new" usr/share/nextui/res/palettes/JimmyOS.txt > "$chk/palette"
unsquashfs -cat "$work/zlyme.new" usr/sbin/gpudriver > "$chk/gpudriver"
unsquashfs -cat "$work/zlyme.new" usr/lib/zlyme-armhf/mali/libmali-bifrost-g52-g29p1.so > "$chk/libmali-armhf"
unsquashfs -lls "$work/zlyme.new" > "$chk/links"
unsquashfs -cat "$work/zlyme.new" usr/sbin/jimmyos-armhf-gpu > "$chk/armhf-gpu"
grep -q '^Compression zstd' "$chk/super" || { echo "repack: new squashfs is not zstd" >&2; exit 1; }
[ "$(cat "$chk/github-repo")" = "$repo" ] || {
	echo "repack: github-repo did not land in the new squashfs" >&2; exit 1; }
cmp -s "$chk/splash.rgb565" "$still" || {
	echo "repack: splash.rgb565 did not land in the new squashfs" >&2; exit 1; }
grep -q '^\[ -x /usr/sbin/jimmyos-session \]' "$chk/nextui-session" || {
	echo "repack: session hook did not land in the new squashfs" >&2; exit 1; }
grep -q '^name=JimmyOS$' "$chk/palette" || {
	echo "repack: JimmyOS palette did not land in the new squashfs" >&2; exit 1; }
grep -q 'paks/Tools/PortMaster.pak/launch.sh' "$chk/list" || {
	echo "repack: PortMaster Tool is missing from the new squashfs" >&2; exit 1; }
if grep -qE 'paks/Emus/PORTMASTER\.pak|artbook/system/\(PORTMASTER\)' "$chk/list"; then
	echo "repack: an old PORTMASTER entry is in the new squashfs" >&2; exit 1
fi
[ "$(grep -c '/usr/sbin/jimmyos-armhf-gpu \(bind\|unbind\)$' "$chk/gpudriver")" = 2 ] || {
	echo "repack: gpudriver has no 32-bit GPU hook" >&2; exit 1; }
[ "$(sha256sum < "$chk/libmali-armhf" | cut -d' ' -f1)" = 6c7ac4257032ade760091164d4957b248ebcd64dd1ef4ac4b51a8985333f504c ] || {
	echo "repack: 32-bit Mali blob did not land in the new squashfs" >&2; exit 1; }
grep -q 'usr/lib/zlyme-armhf/mali/END_USER_LICENCE_AGREEMENT.txt$' "$chk/list" || {
	echo "repack: the Mali licence did not land next to the 32-bit blob" >&2; exit 1; }
grep -q 'usr/lib/zlyme-armhf/mali/libjimmyos-mali.so$' "$chk/list" || {
	echo "repack: libjimmyos-mali.so did not land in the new squashfs" >&2; exit 1; }
grep -q '/usr/lib/zlyme-armhf/mali/libmali.so.1 -> libmali-bifrost-g52-g29p1.so$' "$chk/links" || {
	echo "repack: mali/libmali.so.1 does not point at the 32-bit blob" >&2; exit 1; }
grep -q '^LIB=\$DIR/mali/libjimmyos-mali.so$' "$chk/armhf-gpu" || {
	echo "repack: jimmyos-armhf-gpu does not bind libjimmyos-mali.so" >&2; exit 1; }
grep -q 'usr/sbin/jimmyos-armhf-gpu$' "$chk/list" || {
	echo "repack: jimmyos-armhf-gpu did not land in the new squashfs" >&2; exit 1; }
# Each port tool is in the new root, either ours (same SHA-256 as the
# package file, SONAME link in place) or one Zlyme already had.
for f in usr/bin/zip usr/bin/rsync usr/lib/libacl.so.1 usr/lib/libxxhash.so.0 \
	usr/lib/zlyme-armhf/libpng16.so.16; do
	grep -q "/$f\( ->.*\)\?\$" "$chk/links" || {
		echo "repack: /$f is missing from the new squashfs" >&2; exit 1; }
done
while read -r sum f link; do
	unsquashfs -cat "$work/zlyme.new" "$f" > "$chk/tool"
	[ "$(sha256sum < "$chk/tool" | cut -d' ' -f1)" = "$sum" ] || {
		echo "repack: /$f did not land in the new squashfs" >&2; exit 1; }
	[ "$link" = - ] || grep -q "/$link -> ${f##*/}\$" "$chk/links" || {
		echo "repack: /$link does not point at ${f##*/}" >&2; exit 1; }
done < "$work/tools"
grep -q 'usr/share/licenses/jimmyos-port-tools/SOURCES.txt$' "$chk/list" || {
	echo "repack: the port tool licences did not land in the new squashfs" >&2; exit 1; }
rm -rf "$chk"
unsquashfs -cat "$work/zlyme.new" "${pad#"$work/root/"}" | cmp -s - "$ROOT/jimmyos/driver/miyoo-flip-gamepad.ko" || {
	echo "repack: gamepad driver did not land in the new squashfs" >&2; exit 1; }
mv "$work/zlyme.new" "$ota/zlyme"
echo "repack: root $(wc -c < "$ota/zlyme") bytes, zstd level $level, block $block"

# --- OTA tar + sha256 -------------------------------------------------
tar_out="${tar_in%.tar}-jimmyos.tar"
tar -C "$ota" -cf "$out/$tar_out" "${members[@]}"
(cd "$out" && sha256sum "$tar_out" > "$tar_out.sha256")

# --- release manifest -------------------------------------------------
python3 - "$up/release-manifest.json" "$out/release-manifest.json" "$ota/zlyme" "$out/$tar_out" "$ROOT/scripts" <<'PY'
import hashlib, json, os, sys
src, dest, root, full, scripts = sys.argv[1:6]
sys.path.insert(0, scripts)
def sha(path):
    h = hashlib.sha256()
    with open(path, "rb") as f:
        for chunk in iter(lambda: f.read(1 << 20), b""):
            h.update(chunk)
    return h.hexdigest()
data = json.load(open(src))
data["root"] = dict(data.get("root") or {}, sha256=sha(root), size=os.path.getsize(root))
data["full"] = dict(data.get("full") or {}, file=os.path.basename(full), sha256=sha(full), size=os.path.getsize(full))
# Upstream deltas start from upstream roots; they do not lead here.
data["deltas"] = []
try:
    from zlyme_release import validate_manifest
    validate_manifest(data, data.get("device") or "my355")
except ImportError:
    pass
json.dump(data, open(dest, "w"), indent=2, sort_keys=True)
open(dest, "a").write("\n")
print("repack: manifest root", data["root"]["sha256"])
PY

# --- card image -------------------------------------------------------
cp --reflink=auto "$up/zlyme.img" "$work/zlyme.img"
start=$(sfdisk -J "$work/zlyme.img" | python3 -c '
import json, sys
d = json.load(sys.stdin)["partitiontable"]
ss = d.get("sectorsize", 512)
for p in d["partitions"]:
    if p.get("name") == "boot":
        print(p["start"] * ss); break
')
[ -n "$start" ] || { echo "repack: no GPT partition named boot in zlyme.img" >&2; exit 1; }
img="$work/zlyme.img@@$start"
export MTOOLS_SKIP_CHECK=1
mdir -i "$img" ::/zlyme >/dev/null
for f in zlyme splash.anim progress.anim Image.gz; do
	mcopy -o -i "$img" "$ota/$f" "::/$f"
	mcopy -n -i "$img" "::/$f" "$work/check"
	cmp -s "$work/check" "$ota/$f" || { echo "repack: $f readback differs in zlyme.img" >&2; exit 1; }
	rm -f "$work/check"
done
mv "$work/zlyme.img" "$out/zlyme.img"
(cd "$out" && sha256sum zlyme.img > zlyme.img.sha256)

# Preloader helpers are unchanged.
for f in "$up"/miyoo355_fw*.img "$up"/miyoo355_fw*.img.sha256; do
	cp "$f" "$out/"
done
ls -l "$out"
