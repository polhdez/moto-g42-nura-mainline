# GTK app performance on Denial (Moto G42)

Why GTK 3/4 apps started slowly on the phone compared with an x86 desktop,
measured on 2026-12-14 and 2026-12-15, and what fixed it. Scrolling and
rendering are not covered yet (see "Open" at the end).

Setup: Denial image (Arch Linux ARM, GTK 4.24.2, libadwaita 1.10.0, glib
2.90.2, mesa-denial 27.0.0-devel), linux-perpetua 7.3.7+ on boot_a.
Reference: Fedora 45 on a Ryzen 5 3600 (GTK 4.24.2, libadwaita 1.10.0).
Launch time runs from exec to the first `wl_callback.done` after the first
buffer attach (`WAYLAND_DEBUG=client` timestamps), mean of 5 launches,
started in an `app.slice/denial-*.scope` as Denial starts apps.

## Summary

| App (first frame, ms) | Start | + tail fixes | + CPU→DDR votes | + `ssbd=force-on` | Total |
|---|---|---|---|---|---|
| gnome-calculator | 1440 | 1218 | 1070 | 845 | -41 % |
| gnome-text-editor | 1504 | 1205 | 1056 | 802 | -47 % |
| pavucontrol | 1083 | 890 | 758 | 492 | -55 % |
| zenity --info | 1186 | 923 | 782 | 540 | -54 % |
| nautilus, first launch after boot | 8600 | 1960 | | | -77 % |
| x86 reference: gnome-calculator | 500-680 | | | | |

What ships now (phonewave `hawao` cf531eb, boot_a `fixes-8-floors`) is the
two kernel fixes and the CPU floors only. The other tail units (launch
boost, udisks2 at boot, Vulkan) moved to an unmerged phonewave branch,
`launch-apps-fast`. See "What the kernel does alone" below.

| App (first frame, ms) | Start | Kernel fixes only | **+ floors (shipped)** | + rest of the tail |
|---|---|---|---|---|
| gnome-calculator | 1440 | 1265 | **953** | 845 |
| gnome-text-editor | 1504 | 1173 | **992** | 802 |
| pavucontrol | 1083 | 788 | **686** | 492 |
| zenity --info | 1186 | 886 | **756** | 540 |

What made the difference, biggest first:

1. **Every kernel entry called the firmware twice** (kernel). The default,
   dynamic Spectre-v4 mitigation toggles the cores' store bypass through
   `SMCCC_ARCH_WORKAROUND_2` on every entry from user space and every
   return, ~29000 cycles of EL2 each time: a syscall cost ~42500 cycles
   instead of ~1000, and every page fault and interrupt paid the same.
   `ssbd=force-on` keeps the mitigation on and never calls the firmware.
   Android never paid this: its apps run under seccomp, which pins the
   mitigation on per task. Affects every program, not only GTK.
2. **No CPU→DDR votes** (kernel). Only bwmon voted DDR for the CPUs, and a
   launch is latency-bound, so DDR sat near its lowest level while both
   clusters were busy. CPU OPP tables with stock's computemon floors as
   `opp-peak-kBps` let `qcom-cpufreq-hw` vote DDR with the CPU clock.
3. **Clocks and boosts stock has** (phonewave hawao tail): always-on CPU
   floors (shipped), plus a 2 s launch boost on both clusters, udisks2
   started at boot (Nautilus waited 6.5 s for it), and no panfrost Vulkan
   driver or device-select layer in every app (branch `launch-apps-fast`).

GTK 4 and libadwaita themselves are not slower on ARM than the CPU: the
calculator's user CPU time to its first frame is 2.5x the Ryzen's, the same
as parsing their stylesheets alone (2.2-2.4x), about the per-core gap
between a Cortex-A73 at 2.4 GHz and Zen 2. Details in "GTK and libadwaita
against x86" below.

Kernel changes: `polhdez/linux-perpetua` branches `hawao-v2` (3b1440063b3f)
and `review/hawao-v2` (e6630005c520). Tail: `polhdez/phonewave` `hawao`
(cf531eb, the floors); the other units are commit cdf54b8 on the local
branch `launch-apps-fast`. The postmarketOS kernel package (tag `hawao/v7.3-r2`) has
neither kernel change yet.

## Where a launch goes (gnome-calculator, before the fixes)

