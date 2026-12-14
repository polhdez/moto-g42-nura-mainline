# Motorola Moto G42 (hawao) in linux-perpetua

Record of the add-device procedure (linux-perpetua
`.claude/skills/add-device/SKILL.md`). Kept here, not in the kernel tree.
Serial numbers, MAC addresses and the stock tree itself are not copied into
this file; they stay in `../../../backup/` on the host.

## Device

- Codename: hawao (`devices/hawao`)
- Product: Motorola Moto G42, XT2233-2
- SoC, and its upstream dtsi: Qualcomm SM6225 (Snapdragon 680, "khaje").
  No upstream dtsi: `sm6225.dtsi` is imported from the sm6225-mainline fork.
- SoC vendor: Qualcomm (`qcom.config`)

## Recovery

- How to reach the bootloader: Vol-Down + Power → fastboot. Repeated slot-A
  crashes end in EDL (9008); Vol-Down + Power gets back to fastboot.
- Slot that stays stock: B (LineageOS, also its recovery / fastbootd). Never
  boot Lineage normally: it would format the pmOS userdata.
- Partitions of the boot chain, with backup path, size and SHA-256. Backups
  from 2026-11-21, before pmOS was installed (Lineage images on both slots):

| Partition | Size | SHA-256 | Backup |
| --- | --- | --- | --- |
| boot_a | 100663296 | ed0975e2af47910442357a30453c5cf8e33246ad72d6d1358657764a0ab38cfb | backup/parts/boot_a.img |
| boot_b | 100663296 | ed0975e2af47910442357a30453c5cf8e33246ad72d6d1358657764a0ab38cfb | backup/parts/boot_b.img |
| vendor_boot_a | 100663296 | 28225ac8432f215dc31b433e150586e075c348b4aa02987e3d4ba326fc58e8ad | backup/parts/vendor_boot_a.img |
| vendor_boot_b | 100663296 | 28225ac8432f215dc31b433e150586e075c348b4aa02987e3d4ba326fc58e8ad | backup/parts/vendor_boot_b.img |
| dtbo_a | 25165824 | b5ad83dada531a15fb7f457e0e16960312137344ea0bc396649c7f2fc390002b | backup/parts/dtbo_a.img |
| dtbo_b | 25165824 | b5ad83dada531a15fb7f457e0e16960312137344ea0bc396649c7f2fc390002b | backup/parts/dtbo_b.img |
| vbmeta_a | 65536 | b433e7ed3d4b8035ab71f33b6297fb65087256c8c6c6fca1fc719a24a138482f | backup/parts/vbmeta_a.img |
| vbmeta_b | 65536 | b433e7ed3d4b8035ab71f33b6297fb65087256c8c6c6fca1fc719a24a138482f | backup/parts/vbmeta_b.img |
| vbmeta_system_a | 65536 | ac8bdd29ba1688e226d432548e187370f3f6d3fd878b146bc8e189a33c73b278 | backup/parts/vbmeta_system_a.img |
| vbmeta_system_b | 65536 | 0414c41b0730a3c337954b89214db62fc549bc4ea508f7186e81d707f67d8671 | backup/parts/vbmeta_system_b.img |

- Slot A (pmOS, reference kernel 7.2.1-sm6225-upstream), read back on
  2026-11-28 with `ref-delta/phone/read.sh` (read-only `dd` over SSH):

| Partition | Size | SHA-256 | Backup |
| --- | --- | --- | --- |
| boot_a (pmOS) | 100663296 | 24c79f8362161536830a3c8a5326eacc942adaa8815d9db5a7c9568e66ec4408 | ref-delta/phone/boot_a.img |
| vendor_boot_a (pmOS) | 100663296 | 419d22f6c297fe22799bd7d34a8b4c35ed2f91211f4faac1e9711c3de4d4ed25 | ref-delta/phone/vendor_boot_a.img |
| dtbo_a (pmOS) | 25165824 | 14d688a1e8d1eeebd7da1c6e8add10f13a7f8e12e3e0451c4bedd2d78812a48d | ref-delta/phone/dtbo_a.img |

- Restoring slot A after a failed step-2 boot: `fastboot flash boot_a
  ref-delta/phone/boot_a.img` (only boot_a changes in step 2).
- fastboot on 2026-11-28: current-slot a, slot-successful:a yes,
  slot-successful:b no.

## Boot chain

