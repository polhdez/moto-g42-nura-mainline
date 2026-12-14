import gzip, re, sys, collections
samples = []; cur = None
for line in gzip.open(sys.argv[1], "rt", errors="replace"):
    if not line.startswith("\t") and line.strip():
        m = re.match(r"\s*(\S+)\s+(\d+)\s+([\d.]+):", line); cur = {"tid": m[2], "t": float(m[3]), "fr": []}; samples.append(cur)
    elif line.strip() and cur is not None:
        p = line.split(None, 2); cur["fr"].append((p[1], p[2].strip("()\n") if len(p) > 2 else ""))
main = collections.Counter(s["tid"] for s in samples).most_common(1)[0][0]
ms = [s for s in samples if s["tid"] == main]; t0 = ms[0]["t"]
def udso(s):
    u = next((f for f in s["fr"] if "kernel" not in f[1]), None)
    return u[1].split("/")[-1] if u else "kernel-only"
# timeline in 50 ms buckets: top dso per bucket
b = collections.defaultdict(collections.Counter)
for s in ms: b[int((s["t"] - t0) * 20)][udso(s)] += 1
for k in sorted(b):
    tot = sum(b[k].values())
    print(f"{k*50:5d} ms {tot/4:5.1f} ms on-cpu  " + ", ".join(f"{d.split('.so')[0]} {v/4:.0f}" for d, v in b[k].most_common(4)))
tot = collections.Counter(udso(s) for s in ms)
print("whole launch, main thread, by user dso (ms):", ", ".join(f"{d} {v/4:.0f}" for d, v in tot.most_common(12)))
