#!/bin/sh
# Fill <dump-dir>/sensors/ for make-firmware-pkg.sh from partition images,
# for when there is no running Android to `adb pull` from.
#
#   tools/fw/extract-sensors.sh <vendor.img> <persist.img> <dump-dir>
#
# Both images are ext4 and are only read (debugfs, no mount, no root).
#
# persist.img: the "persist" partition, e.g. from the backup taken before
#   installing (dd of /dev/disk/by-partlabel/persist).
#
# vendor.img: the active vendor logical partition inside "super". With
#   LineageOS on slot B it is vendor_b, which lives in LP metadata slot 1
#   (lpdump defaults to slot 0 and then shows stale, all-zero extents):
#     # copy the LP metadata (first 2 MiB) and pad it to the real size
#     ssh phone 'sudo dd if=/dev/disk/by-partlabel/super bs=1M count=2' > s.img
#     truncate -s $(ssh phone 'sudo blockdev --getsize64 \
#         /dev/disk/by-partlabel/super') s.img
#     lpdump --slot=1 s.img      # vendor_b: "0 .. N linear super START"
#     ssh phone "sudo dd if=/dev/disk/by-partlabel/super bs=512 \
#         skip=START count=$((N + 1))" > vendor.img
#   (on the Moto G42 with Lineage 22: START=6767768, N+1=1056288)
set -e
vendor=${1:?usage: $0 <vendor.img> <persist.img> <dump-dir>}
persist=${2:?usage: $0 <vendor.img> <persist.img> <dump-dir>}
dump=${3:?usage: $0 <vendor.img> <persist.img> <dump-dir>}
out="$dump/sensors"

rm -rf "$out"
mkdir -p "$out"

# debugfs cannot chown to root as a user and says so per file: harmless
debugfs -R "rdump /etc/sensors/config $out" "$vendor" 2>/dev/null
debugfs -R "dump /etc/sensors/sns_reg_config $out/sns_reg.conf" "$vendor" \
	2>/dev/null
debugfs -R "rdump /sensors/registry/registry $out" "$persist" 2>/dev/null

for f in config sns_reg.conf registry; do
	[ -e "$out/$f" ] || { echo "could not extract $f" >&2; exit 1; }
done
echo "config: $(ls "$out/config" | wc -l) files," \
	"registry: $(ls "$out/registry" | wc -l) files"