- Stock images examined: the Lineage boot_a/vendor_boot_a above.
- Header version 3. boot carries the kernel (flat Image: ABL resets on gzip);
  vendor_boot carries the device tree, the vendor ramdisk and the vendor
  command line. On pmOS, boot.img has only the kernel and the initramfs is
  the vendor ramdisk.
- Where the bootloader takes the device tree from: vendor_boot (its "Best Soc
  Dtb" matcher wants root "qcom,khaje", msm-id <0x206 0x10000> and a
  board-id), plus an overlay from dtbo that must apply.
- The vendor command line must hold the stock Motorola arguments, or ABL
  hangs after ExitBootServices.
- AVB: vbmeta flags 2. The Lineage images and `tools/flash-slot-a.sh` use
  unsigned (algorithm NONE) hash footers; the pmOS boot_a read back on
  2026-11-28 has none and boots, so ABL does not require it.
- devices/boot adapter: android-gki, extended to take version 3 templates
  (kernel only). vendor_boot and dtbo stay as pmOS installed them; with the
  handoff their tree is only what ABL matches and fixes up.

## Bootloader tree

- Reconstructed (the phone runs pmOS; stock Android must not be booted).
  The tree ABL passes on the pmOS boot is the reference r37 DTB with the
  pmOS dtbo overlay applied, plus ABL's /memory and /chosen. Fixture built
  in `ref-delta/handoff/pmos-abl-reconstructed.dtb` (SHA-256
  443ae3dc2d0c14a43e67055b0813a51f3148ca37fd0862794fa2628f63d703cc):
  /memory reg and the initrd range from the 2026-11-21 stock capture
  (backup/live.dtb), bootargs from a pmOS boot log, with serialno, cid,
  ssm_data, the root/boot UUIDs and the MAC addresses replaced by dummies.
- A stock capture exists: backup/live.dtb (Lineage boot, 2026-11-21, SHA-256
  ba649ad0fa2c51d4a50fe714d8ef743a894cb6fe9293664663ada49a4614c561). It
  holds serial numbers; it was not copied.
- Root compatible: stock "qcom,khaje-hawao", "qcom,khaje-moto", "qcom,khaje";
  pmOS "qcom,khaje". Both carry "qcom,khaje" → `stock-compatible`.
- Model: stock "hawao", pmOS "Qualcomm Technologies, Inc. Khaje SoC". Not
  used.
- Boot argument words that name the device: ABL writes
  `androidboot.device=hawao` on every boot → `stock-bootargs`. It also
  passes `androidboot.btmacaddr=` and `wifimacaddr=` (two addresses,
  comma separated; the handoff takes the first).
- Kernel physical range (/proc/iomem, reference kernel): code
  0x40080000-0x41a6ffff, data 0x41bb0000-0x41f5ffff, so
  0x40080000-0x41f60000. The perpetua Image has image_size 0x2ac0000:
  0x40080000-0x42b40000, below the first reservation (0x45700000).
- pmOS boot, live /chosen: initrd 0x44cba000-0x456feb4d (the fixture now
  uses it, SHA-256
  50d655348340a978027864d61d03f6a9773f7323dd99aabd6817c9621034d7a9);
  /memory reg is the same as in the stock capture.

## Reference kernel

- Tree and exact base: sm6225-mainline `linux-v.7.2.1` at
  f5a976a8334c7563137352eaafe8d49a2a3b8c6a (one squashed commit, Makefile
  7.2.1), plus the 50 patches of linux-motorola-hawao r37
  (hawao-mainline bb237a7). Base for the delta: v7.2 (8d3ae59288f1) +
  patch-7.2.1 from kernel.org.
- Delta patches (`ref-delta/`):
  - full-delta.patch (v7.2.1 → r37), 166 files,
    4803ec3b9bf8f628feef9856596d5c3be3c0959b2ef60d9a1abd36867c1b1688
  - fork-delta.patch (v7.2.1 → fork), 111 files,
    b253d8806d4bea9f1985e5b96e168acb3caec50b3df2b04cbd8c0a86a312c205
  - hawao-delta.patch (fork → r37), 74 files,
    9815fdb4abee347d25de3b782feb5a802496230d41afb274e236762054bbc194
