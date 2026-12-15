#!/bin/sh
# Launch time per app, the system as booted (no tail tuning).
export XDG_RUNTIME_DIR=/run/user/1000 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
launch() { T=${T:-8} /tmp/launch.sh systemd-run --user --scope -q --unit=denial-bench-$$-$1.scope --slice=app.slice "$@" | awk '/first frame/{print $4}'; }
for app in gnome-calculator gnome-text-editor pavucontrol zenity; do
  a=$app; [ $app = zenity ] && a="zenity --info --text=x"
  printf "%-18s" $app; tot=0; n=0
  for i in 1 2 3 4 5; do v=$(launch $a); pkill -f "^(/usr/bin/)?$app" 2>/dev/null; printf "%6s" "$v"; [ -n "$v" ] && { tot=$((tot+v)); n=$((n+1)); }; sleep 2; done
  echo "   mean $((tot/n))"
done