From a scheduler trace (`sched_switch`/`sched_wakeup`) and a DWARF call-graph
profile (`perf record --call-graph dwarf -e cycles:u`). Arch Linux ARM
builds with frame pointers (`-fno-omit-frame-pointer`), so `-g` works too,
but its libraries have no symbol table: static functions, most of GTK's CSS
and builder code, show as addresses. Kernel samples skid to the
instruction after `svc` (the time is spent with interrupts masked, see the
Spectre-v4 section), so user-only sampling is the reliable view:

- Main thread on the CPU for ~870 ms, off it for ~385 ms (123 waits, most of
  them on its own gdbus thread: D-Bus round trips).
- The first ~190 ms is the dynamic linker: 128 libraries, 40,950 symbol
  relocations at `BIND_NOW` (Arch links with `-z now`), all in glibc's
  `do_lookup_x` walking the global scope (bloom filter checks, cache misses on
  `link_map`). `gnome-calculator --version` (link and exit) takes 177 ms
  here and 31 ms on the Ryzen. Most of that turned out to be the
  Spectre-v4 firmware calls on its ~1500 page faults and syscalls (below).
- Stylesheets: libadwaita's base CSS (5 %) plus GTK's built-in default theme
  (2.4 %), which libadwaita then overrides.
- Text measuring: `FT_Load_Glyph` under `cairo_scaled_font_glyph_extents` /
  `pango_layout_get_size`, ~8 %.
- GSK Vulkan renderer start: ~200 ms against `GSK_RENDERER=cairo`
  (instance, device, turnip compiling its internal clear/blit shaders on
  every `vkCreateDevice`, pipeline cache load). The loader also opened
  `libvulkan_panfrost.so` and the Mesa device-select layer.
- Portals: `org.freedesktop.portal.Settings.ReadAll` costs ~80 ms through
  xdg-desktop-portal (denial backend ~10 ms, gtk backend ~30 ms; the rest is
  the frontend and the bus). `GDK_DEBUG=no-portals` saves ~60 ms.
- Android container processes (HeapTaskDaemon, batterystats) run alongside.

Clocks: pinned to the little cores a launch took 1.86 s; on the big cores
1.39 s; on the big cores at the performance governor 1.12 s. The big cluster
spends most of its time at 806 MHz under schedutil with `rate_limit_us`
1000.

## Fixes (phonewave `devices/hawao/boot/tail/systemd/system`, commit cdf54b8)

As first measured, before the kernel fixes. Only `hawao-cpu-floors` is on
phonewave's `hawao` branch now (cf531eb); the rest are on
`launch-apps-fast`.

| File | What | Measured |
|---|---|---|
| `hawao-cpu-floors.service` (+ wants link) | Stock khaje always-on floors: little min 691.2 MHz, big min 1056 MHz, schedutil `rate_limit_us` 0 | calculator 1403 → 1232 ms |
| `hawao-launch-boost.path` + `.service` (+ wants link) | Stock PowerHAL launch hint: both clusters' minimum at their maximum for 2 s when a new `app.slice/denial-*.scope` appears, then back to the floors | with the floors: the remaining clock-bound part (performance governor was −260 ms) |
| `denial.service.d/50-hawao-vulkan.conf` | `VK_LOADER_DRIVERS_DISABLE=*panfrost*`, `VK_LOADER_LAYERS_DISABLE=VK_LAYER_MESA_device_select`; apps Denial starts inherit deniald's environment | −43 ms per Vulkan app |
| `multi-user.target.wants/udisks2.service` + `udisks2.service.d/50-hawao-at-boot.conf` | udisks2 starts at boot, at `Nice=10` and idle I/O class, so no app waits for its 6.5 s start | Nautilus first launch 8.6 → 1.95 s |

Notes on the choices:

- **Launch boost on the clusters, not on the app.** Raising `cpu.uclamp.min`
  along `user.slice → app.slice` worked (effective uclamp.min 1024, task on a
  big core at 2.4 GHz) but didn't shorten launches. The app spends its
  waits on other processes (dbus-broker, the portals, gvfs, deniald) on both
  clusters. That's why stock raises the minimum frequency of both clusters
  instead. Denial's own hints (`compositor/platform/src/cpu_scheduling/hints.rs`)
  boost only the frame threads of the *focused* app during input; a launching
  app has no window, and so no focus, for its first ~1.2 s.