- .config: `ref-delta/reference.config` (config-motorola-hawao.aarch64 r37),
  45753e27a62884fc472dc2e015a7fce45d4a0694f96dd54c0bf3856165c3b6ed.
  Loaded modules (`ref-delta/phone/lsmod.txt`, 2026-11-28): nft_ct
  nf_conntrack nf_defrag_ipv6/ipv4 nf_tables overlay fuse s5kjn1 at24
  v4l2_cci hci_uart gpio_vibra btbcm ff_memless qcom_camss wl2864c_regulator
  v4l2 stack qcom_q6v5_pas mc ipa i2c_qcom_cci qcom_pon qcom_spmi_temp_alarm
  rtc_pm8xxx qcom_spmi_adc5 qcom_vadc_common smp2p_sleepstate rpmsg_ctrl
  rpmsg_char leds_ocp81373 socinfo. All built in this kernel except the
  camera ones (s5kjn1, at24, CCI, CAMSS) and smp2p_sleepstate (step 3).

### Classification

| File | Class | Action |
| --- | --- | --- |
| sm6225.dtsi (fork) | device (SoC) | imported; downstream imem children without bindings left out; dispcc header → qcom,sm6375-dispcc.h; UFS PHY gets the sm8150 fallback; MDSS clock-names added |
| sm6225-motorola-hawao.dts (r37) | device | imported, see the nodes left out below |
| gcc-sm6225.c + header (fork) | device (SoC) | imported |
| gpucc-sm6225.c + header (fork) | device (SoC) | imported |
| pinctrl-sm6225.c (fork) | device (SoC) | imported |
| dispcc-sm6375.c SM6225 part (fork) | device (SoC) | rewritten as match data (no `#if CONFIG_*`) |
| dpu_6_10_sm6225.h + catalog/kms/mdss entries (fork) | device (SoC) | imported |
| arm-smmu-qcom, ubwc_config, qcom_pd_mapper, cpufreq-dt-platdev, a6xx speed bins (fork) | device (SoC) | the SM6225 table entries imported |
| phy-qcom-qmp-ufs sm6225 entry (fork) | device (SoC) | not needed: DT fallback to qcom,sm8150-qmp-ufs-phy |
| dispcc-sm6225.c, interconnect sm6225.c (fork) | unused | not imported: not built (dispcc) or not used by the dtsi (icc: the dtsi uses the SM6115 NoC) |
| sm6225-xiaomi-spesn.dts, spesn_defconfig, panel s6e3fc, ft3418_i2c, aw87xxx (fork) | other device / vendor | not imported |
| Debug prints and TEMP tests in qcom_scm, dsi, dpu_kms, ath10k, remoteproc, mdt_loader, soundwire, edt-ft5x06, bq25890, dwc3, q6asm, q6asm-dai, wcd937x, lpass macros, Makefile.package (fork) | shared | not imported |
| clk-alpha-pll Zonda (fork, 0012), dsi_phy_7nm, dsi_phy runtime PM, dpu_core_perf OPP rounding, ufs-qcom 50/200 MHz, va-macro version 1/2, q6afe island mode, soundwire resume init (fork) | shared | step-3 hints |
| sm5602_fg.c (0005) | device | imported |
| panel-visionox-vtdr6110.c (0007) | device | imported |
| leds-ocp81373.c (0021 + 0054) | device | imported |
| wl2864c-regulator.c + binding (0046) | present (family) | added as a variant of this tree's wl2866d driver |
| 0001 CMDLINE_EXTEND, 0003 "qcom,khaje" matches | glue | replaced by the handoff (built-in /chosen bootargs, root "motorola,hawao", "qcom,sm6225") |
| 0004, 0018 rpmsg glink; 0006 bq256xx SGM41542 + Motorola policy; 0008 dispcc sleep/XO; 0009 edt-ft5x06 FTS frames; 0010 q6afe HW vote; 0011, 0042 sm8250 machine; 0012 alpha PLL; 0014 tusb320 power supply; 0019, 0043, 0044 wcd937x; 0020 hci_qca no-host-sleep; 0022, 0035, 0037 dwc3-qcom-legacy; 0023, 0038 geni serial; 0024 smp2p; 0026 macros runtime PM; 0034 fastrpc; 0039 q6voice mute; 0040 pd-mapper tms; 0041 tx-macro wake-up; 0045 aw88261; 0047 CCI; 0048, 0049 s5kjn1; 0050 gcc CSI timer parent; 0051 camss SM6225 | shared | step-3 hints |
| 0025 smp2p sleepstate, 0028 mmi unit info, 0029 q6voice, 0036 watchdog_v2 | new drivers that fix a feature | step 3 (suspend, modem, calls, watchdog) |
| 0027 MPM / RPM master stats / sleepstate, 0052 CAMSS/CCI (dtsi) | SoC dtsi additions | step 3, SoC topic |
| config-motorola-hawao.aarch64 | glue | replaced by devices/hawao/kernel.config |

