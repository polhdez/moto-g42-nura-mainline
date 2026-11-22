#!/bin/sh
# Flash postmarketOS to slot A of a Moto G42 (hawao) in fastboot mode.
# Slot B (Android/LineageOS) is never touched.
#
#   tools/flash-slot-a.sh            boot, vendor_boot, dtbo, vbmeta only
#   tools/flash-slot-a.sh --rootfs   ...and the rootfs to userdata (WIPES Android data)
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
# Erase first: a smaller image would otherwise leave a stale AVB footer behind
fastboot erase boot_a
fastboot erase vendor_boot_a
fastboot erase dtbo_a
fastboot flash boot_a "$EXPORT/boot.img"
fastboot flash vendor_boot_a "$EXPORT/vendor_boot.img"
fastboot flash dtbo_a "$dtbo"
# vbmeta with the "verification disabled" flag
avbtool make_vbmeta_image --flags 2 --padding_size 4096 --output /tmp/hawao-vbmeta.img
fastboot flash vbmeta_a /tmp/hawao-vbmeta.img
rm -f /tmp/hawao-vbmeta.img

if [ "$1" = "--rootfs" ]; then
	fastboot flash userdata "$rootfs"
fi

echo
echo "Flashed slot A. Reboot with: fastboot reboot"
echo "Back to Android:             fastboot --set-active=b && fastboot reboot"
