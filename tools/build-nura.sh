#!/bin/sh
# Build the postmarketOS (Nura) image for the Moto G42 (hawao).
# Run in your own terminal: it asks for your sudo password (pmbootstrap
# chroots) and, during "install", for the new phone user's password.
# Nothing here touches the phone; flash with tools/flash-slot-a.sh.
set -e

pmbootstrap build linux-motorola-hawao
pmbootstrap build device-motorola-hawao
pmbootstrap build --arch aarch64 callaudiod
pmbootstrap build --arch aarch64 input-boost
pmbootstrap install --zap	# a reused chroot can carry a stale crypttab
pmbootstrap export

echo
echo "Done. Images:"
ls -lL /tmp/postmarketOS-export/
