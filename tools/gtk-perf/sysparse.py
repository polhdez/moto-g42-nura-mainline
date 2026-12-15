#!/usr/bin/python3
"""sysparse.py TRACE.gz COMM: for the app's main thread (from sysrec.sh), per launch
phase: on-CPU samples by library and leaf function, and off-CPU waits with
the blocking call path and who woke the thread."""
import collections, gzip, re, sys

path, comm = sys.argv[1], sys.argv[2][:15]
ev, cur = [], None
for line in gzip.open(path, "rt", errors="replace"):
    if line.startswith("\t") or line.startswith(" " * 8):
        if cur is not None and line.strip():
            p = line.split(None, 1)
            m = re.match(r"(.*?) \((.*)\)$", p[1].strip()) if len(p) > 1 else None
            cur["fr"].append((m[1], m[2].rsplit("/", 1)[-1]) if m else (p[-1].strip(), "?"))
        continue
    m = re.match(r"\s*(.+?)\s+(\d+)\s+\[(\d+)\]\s+([\d.]+):\s+(?:\d+\s+)?(\S+):\s*(.*)", line)
    if not m:
        cur = None
        continue
    cur = {"comm": m[1], "tid": int(m[2]), "cpu": int(m[3]), "t": float(m[4]), "ev": m[5], "arg": m[6], "fr": []}
    ev.append(cur)

execs = [e for e in ev if e["ev"] == "sched:sched_process_exec" and e["comm"].startswith(comm)]
main = execs[0]["tid"]
t0 = execs[0]["t"]
marks = [(e["t"], e["ev"].split(":")[-1]) for e in ev if e["tid"] == main and e["ev"].startswith("probe_")]

def first(name):
    return next((t for t, n in marks if n == name), None)

render_end = next((t for t, n in marks if n == "gsk_renderer_render_ret__return"), None)
P = [("exec -> gtk_init", t0, first("gtk_init")),
     ("gtk_init", first("gtk_init"), first("gtk_init_ret__return")),
     ("gtk_init -> adw_init", first("gtk_init_ret__return"), first("adw_init")),
     ("adw_init", first("adw_init"), first("adw_init_ret__return")),
     ("adw_init -> activate", first("adw_init_ret__return"), first("g_application_activate")),
     ("activate -> present returns", first("g_application_activate"), first("gtk_window_present_ret__return")),
     ("present returns -> 1st frame", first("gtk_window_present_ret__return"), render_end)]

# off-CPU intervals of the main thread: switch-out (not R) -> switch-in; waker from sched_waking
offs, out = [], None
for e in ev:
    if e["ev"] == "sched:sched_switch":
        a = e["arg"]
        if f"prev_pid={main} " in a:
            st = re.search(r"prev_state=(\S+)", a)[1]
            out = (e["t"], st, e["fr"]) if st not in ("R", "R+") else None
        elif f"next_pid={main} " in a and out:
            offs.append((out[0], e["t"], out[1], out[2], waker))
            out = None
    elif e["ev"] == "sched:sched_waking" and f"pid={main} " in e["arg"]:
        waker = (e["comm"], e["fr"])

SKIP = re.compile(r"^(\[unknown\]|0x|__|el0|do_|invoke_syscall|ret_to|syscall|g_main_context|g_main_loop|g_cond|g_mutex|g_rec_mutex|futex|schedule|__schedule|pthread|g_signal_emit|g_closure|g_object_new|g_type_create|g_application_run|main$|_start|__libc)")

def where(fr):
    user = [(s, d) for s, d in fr if "kernel" not in d]
    names = [f"{s}" for s, d in user if not SKIP.match(s)][:3]
    kern = next((s for s, d in fr if "kernel" in d and not SKIP.match(s) and s not in ("schedule", "__schedule")), "?")
    return " < ".join(names) or (user[0][0] if user else "?"), kern

for name, a, b in P:
    if a is None or b is None:
        print(f"## {name}: missing"); continue
    samp = [e for e in ev if e["tid"] == main and e["ev"].startswith("cycles") and a <= e["t"] < b]
    o = [x for x in offs if a <= x[0] < b]
    offms = sum(min(y, b) - x for x, y, *_ in o) * 1000
    print(f"\n## {name}: {(b - a) * 1000:.0f} ms wall, {(a - t0) * 1000:.0f}-{(b - t0) * 1000:.0f}; {len(samp)} samples (~{len(samp) * 0.5:.0f} ms on CPU); off-CPU {offms:.0f} ms in {len(o)} waits")
    by = collections.Counter(e["fr"][0][1] if e["fr"] else "?" for e in samp)
    print("  on-CPU by library (leaf): " + ", ".join(f"{d} {c * 100 // max(1, len(samp))}%" for d, c in by.most_common(8)))
    leaf = collections.Counter()
    for e in samp:
        u = [s for s, d in e["fr"] if "kernel" not in d]
        leaf[(e["fr"][0][0] if e["fr"] else "?")] += 1
    print("  leaf: " + ", ".join(f"{s} {c}" for s, c in leaf.most_common(10)))
    w = collections.Counter(); wn = collections.Counter()
    for x, y, st, fr, wk in o:
        k = where(fr)
        w[(k[0], k[1], wk[0] if wk else "?")] += (min(y, b) - x) * 1000
        wn[(k[0], k[1], wk[0] if wk else "?")] += 1
    for (u, k, wk), ms in w.most_common(8):
        if ms >= 2:
            print(f"  wait {ms:5.1f} ms x{wn[(u, k, wk)]:<3d} {u[:90]}  [{k}] woken by {wk}")
