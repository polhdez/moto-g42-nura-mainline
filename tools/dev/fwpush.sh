#!/bin/sh
# Push firmware files straight into /lib/firmware on the phone to test a
# layout before baking it into firmware-motorola-hawao.
#   tools/dev/fwpush.sh <local-file> <path-under-/lib/firmware> [...pairs]
#   e.g. fwpush.sh board-2.bin ath10k/WCN3990/hw1.0/board-2.bin
set -e
. "$(dirname "$0")/env.sh"
while [ $# -ge 2 ]; do
	src=$1 dst=/lib/firmware/$2; shift 2
	phone "sudo -n mkdir -p '$(dirname "$dst")' && sudo -n tee '$dst' >/dev/null" < "$src"
	echo "pushed $src -> $dst"
done
