import gzip, re, sys, collections
# phases.py full.txt.gz: per launch phase, wall / on-cpu / off-cpu waits and top inclusive symbols of the main thread
ev = []; cur = None
for line in gzip.open(sys.argv[1], "rt", errors="replace"):
    if not line.startswith("\t"):
        m = re.match(r"\s*(\d+)\s+([\d.]+):\s+\d*\s*(\S+?):?\s(.*)", line)
        if not m: cur = None; continue
        cur = {"tid": m[1], "t": float(m[2]), "ev": m[3].rstrip(":"), "arg": m[4], "fr": []}; ev.append(cur)
    elif cur is not None and line.strip():
        p = line.split(None, 2); cur["fr"].append((p[1] if len(p) > 1 else "?", p[2].strip("()\n") if len(p) > 2 else ""))
main = next(e["tid"] for e in ev if e["ev"].endswith("g_application_register"))
pr = [(e["t"], e["ev"].split(":")[-1]) for e in ev if e["tid"] == main and e["ev"].startswith("probe_")]
start = min(t for t, n in pr if n == "libc_start_main")
def at(name, ret=False, nth=0):
    ts = [t for t, n in pr if n == (name + "_ret__return" if ret else name)]
    return ts[nth] if len(ts) > nth else None
B = [("start -> gtk_init", start, at("gtk_init")),
     ("gtk_init", at("gtk_init"), at("gtk_init", True)),
     ("gtk_init -> adw_init", at("gtk_init", True), at("adw_init")),
     ("adw_init", at("adw_init"), at("adw_init", True)),
     ("adw_init -> activate (app startup)", at("adw_init", True), at("g_application_activate")),
     ("present -> vkCreateInstance", at("gtk_window_present"), at("vkCreateInstance")),
     ("vk instance+device", at("vkCreateInstance"), at("vkCreateDevice", True)),
     ("vkCreateDevice -> present returns", at("vkCreateDevice", True), at("gtk_window_present", True))]
SKIP = re.compile(r"^(g_signal_emit|g_signal_emit_valist|g_closure_invoke|g_object_new|g_object_new_valist|g_object_new_with_properties|g_type_create_instance|__libc_start_main|g_application_run|g_application_register|_dl_catch_exception|g_cclosure_marshal|g_main_context|g_main_loop|0x|\[unknown\]|g_object_setv|g_object_set|main$)")
for name, a, b in B:
    if a is None or b is None: print(f"## {name}: missing marker"); continue
    on = 0.0; waits = []; run_since = None; last_off = None
    samples = [e for e in ev if e["tid"] == main and e["ev"].startswith("cycles") and a <= e["t"] < b]
    for e in ev:
        if not (a <= e["t"] < b): continue
        if e["ev"] == "sched:sched_switch":
            pp = re.search(r"prev_pid=(\d+)", e["arg"])[1]; np_ = re.search(r"next_pid=(\d+)", e["arg"])[1]
            if pp == main:
                on += e["t"] - (run_since if run_since is not None else a); run_since = None; last_off = e["t"]
            if np_ == main:
                run_since = e["t"]
                if last_off is not None: waits.append((e["t"] - last_off, last_off))
                last_off = None
        elif e["ev"] == "sched:sched_wakeup" and re.search(r"pid=(\d+)", e["arg"])[1] == main and waits is not None:
            pass
    wall = (b - a) * 1000
    inc = collections.Counter()
    for s in samples:
        seen = set()
        for sym, dso in s["fr"]:
            k = f"{sym} [{dso.split('/')[-1].split('.so')[0]}]"
            if k in seen or SKIP.match(sym): continue
            seen.add(k); inc[k] += 1
    n = max(1, len(samples))
    print(f"## {name}: wall {wall:.0f} ms, {len(samples)} user samples, longest waits: " +
          ", ".join(f"{d*1000:.0f}ms@{(t-start)*1000:.0f}" for d, t in sorted(waits, reverse=True)[:5]) +
          f" (total waits {sum(d for d,_ in waits)*1000:.0f} ms)")
    for k, v in inc.most_common(18): print(f"     {v*100/n:5.1f}%  {k}")
