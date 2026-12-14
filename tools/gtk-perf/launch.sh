#!/bin/sh
# launch.sh APP [ARGS]: time from exec to first wl_display call, toplevel, first buffer commit
export XDG_RUNTIME_DIR=/run/user/1000 WAYLAND_DISPLAY=wayland-1 DBUS_SESSION_BUS_ADDRESS=unix:path=/run/user/1000/bus
log=/tmp/launch-$(basename $1).log
t0=$(date -u +%H:%M:%S.%N)
WAYLAND_DEBUG=client timeout ${T:-12} "$@" > $log 2>&1
python3 - "$t0" "$log" <<'PY'
import re, sys
def s(x): h,m,r = x.split(":"); return int(h)*3600+int(m)*60+float(r)
t0 = s(sys.argv[1][:15])
marks = {}
for line in open(sys.argv[2], errors="replace"):
    m = re.match(r"\[(\d\d:\d\d:\d\d\.\d+)\]", line)
    if not m: continue
    t = s(m[1]) - t0
    marks.setdefault("first wayland msg", t)
    if "get_toplevel" in line: marks.setdefault("xdg toplevel created", t)
    if "xdg_surface" in line and ".configure(" in line: marks.setdefault("first configure", t)
    if re.search(r"wl_surface#\d+\.attach\(wl_buffer", line): marks.setdefault("first buffer attach", t)
    if "wl_callback" in line and ".done(" in line and "first buffer attach" in marks: marks.setdefault("first frame done", t)
for k, v in marks.items(): print(f"  {k:22s} {v*1000:8.0f} ms")
PY
