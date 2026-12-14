#!/bin/sh
# schedtrace.sh APP: trace sched events during an app launch (run as root); output /tmp/sched-APP.txt
app=$1
T=/sys/kernel/tracing
echo 0 > $T/tracing_on; echo > $T/trace; echo 16384 > $T/buffer_size_kb
echo > $T/set_event
for e in sched:sched_switch sched:sched_wakeup sched:sched_process_exec sched:sched_process_fork power:cpu_frequency; do echo $e >> $T/set_event; done
echo 1 > $T/tracing_on
su kaulfield -c "T=5 /tmp/launch.sh taskset -c 4-7 $app" > /tmp/sched-$app.launch
echo 0 > $T/tracing_on; echo > $T/set_event
cat $T/trace > /tmp/sched-$app.txt