- **udisks2 is kept, not masked**: the G42 has a microSD slot. Its startup
  cost comes from the Android container's apexd, which keeps 256 loop devices
  (49 bound), plus 77 UFS partitions: per device libudev resolves sysfs paths
  component by component, and udisksd rereads `/proc/self/mountinfo`,
  `/proc/swaps` and `/etc/fstab` (~1,580 times each). `UDISKS_IGNORE=1` on
  loop and ram devices did not change the startup time.
- **The portal setup is unchanged.** Dropping the gtk Settings backend would
  change what GNOME settings (fonts, cursor) apps see.

## Deeper: where the calculator's 1.2 s goes (after the tail fixes)

Timeline from uprobes (entry + return) on exported milestones, plus DWARF
call-graph samples (`cycles:u`, 3 kHz) split by phase (`tools/gtk-perf/probes.sh`,
`milestones.py`, `phases.py`). ms since the
calculator's `__libc_start_main`; probe overhead inflates it slightly.

| Phase | Wall | CPU | Where the CPU goes |
|---|---|---|---|
| start → `gtk_init` | ~50 ms | ~16 ms | GDBus connection, GType setup (after ~190 ms of dynamic linking before `main`) |
| `gtk_init` | 116 ms | ~37 ms | xkbcommon keymap compile (35 %), iconv; the rest is Wayland round trips |
| `gtk_init` → `adw_init` | 155 ms | ~100 ms | GTK theme CSS (62 %), GIO module `dlopen` via `g_vfs_get_default` (26 %) |
| `adw_init` | 230 ms | ~106 ms | libadwaita stylesheet (35 %), GSettings backend; ~120 ms waiting (settings portal) |
| app startup → `activate` | 504 ms | ~418 ms | builder templates (33 %), unit/currency dropdown models (`gtk_drop_down_set_model` 13 %, `gtk_list_view_set_model` 9 %), text measuring through FreeType (~8 %), GtkSourceView style schemes (3 %) |
| `gtk_window_present` → `vkCreateInstance` | 169 ms | ~128 ms | `dlopen` of the Vulkan loader and turnip (38 %), icon lookups |
| instance + device | 41 ms | | turnip compiles its clear/blit shaders on every device, driconf XML |
| device → present returns | 158 ms | ~70 ms | pipeline cache load (569 KB), widget map, text measuring |

Every phase is ordinary GTK work. None of it is broken; it's uniformly
~4x slower than on the Ryzen, and user-code IPC is only 0.52 (a Cortex-A73
should reach 1-1.5 on this). That pointed at memory latency.

### DDR stays at its lowest levels during CPU work

`interconnect_summary`: the only CPU-side DDR vote is bwmon
(`1b8e300.pmu`), which measures *bandwidth* and sits at its 800 MB/s floor
during a launch (latency-bound, little bandwidth). `ebi` peaks at the
display's 1.6 GB/s. Stock has two more CPU→DDR mechanisms per cluster
(`khaje.dtsi`): a computemon floor (`cpuN-cpu-ddr-latfloor`, DDR level from
the cluster's frequency) and memlat (`arm-memlat-mon`, higher levels when the
cores stall on cache misses). linux-perpetua has neither.

Test: GPU held powered at its top OPP (its `opp-peak-kBps` votes 16.3 GB/s),
same benchmark, tail fixes active:

| App | Tail fixes | + DDR high | Change |
|---|---|---|---|
| gnome-calculator | 1218 ms | 998 ms | -18 % |
| gnome-text-editor | 1205 ms | 991 ms | -18 % |
| pavucontrol | 890 ms | 680 ms | -24 % |

`gnome-calculator --version` (link + exit) 171 → 161 ms, user IPC 0.52 → 0.60.

Fix (linux-perpetua `hawao-v2` 16a0dc764311; also `perpetua-upstream-check`
branch `hawao-cpu-ddr-vote` 09938427a555, which the flashed image was built from): CPU OPP tables in `sm6225.dtsi` with the hardware LUT
frequencies and stock's computemon floors as `opp-peak-kBps`, plus
`interconnects = <&bimc MASTER_AMPSS_M0 RPM_ACTIVE_TAG &bimc SLAVE_EBI_CH0
RPM_ACTIVE_TAG>` on every CPU, so `qcom-cpufreq-hw` votes DDR on each
frequency change (the upstream mechanism sc7180/sdm845 use). Little: 1190.4 →
547, 1516.8 → 768, 1804.8/1900.8 → 1017 MHz DDR; big: 1056 → 547, 1344 → 768,
1766.4 → 1017, 2208/2400 → 1804; no vote below. Side effect: with a DT OPP
table the driver disables schedutil fast switching (as on sc7180). memlat
(stall-based, higher levels) has no mainline equivalent; not ported.

