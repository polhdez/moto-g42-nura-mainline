#!/bin/sh
# One-time developer setup on a freshly installed phone (asks for the phone
# user's password once). Lets the dev loop run privileged commands without
# prompts and installs debugging tools.
#
# Only do this on a development device: it allows the phone user to run any
# command as root without a password.
set -e
. "$(dirname "$0")/env.sh"
user=${PHONE%@*}
$SSH -t "$PHONE" "doas sh -c '
	echo \"permit nopass $user\" > /etc/doas.d/90-hawao-dev.conf &&
	chmod 600 /etc/doas.d/90-hawao-dev.conf &&
	apk add i2c-tools iw wireless-tools bluez alsa-utils evtest libgpiod-tools pciutils usbutils kmod dtc
'"
phone 'doas true' && echo "Passwordless doas OK on $PHONE"
