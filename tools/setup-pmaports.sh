#!/bin/sh
# Copy the hawao packages into a pmaports checkout and point pmbootstrap at it.
# Usage: tools/setup-pmaports.sh [path-to-pmaports]
#   default: the checkout pmbootstrap already uses ($(pmbootstrap config aports))
set -e
here=$(cd "$(dirname "$0")/.." && pwd)
aports=${1:-$(pmbootstrap config aports 2>/dev/null || true)}

if [ -z "$aports" ] || [ ! -d "$aports/device" ]; then
	echo "No pmaports checkout found. Clone one first:" >&2
	echo "  git clone https://gitlab.postmarketos.org/postmarketOS/pmaports.git" >&2
	echo "and pass its path: $0 /path/to/pmaports" >&2
	exit 1
fi

for pkg in device-motorola-hawao linux-motorola-hawao input-boost; do
	dst="$aports/device/testing/$pkg"
	# Start clean: files dropped here (the old kernel patches) must go there too
	rm -rf "$dst"
	mkdir -p "$dst"
	cp -rv "$here/pmaports/$pkg/"* "$dst/"
done
# Patched upstream packages, until the fixes land (see pmaports/temp/*/APKBUILD)
for pkg in logbookd gmobile callaudiod; do
	dst="$aports/temp/$pkg"
	mkdir -p "$dst"
	cp -v "$here/pmaports/temp/$pkg/"* "$dst/"
done

echo
echo "Packages installed into $aports/device/testing."
echo "Next: pmbootstrap init  (device: motorola-hawao), then tools/build-nura.sh"
