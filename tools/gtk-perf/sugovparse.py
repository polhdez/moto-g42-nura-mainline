# sugovparse.py TRACE.gz: per policy, frequency changes, DDR votes and how
# long each sugov kthread run stays busy (from sugovtrace.sh).
import sys, re, gzip, statistics as st
busy = {}; res = {"0":[], "4":[]}; lat = {"0":[], "4":[]}; firstrun = {}; freqs={"0":0,"4":0}; icc={"0":0,"4":0}
t0=t1=None
for l in gzip.open(sys.argv[1], "rt"):
    m = re.search(r"\s(\d+\.\d+): (\w+):", l)
    if not m: continue
    t = float(m.group(1)); ev = m.group(2); t0 = t0 or t; t1 = t
    if ev == "sched_waking":
        m1 = re.search(r"comm=sugov:(\d)", l)
        if m1 and m1.group(1) not in busy: busy[m1.group(1)] = t; firstrun[m1.group(1)] = None
    elif ev == "sched_switch":
        m2 = re.search(r"next_comm=sugov:(\d)", l)
        if m2 and m2.group(1) in busy and firstrun[m2.group(1)] is None: firstrun[m2.group(1)] = t
        m3 = re.search(r"prev_comm=sugov:(\d) .*prev_state=(\S+)", l)
        if m3 and m3.group(2) == "S" and m3.group(1) in busy:
            p = m3.group(1); res[p].append((t-busy[p])*1e6)
            if firstrun[p]: lat[p].append((firstrun[p]-busy[p])*1e6)
            del busy[p]
    elif ev == "cpu_frequency":
        c = int(re.search(r"cpu_id=(\d)", l).group(1))
        if c in (0,4): freqs[str(c)] += 1
    elif ev == "icc_set_bw":
        mi = re.search(r"dev=cpu(\d)", l)
        if mi: icc[mi.group(1)] += 1
print("trace %.2f s" % (t1-t0))
for p in "04":
    r = sorted(res[p]); L = sorted(lat[p])
    print("policy%s: %d changes, %d icc votes, %d kthread runs; busy per run median %.0f us p90 %.0f max %.0f; total %.1f ms; wake->run median %.0f us p90 %.0f" % (p, freqs[p], icc[p], len(r), st.median(r), r[int(.9*len(r))], r[-1], sum(r)/1000, st.median(L), L[int(.9*len(L))]))
