#!/bin/sh
# Build the RAM-only debug system: kernel + busybox initramfs exposing
# USB NCM (phone 172.16.42.1) with a telnet root shell on port 23.
#
#   tools/debug-initramfs/build.sh <Image> <dtb> [outdir]
#
# Produces boot.img + vendor_boot.img in Motorola's working layout
# (stock vendor cmdline, stock offsets, AVB footers). Flash with:
#   fastboot flash boot_a out/boot.img; fastboot flash vendor_boot_a out/vendor_boot.img
# Needs: curl, cpio, gzip, mkbootimg, avbtool.
set -e
here=$(cd "$(dirname "$0")" && pwd)
kernel=${1:?usage: $0 <Image> <dtb> [outdir]}
dtb=${2:?usage: $0 <Image> <dtb> [outdir]}
out=${3:-$here/out}
alpine=https://dl-cdn.alpinelinux.org/alpine/v3.22/main/aarch64

mkdir -p "$out/apk" "$out/rd/bin" "$out/rd/lib" "$out/rd/dev" "$out/rd/proc" \
	"$out/rd/sys" "$out/rd/tmp" "$out/rd/etc" "$out/rd/sbin" "$out/rd/usr/bin" \
	"$out/rd/usr/sbin" "$out/rd/var"
index=$(curl -s "$alpine/")
for p in busybox-static busybox-extras musl; do
	f=$(echo "$index" | grep -o "\"$p-[0-9][^\"]*\.apk\"" | tr -d '"' | head -1)
	[ -s "$out/apk/$f" ] || curl -s -o "$out/apk/$f" "$alpine/$f"
	mkdir -p "$out/apk/$p"
	tar -xzf "$out/apk/$f" -C "$out/apk/$p" 2>/dev/null
done
cp "$out/apk/busybox-static/bin/busybox.static" "$out/rd/bin/busybox"
cp "$out/apk/busybox-extras/bin/busybox-extras" "$out/rd/bin/"
cp -a "$out/apk/musl/lib/"* "$out/rd/lib/"
cp "$here/init" "$out/rd/init"
chmod +x "$out/rd/init"
(cd "$out/rd" && find . | cpio -o -H newc --owner=0:0 2>/dev/null | gzip -9) > "$out/initramfs.cpio.gz"

# The stock Motorola arguments are REQUIRED in the vendor cmdline (see docs/PORTING.md)
cmdline="androidboot.console=ttyMSM0 androidboot.hardware=qcom androidboot.memcg=1 console=ttyMSM0,115200n8 earlycon=msm_geni_serial,0x4a90000 loop.max_part=7 lpm_levels.sleep_disabled=1 msm_rtb.filter=0x237 service_locator.enable=1 swiotlb=2048 clk_ignore_unused pd_ignore_unused regulator_ignore_unused panic=0"

mkbootimg --header_version 3 --pagesize 4096 --base 0 --kernel_offset 0x8000 \
	--ramdisk_offset 0x1000000 --tags_offset 0x100 --dtb_offset 0x1f00000 \
	--kernel "$kernel" --dtb "$dtb" --vendor_ramdisk "$out/initramfs.cpio.gz" \
	--vendor_cmdline "$cmdline" --vendor_boot "$out/vendor_boot.img" -o "$out/boot.img"
for p in boot vendor_boot; do
	avbtool add_hash_footer --image "$out/$p.img" --partition_size 100663296 \
		--partition_name "$p" --algorithm NONE
done
echo "Built $out/boot.img and $out/vendor_boot.img"
