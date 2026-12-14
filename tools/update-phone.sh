#!/bin/sh
# Build the hawao packages from this repo and install them on the running
# phone over SSH (pmbootstrap sideload). Nothing is wiped.
#
#   tools/update-phone.sh [--host IP] [--user NAME] [--install-key] [--dry-run]
#
#   --host IP       the phone (default 172.16.42.1, USB networking)
#   --user NAME     the phone user (default: pmbootstrap config user)
#   --install-key   also install this PC's package signing key on the phone
#   --dry-run       copy the packages into pmaports and show what would be
#                   sent; no build, no install
#
# Run it in your own terminal: pmbootstrap asks for your sudo password, the
# phone for its user's password when installing.
#
# Only packages that are installed on the phone and whose version differs
# are sent, together with their installed subpackages (-openrc, -phosh, ...),
# and only after you confirm the list. A package of this repo that the phone
# doesn't have yet goes too when a package being sent depends on it, with
# its subpackage for the phone's init system (-systemd or -openrc). A new
# kernel package writes itself to the phone's running slot
# (deviceinfo_flash_kernel_on_update): that slot's boot partitions are saved
# to .cache/boot-backups/ first, and the flash is read back afterwards.
# firmware-motorola-hawao is not touched (it is built from your own dump, see
# tools/fw/make-firmware-pkg.sh).
set -e
here=$(cd "$(dirname "$0")/.." && pwd)

host=172.16.42.1
user=
install_key=
dry_run=
while [ $# -gt 0 ]; do
	case "$1" in
	--host) host=$2; shift 2 ;;
	--user) user=$2; shift 2 ;;
	--install-key) install_key=--install-key; shift ;;
	--dry-run) dry_run=1; shift ;;
	-h|--help) sed -n '2,25p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
	*) echo "unknown argument: $1 (see --help)" >&2; exit 1 ;;
	esac
done
[ -n "$user" ] || user=$(pmbootstrap config user 2>/dev/null </dev/null)
[ -n "$user" ] || { echo "no phone user; pass --user NAME" >&2; exit 1; }
aports=$(pmbootstrap config aports 2>/dev/null </dev/null || true)
[ -d "$aports/device" ] || { echo "no pmaports checkout (pmbootstrap config aports)" >&2; exit 1; }

# The packages of this repo; their subpackages are found by pmbootstrap
packages="linux-motorola-hawao input-boost device-motorola-hawao logbookd gmobile callaudiod"
phone="$user@$host"

# "name version" for a package and each of its subpackages
pkginfo() {
	pmbootstrap apkbuild_parse "$1" 2>/dev/null </dev/null | python3 -I -c '
import json, sys
t = sys.stdin.read()
d = json.loads(t[t.index("{"):])
v = "%s-r%s" % (d["pkgver"], d["pkgrel"])
for n in [d["pkgname"], *d["subpackages"]]:
    print(n, v)
'
}

# The names a package depends on, without versions
depends() {
	pmbootstrap apkbuild_parse "$1" 2>/dev/null </dev/null | python3 -I -c '
import json, re, sys
t = sys.stdin.read()
d = json.loads(t[t.index("{"):])
print(" ".join(re.split("[<>=~]", x)[0] for x in d["depends"]))
'
}

echo "== Phone: $phone"
ssh -o ConnectTimeout=8 "$phone" true || {
	echo "can't reach $phone (cable in? or pass --host with the WiFi address)" >&2
	exit 1
}
slot=$(ssh "$phone" 'tr " " "\n" < /proc/cmdline' | sed -n 's/^androidboot\.slot_suffix=//p')
running=$(ssh "$phone" 'uname -v' | cut -d' ' -f1 | tr -d '#')
echo "running kernel $running, slot ${slot:-unknown}"

if [ -n "$(git -C "$here" status --porcelain 2>/dev/null)" ]; then
	echo "note: the repo has uncommitted changes; they go into the packages"
fi

echo "== Copying the packages into $aports"
log=$(mktemp)
"$here/tools/setup-pmaports.sh" "$aports" > "$log" 2>&1 || { cat "$log"; rm -f "$log"; exit 1; }
rm -f "$log"

if [ -z "$dry_run" ]; then
	for p in $packages; do
		echo "== Building $p"
		# aarch64 explicitly: for arch="all" packages pmbootstrap would
		# build for this PC. Up-to-date packages are not rebuilt.
		pmbootstrap build --arch aarch64 "$p"
	done
fi

echo "== Comparing with the phone"
installed=$(ssh "$phone" 'apk info -v 2>/dev/null')
send=
kernel=
for p in $packages; do
	pkginfo "$p" > "${tmp:=$(mktemp)}" || { rm -f "$tmp"; echo "can't parse $p" >&2; exit 1; }
	while read -r name version; do
		have=$(printf '%s\n' "$installed" | sed -n "s/^$name-\([0-9].*\)$/\1/p" | head -1)
		[ -n "$have" ] || continue
		if [ "$have" = "$version" ]; then
			printf '  %-42s %s (same)\n' "$name" "$have"
			continue
		fi
		printf '  %-42s %s -> %s\n' "$name" "$have" "$version"
		send="$send $name"
		if [ "$name" = linux-motorola-hawao ]; then
			kernel=1
		fi
	done < "$tmp"
