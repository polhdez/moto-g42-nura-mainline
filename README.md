# Mainline Linux for the Motorola Moto G42 (hawao)

Mainline Linux on the Moto G42 (XT2233-x, Qualcomm SM6225 "khaje"), running
**postmarketOS** (Phosh) or **Denial OS** (Arch Linux ARM with the Denial
compositor). The kernel is [linux-perpetua](https://github.com/polhdez/linux-perpetua)'s
hawao branch, Linux 7.3. The port began on the
[sm6225-mainline](https://gitlab.nura.eco/sm6225-mainline) fork (7.2.1), and
`kernel/` keeps those patches for reference.

> ⚠️ Experimental. Installing wipes Android's userdata, and you need an
> unlocked bootloader. Both systems boot from slot A. **Never boot Android
> or LineageOS afterwards**: it formats userdata. Hold **Vol-Down + Power**
> from power-off to reach fastboot.

## Install

- **postmarketOS:** [docs/INSTALL-PMOS.md](docs/INSTALL-PMOS.md). pmbootstrap
  with this repository's packages. It needs LineageOS recovery on slot B to
  write userdata.
- **Denial OS:** [docs/INSTALL-DENIAL.md](docs/INSTALL-DENIAL.md). You build
  the kernel and boot images with phonewave, then install a Denial release
  through its own installer. The first install goes over the pmOS one.

Quick start (postmarketOS):

```sh
git clone https://github.com/polhdez/moto-g42-nura-mainline hawao-mainline && cd hawao-mainline
tools/fw/make-firmware-pkg.sh <fw-dump> /path/to/pmaports  # firmware from YOUR phone
tools/setup-pmaports.sh /path/to/pmaports   # copy the packages in
pmbootstrap init                           # device: motorola-hawao, UI: phosh
pmbootstrap config service_manager openrc
pmbootstrap config boot_size 512
tools/nura-install.sh                      # build, install, flash (wipes userdata)
```

## What we found

| Document | About |
|---|---|
| [docs/PORTING.md](docs/PORTING.md) | the bootloader's requirements, every DTS and driver fix, the debugging toolbox, hardware status |
| [docs/perpetua/record.md](docs/perpetua/record.md) | the move to linux-perpetua: partition hashes, boot chain, FDT handoff, each bring-up step |
| [docs/perpetua/gtk-perf.md](docs/perpetua/gtk-perf.md) | why apps started slowly and what fixed it: the Spectre-v4 firmware call on every kernel entry (`ssbd=force-on`), CPU→DDR votes, launch boosts. GTK/libadwaita compared with x86 |
| [docs/perpetua/stock-perf.md](docs/perpetua/stock-perf.md) | stock Android's CPU, GPU and boost tuning, and what was ported |
| [docs/perpetua/record.md, charging](docs/perpetua/record.md#charging-review) | the charging policy compared with Motorola's code |
| [docs/WORKFLOW.md](docs/WORKFLOW.md) | the old development loop on the fork (`tools/dev/kdev.sh`) |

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
| Boot, 8 CPUs, UFS, USB gadget (NCM), display (MDSS/DSI, Visionox panel, brightness), fbcon, touch, keys, Phosh, GPU (Adreno 610), WiFi, battery level, charging (Motorola's policy, at most 1 A, under supervision), speaker + earpiece, headphone jack (also in calls), bottom + top mics, calls on 3G/2G, receiving SMS, vibrator, flashlight, sensors, main camera (Snapshot, no autofocus), suspend (without SoC power collapse), Waydroid | Sending SMS, mobile data and Bluetooth audio (untested), VoLTE, VoWiFi, headset mic, charging above 1 A, USB host, NFC, front, wide and macro cameras, fingerprint |

See the table in [docs/PORTING.md](docs/PORTING.md#7-hardware-status).

## Contents

- `pmaports/`: the `linux-motorola-hawao` and `device-motorola-hawao` packages, and
  `input-boost` (faster clocks while the phone is touched)
- `kernel/`: the DTS and the patches against the sm6225-mainline fork (historical; the kernel is now linux-perpetua)
- `tools/`: build and flash scripts, the debug initramfs, small helpers;
  `tools/gtk-perf/` the launch-time measuring scripts
- `docs/INSTALL-PMOS.md`: postmarketOS from scratch, step by step
- `docs/INSTALL-DENIAL.md`: Denial OS from scratch (kernel, phonewave boot images, release)

## License

The kernel patches and DTS are GPL-2.0 (DTS: GPL-2.0+ OR BSD-3-Clause), the
packaging is MIT, and the tools are MIT.
