# Bring-up workflow

How to port the remaining hardware quickly. After one install, every change
reaches the phone over the USB network: the phone writes its own boot
partitions and reboots, and the loop collects the kernel log. You never need
to touch the buttons unless a kernel fails to boot.

## 0. One-time setup

```sh
tools/fw/extract-sensors.sh <vendor.img> <persist.img> <fw-dump>  # sensor files (or adb pull, see script)
tools/fw/make-firmware-pkg.sh <fw-dump> <pmaports>   # firmware-motorola-hawao from your phone
tools/setup-pmaports.sh <pmaports>
tools/nura-install.sh            # the standard pmbootstrap install + flasher (wipes userdata)
# after first boot (phone on USB, 172.16.42.1):
tools/dev/phone-setup.sh         # passwordless sudo for the dev user + debug tools
```

Kernel tree for development: sm6225-mainline `linux-v.7.2.1` at `f5a976a8`,
with `kernel/patches/*.patch` applied and
`pmaports/linux-motorola-hawao/config-motorola-hawao.aarch64` as `.config`.
Point `KDIR` at it (default `../linux`).

## 1. The loop

```sh
$EDITOR $KDIR/arch/arm64/boot/dts/qcom/sm6225-motorola-hawao.dts
tools/dev/kdev.sh --dtb          # DT-only change: ~1 min round trip
tools/dev/kdev.sh                # kernel/driver change: also pushes Image + modules
tools/dev/bootlog.sh 'ath10k|wcn'   # re-read the log, highlight a subsystem
```

`kdev.sh` keeps the installed pmOS initramfs and cmdline. It only swaps the
kernel, DTB and modules, using the same boot layout Motorola's bootloader
needs (docs/PORTING.md §2). Each boot's log is saved as `logs/boot-NNN.txt`.
`bootlog.sh` shows the problems that are **new** and the ones that are
**fixed** compared with the previous boot. If the previous boot crashed, its
pstore log is saved next to it.

If a kernel doesn't come back, hold Vol-Down + Power to reach fastboot, fix
the code, then run `tools/dev/kdev.sh --fastboot`.

When a change works, port it into `kernel/patches/` and the packages:
`git -C $KDIR diff > kernel/patches/0002-...patch`, copy it to
`pmaports/linux-motorola-hawao/`, update the checksums with
`pmbootstrap checksum linux-motorola-hawao`, and commit. Then
`tools/update-phone.sh` builds the package and installs it on the phone.

## 2. Finding what to write

```sh
tools/dev/ref.sh dt   'wcn3990|icnss'       # downstream DT nodes (dumped from Android)
tools/dev/ref.sh src  qcom,icnss            # downstream driver for a compatible
tools/dev/ref.sh mainline qcom,wcn3990-wifi # mainline driver, binding, other boards using it
```

The template for almost every block is **`sm6225-xiaomi-spesn.dts`** in the
same tree (Redmi Note 11, same SoC and PMIC). It already enables the GPU,
MDSS/DSI, remoteprocs, WiFi, Bluetooth and audio. Copy its block, then fix
regulators, GPIOs and firmware paths using the downstream DT.

Quick firmware experiments: `tools/dev/fwpush.sh <file> <path under /lib/firmware>`.

## 3. Roadmap

Ordered so each step unlocks the next. Firmware paths are those installed by
`firmware-motorola-hawao` (`/lib/firmware/qcom/sm6225/motorola/hawao/`).

| # | Feature | DT work (template: spesn) | Firmware / userspace | Check |
|---|---|---|---|---|
| 1 | Keys | fix `pon_pwrkey`/`pon_resin` (PM6125 PON) | – | `evtest` |
| 2 | Remoteprocs | `&remoteproc_adsp`, `&remoteproc_cdsp`, `&remoteproc_mpss` + `firmware-name`; verify carveouts and `rmtfs` against `ref.sh dt rmtfs` | `adsp.mbn`, `cdsp.mbn`, `modem.mbn`; `rmtfs`, `tqftpserv` | `/sys/class/remoteproc/*/state` = running |
| 3 | WiFi (**works**) | `&wifi` (WCN3988 on ath10k_snoc), supplies from `ref.sh dt icnss` | `wlanmdsp.mbn` (loaded by modem), board data `bdwlan_hawao_ipa.bin` → `ath10k/WCN3990/hw1.0/motorola/hawao/board.bin` | `iw dev`, scan |
| 4 | Bluetooth | `&uart3` + `bluetooth { compatible = "qcom,wcn3988-bt"; }`, supplies from `ref.sh dt bt_wcn3990` | `qca/apbtfw11.tlv`, `qca/apnv11.bin` | `bluetoothctl scan on` |
| 5 | Panel (**works**) | new `panel-visionox-vtdr6110` driver from the decoded sequence (PORTING.md §1); `&mdss`, `&mdss_dsi0`, `&mdss_dsi0_phy`; re-enable `&dispcc`, drop simplefb | – | `modetest`, brightness in `/sys/class/backlight` |
| 6 | GPU (**works**, shares the DRM device with the display) | `&gpu` + `zap-shader` `firmware-name` | `a610_zap.mbn`, `a630_sqe.fw`, Mesa freedreno | `glxinfo -B` / `eglinfo` |
| 7 | Charging, battery (**works**: SM5602 gauge, SGM41542 via bq256xx; Type-C current detection missing) | SGM41542 charger, SM5602 fuel gauge, SGM7220 Type-C: new drivers or ports from `$REF_KERNEL` (`ref.sh src sgm4154x`) | – | `upower -d` |
| 8 | Modem | `&remoteproc_mpss` running + IPA | ModemManager, `qrtr` | `mmcli -m any` |
| 9 | Audio | LPASS + q6afe DAIs (spesn sound node), AW882xx amp driver | ADSP up, `alsa-ucm-conf` profile | `aplay -l` |
| 10 | Sensors (**works**), cameras, fingerprint | sensors: none (ADSP SSC) | sensors: `hexagonrpcd` + config/registry from vendor/persist (PORTING.md §3) | `ssccli --sensor accelerometer`, `monitor-sensor` |

Steps 2 to 4 need no new drivers, only DT and firmware. They're the fastest
wins after the keys.
