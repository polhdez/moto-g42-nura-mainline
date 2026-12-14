import re, sys, collections
path, app = sys.argv[1], sys.argv[2]
ev = re.compile(r"^\s*(.+?)-(\d+)\s+\[(\d+)\].{5,6}\s+(\d+\.\d+): (\w+): (.*)$")
rows = [m.groups() for l in open(path) if (m := ev.match(l))]
t_exec = next(float(r[3]) for r in rows if r[4] == "sched_process_exec" and app in r[5])
main = next(re.search(r"pid=(\d+)", r[5])[1] for r in rows if r[4] == "sched_process_exec" and app in r[5])
tids = {main}
for r in rows:
    if r[4] == "sched_process_fork" and re.search(r" pid=(\d+) child", r[5])[1] in tids:
        tids.add(re.search(r"child_pid=(\d+)", r[5])[1])
oncpu = collections.Counter(); running = {}; name = {}
cpus = collections.Counter(); off = []  # main thread off-cpu intervals
last_out = None; waker = {}
end = t_exec + float(sys.argv[3]) / 1000 if len(sys.argv) > 3 else 1e18
others = collections.Counter(); orun = {}
for comm, pid, cpu, ts, e, a in rows:
    t = float(ts)
    if t < t_exec or t > end: continue
    if e == "sched_switch":
        prev = re.search(r"prev_pid=(\d+)", a)[1]; nxt = re.search(r"next_pid=(\d+)", a)[1]
        pc = re.search(r"prev_comm=(.*?) prev_pid", a)[1]; nc = re.search(r"next_comm=(.*?) next_pid", a)[1]
        state = re.search(r"prev_state=(\S+)", a)[1]
        if prev in running:
            oncpu[prev] += t - running.pop(prev)
            if prev == main: last_out = (t, state)
        elif prev in orun and prev != "0":
            others[(pc, prev)] += t - orun.pop(prev)
        if nxt in tids:
            running[nxt] = t; name[nxt] = nc; cpus[cpu] += 0
            if nxt == main and last_out:
                off.append((t - last_out[0], last_out[0] - t_exec, last_out[1], waker.get(main, "?")))
        elif nxt != "0":
            orun[nxt] = t
    elif e == "sched_wakeup":
        p = re.search(r"pid=(\d+)", a)[1]
        if p == main: waker[main] = f"{comm}-{pid}"
wall = (min(end, float(rows[-1][3])) - t_exec)
print(f"main pid {main}, window {wall*1000:.0f} ms")
for tid, s in oncpu.most_common(12): print(f"  on-cpu {s*1000:7.1f} ms  {name.get(tid)}-{tid}")
print("main thread longest off-cpu waits (duration, at, state, woken by):")
for d, at, st, w in sorted(off, reverse=True)[:12]: print(f"  {d*1000:7.1f} ms at {at*1000:6.0f} ms  {st:3s} woken by {w}")
print(f"  total off-cpu {sum(o[0] for o in off)*1000:.0f} ms in {len(off)} waits")
print("other processes on-cpu in the window:")
for (c, p), s in others.most_common(12): print(f"  {s*1000:7.1f} ms  {c}-{p}")
