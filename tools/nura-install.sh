#!/bin/sh
# One-time install of postmarketOS (Nura) the standard pmbootstrap way.
# Run in your own terminal (needs sudo and asks for the phone user's password).
# WIPES userdata. Afterwards use tools/dev/kdev.sh for kernel iterations.
set -e

pmbootstrap build linux-motorola-hawao
pmbootstrap build firmware-motorola-hawao
pmbootstrap build device-motorola-hawao
pmbootstrap install

echo
echo ">>> Put the phone in fastboot (hold Vol-Down + Power)."
until fastboot devices | grep -q fastboot; do sleep 1; done

# pmbootstrap's flasher writes to the active slot; use slot A and clear
# partitions that still carry AVB footers from earlier test images.
# Motorola's ABL denies "fastboot erase" on these, so overwrite them with
# zeros instead.
fastboot --set-active=a
zero=$(mktemp -d)
trap 'rm -rf "$zero"' EXIT
for part in boot_a vendor_boot_a dtbo_a; do
	size=$(fastboot getvar "partition-size:$part" 2>&1 |
		sed -n "s/^partition-size:$part: *//p")
	[ -n "$size" ] || { echo "can't read the size of $part" >&2; exit 1; }
	truncate -s "$((size))" "$zero/$part.img"
	fastboot flash "$part" "$zero/$part.img"
done

pmbootstrap flasher flash_vbmeta
pmbootstrap flasher flash_dtbo
pmbootstrap flasher flash_kernel
pmbootstrap flasher flash_rootfs
fastboot reboot

echo
echo "Done. First boot resizes the rootfs; then: ssh $(pmbootstrap config user)@172.16.42.1"
