#!/bin/sh
# Save this boot's kernel log and show what changed since the previous one.
#   tools/dev/bootlog.sh [grep-pattern]   extra pattern to highlight, e.g. "ath10k|wcn"
. "$(dirname "$0")/env.sh"
n=$(ls "$LOGDIR"/boot-*.txt 2>/dev/null | wc -l)
cur=$(printf '%s/boot-%03d.txt' "$LOGDIR" "$((n + 1))")
prev=$(ls "$LOGDIR"/boot-*.txt 2>/dev/null | tail -1)

phone 'uname -a; echo; sudo -n dmesg' > "$cur"
# pstore holds the log of a crashed previous boot, if any
phone 'sudo -n sh -c "cat /sys/fs/pstore/* 2>/dev/null"' > "$cur.pstore" || true
[ -s "$cur.pstore" ] || rm -f "$cur.pstore"

problems() {
	sed 's/^\[[ 0-9.]*\] //' "$1" | grep -iE 'error|fail|timeout|unable|deferred probe pending|warning|oops|bug|cannot' \
		| grep -vE 'Unknown kernel command line|firmware: failed to load .*\(-2\)$' | sort -u
}
echo "=== $(head -1 "$cur")"
echo "=== log: $cur"
[ -f "$cur.pstore" ] && echo "=== previous boot crashed, pstore saved: $cur.pstore"
if [ -n "$prev" ]; then
	echo "=== new problems since $(basename "$prev"):"
	problems "$cur" > "$CACHE/p.new"; problems "$prev" > "$CACHE/p.old"
	comm -13 "$CACHE/p.old" "$CACHE/p.new" | sed 's/^/  + /'
	echo "=== fixed since $(basename "$prev"):"
	comm -23 "$CACHE/p.old" "$CACHE/p.new" | sed 's/^/  - /'
else
	echo "=== problems:"; problems "$cur" | sed 's/^/  /'
fi
[ -n "$1" ] && { echo "=== matching '$1':"; grep -iE "$1" "$cur" | sed 's/^/  /'; }
true
