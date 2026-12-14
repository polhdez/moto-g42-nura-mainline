# Stock performance tuning (Moto G42, khaje)

What stock Android does for CPU, GPU and DDR clocks, read on 2026-11-30 to be
reimplemented on linux-perpetua (kernel) and in userspace (pmOS
device-motorola-hawao, Denial phonewave tail). Nothing here is applied yet.

Source: the phone's own stock partitions, slot `_b` (`vendor_b`, `system_b`
inside `super`; pmOS boots `_a`, whose vendor has no filesystem), mapped and
mounted read-only, copied to `.cache/stock-perf/{vendor,system}/`. Scripts:
`.cache/stock-perf/read-vendor-perf-all.py`, `read-task-profiles.py` (they reuse
phonewave's `stock-sensors` super parser). khaje is soc_id 518.

The installed build is LineageOS, not Motorola's: Android 16, build id
`BP4A.251205.006`, built 2026-08-04, userdebug, `ro.lineage.device=hawao`
(vendor and system `build.prop`). Its fingerprint is Motorola's last stock
release, `motorola/hawao_g/hawao:13/T2SES33.73-23-2-15`, whose vendor blobs it
carries. The tuning scripts and XML come from LineageOS's device tree, which
takes them from stock; the kernel source read alongside is LineageOS's
`android_kernel_motorola_sm6225`, branch `lineage-23.2`, Linux 4.19.325
(`los-kernel/`, commit c65462bf08da).

## Where each setting comes from

| File | Role |
|---|---|
| `vendor/etc/init/hw/init.qcom.rc` | no tuning; starts `qcom-post-boot` on `sys.boot_completed=1` |
| `vendor/bin/init.qcom.post_boot.sh` | all boot-time floors and governor settings (khaje section, "power/perf tunings for khaje") |
| `vendor/bin/init.qti.dcvs.sh` | memlat (started by post_boot via `vendor.dcvs.prop=1`) |
| `vendor/etc/init/hw/init.target.rc` | WALT sched_boost during boot, SchedTune groups |
| `vendor/etc/init/hw/init.mmi.rc` | Motorola: zram/swap only |
| `vendor/etc/perf/perfboostsconfig.xml` | PowerHAL boosts: scroll, launch, animation |
| `vendor/etc/perf/commonresourceconfigs.xml` | PowerHAL opcode → sysfs file map |
| `vendor/etc/powerhint.xml` | PowerHAL hints for camera and video only (not UI) |
| `system/etc/init/hw/init.rc`, `system/etc/task_profiles.json` | Android's generic cgroups; top-app joins `cpuctl/top-app` |

## 1. Always on (post_boot, khaje section)

CPU, schedutil:

| Setting | Little (cpu0-3) | Big (cpu4-7) |
|---|---|---|
| `scaling_min_freq` | **691200** | **1056000** |
| `schedutil/up_rate_limit_us`, `down_rate_limit_us` | 0, 0 | 0, 0 |
| `schedutil/hispeed_freq` (WALT) | 1516800 | 1344000 |
| `schedutil/hispeed_load` (WALT) | 85 | 85 |
| `sched_load_boost` (WALT, per CPU) | -6 (= target load 85%) | -6 |

Input boost (stock kernel `drivers/cpufreq/cpu-boost.c`, values from post_boot):

| Setting | Value |
|---|---|
| `cpu_boost/input_boost_freq` | `0:1190000` (cpu0's policy = little cluster, 1190.4 MHz) |
| `cpu_boost/input_boost_ms` | **80** |

Scheduler (WALT): `sched_upmigrate` 71, `sched_downmigrate` 65,
`sched_group_upmigrate` 100, `sched_group_downmigrate` 85,
`sched_walt_rotate_big_tasks` 1, `sched_min_task_util_for_boost` 0,
`sched_min_task_util_for_colocation` 0, `sched_boost` 0 after boot (1 during
boot, from init.target.rc early-init).

core_ctl: little off; big `min_cpus` 2, `busy_up_thres` 60, `busy_down_thres`
40, `offline_delay_ms` 100, `task_thres` 4.

cpusets: `background` and `system-background` = 0-3; `audio-app` = 1-2.

CPU → DDR (bwmon, `*cpu-cpu-ddr-bw`, governor `bw_hwmon`):

| Setting | Value |
|---|---|
| `min_freq` | **762** (MB/s) |
| `polling_interval` | 50 |
| `bw_hwmon/sample_ms` | 4 |
| `bw_hwmon/mbps_zones` | 2288 3440 4173 5195 5859 7759 10322 11863 13763 15960 |
| `io_percent` 85, `decay_rate` 90, `bw_step` 190, `hist_memory` 20, `hyst_length` 0, `down_thres` 80, `guard_band_mbps` 0, `up_scale` 250, `idle_mbps` 1600 | |

memlat (`init.qti.dcvs.sh`): every `*cpu*-lat` devfreq gets governor
`mem_latency`, `polling_interval` 10, `ratio_ceil` 400; every
`*cpu-ddr-latfloor*` gets governor `compute`, `polling_interval` 10.

Low-power modes: `pwr-l2-gdhs` and `perf-l2-gdhs` idle and suspend disabled;
`lpm_levels/parameters/sleep_disabled` 0.

Memory: swappiness 100 (also init.mmi.rc), `watermark_scale_factor` 1,
`vmpressure allocstall_threshold` 0, process_reclaim on (pressure 50-70,
`swap_opt_eff` 30, `tsk_nomap_swap_sz` 7680), zram lz4, `page-cluster` 0,
read-ahead 512 KB (>3 GB RAM) on mmc and dm devices.

GPU (KGSL, `khaje.dtsi`): no floor above the lowest level. Starts at
`qcom,initial-pwrlevel` 6 = 320 MHz; `qcom,ca-target-pwrlevel` 5 = 465 MHz.
Levels: 0 1260, 1 1114.8, 2 1025, 3 785, 4 600, 5 465, 6 320 MHz (perpetua's
OPP table stops at 1114.8 for this speed bin).

## 2. PowerHAL boosts (perfboostsconfig.xml, khaje entries)

Opcode decoding (commonresourceconfigs.xml): bits 22-27 = Major (group),
bits 14-21 = Minor (setting), low bits = cluster/CPU. CPU freq values are MHz;
cluster suffix `0x000` = big, `0x100` = little (checked against the clusters'
frequency tables: 1766 exists only on big, 1516 only on little). `0xFFF` =
the cluster's maximum.

| Opcode | File |
|---|---|
| `0x40800000` / `0x40800100` | big / little `msm_performance cpu_min_freq` |
| `0x40804000` / `0x40804100` | big / little `cpu_max_freq` |
| `0x40C00000` | `/proc/sys/kernel/sched_boost` |
| `0x4280C000` | `kgsl-3d0/devfreq/min_freq` (MHz) |
| `0x42804000` | `kgsl-3d0/min_pwrlevel` |
| `0x41800000` | `devfreq/cpubw/min_freq` (unit of `0x26`/`59` unclear) |
| `0x43010000` | `cpu-llcc-ddr-bw/min_freq` |
| `0x41000000` | lock_min_cores |
| `0x40400000` | `/dev/cpu_dma_latency` |
| `0x40C54000` / `0x40C58000` | `sched_group_upmigrate` / `sched_group_downmigrate` |
| `0x40C74000` | `sched_busy_hysteresis_enable_cpus` |
| `0x40408000` | `lpm_levels bias_hyst` |

UI boosts at 60 fps (the G42 panel):

| Boost (Id, Type) | Duration | Big min | Little min | GPU min | Other |
|---|---|---|---|---|---|
| Vertical scroll (0x1080, 1) | while scrolling | **1766** | **1516** | **1025** | sched_boost 2, cpubw min 0x26 |
| Horizontal scroll (0x1080, 2) | while scrolling | 1766 | 1516 | 1025 | same |
| Pre-fling (0x1080, 4) | **80 ms** | 1766 | 1516 | 1025 | same |
| Animation (0x1083) | **400 ms** | max | max | 1025 | max freqs unlocked |
| App launch (0x1081, 1) | **2000 ms** | 1766 | 1516 | 1025 | sched_boost 1, max freqs unlocked |
| Launch (0x1081, 2) | 1500 ms | | | | cpu_dma_latency 1 (no deep idle), cpubw min 59 |
| Launch v3 (0x1081, 3 and 4) | 15000 ms | | | | sched_boost 3, group up/down 71/65, bias_hyst 5, busy hysteresis cpus 4-7 |

(The 90/120 fps variants exist but the G42 runs at 60 Hz.)

## 3. Foreground app (Android cgroups)

The app on screen is in `cpuctl/top-app` (task_profiles `MaxPerformance`) and
`stune/top-app`. init.target.rc: `schedtune.colocate` 1 for top-app only (WALT
related-thread group), `sched_boost_no_override` 1 for top-app and foreground.
No static `schedtune.boost` or `uclamp.min` for top-app; the PowerHAL only
writes `cpu.uclamp.min` / `schedtune.boost` dynamically (opcodes 0x2B, 0x1C),
and none of the khaje UI boosts above use them.


## Measurements on the phone (2026-11-30)

pmOS edge, systemd branch, Phosh 0.59 (phoc, GTK 3 shell and keyboard drawn
on the CPU with cairo), GTK 4.24, Mesa 26.3.1, linux-motorola-hawao 7.3.0
(perpetua hawao/v7.3-r2: GPU devfreq sampling 10 ms), udev GPU floor 600 MHz.

Memory bandwidth votes (debugfs `interconnect/interconnect_summary`): correct.
A "0 bandwidth" claim from another tool was a snapshot with the screen off
and the GPU suspended.

| Path | Screen off | Screen on, idle | Scrolling |
|---|---|---|---|
| display (`qxm_mdp0`) | 0 | 756 MB/s avg, 1600 MB/s peak (DPU floor) + 400 MB/s (MDSS) | same |
| GPU (`qnm_gpu`) | 0 (suspended) | 0 (suspended) | 16.3 GB/s peak at 1114.8 MHz (its OPP) |
| DDR (`ebi`, total) | 240/800 | 996/1600 | 996/16343 |
| CPU bwmon (`1b8e300.pmu`) | 800 MB/s peak (lowest step) | same | follows CPU traffic in 4 ms windows |

GPU while scrolling GNOME Settings (ftrace `msm_gpu_submit_retired`, 15 s):

| Renderer | Settings ms/frame | phoc ms/frame | fps | GPU busy |
|---|---|---|---|---|
| `GSK_RENDERER=vulkan` (GTK default, Turnip) | 3.53 | 4.27 | 57.7 | 45.0% |
| `GSK_RENDERER=gl` (freedreno) | 3.51 | 4.02 | 58.7 | 44.2% |

The renderer makes no difference, and Settings scrolling is not GPU-bound
(7.5 ms of a 16.7 ms frame). On GTK 4.24, `gl` and `ngl` are the same
renderer (the old GL one went in 4.18).

CPU: perpetua defaults were schedutil `rate_limit_us` 1000 and minimums
300/300 MHz. Capacities: little 507, big 1024. uclamp: `UCLAMP_TASK_GROUP=y`,
`cpu` controller delegated to the user session, `sched_util_clamp_min` 1024
(no system cap).

Tried live, by feel:
1. CPU floors 691/1056 MHz + `rate_limit_us` 0 (stock's post_boot): smoother.
2. Plus a userspace touch boost (`.cache/stock-perf/touch-boost.py`: CPU
   minimums 1516/1766 MHz, GPU 1025 MHz, touch + 400 ms): smoother still. It
   switched as intended: 64% of 200 samples boosted while used, clocks
   averaging 1555/1860/1074 MHz while boosted.

## Policy in userspace (2026-11-30)

Mainline's rule: the kernel provides mechanisms, userspace sets policy.
Upstream never took an input boost into the kernel (stock's `cpu-boost.c`
stayed Android-only), and every knob stock turns already has a mainline
interface:

| Knob | Mainline interface (userspace) |
|---|---|
| CPU floors | cpufreq `scaling_min_freq` (a `freq_qos` request from sysfs) |
| schedutil rate limit | cpufreq `schedutil/rate_limit_us` |
| CPU boost for chosen tasks | uclamp: cgroup v2 `cpu.uclamp.min`, or `sched_setattr(2)` per task |
| GPU floor or boost | devfreq `min_freq` (a PM QoS request from sysfs) |
| Touch events | evdev (`/dev/input/event*`) |

So no new kernel code. The kernel commits already made stay: they describe
the hardware or fix drivers (the zonda PLL, the A610's CPU-latency vote, MX
at SVS, the A610's 10 ms devfreq sampling), not policy.

Found on the phone (2026-11-30), shaping the design:
- pmOS runs tuned 2.28 with `tuned-ppd` (the power-profiles-daemon API).
  Its modes map to tuned profiles: power-saver `powersave`, balanced
  `balanced` (on battery `balanced-battery`, which includes `balanced`),
  performance `throughput-performance`. tuned finds profiles in
  `/etc/tuned/profiles` before `/usr/lib/tuned/profiles`, and a profile may
  include the one of its own name below it: the loader skips the file it is
  reading. tuned owns `/etc/tuned/post_loaded_profile` and tuned-ppd owns
  `/etc/tuned/ppd.conf`, so a device package can use neither. tuned's
  `service` plugin starts and stops services (systemd and OpenRC) and puts
  their state back when it leaves a profile.
- cpufreq policies are not devices: udev gets no usable event for them
  (`dev_uevent_filter`). Rules on the `cpu` devices work on hawao only
  because qcom-cpufreq-hw is built in; with a modular driver they race. So
  the static CPU settings go to tuned, not udev.
- In the user session the `cpu` controller stops at `app.slice`,
  `session.slice`, `background.slice` and the login scopes: 9 cgroups have
  `cpu.uclamp.min` (`user.slice` down to those). Apps below them have no
  `cpu` controller of their own and use the nearest ancestor's. A uclamp
  boost of the whole session is 9 writes; phoc is in the login scope
  (`session-c2.scope`), phosh in `session.slice`, apps in `app.slice`.
  `background.slice` is empty. The cgroups below `user@10000.service` belong
  to the user, so a root writer needs `CAP_DAC_OVERRIDE`.
- A cgroup's effective uclamp.min is capped by its parent's, so every level
  from `user.slice` down gets the value, not only the leaves.
- schedutil (7.3) adds its 1.25 headroom to measured utilization only, not
  to uclamp.min (`sugov_effective_cpu_perf()`): a runnable task with
  uclamp.min U asks for fmax x U / capacity, rounded up to an operating
  point.

### P1. Static settings: tuned profiles (pmOS)

device-motorola-hawao r25 puts two profiles under tuned's own names in
`/etc/tuned/profiles`, so tuned-ppd's modes pick them:
- `balanced`: `include=balanced` (tuned's) plus stock's always-on CPU
  settings:

      [sysfs]
      /sys/devices/system/cpu/cpufreq/policy0/scaling_min_freq=691200
      /sys/devices/system/cpu/cpufreq/policy4/scaling_min_freq=1056000
      /sys/devices/system/cpu/cpufreq/policy*/schedutil/rate_limit_us=0

  The balanced mode uses it on mains, and on battery through
  `balanced-battery`'s include.
- `powersave`: `include=powersave` plus `[service] service.input-boost=stop`.
  Leaving `balanced` puts back the kernel's 300 MHz minimums and 1000 us rate
  limit (tuned's rollback); leaving `powersave` starts input-boost again.
- performance (`throughput-performance`) sets the `performance` governor:
  nothing to add.

Tested with the two files copied by hand before the package (2026-11-30):
tuned restart 691200/1056000 and rate 0; power-saver 300000/300000 and
1000; balanced again 691200/1056000 and 0. The `service` line logs an error
while input-boost isn't installed and does no harm.

Not done: stock's memory settings (`[sysctl]` swappiness 100,
`vm.page-cluster` 0; lz4 zram and read-ahead 512 KB): compare with pmOS's
own zram setup first.

### P2. Touch boost: input-boost (pmOS)

No existing daemon fits. The one found, xiaomi-marble's touchboost
(github.com/iLtanaka/marble-device-support), hard-codes its phone's input
node and cluster frequencies, raises `scaling_min_freq` for 1 s, and clamps
the compositors' tasks with `uclampset` every 5 s; uperf-linux is a gaming
scheduler. So `pmaports/input-boost`: one C file without dependencies (MIT,
about 520 lines with comments), an OpenRC script and a systemd unit. Everything
device-specific is in its config, `/etc/input-boost.conf`, which
device-motorola-hawao ships.

- Inputs: every evdev device with keys, buttons or multitouch positions
  (stock's `cpu-boost.c` takes touchscreens, touchpads and any key device);
  later ones through inotify on `/dev/input`. Touches count only while a DRM
  connector's `dpms` reads On, so a pocket doesn't boost; keys always do
  (the power key that wakes the phone).
- Boost: `cpu.uclamp.min` = U in the configured cgroup, its ancestors and
  its descendants that have the cpu controller (top-down, rewritten once per
  hold so new cgroups join), and each `write` file to its boost value.
  After the hold: U = 0 and each file's idle value. Idle values are set
  explicitly, never read back: devfreq's `min_freq` reads the effective
  minimum, msm's own boost included. Start and exit write the idle values,
  so a killed instance's boost ends at the next start.
- Launches: systemd starts each app in a cgroup of its own (a scope from
  the shell or gnome-session, `app-gnome-*-PID.scope`; a service for D-Bus
  activation, `dbus-:1.3-org.gnome.Settings@0.service` in an
  `app-dbus-*.slice`). input-boost watches the `cgroup` tree with inotify,
  every level (about 40 directories on the phone), and a new cgroup while a
  display is lit boosts for `launch` ms with the same values. Stock's launch
  boost (0x1081 type 1, 2 s) is the scroll boost's clocks with sched_boost 1;
  its type 2 (1.5 s without deep CPU idle, cpubw floor) isn't copied: the
  boost would need `/dev/cpu_dma_latency` and the gain is unmeasured
  (cpu-sleep exit latency on the phone: 621-666 us).
- While boosted the inputs aren't polled: their queued events are read once
  per hold time (about 2.5 wakeups/s while scrolling instead of the touch
  rate). Touches on a dark screen are read the same way.
- hawao's config: hold 400 ms (stock's animation boost), launch 2000 ms
  (stock's launch boost), U 58.59 %,
  `cgroup /sys/fs/cgroup/user.slice`, GPU `min_freq` 1025 MHz while boosted
  and 0 after (stock: KGSL starts at 320 MHz).

U against the clocks (little: fmax 1900.8 MHz, capacity 507; big: 2400 MHz,
1024):

| U (%) | U | Little | Big | Placement |
|---|---|---|---|---|
| 31.74 | 325 | 1516.8 MHz (stock's scroll minimum) | 806.4 MHz: tuned's 1056 MHz minimum wins | stays |
| 43.95 | 450 | 1804.8 MHz | 1056 MHz (the minimum) | fits a little core |
| 58.59 | 600 | over a little core's capacity: its maximum while there | 1766.4 MHz (stock's scroll minimum) | moves to the big cores, as stock's `sched_boost` 2 does with the app in front |

The default, 58.59, is closest to stock's scroll boost; 31.74 is the
little-first one to compare by feel.

### P3. Clean-ups on the phone

- Move `/etc/udev/rules.d/99-adreno-min-freq.rules` (600 MHz GPU floor,
  hand-made, in no package) aside when input-boost is installed: it owns the
  GPU minimum now. Keep a floor only if the GPU lags when an animation starts
  without a touch.
- The Python helpers (`touch-boost.py`, `touch-boost-uclamp.py`) and the live
  sysfs writes go away at reboot.

### Denial: the compositor does it

Denial's compositor already boosts on input
(`compositor/platform/src/cpu_scheduling/hints.rs`): while input arrives and
for 1.5 s after, the frame threads of the compositor and of the focused app
get a utilization floor just above a little core's capacity (so EAS puts
them on the big cores), unfocused apps are capped to the little tier, and
the GPU's `min_freq` goes to its top operating point (phonewave's
`70-phone-session.rules` lets the session write it); shell animations raise
the GPU alone. A second booster would fight it over `min_freq`, since both
put values back, so input-boost is pmOS-only (user, 2026-11-30). P1's static
minimums and rate limit aren't on Denial (open).

### Not done (no mainline mechanism, or not worth it)

WALT tunables (`sched_load_boost`, hispeed, up/downmigrate), core_ctl and
SchedTune colocate (mainline has EAS/schedutil); memlat (no mainline driver
for sm6225; only if a measurement shows DDR latency limits the UI); the
CPU→DDR floor 762 MB/s (mainline icc-bwmon's lowest step is already
800 MB/s); an in-kernel input boost.

### What is generic and what is hawao's

| Piece | Generic | hawao |
|---|---|---|
| input-boost (P2) | yes: every value comes from its config | |
| Its config: U, GPU path and frequencies, hold, cgroup | | yes |
| Profiles under tuned's names, picked by tuned-ppd (P1) | yes (the mechanism) | |
| Profile values: floors, rate limit 0 (P1) | | yes (per SoC) |
| GPU floor rule removal (P3) | | yes |

### Where each piece is (pmOS)

| Piece | Where |
|---|---|
| input-boost: daemon, OpenRC script, systemd unit | `pmaports/input-boost` (`tools/setup-pmaports.sh` copies it with the others) |
| `/etc/input-boost.conf` | device-motorola-hawao |
| tuned profiles | device-motorola-hawao: `/etc/tuned/profiles/{balanced,powersave}/tuned.conf` |
| Enabling input-boost | device-motorola-hawao: systemd preset, OpenRC post-install |
| GPU floor rule (P3) | by hand on the phone |

### Order and gates (no kernel flash needed)

1. Done: tuned profiles tried by hand (above).
2. Build input-boost and device-motorola-hawao r25 (pmbootstrap, which needs
   the host's sudo), install them, move the GPU floor rule aside, then
   check: tuned's minimums, input-boost's list of inputs, a synthetic key
   press through uinput, scrolling with CPU and GPU clocks sampled, no boost
   with the screen off, power-saver stopping it and balanced starting it.
3. Compare U 58.59 and 31.74 by feel.
4. Battery: idle drain with the screen off and on, before and after.
