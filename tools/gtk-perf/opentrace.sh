#!/bin/sh
# opentrace.sh: kprobe the filenames udisksd opens/stats during startup (root)
T=/sys/kernel/tracing
systemctl stop udisks2
echo 0 > $T/tracing_on; echo > $T/trace; echo 32768 > $T/buffer_size_kb
echo > $T/kprobe_events
echo 'p:uopen do_sys_openat2 path=+0(%x1):ustring' >> $T/kprobe_events
echo 'p:ustat vfs_statx dfd=%x0' >> $T/kprobe_events
echo 'comm == "udisksd"' > $T/events/kprobes/uopen/filter
echo 'comm == "udisksd"' > $T/events/kprobes/ustat/filter
echo 1 > $T/events/kprobes/uopen/enable; echo 1 > $T/events/kprobes/ustat/enable
echo 1 > $T/tracing_on
systemctl start udisks2
echo 0 > $T/tracing_on
cat $T/trace > /tmp/udisks-open.txt
echo 0 > $T/events/kprobes/uopen/enable; echo 0 > $T/events/kprobes/ustat/enable; echo > $T/kprobe_events
