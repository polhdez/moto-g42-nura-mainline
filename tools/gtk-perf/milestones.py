import re, sys, collections
# perf script output of probe_* events (+ optional sched_switch): print first-entry timeline and per-function totals
t0 = None; stack = collections.defaultdict(list); total = collections.Counter(); count = collections.Counter(); first = {}
for l in open(sys.argv[1], errors="replace"):
    m = re.search(r"\s(\d+)\s+\[\d+\]\s+([\d.]+):\s+probe_[\w]+:(\w+?):?\s", l) or re.search(r"\s(\d+)\s+.*?([\d.]+):\s+probe_[\w]+:(\w+)", l)
    if not m: continue
    tid, t, ev = m[1], float(m[2]), m[3]
    if t0 is None: t0 = t
    if ev.endswith("_ret"):
        f = ev[:-4]
        if stack[(tid, f)]:
            s = stack[(tid, f)].pop(); total[f] += t - s
    else:
        stack[(tid, ev)].append(t); count[ev] += 1
        first.setdefault(ev, (t - t0, tid))
print("first entry (ms since __libc_start_main) / calls / total inclusive ms")
for f, (at, tid) in sorted(first.items(), key=lambda kv: kv[1][0]):
    print(f"  {at*1000:8.1f}  {count[f]:5d}x  {total[f]*1000:8.1f} ms  {f}  (tid {tid})")
