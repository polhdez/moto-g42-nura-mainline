# postmarketOS (Nura) on the Motorola Moto G42 (hawao)

Mainline Linux port for the Moto G42 (codename **hawao**, model XT2233-2,
Qualcomm **SM6225 / "khaje"**), built on the
[sm6225-mainline](https://gitlab.nura.eco/sm6225-mainline) kernel fork (Linux 7.2.1).

Status (2026-11-22): **Phosh on the mainline MSM display driver (MDSS/DSI + Visionox panel), GPU, WiFi, battery level and charging work.**
2026-11-22: installed the standard pmbootstrap way, **Phosh runs**.
postmarketOS lives on slot A; slot B keeps LineageOS 23.2's boot partitions,
whose recovery provides fastbootd for writing userdata (§2, item 7).

---

## 1. Device facts

| Item | Value |
|---|---|
| SoC | SM6225 (khaje), `msm-id` 0x206 (518), rev 1.0, foundry 1 |
| Platform | hw_platform IDP (0x22), platform_version 0x10000, subtype 0 |
| RAM / storage | 6 GB / UFS (LUNs sda..sdf) |
| Bootloader | MBM-3.0-hawao_g-8847829342a-250528, unlocked, A/B |
| Panel | Visionox VTDR6110C, 1080x2400 video mode, DCS backlight (max 0x7ff) |
| Touch | FocalTech FT3519 on i2c2 (0x4a88000) addr 0x38, IRQ gpio80, reset gpio86 |
| Charger / Type-C | SGM41542 @ 1-003b, SGM7220 @ 1-0047 (no mainline drivers) |
| Fuel gauge | SM5602 @ 0-0071 (also cw2217 @ 0-0064 on some units) |
| Speaker amps | AW882xx @ 0x34/0x35 |
| Keys | Vol-up = PM6125 GPIO 5 (active low), Vol-down = pon_resin |
| SD card | card detect gpio88, active high |
| Splash framebuffer | 0x5c000000, 1080x2400, stride 4320, a8r8g8b8 |
| Partitions | boot_a = sdd16, dtbo_a = sdd17, vendor_boot_a = sdd18, boot_b = sdf16 (100 MiB each, dtbo 24 MiB) |

Panel on-sequence (decoded from the stock DT, used by the panel driver):
`35 00; 53 20; 51 00 00; 6f 01; 59 09; f0 aa 10; cf 0d 87 0b 12;
d0 84 15 50 14 14 00 29 2c 14 19 32 00 2c 14 19 32 00; ea 30 00; f0 aa 11;
bb 10 21; f0 aa 12; c7 8f 54 a5 02; f0 aa 15; be 22 11 22 22 11 11 00 00 00 00 00;
f0 aa 12; c8 84; f0 aa 00; 11 (120 ms); 29 (1 ms)`. Off: `fe 00; 28 (35 ms); 10 (17 ms)`.
Panel GPIOs: reset 82, TE 81, 5 V boost enable gpio3; vddio = pm6125_l9 (1.8 V).

---

## 2. What Motorola's bootloader (ABL) requires — the hard-won part

Every point below cost many boot cycles to find. Break any one of them and
the phone boot-loops (and after a few loops lands in Qualcomm EDL, see §6).

1. **Boot image header v3.** `boot.img` holds only the flat kernel; DTB and
   initramfs go into `vendor_boot`. Use the stock load layout:
   `--base 0 --kernel_offset 0x8000 --ramdisk_offset 0x1000000 --tags_offset 0x100 --dtb_offset 0x1f00000`.
2. **The vendor_boot cmdline must contain the stock Motorola arguments.**
   With an empty *or* short custom vendor cmdline, ABL stalls ~10 s after
   "Start EBS" and never jumps to the kernel (even a 64-byte payload that only
   calls PSCI SYSTEM_OFF never runs). Stock args + our args works:
   ```
   androidboot.console=ttyMSM0 androidboot.hardware=qcom androidboot.memcg=1
   console=ttyMSM0,115200n8 earlycon=msm_geni_serial,0x4a90000 loop.max_part=7
   lpm_levels.sleep_disabled=1 msm_rtb.filter=0x237 service_locator.enable=1
   swiotlb=2048 clk_ignore_unused pd_ignore_unused regulator_ignore_unused
   ```
   (`kernel-cmdline.conf` in the device package.)
3. **DTB root must mirror the stock khaje base DTB.** Motorola replaced the
   CAF DTB selection with its own "Best Soc Dtb" scorer, which rejects a
   mainline-style root even with correct IDs ("No match found for Soc Dtb type").
   Required root:
   ```
   model = "Qualcomm Technologies, Inc. Khaje SoC";
   compatible = "qcom,khaje";
   qcom,msm-id = <0x206 0x10000>, <0x24a 0x10000>;
   qcom,board-id = <0 0>;
   ```
4. **dtbo must hold an overlay that actually applies to our DTB.** With a
   valid dtbo ABL picks "Best Board Dtb" from it (board-id `<0 0xa000>`) and
   merges it; the stock overlay fails on a mainline DTB ("ufdt apply overlay
   failed"), a zeroed dtbo takes a code path that wants the DTB inside
   boot.img ("Device Tree blob not found"). Our `dtbo.dts` is a one-fragment
   overlay targeting `&soc` that just adds a marker property. Therefore the
   DTB **must be built with `DTC_FLAGS=-@`** so `__symbols__` exists.
5. **Kernel must be a flat `Image`** (gzip resets on this bootloader family,
   as found by the moto g82/rhodep port).
6. **Images flashed smaller than the partition leave the old AVB footer**
   behind. ABL answers `fastboot erase boot_a` with "Permission denied" and
   rejects images without a boot header ("Preflash validation failed"), so
   add `avbtool add_hash_footer --algorithm NONE --partition_size <size>`
   to every boot/vendor_boot image. vbmeta_a has the verification-disabled
   flag (ABL prints an anti-rollback warning, harmless when unlocked).
7. **ABL refuses `fastboot flash userdata`** ("flash permission denied").
   Userspace fastboot works: switch to slot B (LineageOS), `fastboot reboot
   fastboot`, flash userdata from LineageOS recovery's fastbootd, switch back.
   Same workaround as motorola-dubai. The other option is writing the image
   from the phone over USB networking (debug initramfs + `wget | dd`).
   This phone has no recovery partition: each slot's recovery is inside its
   own boot/vendor_boot, so **keep LineageOS's boot partitions on slot B**.
8. ABL **rewrites the cmdline**: every `console=` becomes `console=null` and
   `quiet` is appended. Fixed in the kernel: patch 0001 adds
   `CONFIG_CMDLINE_EXTEND` to arm64 and the config appends
   `console=tty0 loglevel=7` after the bootloader arguments.

## 3. Mainline DTS fixes needed for this phone

- **Root compatible side effects.** Because the root must be `qcom,khaje`
  (§2), kernel code that matches the SoC by root compatible misses it. The
  UBWC table did, so the Adreno 610 failed with `failed to load adreno gpu`
  (-EINVAL), and the PD mapper would not have served the DSPs. Patch 0003
  maps `qcom,khaje` to the SM6225 data in both.
- **Display: MDSS/DSI + panel driver (patches 0007, 0008).** The Visionox
  VTDR6110C runs on DSI0 (4 lanes, video mode, 1080x2400@60, 169.85 MHz),
  with GPU and display on one DRM device. This replaced simpledrm and the
  copy from the GPU's render node into it, which caused tile-shaped
  corruption. Two things were needed:
  - The fork's SM6225 dispcc reused the SM6375 table with the sleep and XO
    branches as critical clocks. Their halt bits never report "on", so the
    probe failed with -EBUSY and MDSS deferred until its timeout. Patch
    0008 only switches them on, like the downstream khaje driver.
  - Panel power order (stock `dsi_panel.c`): vddio (L9) on, 20 ms; 5 V boost
    (GPIO 3) on; reset low 3 ms / high 5 ms, twice; 15 ms; init sequence.
    Brightness is 2-byte DCS (max 2047).

* **Reserved memory**: Motorola firmware places IPA firmware / IPA GSI /
  GPU-zap carveouts at `0x55600000 / 0x55610000 / 0x55615000`. The fork's
  `sm6225.dtsi` had `0x566xxxxx` (and no GSI region); the kernel then touched
  TrustZone-protected RAM → XPU violation → reset → EDL. Overridden in the
  hawao DTS.
* `regulator_ignore_unused` on the cmdline: otherwise the late regulator
  cleanup can drop display supplies (l18 etc.) that have no consumer yet.
* `PHY_QCOM_QUSB2=y` (was a module) so USB gadget works from the initramfs.
* **Modem and WiFi.** The WCN3988's firmware runs on the modem DSP, so
  WiFi needs `remoteproc_mpss` running. That takes three pieces:
  - the services: `rmtfs` (it starts the modem) and `tqftpserv`;
  - board data: `bdwlan_hawao_ipa.bin`, installed as `ath10k/WCN3990/hw1.0/motorola/hawao/board.bin`
    and selected with `firmware-name = "motorola/hawao"`. The chip reports board_id 0xff;
  - `FW_LOADER_COMPRESS_ZSTD`, because linux-firmware ships `firmware-5.bin.zst`.

  The DTS also matches Android's layout: `rmtfs_mem` sits at the stock
  address (2 MiB at 0xfb101000 with guard pages), and IPA is enabled with
  `ipa_fws.mbn`.
* **Slot A must be marked successful.** Without qbootctl's `-m` service,
  every boot uses up one of ABL's retries, and a few resets in a row make it
  mark slot A unbootable and fall back to LineageOS recovery. The device
  package depends on `soc-qcom-qbootctl`, which enables the service.
* **Charger.** Motorola fits either an SGM41542 (0x3b) or a BQ25890
  (0x6a) on `i2c1`. This phone has the SGM41542, which is register
  compatible with the TI BQ25601, so it uses `bq256xx_charger`. ABL hands
  the charger over with charging disabled (`CHG_CONFIG = 0`). The driver
  seeded its cache with power-on defaults (`CHG_CONFIG = 1`) and so skipped
  the write that would enable charging. Patch 0006 does three things:
  - seeds the cache from the chip and enables charging at init;
  - programs the battery's limits;
  - drops the driver's capacity-less "battery" supply, which made UPower
    show half the real level.

  The limits are 1.0 A and 4.45 V. Stock uses up to 4 A, lowered in steps by
  the phone's temperature; that isn't ported yet, so the battery current
  stays at 1 A on purpose (§8, "Charging, to do"). The input limit is
  stock's: 2 A from a wall charger.
* **Charging is Motorola's policy (patches 0002, 0005, 0006, 0014, 0037).** The
  charger driver contains the policy functions of `mmi_charger.c` and
  `mmi_discrete_charger_core.c` (temperature zones, steps, full and
  recharge) and the chip settings of `sgm4154x_hw_init()`. The values are
  in the DT with stock's property names:
  - below 0 °C up to 4.2 V, to 10 °C 4.25 V and then 1 A up to 4.45 V, to
    45 °C 4.45 V, to 60 °C 4.2 V; none at or below -20 °C and from 60 °C;
  - full at 100 % and 243 mA (the chip itself stops at 120 mA), again at
    98 % or below 4.25 V;
  - input: SDP 500 mA, CDP 1.5 A, DCP 2 A (stock `mmi,dcp-power-max`, 10 W),
    others 500 mA, Type-C 1.5/3 A;
  - the adapter is detected before USB starts, and once more at boot. USB
    pulling up D+ made a PC look like a CDP and a DCP unknown, every time.
    The charger is the extcon of the USB controller for this: it starts USB
    after the detection, but not with a DCP, and stops it when unplugged;
  - checked every 5 s, every 100 s when full or without a charger. No sleep
    with a charger connected; connecting one wakes the phone.

  Added to that, since the SGM41542 does not sense the battery temperature
  and only the SM5602's readings decide:
  - a gauge that fails three times in a row, is missing, lost its setup, does
    not see a battery or gives an invalid reading stops charging (stock keeps
    the last values). An open sensor reads as -20 °C, a shorted one as 80 °C;
  - charging is off after shutdown, when the driver is unbound, and until the
    first reading at boot; turning it off is verified. A charger connected
    to the switched-off phone turns it on (charger mode, see §8), so the
    driver takes over; the chip keeps charging off until then (its watchdog
    is off, so it doesn't fall back to its defaults);
  - userspace can only lower the limits or turn charging off;
  - a port once detected as a USB host stays at 500 mA until disconnected.

  Not ported: QC 9 V, thermal mitigation, releasing D+/D- in the USB PHY
  during the adapter detection (it works without), and the gauge's current
  correction below 2.5 °C (stock rescales the current reading there; at
  higher temperatures its gauge settings are the ones used here).

  The charge enable pin (gpio36, stock "sgm,chg-en-gpio") is the second way
  to turn charging off, for when the bus fails. A gauge that lost its setup
  (flat battery) gets Motorola's ATL battery model again at probe; the stock
  driver picks that one too, the phone's battery id matches neither.
* **GLINK deadlock (patch 0004).** The fork's `qcom_glink_destroy_ept()`
  unregisters the channel's rpmsg device. Mainline doesn't do that.
  `rpmsg_wwan_ctrl` destroys its endpoint when the AT port is closed, while
  holding the port lock, and its remove path takes the same lock. As a
  result, ModemManager hangs forever in `close()` (task state D). At boot
  that left the phone stuck at "org.gtk.vfs.Daemon" with no Phosh. With
  `hung_task_panic` set, it shows up as a reset 40 to 45 s after the
  modem starts instead. The fix is to drop the call, as in mainline.
* **Modem: unit info in SMEM (patch 0028).** Motorola ships one modem
  firmware for several SM6225 phones. The modem reads which phone it runs on
  from SMEM item 134, which Motorola's kernel fills from the bootloader's
  `/chosen` properties and `androidboot.device/radio/carrier`
  (`drivers/mmi_info/mmi_unit_info.c`). Without it the modem stays
  `offline`, reports no bands and refuses `set-online` (DeviceNotReady).
  Its own log says why: `rfcommon_core.c: Unknown product id: 0`, then
  `RF_CAP: gw band cap = 0x0`. `motorola-mmi-unit-info` writes the same
  structure, leaving the serial fields empty. With it the modem reports
  GSM, WCDMA and LTE bands 1/2/3/5/7/8/20/28/38/40/41 and registers on LTE.
  The SIM also needs its provisioning session opened (the stock RIL does
  this), so the device package enables `msm-modem-uim-selection`; without it
  ModemManager reports `sim-missing` and Phosh hides the modem.
* **Modem: its own files in persist.** On Android tqftpserv's `/readwrite` is
  `persist:/rfs/msm/mpss`, which holds the SIM-lock data
  (`datablock/slid_00`). With an empty directory the SIM accepts the PIN but
  stays in `check-personalization-state` and the radio stays off; an empty
  `datablock/` (as on the G82) is not enough. `hawao-modem-rfs` serves the
  files in place: persist mounted `ro,noload`, the modem's writes in a RAM
  overlay (it refuses to start on a read-only directory), everything 0700
  root. The files hold the phone's identity: never copy or commit them.
* **Calls.** The DSP carries the audio (patch 0029); `q6voiced` opens hw:0,3
  during a call and the DAPM routes say where it goes. The sound does not
  pass through PulseAudio, so the amplifier's volume is the call volume, and
  muting PulseAudio's source does not mute the call. Calls leave LTE for
  3G/2G (no VoLTE yet).
  * *Mute* (patch 0039): "VoiceMMode1 TX Mute" sends the DSP the command
    behind stock's "Voice Tx Mute" (the HAL's mute button), "VoiceMMode1 RX
    Mute" the one behind "Voice Rx Device Mute". Both hold for the next call
    too; a call that should be muted but can't be does not start.
  * *Outputs*: the UCM verb "Voice Call" has one device per output, each with
    the mic stock uses for it (earpiece + bottom mic, loudspeaker + top mic,
    headphones + bottom mic).
    Separate mic devices don't work: alsa-lib makes the Supported and
    Conflicting lists symmetric, so a mic could only be enabled after its
    output and the other way round ("Failed to enable UCM device").
  * *Routes*: both verbs set the same ones. q6voiced can open the PCM before
    callaudiod has switched the verb, and a call without routes does not
    start. Instead the received side is muted except in the call devices,
    so that a call can't start at music volume in the ear.
  * *Mic switching*: the codec takes its SoundWire ports when the stream
    starts. With only one mic's ADC switched on, the other one records
    digital silence for the rest of the call. Both are on, "TX SMIC MUX0"
    picks one.
  * *Headphones* (stock "voicemmode1-call headphones": the voice mixer of
    RX_CDC_DMA_RX_0). The DSP plays a call on that port only if the call
    starts the port. Moved onto it while PulseAudio's headphone sink keeps
    it running, the call stays silent. Taking media off isn't enough; a
    restart with only the call on it is. PulseAudio 17 opens a sink's PCM
    before it runs the device's EnableSequence, and it drops a profile whose
    PCM can't be prepared (a front end without a route). So the verb keeps
    MultiMedia2 routed, and the Headphones device does what the stock HAL
    does when a call takes over a device media uses: media off the port
    (it stops), the call on it (it starts the port), media back. The same
    ordering decides two codec settings. "HPHL/HPHR Switch" connect the
    headphone ports of the SoundWire stream when it is set up, so the verb
    sets them, before the sink is opened. "RX HPH Mode" only takes effect
    when the path powers up, so it comes first. Without the DSP's
    calibration the RX macro runs at -20 dB; the headphone amp keeps its
    boot gain of 14 (stock's headphones path sets 20, untried here).
    Plugged in during a call, they pop once: the same DAPM-before-DPCM
    order powers the headphone amp a moment before the SoundWire stream is
    enabled. Downstream enables the codec's SoundWire data path in the
    amp's own power-up event (`swr_slvdev_datapath_control()`); not ported.
  * *callaudiod* (`pmaports/temp/callaudiod`): switches between the call
    profiles for the loudspeaker button (PulseAudio 17 makes each combination
    a profile, switching ports does nothing) and sets the DSP's mute for the
    mute button. A mute stays over a loudspeaker switch and is cleared when
    the next call starts. Calls start on the headphones when they are
    plugged in (profile priority). Plugged in during a call, the call moves
    to them, also from the loudspeaker; pulled out, it goes back to the
    earpiece, or stays on the loudspeaker (patch 0003; nothing else switches
    profiles during calls, because callaudiod unloads
    module-switch-on-port-available). device-motorola-hawao-phosh depends on
    it, so that an update to Alpine's callaudiod can't drop these unnoticed.
* **Reading the modem's log (DIAG).** `qcom-diag` (diag-router) plus
  `tools/modem/diag-capture.py` record the modem's F3 messages from its
  boot, and `tools/modem/f3-decode.py` decodes them with `qdsp6m.qdb` from
  the modem partition. Start diag-router and the capture before `rmtfs`,
  because the modem connects to DIAG only once per boot. diag-router
  0_git20250324 crashes on "set all message masks" (op 5), so the capture
  sets each SSID range with op 4. The log can contain SIM identifiers, so
  captures are kept 0600 and are never committed.
- **Touch: stock FocalTech frame handling (patch 0009).** Plain
  `edt-ft5x06` left touches stuck after lifting the finger, and once it
  died completely: INT was held low by an unread report after a missed
  falling edge. The FT3519 doesn't always send a final UP event and
  sometimes sends inconsistent frames. The stock `focaltech_v2_mmi` driver
  validates every frame against the point count, releases contacts missing
  from a valid frame, and releases all contacts after 200 ms without an
  interrupt (`FTS_POINT_REPORT_CHECK_EN`). Patch 0009 does the same for
  `focaltech,ft3518`. On that timeout it also reads and discards one
  report, which frees a stuck INT line. The IRQ stays falling edge, as
  stock uses. Two things made it worse: a level-low IRQ, and
  `INPUT_MT_DROP_UNUSED` without frame validation.
- **logbookd stack overflow (`pmaports/temp/logbookd`).** logbookd copies
  every message into a 1024-byte packet for `logread` clients without a
  length check. The kernel's "Kernel command line:" line is about 1 KiB
  with Motorola's long cmdline, so logbookd aborted in
  `__stack_chk_fail` on every boot. phrog's output runs through
  `logger -s -t phrog`, so once logging died the login screen died on its
  next write: PIN accepted, then a black screen. The temp package
  (pkgrel 5, above Alpine's r4) clamps the message; drop it once the fix
  is upstream.
- **Speaker/earpiece: the MI2S data pads are TLMM eGPIOs (patches 0010,
  0011).** The two AW88261 amps (0x34 bottom speaker, 0x35 earpiece, i2c1)
  sit on primary MI2S through LPI gpio6-9 (i2s1), like stock (RX on SD0,
  amp feedback on SD1). The amps locked onto BCLK/WS but played nothing.
  The stock kernel driven the same way, with raw PCM and no HAL, played
  fine, and the amp registers matched. The cause: LPI gpio8/9 are
  physically **TLMM pins 100/101** (eGPIO). They come up owned by the TLMM
  (ctl bit 12 `egpio_enable` set, 0x964000/0x965000 = 0x1800), so LPASS
  could not drive them. In GPIO mode the pad read back 0 even when driven
  high. The `egpio` mux hands them to LPASS. Setting it once at boot is not
  enough: something takes them back after boot (seen around modem start,
  cause unknown). So the machine driver selects a `mi2s-active` pin state
  on every primary MI2S stream start and `mi2s-sleep` at the end (0011),
  as the downstream bengal driver does. The `motorola,hawao-sndcard`
  compatible also gets 24-bit samples in 32-bit slots (64fs BCLK) like
  stock. Patch 0010 fixes the q6afe LPASS core HW vote: rejected votes
  timed out, the client handle was lost, and the DSP rejects votes for a
  few seconds after boot, so it retries.
  *Starting the amps* (patch 0045, kernel r35): mainline started them from
  their AIF widget's DAPM event. When a route is switched to a front end
  that is already running (a call moved from the headphones back to the
  earpiece), DAPM powers the path up first and only then does the DPCM
  update start the back end, so the amps started without I2S clocks and
  stayed off ("start failure (-1)"). As downstream (aw882xx_mute()), they
  now start when the stream is unmuted, at the end of the back end's
  prepare, through a work item, and stop when it is muted.
  Test: `PRI_MI2S_RX Audio Mixer MultiMedia1` = 1, play to `hw:0,0`.
  The amp volume control runs 0-360 in 0.25 dB steps (360 = 0 dB). The
  driver default of 270 is -22.5 dB, so the UCM profile sets 360 and
  PulseAudio does the volume. Nura's user audio runs on PulseAudio, not
  PipeWire (WirePlumber's `51-pulseaudio.conf` disables `hardware.audio`).
  The UCM file is `conf.d/sm4250/Motorola-Moto-G42.conf` (card driver
  `sm4250`, long name = DT model).
- **Headphone jack: WCD9370 (DTS only).** The LPASS RX/TX/VA macros,
  both SoundWire masters and the codec come from `sm6225-xiaomi-spesn.dts`
  (same SoC and codec, same reset GPIO 92, same L9/L14 supplies as stock).
  Two changes: micbias2 is 2.6 V as on stock, and the TX macro gets **no
  DMIC pin states**, because LPI gpio8/9 (dmic23) are the speaker I2S data
  pins here. Stock `msm-mbhc-hphl-swh = 1` / `gnd-swh = 1` match the
  mainline defaults (no `*-normally-closed` properties). Headphones run on
  MultiMedia2 (`hw:0,1`) via RX_CODEC_DMA_RX_0, with the shared wcd937x
  and rx-macro UCM sequences. LPI gpio16 also can't drive high, so it is
  probably another TLMM-owned eGPIO.
  *Switching to them* (PulseAudio 17 makes each UCM device a sink of its
  own, one profile per combination):
  * the HiFi verb has no Earpiece device: as on stock, the earpiece only
    plays calls. With one, PulseAudio remembered an earpiece profile per
    port, and it came back at boot and on every plug or unplug, with media
    on the earpiece;
  * every call switches profiles, which creates the card's sinks again.
    postmarketOS loads `module-switch-on-connect`, which made the last new
    sink (the speaker) the policy default, ahead of headphones plugged in
    later. `zz-motorola-hawao.pa` (device-motorola-hawao-phosh) keeps the
    module away from the built-in card; it still switches to Bluetooth and
    USB audio;
  * callaudiod made the card's first sink the configured default, at start
    and after every call; the fork leaves that to PulseAudio (its patch
    0002);
  * no `JackHWMute`: PulseAudio follows the jack by itself.

  *Noticing the plug* (patch 0041, kernel r33): the codec reports it with
  an interrupt over SoundWire. Since kernel r22 (patch 0026) both buses
  stop their clock when idle, and then the codec has to wake the TX bus
  first, through swr0's wake interrupt (GIC SPI 79). That never fired, so
  r22 to r32 missed plugs and unplugs until something else woke the bus.
  Stock arms the wake-up by setting bit 0 of TCSR 0x3ca04c
  (`qcom,chip-wakeup-reg` of `va_swr_clk_data_pinctrl`) whenever the TX
  SoundWire clock is off, and clears it while the clock runs (bolero
  `tx-macro.c`/`va-macro.c`, `msm_cdc_pinctrl_set_wakeup_capable()`). The
  TX macro's SoundWire clock gate, which swr0 uses, now does the same
  (`qcom,swr-wakeup-tcsr`). Waking from system sleep on a plug, which stock
  also allows (`qcom,swr-mstr-irq-wakeup-capable`), is not set up.

  *Pops* (patches 0042 to 0044, kernel r34): the headphone amp popped
  each time it went off, a few seconds after playback had stopped, also
  with nothing playing (PulseAudio opens the sink on a plug). The
  SoundWire stream stops in hw_free, but the front end's DAI widget stayed
  active for the 5 s pmdown_time, so the amp ran that long without data.
  Downstream sets `ignore_pmdown_time` on its front ends, not only on the
  back ends (bengal.c); the hawao card now does too (0042). The codec's RX
  clock count counted only the first user, so whichever headphone side
  powered down first switched the RX clocks and bias off under the other
  ("clk already disabled"), for instance between the UCM's left and right
  RDAC switches (0043, downstream counts every user). The amps' PDM
  watchdog gets downstream's HOLD_OFF bit (0044). Not ported: downstream
  also switches the amp off in the jack driver as soon as it reports an
  unplug (`wcd_mbhc_set_and_turnoff_hph_padac()`); no pop on unplug was
  heard without it.
- **Sensors: the ADSP sensor core (SSC), no kernel changes.** The
  accelerometer/gyro (BMI3x0 or ICM-4x6xA), magnetometer (MMC56x3x or
  QMC6308) and proximity/light (MN78xxx) hang off the ADSP, not Linux I2C.
  The SSC reads its config from Linux over FastRPC: `hexagonrpcd -s`
  serves a directory tree that stands in for the Android paths. libssc
  (`ssccli`) and iio-sensor-proxy then talk to the SSC over QRTR. The
  tree lives at `/usr/share/qcom/sm6225/Motorola/hawao/`:
  - `sensors/config/` = `/vendor/etc/sensors/config` (45 JSONs, mostly
    `bengal_*`), and `sensors/sns_reg.conf` = `/vendor/etc/sensors/sns_reg_config`.
  - `sensors/registry/` = `/mnt/vendor/persist/sensors/registry/registry`
    (220 files: this phone's factory calibration).
  - `socinfo/`: the SSC reads `/sys/devices/soc0/{hw_platform,
    platform_subtype,platform_subtype_id,platform_version,soc_id,revision}`.
    Mainline's soc0 lacks the first four, and without them hexagonrpcd
    fails. The values are what the vendor socinfo driver prints:
    `IDP` (platform type 34), `Unknown` (subtype 0), `0`, `65536`,
    `518`, `1.0`.
  The proprietary `sensors/` part comes from your phone
  (`firmware-motorola-hawao-sensors`, generated by
  `tools/fw/make-firmware-pkg.sh`). `tools/fw/extract-sensors.sh` pulls it
  out of the vendor and persist partition images. Note: LineageOS on slot
  B means **vendor_b**, which is in LP metadata slot 1 (`lpdump --slot=1`).
  The slot-0 view shows stale vendor_a extents that read as zeros.
  The device package ships `socinfo/` and points hexagonrpcd at the tree
  (`/usr/share/hexagonrpcd/hexagonrpcd-adsp-sensorspd.conf`). It also
  enables `hexagonrpcd-adsp-sensorspd` and pulls in `hexagonrpcd-udev`,
  without which `/dev/fastrpc-adsp` is root-only and the daemon exits
  with code 4. The mount matrix is `-1,0,0; 0,-1,0; 0,0,-1`, as on most
  SSC phones: the SSC reports Android axes (flat face up: Z = +g; top
  pointing left: X = +g). With it, monitor-sensor reports normal,
  right-up, left-up and bottom-up correctly. Messages about missing
  `/mnt/vendor/persist/sensors/registry/hw_{device,rev,revision}` and
  `sns_reg_version` are harmless: these are Android properties the conf
  copies into the registry dir. The SSC takes up to a minute after boot
  to answer; a sensor queried earlier fails with `UNKNOWN`.
  **This also lets the ADSP sleep.** Without its config the SSC never
  finishes starting, and the ADSP never once shut down
  (`/sys/kernel/debug/qcom_rpm_master_stats/ADSP`). With hexagonrpcd
  running it enters XO shutdown and spends most of its time there.
- **Main camera (patches 0046–0054).** The phone has four cameras; only the
  main one works so far. Stock drives them with `techpack/camera-bengal`
  (CONFIG_ARCH_KHAJE picks `khajecamera.conf`), **not** `techpack/camera`,
  whose PHY values differ. Its DT is in `khaje-camera.dtsi`,
  `khaje-camera-sensor-mot-hawao-overlay.dtsi` and
  `khaje-hawao-wl2864c.dtsi`. Each sensor's power sequence, I2C settings
  and registers are in the vendor partition's module data,
  `/vendor/lib64/camera/com.qti.sensormodule.mot_hawao_*.bin`. These are
  named records: a u64 index, a 40-byte name, then the data offset and
  size; the data starts at header offset 0xc0.

  | Camera | Parts | Bus, address (7-bit) | CSI PHY | Mainline driver |
  |---|---|---|---|---|
  | main | Samsung S5KJN1 (Qtech module), GT24P128E EEPROM, DW9800V focus | CCI master 0, 0x56 (EEPROM 0x50) | CSIPHY0, 4 lanes | `s5kjn1` |
  | front | SK hynix Hi1634Q | CCI master 1, 0x21 | CSIPHY2 | none |
  | macro | GalaxyCore GC02M1 | CCI master 0, 0x37 | CSIPHY1 | none |
  | wide | Samsung S5K4H7 | CCI master 1, 0x2d | CSIPHY1 | none |

  Macro and wide share CSIPHY1 through a MIPI switch on gpio67 (low:
  macro, high: wide). Every MCLK runs at 24 MHz. What the main camera
  needed:
  - **Power (0046).** The sensors run from a Will Semiconductor WL2864C
    (i2c1, 0x29, enable gpio26): seven LDOs and no mainline driver. The new
    driver writes the downstream probe values, turns every output off at
    probe and at shutdown, and the DT holds each LDO at the one voltage
    stock gives it. Main camera: LDO2 1.05 V VDIG, LDO4 2.8 V VANA, LDO5
    2.8 V focus, LDO7 1.8 V VIO (every sensor's VIO and the EEPROM's).
    Its vin1 is PM6125 S6, held at its stock 1352 mV. A PM8008 that stock's
    DT also lists does not answer (-107) and isn't needed.
  - **Control bus (0047).** The CCI (one controller at 0x5c1b000, two
    masters at 1 MHz, stock's "fast mode plus") is the QCM2290 one. Its
    pull-ups are on LDO7: while that is off, SDA and SCL read low, and the
    master hung on its next transfer, about one time in three, until a
    reboot. The fix is a `vbus-supply` per master, kept on while the
    controller is in use. Around it, as downstream, the pins go to their
    sleep state (pull-down) while suspended, and the controller is reset
    on every resume. After the fix: no hang in 105 off/on cycles of the
    rail, and 5 identical full EEPROM reads. CCI master 1 isn't used yet:
    its pins (gpio29/30) carry the flash LED's bit-banged bus (Flashlight,
    §7). That bus's pull-ups are on LDO7 too (stock gives the flash
    `cam_vio`). Before the camera work nothing switched the PMIC, so LDO7
    happened to stay on. Once its driver turned it off, the torch failed
    with -ENXIO. The torch driver now powers LDO7 itself, in the vendor's
    flash sequence: VIO, gpio93, gpio85, 1 ms apart, and the reverse
    order going off (0054).
  - **Sensor (0048, 0049).** The Linaro `s5kjn1` driver (4080x3072 at 30
    fps and 8160x6144 at 10 fps, RAW10 GRBG, 4 lanes at 700 MHz) works with
    two changes: it powers up and down in the order of the vendor's module
    data, and its crop rectangle had the width as its height (4080x4080).
    Test patterns: 1 solid black, 2 colour bars, 3 fade, 4 PN9. The sensor
    also sends a second stream (VC 1, data type 0x3b, probably the phase
    detection data), which the CSID ignores. Black level: 64 (10-bit). The
    image comes out rotated by 90° (`rotation = <90>`) and not mirrored.
    The EEPROM (at24, read-only) holds the module's factory calibration:
    **never commit a dump of it**.
  - **CAMSS (0050–0052).** Stock's TFE530/CSID530 have the register layout
    of mainline's QCM2290 TFE/CSID (`vfe-340`, `csid-340`). Stock maps
    the TFE at its CSID's base, so stock TFE offsets are mainline's plus
    0x1000. The interrupts and SMMU SID (0x400) match too. SM6225 adds a
    third CSIPHY (0x5c56000), CSID and TFE (0x5c7c000/0x5c7d000), and
    stock's PHYs are 0x2000 apart. The new `qcom,sm6225-camss` data uses:
    - the CSIPHY lane settings of camera-bengal's v1.2.1 2-phase table,
      and its common reset (0x03 for 1 ms, then 0x02);
    - stock's clock levels and PHY supply loads (L4A and L18A; stock reads
      only the first three values of `rgltr-load-current`);
    - **the CPAS clocks**, which nothing else sets: top AHB at 80 MHz, and
      camnoc AXI at 150 MHz, stock's floor while a camera streams
      (`camnoc-axi-min-ib-bw` = 3 GB/s over the 32-byte camnoc, rounded
      up to the next level). At the 19.2 MHz they had, every frame failed
      with "Input data violation" (RDI0 CCIF violation in the CSID, CAMIF
      violation in the TFE), while the CSID counted the packets without
      ECC or CRC errors.

    Also fixed: gcc-sm6225's PHY timer clocks had GPLL0 (600 MHz) as their
    "GPLL0 out even" parent. The hardware ran at 300 MHz, but camss
    computed the PHY settle count from 600 MHz (0050). PM6125 L4 (USB, UFS
    and CSI PHYs) now has stock's 880 mV minimum, which its PHY consumers
    ask for (0053).
  - **Userspace.** libcamera's simple pipeline with the software ISP finds
    the camera ("Internal back camera" in `cam -l`). PipeWire's libcamera
    monitor (`pipewire-spa-libcamera`, pulled in by postmarketos-base-ui)
    shows it as "Built-in Back Camera", and Snapshot uses it. The user's
    session gets access to `/dev/media*`, `/dev/video*` and `/dev/udmabuf`
    from elogind's `70-uaccess.rules`; no `video` group is needed. The
    software ISP needs `CONFIG_UDMABUF=y` for its buffers (the DMA heaps
    are root-only). udmabuf's default 64 MB limit is too small for
    `cam`'s default full-resolution stream (8160x6144 ABGR, 200 MB:
    EINVAL). Smaller streams work: 1080p, and 720p at a steady 30 fps with
    the CPU about 95 % idle. 4080x3072 runs at 10 fps, because libcamera
    then picks the full-resolution sensor mode. The 12 raw camss video nodes also show
    up in PipeWire as "Qualcomm Camera Subsystem" devices without sources;
    Snapshot doesn't offer them.
  - **Image quality.** Libcamera has no data for the s5kjn1: no camera
    sensor helper (black level, gain model), no static properties (sensor
    delays), and pmOS ships no tuning file for the software ISP. So it runs
    on generic defaults, and libcamera logs warnings about all of it. The
    software ISP also has no noise reduction. In a dark room, auto-exposure
    went to its limits: 33 ms, the most at 30 fps, and 64× analogue gain,
    the control's maximum (stock's sensor library allows 64× in one of its
    modes and 16× in the others). The preview was then grainy with colour noise, but orientation and colours
    were right. Better: an s5kjn1 sensor helper and properties in
    libcamera (gain = register / 32, black level 64), a tuning file
    (stock's colour data is in its tuning blob), and lower frame rates in
    the dark.
  - **Raw capture, for testing** (as root, `media-ctl`/`v4l2-ctl` from
    v4l-utils):

    ```sh
    F="SGRBG10_1X10/4080x3072 field:none"
    media-ctl -d /dev/media0 -r
    media-ctl -d /dev/media0 -l '"msm_csiphy0":1->"msm_csid0":0[1],"msm_csid0":1->"msm_vfe0_rdi0":0[1]'
    media-ctl -d /dev/media0 -V "\"s5kjn1 4-0056\":0[fmt:$F],\"msm_csiphy0\":0[fmt:$F],\"msm_csid0\":0[fmt:$F],\"msm_vfe0_rdi0\":0[fmt:$F]"
    v4l2-ctl -d $(media-ctl -d /dev/media0 -e "s5kjn1 4-0056") -c test_pattern=2   # colour bars; 0 = camera
    V=$(media-ctl -d /dev/media0 -e msm_vfe0_video0)
    v4l2-ctl -d $V --set-fmt-video=width=4080,height=3072,pixelformat=pgAA
    v4l2-ctl -d $V --stream-mmap=4 --stream-count=5 --stream-to=/tmp/frames.raw
    ```

    Each frame is 15679488 bytes (5104 bytes per line, MIPI RAW10). Frames
    show the room: keep them out of the repo.

## 4. Repository layout

```
README.md                         quick start
docs/PORTING.md                   this document
pmaports/linux-motorola-hawao/    kernel APKBUILD, patches, config
pmaports/device-motorola-hawao/   deviceinfo, kernel-cmdline.conf, dtbo.dts/.img, UCM, PulseAudio
pmaports/temp/                    patched upstream packages (callaudiod, gmobile, logbookd)
kernel/sm6225-motorola-hawao.dts  the device tree (also inside patch 0002)
kernel/patches/                   patches against sm6225-mainline linux-v.7.2.1 @ f5a976a8
tools/setup-pmaports.sh           copy the packages into a pmaports checkout
tools/build-nura.sh               build + install + export with pmbootstrap
tools/update-phone.sh             build the packages and sideload them onto the running phone
tools/flash-slot-a.sh             flash slot A (optionally rootfs to userdata)
tools/debug-initramfs/            RAM-only busybox system with USB NCM + telnet
tools/telnet-run.py               run a command on the debug system from the host
tools/psci-off/off.S              bare "power off" payload to test the boot chain
tools/fdt2dts.py                  FDT dumper that copes with NOP tags
tools/fw/make-firmware-pkg.sh     firmware-motorola-hawao(-sensors) from your firmware dump
tools/fw/extract-sensors.sh       sensor config + calibration from vendor/persist images
```

Kernel source: <https://gitlab.nura.eco/sm6225-mainline/kernels/linux-v.7.2.1>,
commit `f5a976a8334c7563137352eaafe8d49a2a3b8c6a`. Develop with:
`git apply kernel/patches/*.patch`, copy the config to `.config`, then
`make ARCH=arm64 LLVM=1 DTC_FLAGS=-@ Image dtbs`.

## 5. Building and flashing

```sh
tools/setup-pmaports.sh            # once: copy packages into your pmaports checkout
pmbootstrap init                   # device: motorola-hawao
pmbootstrap config service_manager openrc
pmbootstrap config boot_size 512
tools/nura-install.sh              # build, install, flash; wipes userdata
tools/update-phone.sh              # later: update the running phone, no wipe
```

The port uses **OpenRC** (`pmbootstrap config service_manager openrc`).
Phosh supports both init systems; as of 2026-11 the systemd extra repo's
`systemd`/`systemd-udevd` 262.2-r0 still ship pre-bin-merge `/bin` and `/sbin`
symlinks that clash with the merged rootfs ("failed to commit usr/bin/udevadm"),
so a systemd install aborts. `boot_size` must be 512 MiB.

`nura-install.sh` flashes slot A's boot, vendor_boot (with empty AVB footers),
vbmeta and dtbo from the bootloader, then switches to slot B, enters
LineageOS recovery's fastbootd, runs `pmbootstrap flasher flash_rootfs`
there, and switches back to slot A (§2, items 6 and 7).
`tools/flash-slot-a.sh [--rootfs]` does the same from `pmbootstrap export`
output.

## 6. Debugging toolbox

* **ABL log from LineageOS**: the bootloader logs every boot cycle to the
  `logfs` partition:
  `adb exec-out 'dd if=/dev/block/by-name/logfs bs=1M' | strings | less`
  and search for `Boot Cycle :`. This is how every ABL problem above was found.
* **Checkpoint power-off**: a kernel that calls PSCI SYSTEM_OFF
  (`x0 = 0x84000008; smc #0`) at a chosen point → phone shows the charging
  screen if that point was reached. Used to bisect early boot without any
  display or serial.
* **Debug initramfs** (`tools/debug-initramfs/`): Alpine `busybox-static` + `busybox-extras`
  (telnetd/udhcpd) + musl loader. Exposes USB NCM, phone = 172.16.42.1, telnet
  port 23 (`tools/telnet-run.py "dmesg"`). The host may need `sudo ip addr add 172.16.42.2/16 dev <usb-if>`.
  From the shell you can `wget` new images from an HTTP server on the host and
  `dd` them to `/dev/sdd16` (boot_a) / `/dev/sdd18` (vendor_boot_a), then
  `reboot -f` — no button presses needed.
* **pstore/ramoops** at 0xaf000000 works once the kernel boots (read it from
  `/sys/fs/pstore` after a warm reboot).
* **Recovery from loops/EDL**: hold Vol-Down + Power until fastboot appears.
  After repeated slot-A failures the firmware enters plain EDL (USB 05c6:9008,
  expects a signed programmer — no RAM dump available), not the LineageOS
  fallback.
* Mainline "reboot to bootloader" is not honoured by ABL (normal reboot).

## 7. Hardware status

| Feature | Status | Notes |
|---|---|---|
| Boot, SMP, UFS | ✅ | all 8 cores, all UFS LUNs |
| Display | ✅ MSM DPU + DSI | VTDR6110C panel driver, brightness via backlight class (§3) |
| Framebuffer console | ✅ | fbcon + penguins, via CMDLINE_EXTEND |
| USB (gadget) | ✅ | NCM networking, peripheral mode forced |
| Touchscreen | ✅ | `edt-ft5x06` with stock FocalTech frame handling (patch 0009), on par with Android |
| Volume / power keys | ✅ | gpio-keys + PM6125 PON |
| SD card | 🟡 | controller + CD gpio probe, untested with a card |
| GPU (Adreno 610) | ✅ | same DRM device as the display |
| WiFi (WCN3988) | ✅ | 2.4 + 5 GHz; MAC is random until bootmac runs (§3) |
| Bluetooth (WCN3950) | ✅ | hci_qca on uart3 (cmbtfw13/cmnv13), host-side IBS sleep off (patch 0020, `qcom,no-host-sleep`), UART interrupt kept handled while suspending (patch 0038); scan works, pairing/audio untested |
| Modem | 🟡 | registers on LTE with the SIM in slot 1 once the unit info is in SMEM (patch 0028, §3); SIM session via `msm-modem-uim-selection`, SIM-lock data via `hawao-modem-rfs` (§3); GLINK reopen fix (patch 0018); AT ports ignored by MM (udev rule). Calls on 3G and 2G, outgoing and incoming: earpiece, loudspeaker, microphone and mute work (patches 0029, 0039, `q6voiced`, callaudiod fork, §3); headphones work, also plugged in or pulled out during a call (§8); the volume keys do not change the call volume (§8). Receiving SMS works (one arrived on #37, by the user); sending SMS, mobile data and VoLTE untested; VoWiFi would need the modem's IWLAN path, which nothing on Linux drives. Restarting the modem resets the phone (IPA) |
| Battery level | ✅ | SM5602 fuel gauge (patch 0005): Android configured it, the driver loads the battery model only if the gauge lost it. `voltage_ocv` read wrong before r32 (used the voltage format); charging doesn't use it |
| Charging | ✅ | SGM41542 via `bq256xx` (patch 0006) with Motorola's policy: temperature zones, full and recharge, input limit by adapter type (SGM7220 via tusb320, patch 0014), detected before USB starts (patch 0037); only under supervision (§3). At most 1 A, 5 V only. Open tests: §8 |
| Watchdog | ✅ | the stock kernel's driver (patch 0036); a deliberate CPU hang reset the phone; kept in deep sleep |
| Audio: speaker + earpiece | ✅ | AW88261 amps on primary MI2S (patches 0010, 0011, 0045, §3); UCM in device-motorola-hawao: Speaker = both amps (stereo); the earpiece (top amp only) plays calls only, as stock |
| Audio: headphone jack | ✅ | WCD9370 on SoundWire behind the RX macro, jack detection works (also while the audio buses are idle since kernel r33, §3), PulseAudio switches automatically (also after calls since device r20 / callaudiod r2), no pops since kernel r34 (§3) |
| Audio: mics | 🟡 | bottom + top mic work (patch 0019, stock TX port map), in the UCM; the headset mic is detected but records silence |
| Vibrator | ✅ | `gpio-vibrator` on gpio25 (stock 2.6 V motor supply); feedbackd uses it |
| Flashlight | ✅ | OCP81373 (LM3644 layout) on bit-banged CCI1 (i2c-gpio, gpio29/30), new torch driver (patch 0021), `white:torch` up to ~200 mA; Phosh toggle works. Powers the cameras' VIO (LDO7), which carries the bus's pull-ups, while on (patch 0054, §3) |
| Suspend (deep) | ⚠️ | suspend/resume works, RTC + power key wake via the MPM (patches 0022–0027); USB and audio survive, Bluetooth and the modem: see §8. The SoC never reaches XO shutdown/VDD min yet (`qcom_stats` vlow/vmin = 0). The ADSP sleeps once hexagonrpcd serves the sensor config (§3, Sensors), but APSS never votes XO off even in suspend (`XO shutdown count` 0); MPSS state unknown. Sleep used to crash the ADSP (sensors, sound card): fixed by patch 0034. Connecting the cable during sleep could hang the USB glue: patch 0035 |
| USB host / OTG | ❌ | peripheral mode forced |
| NFC | ❌ | Samsung sec-nfc (N5) on I²C |
| Waydroid | ✅ | kernel r24: binder, PSI, NAT, Android policy routing (`pmb:kconfigcheck-waydroid`); Android boots, renders on the GPU (Mesa) and has internet; `waydroid` installed by hand ([INSTALL-PMOS.md §7](INSTALL-PMOS.md#7-optional-waydroid)) |
| Sensors | ✅ | ADSP SSC via hexagonrpcd + libssc (§3): accelerometer (auto-rotate), proximity, light, compass in iio-sensor-proxy; gyro untested |
| Main camera | 🟡 | Samsung S5KJN1 through CAMSS (patches 0046–0054, §3): RAW10 4080x3072 at 30 fps; Snapshot shows it through libcamera's software ISP and PipeWire: photos, and video with sound. No autofocus (the DW9800V isn't set up); untuned image, grainy in low light; no flash in photos |
| Front, wide and macro cameras | ❌ | Hi1634Q, S5K4H7 and GC02M1 have no mainline driver (§3) |
| Fingerprint (Egistec) | ❌ | |

## 8. Still to test

What was only simulated, only built, or not seen on the phone yet. Last
tested kernel: 7.2.1 #38, the package r37 (the main camera and the torch,
below); before it #92, the same sources installed with
`tools/dev/kdev.sh`, and #37, the package r36. Earlier: #85, the r33 sources (headphone jack: plugs
while the buses were idle and while awake, playback switching), and #33,
the package r32 (the calls ran on #84: the r31 sources plus test-only
prints).

Charging, tested on the phone with kernels #76 to #80 and with #32 (package
r31; r32 only fixes the gauge's `voltage_ocv`):

* PC (SDP, 500 mA): 94 → 100 % (#76) and 95 → 100 % (#32), stopped at 100 %
  below 243 mA (209 mA), 4.456 V at most;
* wall charger (DCP, 2 A input) from 83 %: 0.97 A until the battery reached
  4.45 V after about 5 minutes, then tapering to 0.46 A at 92 % in 26 minutes;
  from 92 % again: full after 37 minutes, stopped at 100 % and 236 mA. 4.457 V
  at most, 22 to 28 °C, no faults. Earlier recorders read the chip's fault
  register, which clears on read; this one doesn't;
* switched off: plugging in a charger turns the phone on. ABL boots in
  charger mode (`androidboot.mode=charger`), postmarketOS boots as usual (it
  has no charging screen) and the driver took over 0.9 s after the kernel
  started;
* adapter detection: 5 PC and 6 wall charger plug-ins right, booting on
  either, unplug and bad contacts; woken from deep sleep by a wall charger
  after 14 s (DCP, 2 A) and by a PC after 61 s (SDP, 500 mA, USB after the
  detection) with #80.

Not yet:

* a long phase at 1 A (from about 50 %); overnight;
* starting again at 98 % while connected (simulated only);
* longer sleeps with a charger connected;
* Type-C sources with 1.5 A and 3 A, CDP ports, hubs and other PCs;
  many more plug-ins, then drop the "stays at 500 mA" rule (§3);
* the temperature limits: simulated only, never to be tried by heating or
  cooling the battery;
* a gauge that lost its setup (flat battery): simulated only.

Calls and modem (needs the SIM in):

Tested on #84 with the call profile and the callaudiod fork installed by
hand, by the user, who reports that everything tried works: three calls (two
outgoing on 3G, 8 s and 5 s; one incoming on 2G, 72 s), earpiece and
loudspeaker, switching between them, mute and unmute. The phone's log agrees:
each button set the controls it should, without a kernel error. With #82 and
the routes set by hand, earlier calls on the earpiece worked both ways.

Headphones in calls (device r21 and callaudiod r3 installed by hand): on
#87, two calls that started with them plugged in played on them all the way.
On #89 (kernel r35 sources, installed with `kdev.sh`), by the user, all
passed: media on the speaker; a call on the earpiece, loudspeaker and back;
headphones plugged in during that call (the call moved to them) and pulled
out again (back on the earpiece). The log agrees: no amp start failure. Not
yet:

* the loudspeaker switched while muted, during a call (tried without one, the
  DSP and the controls stayed muted);
* a long call; a call held, or a second one; a call over sleep;
* headphones in a call: the mic wasn't checked explicitly with the final
  UCM (earlier versions, same mic route: the other side heard); one pop
  when they are plugged in during a call (§3); a Bluetooth headset;
* the volume keys: the call volume is fixed (earpiece -22.5 dB, loudspeaker
  -15 dB, bottom amp only; stock plays loudspeaker calls on both);
* echo: there is no echo canceller, its stock topology isn't set up;
* the call screen doesn't show a mute or loudspeaker switch that failed, it
  only logs it;
* emergency calls: never tried, and not to be tried;
* after a call in weak signal the modem was searching for minutes;
* PulseAudio lost its socket once after a boot (running, but `pactl` was
  refused), restarting it helped; cause unknown;
* sending an SMS (receiving works, §7), mobile data, VoLTE (81voltd); restarting the modem resets the phone
  (IPA).

Packages: r31 of linux-motorola-hawao, r19 of device-motorola-hawao and r1 of
callaudiod were built with pmbootstrap and installed with `pmbootstrap
sideload`, with all subpackages named. After the reboot: kernel #32 from the
package, q6voiced started at boot, the crash settings active (`panic=5`),
callaudiod r1 running. Not yet with the packages: a call (the calls above ran
on #84, the same sources, installed by hand). Later the package r32 (#33)
was installed with `tools/update-phone.sh`; device r20, callaudiod r2 and
kernel r33 were not installed as packages then. On 2026-11-27 kernel r36
(#37), device r21, callaudiod r3, logbookd r5 and gmobile r1 were installed
with `tools/update-phone.sh`: the main camera and video worked on them
(below). The kernel package r37 (#38) followed, also with
`update-phone.sh`.

Sleep, with the SIM registered (weak signal, RSRP about -120 dBm) and WiFi
connected, through elogind, RTC wake (#81 and #82):

* 15 of 15 sleeps succeeded, Bluetooth up after each. Bluetooth broke once on
  #80 ("irq 127: nobody cared" in its UART while the port was being
  suspended; then -110 on every sleep); patch 0038 makes the handler as the
  vendor's. The bug depends on timing, so this doesn't prove that it is gone;
* ModemManager must run with `--test-quick-suspend-resume`. Without it the
  modem was gone from ModemManager after the first sleep, until a restart.
  pmOS sets it in /etc/conf.d/modemmanager, but NetworkManager started
  ModemManager over D-Bus, without options, before its OpenRC service ran
  (it waits for msm-modem-uim-selection). /etc/conf.d/networkmanager
  (`rc_after`) fixes the order: checked on one boot;
* self-wakes, with the kernel printing the interrupt and the QMI header:
  one sleep ended at once on the ADSP's sensor service (400, message 0x0022,
  every 80 ms). libssc asks for all sensors with delivery "wakeup"
  (`SSC_SUSPEND_MODE_WAKEUP`, hardcoded in ssc_client_send()), so a sensor
  that is in use wakes the phone; normally none is with the screen off. One
  ended after 27 s on a request of the modem to rmtfs (14, message 3,
  probably RW_IOVEC, its storage), one earlier (12 s, #81) on the modem's
  GLINK interrupt, message not recorded;
* open: the modem lost LTE in two of the sleeps and stayed in "searching",
  once for about 3 minutes, once for at least 13: only a forbidden 3G network
  of another operator is found ("registration-denied"). It also happened
  right after boot and PIN, before any sleep, and toggling something on the
  phone brought LTE back, so it may be the weak signal. Next: leave the
  phone awake in the same place and see if it drops LTE as well;
* not done: a libssc that doesn't let the accelerometer wake the phone (as
  stock: delivery without wakeup, except proximity).

Main camera, tested on #91 (the r36 sources, installed with `kdev.sh`),
then with the package r36 (#37):

* raw capture (§3): the sensor's colour bars came through intact, and
  camera frames at 4080x3072, 30 fps, without ECC or CRC errors or
  violations;
* libcamera: `cam -l` lists the camera; streams at 4080x3072 (10 fps),
  1080p and 720p (30 fps);
* Snapshot, by the user: the preview shows the camera, the right way up;
  "a bit grainy with some RGB noise" in a dark room (§3, image quality).
  On #91, Snapshot only saw the camera after PipeWire and WirePlumber were
  restarted. On the normal boots since, PipeWire had it from login (#37:
  the user recorded a video; #92: checked with `wpctl status`), so it was
  most likely a root test capture holding the camera;
* package r36 (#37), by the user: a video recorded in Snapshot, with
  sound, and photos;
* the torch (#92, the r37 sources), by the user with the Phosh toggle:
  "working perfectly". `cam_ldo7` goes on with the torch and off after it;
* package r37 (#38), by the user: the camera and the torch work.

Not yet: daylight; a camera running
for a long time (temperature); the camera over sleep and resume;
autofocus; the flash in photos; the torch while a camera runs (they share
LDO7; asked for, not reported separately); the other three cameras.

Main camera, to do (it is usable as it is):

* image quality: libcamera data for the s5kjn1 (a camera sensor helper
  with the gain model and black level 64, and static properties with the
  sensor delays), then a tuning file for the software ISP, ideally with
  stock's colour data;
* autofocus: the DW9800V on CCI master 0, powered from LDO5. Mainline's
  `dw9719` driver covers similar Dongwoon parts. First check whether
  libcamera's software ISP has an autofocus algorithm; without one there
  would only be manual focus.

Other: headset mic (records silence), SD card, Bluetooth pairing and audio,
gyro, SoC power collapse in suspend. Not started: the front, wide and macro
cameras, fingerprint, NFC, USB host.

Charging, to do (until then it stays as it is: at most 1 A into the battery,
5 V only, which is the safe side):

* thermal limiting as stock: the charger's cooling levels
  (`mmi,thermal-mitigation`: 3.5, 3.0, 2.8, 2.5, 2.0, 1.5, 1.2, 0.9, 0.6 and
  0.3 A) and the rules that pick one from the phone's temperatures, probably in
  Android's thermal configuration on the vendor partition (to be read from
  the vendor backup first);
* after that, stock's battery current: up to 4 A (`mmi,max-fcc-ma`). On a
  5 V 2 A charger that is about 2 A, limited by the 10 W input, so roughly
  twice as fast below 85 %; above that the 4.45 V limit keeps the current
  under 1 A anyway;
* then 9 V fast charging (QC, `mmi,hvdcp-power-max`, 18 W).
