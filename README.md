# Mainline Linux / postmarketOS (Nura) for the Motorola Moto G42 (hawao)

Port of postmarketOS (Nura) with a **mainline** kernel to the Moto G42
(XT2233-x, Qualcomm SM6225 "khaje"), based on the
[sm6225-mainline](https://gitlab.nura.eco/sm6225-mainline) kernel fork (Linux 7.2.1).

It boots to userspace, the display works through simpledrm with a framebuffer
console on screen, and USB networking is up. Android/LineageOS keeps running from
slot B, and postmarketOS lives on slot A.

> ⚠️ Experimental. Flashing the rootfs wipes Android's userdata. You need an
> unlocked bootloader. If slot A keeps failing, the phone drops to Qualcomm
> EDL; hold **Vol-Down + Power** to get back to fastboot.

## Quick start

Requirements: `pmbootstrap` ≥ 3.11, `fastboot`, `avbtool`, a pmaports checkout.

```sh
git clone <this repo> hawao-mainline && cd hawao-mainline
tools/setup-pmaports.sh /path/to/pmaports   # copy the two packages in
pmbootstrap init                           # device: motorola-hawao, pick a UI
tools/build-nura.sh                        # build, install, export

# phone: hold Vol-Down + Power → fastboot
tools/flash-slot-a.sh --rootfs             # slot A + userdata (asks before wiping)
fastboot reboot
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
| Boot, 8 CPUs, UFS, USB gadget (NCM), simpledrm display, fbcon, touch (probes), vol-up | panel driver/MDSS, GPU, WiFi/BT, modem, charging/battery drivers, audio, power/vol-down keys, cameras |

See the table in [docs/PORTING.md](docs/PORTING.md#7-hardware-status).

## Contents

- `pmaports/`: the `linux-motorola-hawao` and `device-motorola-hawao` packages
- `kernel/`: the DTS and the patches against the fork
- `tools/`: build and flash scripts, the debug initramfs, small helpers
- `docs/PORTING.md`: everything learned

## License

The kernel patches and DTS are GPL-2.0 (DTS: GPL-2.0+ OR BSD-3-Clause), the
packaging is MIT, and the tools are MIT.