done

# Packages of this repo that the phone lacks and a package being sent needs
# (input-boost, from device-motorola-hawao r25). Sideloading installs files,
# so apk can't fetch them or pick their install_if subpackages itself.
if printf '%s\n' "$installed" | grep -q '^systemd-[0-9]'; then init=systemd; else init=openrc; fi
for p in $packages; do
	printf '%s\n' "$installed" | grep -q "^$p-[0-9]" && continue
	needed=
	for s in $packages; do
		case " $send " in *" $s "*) ;; *) continue ;; esac
		case " $(depends "$s") " in *" $p "*) needed=1 ;; esac
	done
	[ -n "$needed" ] || continue
	pkginfo "$p" > "$tmp" || { rm -f "$tmp"; echo "can't parse $p" >&2; exit 1; }
	while read -r name version; do
		case "$name" in "$p"|"$p-$init") ;; *) continue ;; esac
		printf '  %-42s new: %s\n' "$name" "$version"
		send="$send $name"
	done < "$tmp"
done
rm -f "$tmp"

if [ -z "$send" ]; then
	echo "The phone is up to date."
	exit 0
fi
if [ -n "$dry_run" ]; then
	echo "Dry run: would send$send"
	exit 0
fi

[ -z "$kernel" ] || echo "The kernel is in the list: it will be written to boot$slot and vendor_boot$slot."
printf "Install these on the phone? [y/N] "
read -r answer
case "$answer" in y|Y|yes) ;; *) echo "aborted"; exit 1 ;; esac

if [ -n "$kernel" ]; then
	[ -n "$slot" ] || { echo "can't tell the phone's slot" >&2; exit 1; }
	backup="$here/.cache/boot-backups/$(date +%Y%m%d-%H%M%S)-$running"
	mkdir -p "$backup"
	echo "== Saving boot$slot and vendor_boot$slot as they are now (phone password)"
	# The partitions themselves: /boot can differ from them, for example
	# after a test kernel from tools/dev/kdev.sh
	ssh -t "$phone" "sudo sh -c '
		umask 077
		for i in boot vendor_boot; do
			gzip -1 -c /dev/disk/by-partlabel/\${i}$slot > /tmp/\${i}$slot.img.gz || exit 1
		done
		chown $user /tmp/boot$slot.img.gz /tmp/vendor_boot$slot.img.gz
	'"
	scp -q "$phone:/tmp/boot$slot.img.gz" "$phone:/tmp/vendor_boot$slot.img.gz" "$backup/"
	ssh "$phone" "rm -f /tmp/boot$slot.img.gz /tmp/vendor_boot$slot.img.gz"
	gunzip "$backup/boot$slot.img.gz" "$backup/vendor_boot$slot.img.gz"
	ls -l "$backup"
fi

echo "== Installing (the phone asks for its user's password)"
# shellcheck disable=SC2086
pmbootstrap sideload --host "$host" --user "$user" $install_key $send

if [ -n "$kernel" ]; then
	echo "== Reading back what was flashed (password again)"
	ssh -t "$phone" "sudo sh -c '
		ok=1
		for i in boot vendor_boot; do
			n=\$(stat -c %s /boot/\$i.img)
			if head -c \$n /dev/disk/by-partlabel/\${i}$slot | cmp -s - /boot/\$i.img; then
				echo \"  \${i}$slot = /boot/\$i.img\"
			else
				echo \"  \${i}$slot DIFFERS from /boot/\$i.img\"; ok=
			fi
		done
		k=\$(stat -c %s /boot/vmlinuz)
		if tail -c +4097 /boot/boot.img | head -c \$k | cmp -s - /boot/vmlinuz; then
			echo \"  the boot image holds the new kernel\"
		else
			echo \"  the boot image does NOT hold /boot/vmlinuz\"; ok=
		fi
		[ -n \"\$ok\" ]
	'" || {
		echo
		echo "The flash doesn't match. Don't reboot; restore the old images first:"
		echo "  scp $backup/boot$slot.img $backup/vendor_boot$slot.img $phone:/tmp/"
		echo "  then on the phone: sudo dd if=/tmp/boot$slot.img of=/dev/disk/by-partlabel/boot$slot"
		echo "                     sudo dd if=/tmp/vendor_boot$slot.img of=/dev/disk/by-partlabel/vendor_boot$slot"
		exit 1
	}
	echo
	echo "If the new kernel doesn't boot: hold Vol-Down + Power for fastboot, then"
	echo "  fastboot flash boot$slot $backup/boot$slot.img"
	echo "  fastboot flash vendor_boot$slot $backup/vendor_boot$slot.img"
	echo "  fastboot reboot"
fi

printf "Reboot the phone now? [y/N] "
read -r answer
case "$answer" in
y|Y|yes) ssh -t "$phone" 'sudo reboot' || true ;;
*) echo "Not rebooted. The new kernel and services start at the next boot." ;;
esac