Flashed 2026-12-15 as `boot-perpetua-upstream-fixes-2-cpuddr.img` (sha256
1ed555e13cc7860c…, boot_a only; vendor_boot unchanged; the image also carries
the tail units above). Checks: all LUT frequencies listed on both clusters,
`interconnect_summary` shows `cpu0`/`cpu4` votes following the clock, two
forced suspends (`rtcwake -m mem`) OK, deniald has the Vulkan variables. Boot
shows the known DSI `clk_divider_recalc_rate` warnings only.
`gnome-calculator --version`: 147 M user cycles (171 M before, the same as with
DDR forced high).

| App | Original | Tail fixes | + CPU→DDR votes | Total |
|---|---|---|---|---|
| gnome-calculator | 1440 | 1218 | 1070 | -26 % |
| gnome-text-editor | 1504 | 1205 | 1056 | -30 % |
| pavucontrol | 1083 | 890 | 758 | -30 % |
| zenity --info | 1186 | 923 | 782 | -34 % |

The DDR-forced-high test reached ~1000 / 990 / 680 ms. The remaining ~70 ms
is the difference between stock's computemon floor (ported) and its memlat
levels (big 1766.4 MHz → 1555 MHz DDR, 2208 → 1804; used when the cores
stall on memory, which a GTK launch does).

## Every kernel entry called the firmware twice (Spectre-v4)

GTK 4 and libadwaita themselves are fine on ARM: the calculator's user CPU
to its first frame is 0.74 s on a big core at 2.4 GHz against 0.29 s on a
Ryzen 5 3600 (2.5x), the same ratio as parsing GTK's theme (12.5 vs 27 ms)
or libadwaita's 436 KB `gtk.css` (29 vs 68 ms) alone. (Both machines waste
one parse: GTK loads its `Default` theme in `gtk_init`, then `adw_init`
switches to `Adwaita-empty` and parses `gtk.css`.)

The cost was in the kernel. `gnome-calculator --version` (link and exit,
41000 symbol lookups over 128 libraries) took 152 ms at 2.4 GHz, and a
third of its cycles were at EL2. One `getppid` cost 1936 user + 11820
kernel + 28771 EL2 cycles. With the task's Store Bypass mitigation kept on
(`prctl(PR_SET_SPECULATION_CTRL, PR_SPEC_STORE_BYPASS, PR_SPEC_DISABLE)`):
619 + 312 + 0.

These cores have no SSBS, so the kernel's default (dynamic) Spectre-v4
mitigation calls `SMCCC_ARCH_WORKAROUND_2` on every entry from EL0 and again
on the way back, and that firmware call costs ~29000 cycles here: every
syscall, page fault and interrupt was ~45x dearer. Stock 4.19 has the same
default and firmware, but Android's apps run under seccomp, which keeps the
mitigation on for the task, so they never toggle it.

Fix (linux-perpetua, `sm6225-motorola-hawao.dts` `chosen/bootargs`):
`ssbd=force-on`, the mitigation always on. Not a weaker setting; user code
only loses store bypass speculation, which is already priced in below
(a JSON parse, page-fault heavy, got 42 % faster). `/sys/.../spec_store_bypass`
still reads "disabled via prctl": arm64 prints that for any mitigated state.

`ssbd=force-off` (tested, not kept) avoids the firmware calls the same way
and only gives store bypass back to the cores: json.loads, a Python loop,
zstd/xz/gzip/bzip2 over 14 MB, sqlite and `--version` all within ±3 % of
`force-on`, in both directions, while the kernel reports `Vulnerable`. The
cost was the dynamic toggling, not the mitigation.

