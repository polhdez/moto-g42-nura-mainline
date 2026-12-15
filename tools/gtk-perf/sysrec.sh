#!/bin/sh
# sysrec.sh APP [ARGS]: system-wide perf record (cycles + sched switch/wakeup, frame-pointer
# call graphs) around one launch of APP as Denial starts it; uprobes mark the milestones
# Run as kaulfield (sudo for perf). Output: /tmp/sysrec.data, /tmp/sysrec.txt.gz
export XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus WAYLAND_DISPLAY=wayland-1
export VK_LOADER_DRIVERS_DISABLE='*panfrost*' VK_LOADER_LAYERS_DISABLE=VK_LAYER_MESA_device_select
V=/usr/lib/libvulkan.so.1; A=/usr/lib/libadwaita-1.so.0; G=/usr/lib/libgtk-4.so.1; I=/usr/lib/libgio-2.0.so.0; C=/usr/lib/libc.so.6
sudo -n perf probe -q -d 'probe_*:*' 2>/dev/null
for p in "$G gtk_init" "$A adw_init" "$I g_application_activate" "$G gtk_window_present" "$V vkCreateInstance" "$G gsk_renderer_render"; do
  lib=${p% *}; fn=${p#* }; sudo -n perf probe -q -x $lib --add $fn && sudo -n perf probe -q -x $lib --add "${fn}_ret=$fn%return"; done
EV="-e cycles -F 2000 -e sched:sched_switch -e sched:sched_wakeup -e sched:sched_waking -e sched:sched_process_exec -e probe_*:*"
# perf first lists every running process (seconds, with the Android container's);
# launch the app once the recording has started: when perf runs its own command.
rm -f /tmp/sysrec.go
sudo -n perf record -q -a -g $EV -o /tmp/sysrec.data -- sh -c 'touch /tmp/sysrec.go; sleep ${SECS:-4}' &
rec=$!
while [ ! -e /tmp/sysrec.go ]; do sleep 0.05; done
systemd-run --user --scope -q --unit=denial-rec-$$.scope --slice=app.slice "$@" > /dev/null 2>&1 &
wait $rec
pkill -f "^(/usr/bin/)?$(basename $1)" 2>/dev/null
sudo -n perf script -f -i /tmp/sysrec.data -F comm,tid,cpu,time,event,trace,ip,sym,dso 2>/dev/null | gzip -1 > /tmp/sysrec.txt.gz
sudo -n chown $(id -u) /tmp/sysrec.data
ls -la /tmp/sysrec.txt.gz
