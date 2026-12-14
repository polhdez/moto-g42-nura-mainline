# Mainline Linux / postmarketOS (Nura) for the Motorola Moto G42 (hawao)

Port of postmarketOS (Nura) with a **mainline** kernel to the Moto G42
(XT2233-x, Qualcomm SM6225 "khaje"), based on the
[sm6225-mainline](https://gitlab.nura.eco/sm6225-mainline) kernel fork (Linux 7.2.1).

It installs the standard pmbootstrap way and runs Phosh. The display runs
on the mainline MSM display driver with a panel driver for its Visionox AMOLED,
and USB networking is up. postmarketOS lives on slot A; slot B
keeps LineageOS's boot partitions, because its recovery's fastbootd is the only
way to write userdata on this phone.

> ⚠️ Experimental. Flashing the rootfs wipes Android's userdata. You need an
> unlocked bootloader. If slot A keeps failing, the phone drops to Qualcomm
> EDL; hold **Vol-Down + Power** to get back to fastboot.

## Quick start

Requirements: `pmbootstrap` ≥ 3.11, `fastboot`, `avbtool`, a pmaports checkout, and a
dump of the phone's firmware partitions and sensor files (see
`tools/fw/make-firmware-pkg.sh` and `tools/fw/extract-sensors.sh`).

```sh
git clone <this repo> hawao-mainline && cd hawao-mainline
tools/fw/make-firmware-pkg.sh <fw-dump> /path/to/pmaports  # firmware from YOUR phone
tools/setup-pmaports.sh /path/to/pmaports   # copy the packages in
pmbootstrap init                           # device: motorola-hawao, pick a UI
pmbootstrap config service_manager openrc  # see docs/PORTING.md §5
pmbootstrap config boot_size 512
tools/nura-install.sh                      # build, install, flash (wipes userdata)
```

Back to Android: `fastboot --set-active=b && fastboot reboot`.

## Why it isn't a standard port

Motorola's bootloader (MBM-3.0 ABL) has several undocumented requirements:

- The stock Motorola arguments must be in the vendor_boot cmdline.
- The DTB root must mirror the stock khaje base DTB.
- dtbo must contain an overlay that applies to our DTB.
- The kernel must be a flat `Image`.

The kernel also needed two fixes: the firmware carveouts sit at different
addresses than in the fork, and the cmdline needed an override because ABL
rewrites `console=` to `console=null`. All of this is in
**[docs/PORTING.md](docs/PORTING.md)**, together with the debugging techniques
used to find it: reading ABL's own log from `logfs`, PSCI power-off
checkpoints, and a RAM-only telnet debug system.

## Status

| Working | Not yet |
|---|---|
| Boot, 8 CPUs, UFS, USB gadget (NCM), display (MDSS/DSI, Visionox panel, brightness), fbcon, touch, keys, Phosh, GPU (Adreno 610), WiFi, battery level, charging (Motorola's policy, at most 1 A, under supervision), speaker + earpiece, headphone jack, bottom + top mics, calls on 3G/2G, receiving SMS, vibrator, flashlight, sensors, main camera (Snapshot, no autofocus), suspend (without SoC power collapse), Waydroid | Sending SMS, mobile data and Bluetooth audio (untested), VoLTE, VoWiFi, headset mic, headphones in calls, charging above 1 A, USB host, NFC, front, wide and macro cameras, fingerprint |

See the table in [docs/PORTING.md](docs/PORTING.md#7-hardware-status).

## Contents

- `pmaports/`: the `linux-motorola-hawao` and `device-motorola-hawao` packages, and
  `input-boost` (faster clocks while the phone is touched)
- `kernel/`: the DTS and the patches against the fork
- `tools/`: build and flash scripts, the debug initramfs, small helpers
- `docs/INSTALL.md`: building everything and installing on a fresh phone, step by step
- `docs/PORTING.md`: everything learned
- `docs/WORKFLOW.md`: the dev loop (`tools/dev/kdev.sh`) and the roadmap for WiFi, BT, panel, GPU, charging, modem, audio

## License

The kernel patches and DTS are GPL-2.0 (DTS: GPL-2.0+ OR BSD-3-Clause), the
packaging is MIT, and the tools are MIT.
