#!/bin/sh
# Trace schedutil's slow path during one app launch: sugov wakeups, runs and
# frequency changes. Run as the session user; sudo for tracefs.
T=/sys/kernel/tracing
sudo -n sh -c "echo 0 > $T/tracing_on; echo > $T/trace; echo 65536 > $T/buffer_size_kb
echo 'comm ~ \"sugov*\" || next_comm ~ \"sugov*\" || prev_comm ~ \"sugov*\"' > $T/events/sched/sched_switch/filter
echo 'comm ~ \"sugov*\"' > $T/events/sched/sched_waking/filter
echo 1 > $T/events/sched/sched_switch/enable; echo 1 > $T/events/sched/sched_waking/enable
echo 1 > $T/events/power/cpu_frequency/enable; echo 1 > $T/events/interconnect/icc_set_bw/enable 2>/dev/null
echo 1 > $T/tracing_on"
export XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
T=8 /tmp/launch.sh systemd-run --user --scope -q --unit=denial-sugov-$$.scope --slice=app.slice ${1:-gnome-calculator} | grep "first frame"
pkill -f "^(/usr/bin/)?${1:-gnome-calculator}"
sudo -n sh -c "echo 0 > $T/tracing_on; for e in sched/sched_switch sched/sched_waking power/cpu_frequency interconnect/icc_set_bw; do echo 0 > $T/events/\$e/enable 2>/dev/null; done
echo 0 > $T/events/sched/sched_switch/filter; echo 0 > $T/events/sched/sched_waking/filter; cat $T/trace" | gzip > /tmp/sugov.txt.gz
