#!/bin/sh
# One-time install of postmarketOS (Nura) the standard pmbootstrap way.
# Run in your own terminal (needs sudo and asks for the phone user's password).
# WIPES userdata. Afterwards use tools/dev/kdev.sh for kernel iterations.
#
#   tools/nura-install.sh            unencrypted rootfs
#   tools/nura-install.sh --fde      LUKS-encrypted rootfs (asks for the
#                                    disk password; unl0kr unlocks at boot)
# Any arguments are passed on to "pmbootstrap install".
#
# Needs a recovery with fastbootd on slot B (LineageOS recovery): Motorola's
# bootloader refuses "fastboot flash userdata" ("flash permission denied"),
# but fastbootd in recovery allows it. Same approach as motorola-dubai.
set -e

pmbootstrap build linux-motorola-hawao
pmbootstrap build firmware-motorola-hawao
pmbootstrap build device-motorola-hawao
pmbootstrap install "$@"

wait_fastboot() { # $1 = no (bootloader) | yes (fastbootd)
	until fastboot getvar is-userspace 2>&1 | grep -q "is-userspace: $1"; do
		sleep 1
	done
}

echo
echo ">>> Put the phone in fastboot (hold Vol-Down + Power)."
wait_fastboot no

# Boot images on slot A. The pmbootstrap images carry no AVB footer, so the
# previous image's footer would survive at the end of the partition and ABL
# would check the new image against it. Motorola's ABL also rejects
# "fastboot erase" and non-boot images on these partitions, so add an empty
# (algorithm NONE) footer to full partition size instead.
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
boot="$(pmbootstrap config work)/chroot_rootfs_motorola-hawao/boot"
fastboot --set-active=a
for part in boot vendor_boot; do
	cp "$boot/$part.img" "$tmp/$part.img"
	size=$(fastboot getvar "partition-size:${part}_a" 2>&1 |
		sed -n "s/^partition-size:${part}_a: *//p")
	avbtool add_hash_footer --image "$tmp/$part.img" --partition_name "$part" \
		--partition_size "$((size))" --algorithm NONE
	fastboot flash "${part}_a" "$tmp/$part.img"
done
pmbootstrap flasher flash_vbmeta
pmbootstrap flasher flash_dtbo

# Rootfs through fastbootd in slot B's recovery.
fastboot --set-active=b
fastboot reboot fastboot
echo ">>> Waiting for fastbootd. If the recovery menu shows instead, choose"
echo ">>> Advanced > Enter fastboot."
wait_fastboot yes
pmbootstrap flasher flash_rootfs

fastboot reboot bootloader
wait_fastboot no
fastboot --set-active=a
fastboot reboot

echo
echo "Done. First boot resizes the rootfs; then: ssh $(pmbootstrap config user)@172.16.42.1"
