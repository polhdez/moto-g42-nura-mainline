# Installing postmarketOS on a Moto G42

From a phone with Android and a PC with nothing on it, to postmarketOS
(Phosh) on the Moto G42 (hawao). Everything is built from this repository
with pmbootstrap, from the packages in `pmaports/`. None of the development
setup is involved: no `tools/dev/kdev.sh`, no debug kernel options, no DIAG
capture, no extra logging. For Denial OS, see
[INSTALL-DENIAL.md](INSTALL-DENIAL.md).

## How it fits together

| Package | What |
|---|---|
| `linux-motorola-hawao` | the kernel: [linux-perpetua](https://github.com/polhdez/linux-perpetua)'s hawao branch, downloaded as the tag in `_tag` (now `hawao/v7.3-r2`), with the config that tag's `devices/config hawao` writes. Kernel changes go to linux-perpetua; a new tag and a `_tag` bump bring them here. |
| `device-motorola-hawao` | deviceinfo, the `dtbo` overlay, the vendor command line, UCM, udev rules, the modem/sensor/call services (`-openrc` and `-systemd` subpackages), tuned profiles |
| `firmware-motorola-hawao` | the firmware, generated from **your** phone's dump (§2) |
| `input-boost` | the touch boost (stock's input boost) |
| `temp/logbookd`, `temp/gmobile`, `temp/callaudiod` | patched upstream packages, until their fixes land |

The boot chain is the one Motorola's bootloader (ABL) accepts. `boot_a`
holds only the flat kernel. `vendor_boot_a` holds the initramfs, the
command line and a loader device tree with the `qcom,khaje` root that ABL
looks for. `dtbo_a` holds an overlay that has to apply to that tree
([PORTING.md §2](PORTING.md)). The kernel then boots its own built-in tree
(FDT handoff).

The packaged kernel (`hawao/v7.3-r2`) doesn't yet have the two kernel
performance fixes found on Denial ([perpetua/gtk-perf.md](perpetua/gtk-perf.md)):
`ssbd=force-on` and the CPU→DDR votes. They arrive with the next tag.

> ⚠️ Installing **wipes Android's userdata** (everything stored on the phone).
> postmarketOS goes on slot A. Slot B keeps LineageOS's boot partitions, because
> LineageOS recovery's fastbootd is the only way to write userdata on this phone.
> **Never boot LineageOS normally afterwards:** it would format userdata, and
> with it postmarketOS.

## 1. What you need

**On the PC**
- `pmbootstrap` 3.11 or newer, `fastboot` and `avbtool` (Fedora:
  `android-tools`), `git`, `python3`
- a [pmaports](https://gitlab.postmarketos.org/postmarketOS/pmaports) checkout:
  `git clone https://gitlab.postmarketos.org/postmarketOS/pmaports.git`
- this repository: `git clone https://github.com/polhdez/moto-g42-nura-mainline hawao-mainline`

**On the phone**
- an **unlocked bootloader**
- **LineageOS on slot B.** pmbootstrap writes the rootfs through its recovery's
  fastbootd: Motorola's bootloader refuses `fastboot flash userdata`.
- a **backup of the phone's own partitions**, at least `persist`, `modemst1`,
  `modemst2` and `fsg`. They hold the IMEI, calibration and the modem's
  file system, they can't be downloaded anywhere else, and they belong to this
  phone only. Keep the backup private and out of git.

**A dump of the phone's firmware.** The firmware is proprietary and isn't in this
repository. It comes from your phone:

| Into `<dump-dir>/` | From |
|---|---|
| `firmware_mnt/` | `/vendor/firmware_mnt` (the modem partition) |
| `dsp/` | `/vendor/dsp` |
| `bt_firmware/` | `/vendor/bt_firmware` |
| `firmware/` | `/vendor/firmware` |
| `sensors/` | sensor configuration and this phone's sensor calibration |

From a running, rooted Android:

```sh
adb root
for d in firmware_mnt dsp bt_firmware firmware; do adb pull /vendor/$d <dump-dir>/$d; done
```

If there is no Android to pull from, fill `sensors/` from partition images with
`tools/fw/extract-sensors.sh <vendor.img> <persist.img> <dump-dir>`. The header
of `tools/fw/make-firmware-pkg.sh` lists the exact files.

## 2. Put the packages into pmaports

```sh
cd hawao-mainline
P=/path/to/pmaports

tools/fw/make-firmware-pkg.sh <dump-dir> $P   # firmware-motorola-hawao from YOUR dump
tools/setup-pmaports.sh $P                    # device + kernel packages, temp fixes
```

`make-firmware-pkg.sh` writes `firmware-motorola-hawao` into
`$P/device/testing/` and stops if a file it needs is missing from the dump.
`setup-pmaports.sh` copies `device-motorola-hawao`, `linux-motorola-hawao` and
`input-boost` (the touch boost the device package depends on) into
`$P/device/testing/`. It also copies three patched upstream packages into
`$P/temp/`: `logbookd` and `gmobile`, until their fixes land upstream, and
`callaudiod`, without which the loudspeaker and mute buttons don't work in
calls.

If pmbootstrap complains that it can't find the pmaports directory, add
`--aports $P` to every `pmbootstrap` command below.

## 3. Configure pmbootstrap

```sh
pmbootstrap init
```

| Question | Answer |
|---|---|
| Channel | edge |
| Vendor / device | `motorola` / `hawao` |
| Non-free firmware | yes (it is the package you just generated) |
| User interface | `phosh` |
| Username | your choice |

Then set the two values this phone needs:

```sh
pmbootstrap config service_manager openrc
pmbootstrap config boot_size 512
```

**OpenRC** is the tested choice. The device package also has a `-systemd`
subpackage, with the same services as systemd units, a preset and
NetworkManager ordered after ModemManager. As of 2026-11 a systemd install
aborted, because the systemd extra repository's 262.2-r0 shipped `/bin` and
`/sbin` from before the bin merge ([PORTING.md §5](PORTING.md#5-building-and-flashing)).
A systemd install has not been tested since.

## 4. Build

```sh
pmbootstrap build linux-motorola-hawao
pmbootstrap build firmware-motorola-hawao
pmbootstrap build device-motorola-hawao
pmbootstrap build --arch aarch64 callaudiod
pmbootstrap build --arch aarch64 input-boost
```

`--arch aarch64` is needed for `callaudiod`: pmbootstrap would build it for the
PC otherwise. The kernel downloads the linux-perpetua tag and builds with
clang (`pmb:cross-native`). It takes a while. pmbootstrap asks for your sudo password
for its chroots. `pmbootstrap kconfig check linux-motorola-hawao` should report
no problems: the default options (including `DM_CRYPT` for encryption) and the
Waydroid options.

## 5. Install and flash

```sh
tools/nura-install.sh
```

It runs the builds above again (fast, nothing changed) and
`pmbootstrap install --zap`, which builds the rootfs in a fresh chroot and asks
for the phone user's password. Before flashing, it checks that the boot image
points at the new root filesystem. Then it walks you through the flashing:

1. Put the phone in fastboot: hold **Vol-Down + Power**.
2. It flashes slot A's `boot` and `vendor_boot`, padded with an empty AVB
   footer, then `vbmeta` and `dtbo`.
3. It switches to slot B and reboots into LineageOS recovery's fastbootd. If
   the recovery menu appears instead, choose **Advanced → Enter fastboot**.
4. It writes the rootfs to userdata, switches back to slot A and reboots.

### Encrypted rootfs (LUKS)

To encrypt the root filesystem, add `--fde`:

```sh
tools/nura-install.sh --fde
```

- **Use the script, or copy its arguments.** A plain `pmbootstrap install --fde`
  (3.11.1) picks `postmarketos-base-nofde` as the unlocker and the phone cannot
  unlock its root. The script runs
  `pmbootstrap install --zap --fde --add postmarketos-buffybox-unl0kr`.
- **Switching between encrypted and unencrypted needs `--zap`**, which the script
  always uses. pmbootstrap reuses the rootfs chroot, and a leftover
  `/etc/crypttab` makes the next boot image wait for the old LUKS UUID.
- **During install**, pmbootstrap also asks for a **disk password**, separate
  from the user password. It formats the root partition as LUKS2 with
  `aes-xts-plain64`, which the SM6225's ARMv8 crypto extensions make fast.
  `--cipher` and `--iter-time` are passed through too. A longer iteration time
  makes guessing slower, but also makes every unlock slower.
- **What is encrypted:** the root filesystem, meaning the system and your
  home directory. The small boot partition, and `boot`/`vendor_boot` with the
  kernel and initramfs, stay unencrypted, as on every postmarketOS FDE install.
- **At boot**, the initramfs shows unl0kr's unlock screen with an on-screen
  keyboard. The display, touch and keys are built into the kernel, so they work
  there. Type the password and the boot continues as usual. SSH over USB is
  only available after unlocking.
- **Changing the password later:** find the LUKS partition with `lsblk -f`
  (type `crypto_LUKS`), then run `sudo cryptsetup luksChangeKey /dev/<partition>`.
- **Forget the password and the data is gone.** The only way back is a
  reinstall.
- Requires `linux-motorola-hawao` r25 or newer, which has `DM_CRYPT` built in.
  Tested on a phone with r25: it boots after entering the disk password.
  The unencrypted install was tested with the same release.

### Flashing existing images

Already have the images? `pmbootstrap export` puts them in
`/tmp/postmarketOS-export/`, and `tools/flash-slot-a.sh --rootfs` flashes from
there.

## 6. First boot

- The first boot resizes the rootfs to fill userdata, so give it a minute.
- **SIM:** put it in slot 1. `msm-modem-uim-selection` opens the SIM session
  at boot, and Phosh then asks for the PIN. Registration can take a few
  minutes indoors. `hawao-modem-rfs` lets the modem read its SIM-lock data
  from `persist`, which is mounted read-only and never written
  ([PORTING.md §3](PORTING.md#3-mainline-dts-fixes-needed-for-this-phone)).
- **Calls** work on 3G and 2G: earpiece, the loudspeaker button and the mute
  button, and the headphone jack. The volume keys don't change the call
  volume.
- **USB networking:** `ssh <user>@172.16.42.1` over the USB cable.
- **Bluetooth** gets the phone's real address from the bootloader through the
  kernel. The package's `90-bootmac-bluetooth.rules` keeps bootmac from
  setting a made-up one over it, which left BlueZ without a controller.
- If slot A fails to boot several times, the phone can fall back to EDL or
  LineageOS recovery. Hold **Vol-Down + Power** to get back to fastboot.

### Updating later

With the phone running and on USB (or `--host <its WiFi address>`):

```sh
git pull                    # or your own changes
tools/update-phone.sh       # build, then install on the phone; nothing is wiped
```

It copies the packages into pmaports, builds them, and lists the ones whose
version differs from the phone's. After you confirm, it installs them with
`pmbootstrap sideload`, each with its installed subpackages. A new kernel
writes itself to the running slot: the script saves the old boot images in
`.cache/boot-backups/` first, reads the flash back, and prints the fastboot
commands to go back. It asks before rebooting. `--dry-run` only shows the
list.

## 7. Optional: Waydroid

The kernel already has everything Waydroid needs. On the phone:

```sh
sudo apk add waydroid
sudo rc-update add cgroups default
sudo rc-update add waydroid-container default
sudo rc-service cgroups start
sudo rc-service waydroid-container start
sudo waydroid init          # downloads the Android images; needs ~2.5 GB of space
```

Then open Waydroid from the Phosh app grid.

## 8. What works

See the status table in [PORTING.md §7](PORTING.md#7-hardware-status).
Call audio is work in progress (PORTING.md §8).

## 9. Moving to Denial OS later

The slot A this guide writes (`dtbo_a`, `vbmeta_a`, `vendor_boot_a`) is
what [INSTALL-DENIAL.md](INSTALL-DENIAL.md) builds on. Before you leave
pmOS, read `boot_a` and `vendor_boot_a` back for its vault (§5 there).

## 10. Back to Android

```sh
fastboot --set-active=b && fastboot reboot
```

This boots LineageOS, which formats userdata: postmarketOS is gone afterwards.
