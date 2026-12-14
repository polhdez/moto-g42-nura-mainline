#!/bin/sh
# One-time install of postmarketOS (Nura) the standard pmbootstrap way.
# Run in your own terminal (needs sudo and asks for the phone user's password).
# WIPES userdata. Afterwards use tools/dev/kdev.sh for kernel iterations.
#
#   tools/nura-install.sh            unencrypted rootfs
#   tools/nura-install.sh --fde      LUKS-encrypted rootfs (asks for the
#                                    disk password; unl0kr unlocks at boot)
# Any other arguments are passed on to "pmbootstrap install".
#
# The chroots are always zapped first (--zap; built packages are kept).
# pmbootstrap reuses the rootfs chroot, so a crypttab from an earlier --fde
# install would end up as a wrong pmos_root_uuid in the next boot image.
#
# Needs a recovery with fastbootd on slot B (LineageOS recovery): Motorola's
# bootloader refuses "fastboot flash userdata" ("flash permission denied"),
# but fastbootd in recovery allows it. Same approach as motorola-dubai.
set -e

pmbootstrap build linux-motorola-hawao
pmbootstrap build firmware-motorola-hawao
pmbootstrap build device-motorola-hawao
pmbootstrap build --arch aarch64 callaudiod
pmbootstrap build --arch aarch64 input-boost

# Take --fde and --add out of the arguments. With --fde, pmbootstrap 3.11.1
# picks postmarketos-base-nofde (shortest name) as the unlocker, so the
# initramfs gets no cryptsetup/unl0kr. Ask for the real one explicitly.
fde=
add=
n=$#
while [ "$n" -gt 0 ]; do
	arg=$1
	shift
	n=$((n - 1))
	case "$arg" in
	--fde) fde=1 ;;
	--add)
		[ "$n" -gt 0 ] || { echo "--add needs a package list" >&2; exit 1; }
		add="${add:+$add,}$1"
		shift
		n=$((n - 1))
		;;
	--add=*) add="${add:+$add,}${arg#--add=}" ;;
	*) set -- "$@" "$arg" ;;
	esac
done
[ -z "$fde" ] || add="${add:+$add,}postmarketos-buffybox-unl0kr"

pmbootstrap install --zap ${fde:+--fde} ${add:+--add "$add"} "$@"

# Check the boot image before wiping anything.
rootfs="$(pmbootstrap config work)/chroot_rootfs_motorola-hawao"
if [ -n "$fde" ]; then
	root_id=$(sed -n 's/^root UUID=\([^ ]*\).*/\1/p' "$rootfs/etc/crypttab")
	[ -e "$rootfs/usr/bin/fde-unlock" ] || {
		echo "ERROR: no fde-unlock in the rootfs, it could not be unlocked. Not flashing." >&2
		exit 1
	}
else
	root_id=$(sed -n 's/^UUID=\([^ ]*\) \/ .*/\1/p' "$rootfs/etc/fstab")
fi
if [ -z "$root_id" ] || ! grep -aqF "pmos_root_uuid=$root_id" "$rootfs/boot/vendor_boot.img"; then
	echo "ERROR: vendor_boot.img does not point at the new root filesystem. Not flashing." >&2
	exit 1
fi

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
boot="$rootfs/boot"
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
