#!/bin/sh
# Flash postmarketOS to slot A of a Moto G42 (hawao) in fastboot mode.
# Slot B (Android/LineageOS) is never touched.
#
#   tools/flash-slot-a.sh            boot, vendor_boot, dtbo, vbmeta only
#   tools/flash-slot-a.sh --rootfs   ...and the rootfs to userdata (WIPES Android data)
#
# Writing userdata goes through fastbootd in slot B's recovery (LineageOS):
# Motorola's bootloader refuses "fastboot flash userdata".
#
# Images are taken from $EXPORT (default /tmp/postmarketOS-export).
set -e
EXPORT=${EXPORT:-/tmp/postmarketOS-export}
here=$(cd "$(dirname "$0")/.." && pwd)

for f in boot.img vendor_boot.img; do
	[ -e "$EXPORT/$f" ] || { echo "missing $EXPORT/$f (run pmbootstrap export)" >&2; exit 1; }
done
dtbo="$EXPORT/dtbo.img"
[ -e "$dtbo" ] || dtbo="$here/pmaports/device-motorola-hawao/dtbo.img"
rootfs=$(ls "$EXPORT"/motorola-hawao*.img 2>/dev/null | grep -v -e boot -e dtbo | head -1 || true)

fastboot devices | grep -q fastboot || { echo "no device in fastboot mode (hold Vol-Down + Power)" >&2; exit 1; }

if [ "$1" = "--rootfs" ]; then
	[ -n "$rootfs" ] || { echo "no rootfs image in $EXPORT" >&2; exit 1; }
	echo "This will ERASE the userdata partition (all Android apps and data)."
	printf "Type 'wipe userdata' to continue: "
	read -r answer
	[ "$answer" = "wipe userdata" ] || { echo "aborted"; exit 1; }
fi

fastboot --set-active=a
# A smaller image would leave the previous image's AVB footer at the end of
# the partition. ABL denies "fastboot erase" and zero images here, so pad
# each image with an empty footer to the full partition size.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
for part in boot vendor_boot; do
	cp "$EXPORT/$part.img" "$tmp/$part.img"
	size=$(fastboot getvar "partition-size:${part}_a" 2>&1 |
		sed -n "s/^partition-size:${part}_a: *//p")
	avbtool add_hash_footer --image "$tmp/$part.img" --partition_name "$part" \
		--partition_size "$((size))" --algorithm NONE
	fastboot flash "${part}_a" "$tmp/$part.img"
done
fastboot flash dtbo_a "$dtbo"
# vbmeta with the "verification disabled" flag
avbtool make_vbmeta_image --flags 2 --padding_size 4096 --output /tmp/hawao-vbmeta.img
fastboot flash vbmeta_a /tmp/hawao-vbmeta.img
rm -f /tmp/hawao-vbmeta.img

if [ "$1" = "--rootfs" ]; then
	fastboot --set-active=b
	fastboot reboot fastboot
	echo "Waiting for fastbootd (recovery menu: Advanced > Enter fastboot)..."
	until fastboot getvar is-userspace 2>&1 | grep -q "is-userspace: yes"; do sleep 1; done
	fastboot flash userdata "$rootfs"
	fastboot reboot bootloader
	until fastboot getvar is-userspace 2>&1 | grep -q "is-userspace: no"; do sleep 1; done
	fastboot --set-active=a
fi

echo
echo "Flashed slot A. Reboot with: fastboot reboot"
echo "Back to Android:             fastboot --set-active=b && fastboot reboot"