## Device tree nodes left out in step 1

| Node | Needs |
| --- | --- |
| / qcom,msm-id, qcom,board-id, model/compatible "qcom,khaje" | nothing: only ABL's matcher reads them, in the vendor_boot tree |
| /mmi-unit-info | 0028 Motorola unit info driver (modem) |
| /sound ("motorola,hawao-sndcard"), voice DAI | 0011/0042 machine driver, 0029 q6voice |
| q6voice header and services | 0029 |
| &camss, &cci, &cci_i2c0/1, camera, EEPROM, cci0/cam pin states | 0047, 0051, 0052 |
| watchdog override "qcom,msm-watchdog" | 0036 (the dtsi's qcom,kpss-wdt stays) |
| bluetooth qcom,no-host-sleep | 0020 |
| txmacro qcom,swr-wakeup-tcsr | 0041 |
| &usb extcon = <&charger> | 0006 (bq256xx is no extcon provider here; it would defer USB) |
| charger "sgmicro,sgm41542" and mmi,* properties, power-supplies = <&typec> | 0006, 0014 (described as its "ti,bq25601" core) |
| dtsi: MPM, RPM master stats, SMP2P sleepstate | 0025, 0027 |
| dtsi: imem mem_dump/restart_reason/dload/boot_stats/kaslr/diag children | downstream, no binding |

## Gates

- Gate 1, 2026-11-28, branch `hawao` of linux-perpetua (32 commits on
  e46c00047247):
  - `devices/config hawao ../build-hawao`, then
    `make ARCH=arm64 LLVM=1 O=../build-hawao Image modules dtbs`: no
    warnings or errors. W=1 on every new or changed object and on the DTB:
    clean (an unused GCC parent map and the IPA unit address fixed).
  - `devices/check hawao ../build-hawao e46c00047247`: all ok; identity
    against oriole, p3mini and tb373fu skipped (their DTBs are not in
    this object tree).
  - `devices/handoff/test` against `pmos-abl-reconstructed.dtb`, range
    0xa0000000-0xa3000000 (provisional; rerun with the real range below): ready,
    model "Motorola Moto G42", 11 memory ranges, 18 reservations, initrd
    0x44478000-0x456fe332, both addresses taken. The bare r37 tree (no
    androidboot.device) and every other device's DTB against this tree:
    refused (rc 2).
  - checkpatch on each commit: no errors other than the missing
    Signed-off-by (left to the author). Kept: long lines in the pinctrl
    tables and the dtsi, the 3-line Kconfig help texts (as their
    neighbours), the GPL-2.0-only SPDX tag of the imported GPUCC header.
  - Boot adapter: `devices/boot/android-gki boot` with the template
    `.cache/kdev/boot.img` (pmOS, v3, kernel only) with the flasher's NONE
    footer added (446e0d59…): output 100663296 bytes, SHA-256
    6e516f02f856696e4651ba7bffdb0761415780527e174799cee1b6ddd1e6830b; v3,
    no ramdisk, header as the template's apart from the kernel size,
    kernel bytes equal the Image, footer algorithm NONE. The Lineage
    boot_a is refused (it carries a ramdisk).
  - Image fb359924f295e9ddd77b904f87d3ed6cd5360f7c65eb854f057be4aed574fb9c,
    DTB 3f710f380196897a0923ad470cf6a0683df0cff639acf3eade23bd0b067fb39d.
  - Not run: dtbs_check (dt-schema is not installed on the host).
- Gate 2 / step 2, 2026-11-28: `fastboot flash boot_a
  ref-delta/step2/boot_a-perpetua.img` (slot a, from the bootloader:
  the phone's tree has no reboot-mode, so `reboot bootloader` boots
  normally; Vol-Down + Power is the only way into fastboot).
  - Screen black; USB network up, ping answers, no SSH.
  - Logs: Vol-Up in stage 2 → PMOS_LOGS disk
    (`ref-delta/step2/logs-boot1/`), then the rootfs mounted read-only
    (loop -r, 4096-byte sectors, ext4 noload) from the telnet debug shell
    for the boot's own `/var/log/dmesg` (`rootfs-dmesg.txt`).
  - uname -r 7.3.0+; `/chosen/linux,fdt-handoff` present; model
    "Motorola Moto G42": the built-in tree booted.
  - UFS, the initramfs, switch_root and OpenRC's default runlevel work
    (udev, NetworkManager, cups ran; GDM restarted its greeter five times
    and gave up).
  - Display: `critical clk 'disp_cc_sleep_clk' failed to enable`,
    disp_cc-sm6375 probe -EBUSY → no MDSS (step 3, item 1: 0008).
  - SSH: not the kernel. The rootfs ruleset (/etc/nftables.nft, input
    policy drop, ICMP only, /etc/nftables.d empty) has no SSH rule. The
    reference kernel lacks NFT_REJECT*, so `reject with tcp reset` fails
    and the ruleset never loads there; this kernel loads it.
  - Also: va_macro probe -95 (SM6225 VA macro version, fork hint), q6afe
    cmd 0x100f6 error.

## Step-2 notes

- The built-in /chosen bootargs replace ABL's: pmos_root_uuid and
  pmos_boot_uuid (they come from the vendor_boot command line) no longer
  reach the initramfs. Checked in the vendor_boot_a initramfs:
  find_partition() without a UUID falls back to `blkid --label pmOS_root`
  and `pmOS_boot` after mount_subpartitions maps userdata, so the boot
  goes on. The initramfs modules (btrfs, f2fs, zstd…) are not needed:
  the root is ext4, built in.
- Step-2 image: `ref-delta/step2/boot_a-perpetua.img`, from
  `devices/boot/android-gki boot` with the boot_a read-back (truncated to
  header + kernel, NONE footer added: 04408e5e…) as the template; SHA-256
  86937e5038ad3bfc591db3709c3424bec9c024bcdc30df3a23006adc8cf06db0,
  evidence in `ref-delta/step2/evidence`.
- The vendor_boot initramfs has the 7.2.1 modules; none load into this
  kernel. Everything the initramfs needs is built in (UFS, clocks, pinctrl,
  RPM, display, USB gadget NCM/RNDIS).
- Modules as on the other devices: the device's components stay =m and go
  to the rootfs (`ref-delta/step2/install-modules.sh` installs
  /lib/modules/7.3.0+ next to 7.2.1-sm6225-upstream). Building the remote
  processors, IPA and ath10k in would request their firmware before the
  rootfs is mounted; the hawao initramfs only has regulatory.db. Keep
  boot_b/slot B untouched.

## Features

| Feature | Reference kernel | This kernel | Item |
| --- | --- | --- | --- |
| Display | works | | |
| Touch | works | | |
| Storage | works | | |
| USB | works (peripheral) | | |
| Wi-Fi | works | | |
| Bluetooth | works | | |
| Audio | works (speaker, earpiece in calls, jack, 2 mics; headset mic parked) | speakers, headphones, bottom mic (boot 8, phonewave UCM, S16LE); headset mic silent (To do) | |
| Charging | works (Motorola policy, 4.45 V) | works: sgm41542 driver with Motorola's policy, 1 A, 5 V (v2-5..v2-7: plug cycles, 30 min 79->93 %, sleep while charging); same decisions as stock, see "Charging review" | fast charging (To do) |
| Battery | works | | |
| Sensors | works (ADSP SSC via userspace) | works: steinerd + hexagonrpcd, autorotate (boot 10; phonewave 5e67a4a, 30d9927) | |
| Suspend | works (deep sleep) | | |
| Modem | works (calls, SMS receive) | | |
| Camera | partly (main camera, torch) | | |

## Charging review

2026-12-06, on the hawao-v2 series (driver `drivers/power/supply/sgm41542_charger.c`,
commit "power: supply: sgm41542: charge by Motorola's policy"), against
los-kernel: `drivers/power/mmi_charger/mmi_charger.c` (policy),
`drivers/power/mmi_discrete_charger/mmi_discrete_charger_core.c` (taper,
halt toggle, applying the result) and `drivers/power/sgm4154x_chg_mmi`
(the chip).

Same as stock:

- The policy functions (temperature zones with their hysteresis, the MAX,
  NORMAL, FULL, FLOAT and STOP steps, the taper test, the halt toggle) are
  Motorola's, line by line. A randomized comparison of both, compiled side
  by side (`.cache/charging-tests/cmp2`, git-ignored, with a README): 120 M
  decisions, 0 differ, every zone and step reached; three one-character
  mutations of ours gave 0.28 M to 4.3 M differences.
- Recharge: at 98 % or below 4.25 V, stock's hawao variant
  (`CONFIG_MMI_RECHARGER_HAWAO_MODE=y` in hawao-default.config).
- Profile: 4450 mV, 4000 mA, full at 243 mA, the five zones (stock DT).
  No `mmi,vfloat-comp-uv` on hawao (0); `max_chrg_temp` is set only by a
  thermal daemon through sysfs, so the table's 60 °C applies.
- Charge voltage registers: 4.45 V and 4.2 V as stock (next step, fine
  tuning -16 or -8 mV).
- Timing: every 5 s while charging (`mmi,heartbeat-interval` 5000),
  100 s otherwise, an alarm every 70 s with a charger.
- Input current: SDP and unknown 500 mA, CDP 1.5 A, DCP 2 A, Type-C 1.5 or
  3 A first.
- Not on hawao or not needed: demo mode, the factory charging limit, the
  empty-battery shutdown, AICL rerun (the SGM driver has none).

Different, on purpose and on the safe side:

- At most 1 A into the battery (`constant-charge-current-max-microamp`,
  960 mA in register steps) instead of 4 A, which stock pairs with its
  thermal daemon. The taper test goes by the current programmed, so below
  10 °C the MAX to NORMAL step comes later (860 instead of 1000 mA); the
  current is the same either way.
- Charging stops below -20 °C and from 60 °C on even while the zone, which
  moves one zone per round, has not caught up (stock: one more round, seen
  in the comparison). An open sensor (-20 °C) counts as too cold.
- A gauge failing three times in a row, or a charger chip that cannot be
  read, stops charging; so does the charge enable pin, also when the bus
  is gone. Off is verified.
- A port found to be a USB host stays at 500 mA until unplugged.
- The phone may sleep with a charger (stock never does): charging goes on
  as set, the 70 s alarm wakes it for the next round, the chip's safety
  timer and termination stay on.
- Changing the charge voltage goes through the lowest fine tuning, so no
  step overshoots (stock's order can give 4.456 V for a moment going from
  4.45 to 4.2 V).

No bugs found.

## Fixes

| Item | Evidence | Fix (commit) | Verified |
| --- | --- | --- | --- |
| Display: dispcc probe -EBUSY | boot 1: `critical clk 'disp_cc_sleep_clk' failed to enable`, disp_cc-sm6375 probe -16, black screen | 3cc91a0d1b23 clk: qcom: dispcc-sm6375: leave the SM6225 sleep and XO branches out (hawao 0008) | boot 2 (boot_a e9d5ce67…): msm 1.13.0 initialized, DSI bound, card0-DSI-1 connected/enabled 1080x2400, GDM started; GDM login on screen (user) |
| Wi-Fi: no firmware | boot 3: ath10k `Failed to find firmware-N.bin` (the rootfs ships *.zst) | 2870485c5009 devices: hawao: load compressed firmware | boot 4: wlan0 connected (NetworkManager) |
| Audio: VA macro v2.2.0 rejected (-95), RX/TX macros and SoundWire deferred | boot 3 dmesg, devices_deferred | db3ecba4a925 ASoC: codecs: lpass-va-macro: take versions 2.1 and 2.2 (fork) | boot 4: nothing deferred, both WCD937x SoundWire slaves enumerate; no card yet (sound node left out, needs 0011/0042) |
| Console: no kernel messages on screen | /proc/sys/kernel/printk 1 4 1 7 (lowered by userspace) | d31946e31957 arm64: dts: qcom: sm6225-motorola-hawao: show the kernel log on screen (ignore_loglevel, Plymouth fbcon words) | boot 4: /proc/cmdline; on-screen check by the user pending |
| Audio: no sound card (node and machine-driver support left out in step 1) | boot 4: `--- no soundcards ---` | 244e5bbb1863 binding, 780f4fde3404 ASoC: qcom: sm8250: support the Motorola Moto G42 (0011, 0042), 833a9c43bbca DTS sound card (no voice link) | boot 5 (7af8e53a…): card 0 sm4250 Motorola-Moto-G42, nothing deferred; playback by the user pending; q6afe cmd 0x100f6 still rejected (0010) |
| Audio: PipeWire shows dummy outputs (UCM HiFi enable fails on `VoiceMMode1 RX Mute`, a q6voice control) | boot 5: card registered, UCM sequence fails | b298f92eeeee bindings, 3626485e75d9 ASoC: qdsp6: voice call driver (0029, 0039), 147d8d3c876e dtsi services, 3c8e9e5cfc6e voice link, 6f998162e8aa config | boot 6 (e978f6e3…): user confirmed sound works |
| Bluetooth: commands time out after idle | boot 5: `Can't read local name … (110)`; IBS wake never acked | 71d5f5b7fa0b binding, 4247b60b283f hci_qca qcom,no-host-sleep (0020), 778a0e7a6460 DTS. `qcom,no-inband-sleep` was tried first and did not help (dropped) | boot 7 (713474d3…): no sleep sent, wake acked |
| Bluetooth: hci0 up but not in mgmt (`Index list with 0 items`) | boot 7, bluetooth dyndbg: pmOS bootmac (udev) runs `btmgmt public-addr` with an address made up from a hash, over the real one from the handoff; the address change leaves hci0 in HCI_CONFIG, hidden from mgmt | rootfs: /etc/udev/rules.d/90-bootmac-bluetooth.rules -> /dev/null (not a kernel change) | boot 7 + reboot: hci0 listed and powered, scan finds devices, address == handoff |
| Charging: bq256xx "Not charging", empty second supply | boot 4/5 | 02cb70e92a3a + f79862400225 tusb320 (0014), 78254e996640 + aecb45342935 bq256xx SGM41542 Motorola policy (0006, on perpetua's bq256xx fixes), a1129489282d DTS (zones, power-supplies, USB extcon) | boot 7: SDP detected, battery Charging; USB now starts after the charger's detection |
| GPU: GNOME Mobile choppy at the start of animations (pmOS, 7.3.0) | 2026-11-29, 90 s of DRM fdinfo + devfreq samples: neither the GPU nor gnome-shell's main thread saturates over a second (overview: GPU 67% busy at ~1 GHz, ~11 ms/frame; shell thread at most 64% of a 2.4 GHz core), but between bursts the clock sits at 320-600 MHz and msm's simple_ondemand samples every 50 ms (raises above 50% busy), so the first frames of a gesture render at a third of the clock. Stock KGSL (msm-adreno-tz) samples every 10 ms (los-kernel kgsl_pwrscale.c:962, KGSL_GOVERNOR_CALL_INTERVAL 10000 us), and jumps to the top level after 50 ms busy in a window. | 04d28e51ee1c drm/msm/adreno: let a GPU set its devfreq sampling period (A610: 10 ms; tag hawao/v7.3-r2) | pmOS, by hand: min_freq 1114.8 MHz smoother (user); then min_freq 320 MHz + polling_interval 10 smoother (user). The kernel change itself not yet booted |

## To do

- Audio: the headset (jack) mic records only a flat noise floor (about
  -72 dBFS RMS while talking into it), as on the reference kernel. The
  plug is detected as a headset (Mic Jack on, about 30 ohm), and the
  routing (AMIC2, MIC BIAS2 at 2.6 V, ADC2 INP2, SWR_MIC4), the MBHC
  switch polarity (hphl-swh, gnd-swh = 1) and the lack of a USB-C/FSA
  switch all match stock (khaje-hawao-audio-overlay.dtsi,
  bengal-audio-overlay.dtsi). So the difference is in how the mainline
  WCD937x driver brings the headset mic up after detection. Compare with
  the stock driver (los-kernel techpack wcd937x), step by step:
  1. MIC BIAS2 mode: pull-up (MBHC) or fully enabled once capture starts.
  2. MBHC leaving the mic clamped or switched to ground after plug-type
     detection.
  3. The ADC2 enable sequence for INP2 (headset) against INP3 (top mic).
  The headset is CTIA; its mic works on a USB-C DAC. The UCM profile has
  no headset mic device until this works (phonewave
  services/audio/ucm, Motorola-Moto-G42).

- Denial: the compositor sometimes freezes when the screen rotates
  (autorotate through steinerd, boot 9). No coredump, GPU fault or
  compositor error in the journal (2026-11-29, 20:33-20:36); the session
  was then stopped from outside (a plain systemd stop job, twice hanging
  for the full 15 s TimeoutStopSec). Right before, each rotation logged
  `Droidloom SurfaceFlinger bridge disconnected: peer closed the protocol
  connection` from the Android cell. Next time: leave it frozen and read
  deniald's thread stacks and the GPU state while it hangs.

- GPU clock (pmOS, possible improvement): a udev rule in
  device-motorola-hawao could also set a floor on the GPU clock, e.g.
  `ACTION=="add", SUBSYSTEM=="devfreq", KERNEL=="5900000.gpu",
  ATTR{min_freq}="600000000"`. With the kernel's 10 ms sampling this may
  not be needed. Only if GNOME Mobile still stutters: find the lowest of
  600 / 785 MHz that feels smooth (user check), then compare battery
  drain idle and while scrolling with and without it. The GPU powers off
  when idle, so a floor should cost power only while it works (unmeasured).
  Stock's other rule, the jump to the top clock after 50 ms of busy time
  in one window (governor_msm_adreno_tz.c, CEILING), is the kernel-side
  alternative. pmOS-only; Denial would need its own (phonewave tail).

- Charging: fast charging. Until then it stays at most 1 A into the
  battery, 5 V only (see "Charging review"). In this order, as in
  docs/PORTING.md §7:
  1. Thermal limiting as stock: the charger's cooling levels
     (`mmi,thermal-mitigation`: 3.5, 3.0, 2.8, 2.5, 2.0, 1.5, 1.2, 0.9,
     0.6 and 0.3 A) and the rules that pick one from the phone's
     temperatures, probably in Android's thermal configuration on the
     vendor partition (read the vendor backup first). Not before this:
  2. Stock's battery current, up to 4 A (`mmi,max-fcc-ma`; in the DT,
     `constant-charge-current-max-microamp`). On a 5 V 2 A charger about
     2 A (10 W input, `mmi,dcp-power-max`), about twice as fast below 85 %.
  3. 9 V: QC 2.0/3.0 through the SGM41542's D+/D- drivers, as stock's
     sgm4154x_charger.c (`mmi,qc3-support` on its node;
     sgm4154x_detected_qc20_hvdcp(), sgm4154x_enable_qc30_hvdcp(), the
     200 mV steps), up to 18 W (`mmi,hvdcp-power-max`), with the input
     voltage limit raised to match. The user's charger is 5 V 3 A / 9 V
     2 A, so it can test this.
  Each step: compare with stock as in "Charging review" and test on the
  phone (temperatures, plug cycles, sleep) before the next.

- USB host (OTG), e.g. a USB stick: dwc3 is fixed to `dr_mode =
  "peripheral"` and takes its extcon from the charger only; the DT comment
  that says the SGM7220 has no mainline driver is out of date (it binds
  extcon-tusb320 and reports USB-HOST). The kernel has USB_STORAGE,
  TYPEC and USB_ROLE_SWITCH. Needed: a `connector` (usb-c-connector)
  under the TUSB320 linked to dwc3 (`usb-role-switch`, `dr_mode =
  "otg"`), and 5 V on VBUS from the SGM41542's boost (its driver
  registers an `otg-vbus` regulator, but nothing enables it; the TUSB320
  driver handles no VBUS). Check how stock does it first
  (los-kernel drivers/usb/typec/mmi_tcpc/tcpc_sgm7220.c and the
  charger's OTG path), and that the dwc3-qcom glue still learns when USB
  may start (the charger's extcon) with a role switch.

- USB gadget mass storage (the phone as a drive on a PC): the kernel has
  it (USB_CONFIGFS_MASS_STORAGE=y); the "phone" gadget has only acm and
  ecm. A userspace change: add a mass_storage function to the gadget
  (Phonewave), with care, since rebinding the UDC drops the USB network
  that SSH uses.

## Debug access

The USB IPv4 link may come up link-local only on the host; the phone is then reachable at its IPv6 link-local address on the host's USB interface (same host key). bootmac's Wi-Fi rule still replaces the real Wi-Fi MAC (open: user's decision).


- 2026-11-28: `/etc/nftables.d/50-ssh-usb-debug.nft` on the rootfs accepts
  TCP 22 on usb0 only (kernel debugging; the rootfs is to be replaced by
  Arch). Verified: SSH on 7.3.0+, rule loaded under policy drop.
