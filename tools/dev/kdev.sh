#!/bin/sh
# Fast kernel/DT iteration on a phone already running postmarketOS.
#
#   tools/dev/kdev.sh            build, push kernel+DTB+modules over SSH, reboot, collect log
#   tools/dev/kdev.sh --dtb      DT-only change: skip the Image/modules push
#   tools/dev/kdev.sh --fastboot phone is in fastboot instead (e.g. last kernel broke)
#   tools/dev/kdev.sh --no-reboot  stage everything but don't reboot
#
# Boot layout is the one Motorola ABL needs (see docs/PORTING.md): kernel in
# boot_a, our DTB + the installed pmOS initramfs + its cmdline in vendor_boot_a.
set -e
. "$(dirname "$0")/env.sh"
mode=full; reboot=1
for a in "$@"; do
	case $a in
	--dtb) mode=dtb ;;
	--fastboot) mode=fastboot ;;
	--no-reboot) reboot=0 ;;
	*) echo "unknown option $a" >&2; exit 1 ;;
	esac
done

echo ">>> build"
kmake Image dtbs modules
rel=$(kmake -s kernelrelease)
out=$CACHE/kdev; rm -rf "$out"; mkdir -p "$out"

# The pmOS initramfs and cmdline come from the vendor_boot the phone booted.
# Fetch them once (or after an initramfs change: rm -r .cache/vendor_boot).
vb=$CACHE/vendor_boot
if [ ! -f "$vb/vendor_ramdisk" ] && [ "$mode" != fastboot ]; then
	echo ">>> fetch installed vendor_boot from phone"
	mkdir -p "$vb"
	phone 'sudo -n dd if=/dev/disk/by-partlabel/vendor_boot_a bs=1M 2>/dev/null' > "$vb/vendor_boot.img"
	unpack_bootimg --boot_img "$vb/vendor_boot.img" --out "$vb" \
		| sed -n 's/^vendor command line args: //p' > "$vb/cmdline"
fi
[ -f "$vb/vendor_ramdisk" ] || { echo "no cached vendor_boot; boot pmOS once and run without --fastboot" >&2; exit 1; }

mkbootimg --header_version 3 --pagesize 4096 --base 0 --kernel_offset 0x8000 \
	--ramdisk_offset 0x1000000 --tags_offset 0x100 --dtb_offset 0x1f00000 \
	--kernel "$KDIR/arch/arm64/boot/Image" --dtb "$KDIR/arch/arm64/boot/dts/$DTB" \
	--vendor_ramdisk "$vb/vendor_ramdisk" --vendor_cmdline "$(cat "$vb/cmdline")" \
	--vendor_boot "$out/vendor_boot.img" -o "$out/boot.img"

if [ "$mode" = fastboot ]; then
	fastboot --set-active=a
	fastboot flash boot_a "$out/boot.img"
	fastboot flash vendor_boot_a "$out/vendor_boot.img"
	echo ">>> modules not pushed (no SSH in fastboot); run kdev.sh again once booted"
	[ "$reboot" = 1 ] && fastboot reboot
else
	if [ "$mode" = full ]; then
		echo ">>> push modules ($rel)"
		kmake INSTALL_MOD_PATH="$out/mod" INSTALL_MOD_STRIP=1 modules_install >/dev/null
		tar -C "$out/mod/lib/modules" -cf - "$rel" | phone "sudo -n sh -c 'rm -rf /lib/modules/$rel && tar -C /lib/modules -xf - && depmod $rel'"
		echo ">>> flash boot_a"
		phone 'sudo -n dd of=/dev/disk/by-partlabel/boot_a bs=1M conv=fsync 2>/dev/null' < "$out/boot.img"
	fi
	echo ">>> flash vendor_boot_a"
	phone 'sudo -n dd of=/dev/disk/by-partlabel/vendor_boot_a bs=1M conv=fsync 2>/dev/null' < "$out/vendor_boot.img"
	phone sync
	[ "$reboot" = 1 ] && { phone 'sudo -n reboot' || true; }
fi

[ "$reboot" = 1 ] || exit 0
echo ">>> waiting for the phone"
sleep 10
wait_phone 240 || { echo "phone did not come back: Vol-Down+Power, then kdev.sh --fastboot with a fix" >&2; exit 1; }
exec "$(dirname "$0")/bootlog.sh"
