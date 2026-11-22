#!/bin/sh
# One-time developer setup on a freshly installed phone (asks for the phone
# user's password once). Lets the dev loop run privileged commands without
# prompts (postmarketOS ships sudo-rs) and installs debugging tools.
#
# Only do this on a development device: it allows the phone user to run any
# command as root without a password.
set -e
. "$(dirname "$0")/env.sh"
user=${PHONE%@*}
$SSH -t "$PHONE" "sudo sh -c '
	echo \"$user ALL=(ALL:ALL) NOPASSWD: ALL\" > /etc/sudoers.d/90-hawao-dev &&
	chmod 440 /etc/sudoers.d/90-hawao-dev &&
	apk add i2c-tools iw wireless-tools bluez alsa-utils evtest libgpiod-tools pciutils usbutils kmod dtc
'"
phone 'sudo -n true' && echo "Passwordless sudo OK on $PHONE"
