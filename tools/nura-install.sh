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
fastboot --set-active=a
fastboot erase boot_a
fastboot erase vendor_boot_a
fastboot erase dtbo_a

pmbootstrap flasher flash_vbmeta
pmbootstrap flasher flash_dtbo
pmbootstrap flasher flash_kernel
pmbootstrap flasher flash_rootfs
fastboot reboot

echo
echo "Done. First boot resizes the rootfs; then: ssh $(pmbootstrap config user)@172.16.42.1"