KPTI stays on. Stock turns it off (`# CONFIG_UNMAP_KERNEL_AT_EL0 is not set`
in `bengal-perf_defconfig`): neither core is affected by Meltdown, and here
KASLR alone turns it on (no E0PD), so all it buys is KASLR's protection
from timing attacks by local programs. Measured on a big core at 2.4 GHz
with `ssbd=force-on`, KPTI on against off: `getppid` 1150 against 935
cycles, `gnome-calculator --version` 91.1 against 80.7 ms, a pipe round
trip within the noise; the app launches below are the same within their
±100 ms spread (calculator 793 on, 845 off). Not worth giving up the
protection for. (KPTI off alone, with the dynamic Spectre-v4 mitigation
still on, left the syscall cost at ~42500 cycles: it was never the cause.)

Flashed 2026-12-15 as `boot-perpetua-upstream-fixes-5-kpti-ssbd.img` (sha256
255b88bf5460ec30…, KPTI on). `getppid` ~1150 cycles, 0 at EL2;
`--version` 152 → 91 ms; two suspends OK. Launches, the last column with
KPTI off (`fixes-4-ssbd`), the KPTI-on run was within its noise:

| App | Original | Tail + DDR votes | + `ssbd=force-on` | Total |
|---|---|---|---|---|
| gnome-calculator | 1440 | 1070 | 845 | -41 % |
| gnome-text-editor | 1504 | 1056 | 802 | -47 % |
| pavucontrol | 1083 | 758 | 492 | -55 % |
| zenity --info | 1186 | 782 | 540 | -54 % |

