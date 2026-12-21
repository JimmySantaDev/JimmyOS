#!/usr/bin/env bash
# Repack a published upstream Zlyme release as JimmyOS, without a build.
#
#   jimmyos-repack.sh UPSTREAM_DIR OUT_DIR OWNER/REPO
#
# UPSTREAM_DIR holds the upstream release files: the full OTA
# zlyme-my355-*.tar and its .sha256, zlyme.img and its .sha256,
# release-manifest.json, and the miyoo355_fw*.img helpers.
#
# Three things change, nothing else:
#   - splash.anim and progress.anim (boot and update animations) are
#     replaced with the ones in package/boot/zlyme-initramfs/
#   - /usr/share/zlyme/github-repo in the root squashfs names OWNER/REPO,
#     so Settings -> Update installs this repository's releases
#   - the OTA tar, its sha256, release-manifest.json, zlyme.img and
#     zlyme.img.sha256 are rewritten to match
#
# The still frame inside the kernel (initramfs splash.rgb565) is not
# changed by a repack: it needs a real build.
set -euo pipefail

up=$(cd "${1:?upstream dir}" && pwd)
mkdir -p "${2:?out dir}"
out=$(cd "$2" && pwd)
repo=${3:?owner/repo}
case "$repo" in */*) ;; *) echo "repack: repo must be owner/name" >&2; exit 1 ;; esac
ROOT=$(cd "$(dirname "$0")/.." && pwd)
splash=$ROOT/package/boot/zlyme-initramfs/splash.anim
progress=$ROOT/package/boot/zlyme-initramfs/progress.anim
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
for m in zlyme splash.anim progress.anim; do
	printf '%s\n' "${members[@]}" | grep -qx "$m" || { echo "repack: OTA has no $m" >&2; exit 1; }
done
install -m 0644 "$splash" "$ota/splash.anim"
install -m 0644 "$progress" "$ota/progress.anim"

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
sudo mksquashfs "$work/root" "$work/zlyme.new" -noappend -quiet -no-progress \
	-comp zstd -Xcompression-level "$level" -b "$block"
sudo chown "$(id -u):$(id -g)" "$work/zlyme.new"
chmod 0644 "$work/zlyme.new"
unsquashfs -s "$work/zlyme.new" | grep -q '^Compression zstd' || { echo "repack: new squashfs is not zstd" >&2; exit 1; }
[ "$(unsquashfs -cat "$work/zlyme.new" usr/share/zlyme/github-repo)" = "$repo" ] || {
	echo "repack: github-repo did not land in the new squashfs" >&2; exit 1; }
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
for f in zlyme splash.anim progress.anim; do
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
