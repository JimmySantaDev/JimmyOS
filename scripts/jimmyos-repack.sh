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
sudo python3 "$ROOT/scripts/jimmyos-patch-root.py" "$work/root"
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
grep -q 'usr/sbin/jimmyos-armhf-gpu$' "$chk/list" || {
	echo "repack: jimmyos-armhf-gpu did not land in the new squashfs" >&2; exit 1; }
rm -rf "$chk"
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