Not pursued, still open: a new app starts on a little core (A53) for its
first ~190 ms; libraries resolving their own symbols deep in a 128-library
scope (70 % of the loader's search work; reordering with `LD_PRELOAD` did not help).

## What the kernel does alone (fixes-7, fixes-8)

With the two kernel fixes in, how much does the tail still add? Kernel
`review/hawao-v2` e6630005c520 in every column; "by hand" means the
settings written to sysfs on the running fixes-7.

| App (first frame, ms) | Kernel only (fixes-7) | `rate_limit_us` 0 by hand | Floors + rate limit 0 by hand | fixes-8 (floors unit) | `performance` governor | fixes-5 (whole tail) |
|---|---|---|---|---|---|---|
| gnome-calculator | 1265 (1170 without the first launch after boot) | 1170 | 973 | 953 | 750 | 845 |
| gnome-text-editor | 1173 | 1193 | 956 | 992 | 748 | 802 |
| pavucontrol | 788 | 775 | 634 | 686 | 450 | 492 |
| zenity --info | 886 | 871 | 714 | 756 | 494 | 540 |

- The kernel fixes alone give about as much as the tail alone did
  (1218 / 1205 / 890 / 923). Together they multiply: less CPU work per
  launch, done at higher clocks.
- **The floors are the clock gain, not the rate limit.** Letting schedutil
  re-evaluate on every update changed nothing. What holds a launch back is
  the frequency schedutil picks for bursty work spread over both clusters,
  not how quickly it gets there.
- The `performance` governor (both clusters at their top OPP, DDR votes
  following) is the ceiling for any clock policy: ~200 ms under the floors.
  A launch boost is how stock gets there (PowerHAL's launch hint). Its best
  home is Denial, which starts the app and knows about the launch first:
  a launch hint beside its focused-app hints
  (`compositor/platform/src/cpu_scheduling/hints.rs`). Not done.

### Fast switching is off since the DDR votes

With a DT OPP table, `qcom-cpufreq-hw` doesn't set `fast_switch_possible`
(a bandwidth vote can sleep), so every frequency change runs in the
`sugov:0` / `sugov:4` deadline kthreads. There the driver writes the new
level (effective at once) and then votes DDR: `dev_pm_opp_set_opp` →
`icc_set_bw` → icc-rpm's `qcom_icc_set`, which sends the RPM the *average*
bandwidth of both path nodes (`apps_proc`, `ebi`) in both contexts, ~4 SMD
messages, each waiting for its ack, before it checks whether the bus rate
changed. The CPU votes are peak-only (`avg_bw` 0), so every one of those
messages repeats the last value; the bus rate didn't change once.

Traced over one launch (8.2 s): 103 changes on the little cluster and 115
on the big one; the kthread busy per run, median / p90 / max, 4.9 / 10.7 /
19.5 ms and 2.6 / 6.8 / 21.7 ms; 300 and 265 ms blocked on RPM acks in
all. Schedutil decisions made meanwhile wait for the kthread.

Not changed: the delay is a few milliseconds per change, the rate-limit
test above shows responsiveness isn't what limits a launch, and stock
votes DDR outside the frequency path anyway. Two fixes are possible:
icc-rpm keeping the last value sent per node and context and skipping
repeats (small, generic for RPM SoCs, a good upstream patch on its own),
and `qcom-cpufreq-hw` fast-switching with the bandwidth vote deferred to
a kthread.

## GTK and libadwaita against x86

Same packages on both machines (GTK 4.24.2, libadwaita 1.10.0). The phone
runs on a big core with its clock held at 2.4 GHz; `python3` microbenchmarks
(`Gtk.CssProvider.load_from_bytes` on the stylesheets compiled into the
libraries, best of 5):

| Work | Ryzen 5 3600 | Phone | Ratio |
|---|---|---|---|
| GTK's `Default-*.css` (145 KB) | 12.5 ms | 27 ms | 2.2x |
| libadwaita's `/org/gnome/Adwaita/styles/gtk.css` (436 KB) | 29 ms | 68 ms | 2.4x |
| `adw_init()` | 40 ms | 123 ms | 3.0x |
| calculator to its first frame, user CPU | 0.29 s | 0.74 s | 2.5x |
| same, kernel CPU (after `ssbd=force-on`) | 0.28 s | 0.28 s | 1.0x |
| `json.loads`, 3 MB (a yardstick, not GTK) | 60 ms | 279 ms | 4.6x |

No code path does more work on ARM; GTK's CSS engine does relatively well.
libadwaita's own code barely shows in the profiles: its time is GTK parsing
and applying its stylesheet.

One waste, on both machines: a uprobe on `g_resources_lookup_data` shows GTK
loading `/org/gtk/libgtk/theme/Default/Default-dark.css` in `gtk_init`, then
`adw_init` switching the theme to `Adwaita-empty` and loading
`/org/gnome/Adwaita/styles/gtk.css`. The first parse is thrown away: 27 ms
at full clock, 40-50 ms in a launch. Setting `gtk-theme-name` globally
would leave GTK 4 apps without libadwaita unstyled, so the fix belongs in
GTK (load the theme only when first needed) or libadwaita; not done.

## Other ARM costs found, not fixed

- **Dynamic linking thrashes the A73's L1 and TLB.** The calculator binds
  ~41000 symbols over 128 libraries at start (`-z now`); glibc's
  `do_lookup_x` visits 39 libraries per lookup on average (1.58 M visits).
  At full clock that is ~100 M cycles with 6.3 M L1D refills and 4.4 M
  dTLB misses, but only 254 k L2 refills: the working set (each library's
  `link_map` and Bloom words) fits L2, not L1. The Ryzen does the same
  lookups (LD_DEBUG=statistics: 40149 relocations) in ~10 M cycles. 70 %
  of the visits come from libraries resolving their *own* exported
  symbols without `-Bsymbolic`, deep in the scope: `libstdc++` (position
  112) alone 17.5 %, then `libsoup`'s TLS stack (`leancrypto`, `nettle`,
  `gnutls`, `krb5`) and `libepoxy`. Moving those libraries first with
  `LD_PRELOAD` (bindings checked identical) saved only ~12 M cycles: every
  other lookup then walks past them. Real fixes are distro-side
  (`-Bsymbolic-functions`, fewer libraries).
- **A new app starts on a little core.** In a real launch the calculator's
  main thread ran on a Cortex-A53 for its first ~190 ms (80 % of the
  linking, 43 % of `adw_init`): the scheduler places a new task by load,
  and moves it up only once its utilization grows. `--version` takes
  229 ms on a little core and 154 ms on a big one (before
  `ssbd=force-on`). `cpu.uclamp.min` on `app.slice` has no effect alone:
  a cgroup's clamp is capped by its parents' (`user.slice`,
  `user-1000.slice`, `user@1000.service` at 0). Parked.
- **gdbus costs ~60 ms to start**, so a shell `gdbus call` measures mostly
  itself: the settings portal's `ReadAll` costs ~20 ms on top of a `Ping`.
- **CNTVCT trap** (erratum 858921): every `clock_gettime()` is a syscall
  system-wide, as on stock (see below).

## Measuring notes

- `perf stat -e cycles:u,cycles:k,cycles:h` splits user, kernel and EL2
  (hypervisor and firmware) cycles. Plain `cycles` includes EL2: on this
  phone `cycles:u + cycles:k` once explained only 65 % of a run, and the
  rest was the Spectre-v4 firmware call.
- Kernel and EL2 samples land on the user instruction after `svc`: the
  exception entry runs with interrupts masked.
- uprobes: on a function that never returns (`__libc_start_main`) skip the
  return probe; mark the start with `sched:sched_process_exec`.
- `perf record -a` first walks every process (the Android container has
  ~1500); start the workload only once perf runs its own command
  (`tools/gtk-perf/sysrec.sh`).
- A task's Store Bypass mitigation can be pinned on without a reboot, and
  `exec` keeps it: `prctl(PR_SET_SPECULATION_CTRL, PR_SPEC_STORE_BYPASS,
  PR_SPEC_DISABLE)`. That is how the firmware calls were found before any
  kernel was built.
- Hold a big core's clock (`scaling_min_freq` = max) and `taskset -c 7` for
  microbenchmarks; restore with `systemctl restart hawao-cpu-floors`.
- `pkill -f gnome-calculator` inside `ssh '...'` also matches the remote
  shell's own command line and drops the session.

## Checked and not a cause

- pixman has its A64 NEON fast paths (`a64-neon`; ld4/st4 present).
- Transparent huge pages: always / madvise / never give the same exec and
  launch times.
- KPTI (on through KASLR; Meltdown doesn't affect these cores): ~215
  cycles per syscall, no measurable launch difference (see above).
- Font cache (`fc-list` 64 ms) and icon theme caches are present and current.
- Accessibility bridge (`NO_AT_BRIDGE=1`, `GTK_A11Y=none`): no change.
- Library hashing: all libraries carry `.gnu.hash`.

Noted but kept: the Cortex-A73 big cores (MIDR 0x411fd090, r1p0) get the
ARM erratum 858921 workaround, which traps user CNTVCT reads on CPUs 4-7 and
turns the vDSO off for the whole system, so every `clock_gettime()` is a
syscall (~25 ms of a launch). Stock 4.19 (`drivers/clocksource/arm_arch_timer.c`)
does the same, and the erratum can return wrong counter values.

Also seen: `localsearch-3` (Tracker) is skipped with "unmet condition
ConditionEnvironment=XDG_SESSION_CLASS=user". `denial.service` sets it, but
the user manager doesn't have it, so Nautilus search has no index. Not
changed. Indexing would cost CPU and battery.

## How to reproduce

Scripts in `tools/gtk-perf/` (copy them to the phone's `/tmp`; they run
there as kaulfield, with sudo for tracing): `launch.sh APP` (time to first
frame from Wayland debug timestamps), `ab.sh` (before/after for four apps,
launching each in a `denial-*.scope` as Denial does), `schedtrace.sh` +
`schedparse.py` (on/off-CPU split of a launch), `phase.py` (CPU timeline per
library from `perf script`), `probes.sh` + `milestones.py` + `phases.py`
(uprobe phase timeline with per-phase call-graph breakdown), `fgraph.sh`
(function_graph of syscalls), `opentrace.sh` (what udisksd opens at start),
`sysrec.sh APP` + `sysparse.py` (one launch recorded system-wide with
milestone uprobes, split per phase into on-CPU time by library and waits
with their waker), `bench.sh` (5 launches each of four apps, the system as it is),
`sugovtrace.sh` + `sugovparse.py` (schedutil's kthreads, frequency changes
and DDR votes over one launch).
perf: Arch Linux ARM's `perf` package. Run the benchmark under
`systemd-inhibit --what=idle`: a locked session doesn't map new windows,
and those runs measure nothing.

## Open

- Scrolling and rendering in GTK apps vs x86. Leads not yet checked: GSK
  Vulkan vs GL on the A610; GTK draws 20 px CSD shadow margins around its
  540x1152 window (`set_window_geometry(20, 20, ...)`), so its buffer is
  580x1192 at scale 2. Stagecraft logs "client image has alpha and no opaque
  region" for it.
- memlat: stock's stall-based DDR levels (the remaining ~70 ms, see above).
- A launch hint in Denial (the ~200 ms between the floors and the
  `performance` governor), in place of `launch-apps-fast`'s cgroup-watching
  `.path` unit.
- udisks2 at boot (Nautilus's first launch) belongs image-wide in
  phonewave: the 6.5 s come from the Android container's loop devices,
  which every phone has.
- icc-rpm: skip resending unchanged averages (see "Fast switching").
