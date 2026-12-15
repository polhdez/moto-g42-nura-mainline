# GTK app performance on Denial (Moto G42)

Why GTK 3/4 apps feel slower on the phone than on an x86 desktop, measured on
2026-12-14, and what the hawao tail now does about it. The scrolling and
rendering side is not covered yet. See "Open" at the end.

Setup: Denial image (Arch Linux ARM, GTK 4.24.2, glib 2.90.2, mesa-denial
27.0.0-devel), kernel 7.3.7+ on boot_a. Reference: Fedora 45 on a Ryzen 5
3600 (same GTK 4.24.2). Launch time is measured from exec to the first
`wl_callback.done` after the first buffer attach (`WAYLAND_DEBUG=client`
timestamps). Each number is a mean of 5 launches.

## Summary

- GTK isn't doing anything pathological. A calculator launch takes 2-2.7x
  longer than on the Ryzen, which is less than the ~3x single-core gap
  between a Cortex-A73 at 2.4 GHz and Zen 2.
- **One real bug:** Nautilus waited ~7 s on its first launch after boot for
  udisks2, which starts on demand and takes 6.5 s of CPU to enumerate ~350
  block devices.
- The rest is fixable overhead around GTK: CPU clocks that start low and are
  never boosted for a launch (stock Android does both), and a Vulkan driver
  plus a layer the phone does not need.

| App (first frame, ms) | Before | After | Change |
|---|---|---|---|
| gnome-calculator | 1440 | 1218 | -15 % |
| gnome-text-editor | 1504 | 1205 | -20 % |
| pavucontrol | 1083 | 890 | -18 % |
| zenity --info | 1186 | 923 | -22 % |
| nautilus, first launch after boot | 8600 | 1960 | -77 % |
| x86 reference: gnome-calculator | 500-680 | | |
| x86 reference: gnome-text-editor | 830 | | |

## Where a launch goes (gnome-calculator, before the fixes)

From a scheduler trace (`sched_switch`/`sched_wakeup`) and a DWARF call-graph
profile (`perf record --call-graph dwarf -e cycles:u`; Arch Linux ARM builds
without frame pointers, and kernel samples skid to the instruction after
`svc`, so user-only sampling is the reliable view):

- Main thread on the CPU for ~870 ms, off it for ~385 ms (123 waits, most of
  them on its own gdbus thread: D-Bus round trips).
- The first ~190 ms is the dynamic linker: 128 libraries, 40,950 symbol
  relocations at `BIND_NOW` (Arch links with `-z now`), all in glibc's
  `do_lookup_x` walking the global scope (bloom filter checks, cache misses on
  `link_map`). `gnome-calculator --version` (link and exit) takes 177 ms
  here and 31 ms on the Ryzen. That's a memory-latency ratio, not a bug.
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
(function_graph of syscalls), `opentrace.sh` (what udisksd opens at start).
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
