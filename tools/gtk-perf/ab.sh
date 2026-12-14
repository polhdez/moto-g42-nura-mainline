#!/bin/sh
# ab.sh: launch time per app, before (stock-less) and after the hawao tail fixes. Run as kaulfield with sudo.
export XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
P=/sys/devices/system/cpu/cpufreq
before() { sudo -n systemctl stop hawao-launch-boost.path; sudo -n sh -c "for p in $P/policy*; do echo 300000 > \$p/scaling_min_freq; echo 1000 > \$p/schedutil/rate_limit_us; done"; unset VK_LOADER_DRIVERS_DISABLE VK_LOADER_LAYERS_DISABLE; }
after() { sudo -n systemctl restart hawao-cpu-floors.service; sudo -n systemctl start hawao-launch-boost.path; export VK_LOADER_DRIVERS_DISABLE='*panfrost*' VK_LOADER_LAYERS_DISABLE=VK_LAYER_MESA_device_select; }
launch() { T=${T:-8} /tmp/launch.sh systemd-run --user --scope -q --unit=denial-bench-$$-$1.scope --slice=app.slice "$@" | awk '/first frame/{print $4}'; }
bench() {
  for app in gnome-calculator gnome-text-editor pavucontrol zenity; do
    a=$app; [ $app = zenity ] && a="zenity --info --text=x"
    printf "%-8s %-18s" $1 $app; tot=0; n=0
    for i in 1 2 3 4 5; do v=$(launch $a); pkill -f "^(/usr/bin/)?$app" 2>/dev/null; printf "%6s" "$v"; [ -n "$v" ] && { tot=$((tot+v)); n=$((n+1)); }; sleep 2; done
    echo "   mean $((tot/n))"
  done
}
before; bench before
after; bench after
