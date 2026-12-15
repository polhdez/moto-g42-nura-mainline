# Installing Denial OS on a Moto G42

From a phone with Android and a PC with nothing on it, to Denial OS
(Arch Linux ARM with the Denial compositor) running on the Moto G42 (hawao)
with the linux-perpetua kernel. For postmarketOS, see
[INSTALL-PMOS.md](INSTALL-PMOS.md).

> ⚠️ This **wipes Android's userdata**. Denial runs from slot A and keeps its
> root filesystem on `userdata`. **Never boot Android afterwards**: it would
> format userdata, and Denial with it. Never switch slots, and never write
> `persist`, `modemst1`, `modemst2`, `fsg` or any firmware partition.

## How it fits together

| Piece | Where it comes from | Where it goes |
|---|---|---|
| Kernel (linux-perpetua) | `polhdez/linux-perpetua`, branch `review/hawao-v2`, built by you | `boot_a`, with the boot tail after it |
| Boot tail: modules, extra firmware, the phone's systemd units | built by phonewave's `devices/hawao/boot/build-boot.sh` | `boot_a`, after the kernel |
| Early userspace (init_boot ramdisk, rescue, installer) | a Denial release's `init_boot.img` | the ramdisk of `vendor_boot_a` |
| Bootloader device tree | your phone's `vendor_boot_a` (from the pmOS install) | stays in `vendor_boot_a` |
| Root filesystem | a Denial release's `userdata.img` | `userdata` |
| Modem, ADSP, CDSP, GPU zap, Wi-Fi firmware | the phone's own `modem_a` partition, read-only | bound at boot, never copied |

Motorola's bootloader (ABL) has several requirements: header version 3, a
flat `Image`, stock arguments on the vendor command line, a device tree
whose root reads `qcom,khaje`, and a `dtbo` overlay that applies to it
([PORTING.md §2](PORTING.md)). The kernel ignores the bootloader's tree and
boots its own built-in one (FDT handoff). It takes from the bootloader only
the memory map, the Wi-Fi and Bluetooth addresses and the slot suffix.

## 1. What you need

**PC** (tested on Fedora 45; package names are Fedora's):

| Tool | Package |
|---|---|
| `fastboot`, `avbtool`, `mkbootimg`, `unpack_bootimg`, `simg2img` | `android-tools` |
| `mkfs.erofs` | `erofs-utils` |
| `zsh` (`build-boot.sh` is a zsh script) | `zsh` |
| `clang`, `ld.lld`, `llvm-*` (the kernel builds with `LLVM=1`) | `clang`, `lld`, `llvm` |
| kernel build dependencies | `make`, `flex`, `bison`, `bc`, `perl`, `openssl-devel`, `elfutils-libelf-devel`, `dtc`, `python3` |
| `git`, `cpio`, `sha256sum` | usually installed |

**Phone**
- An **unlocked bootloader** (Motorola's unlock procedure).
- A **backup of its own partitions**, at least `persist`, `modemst1`,
  `modemst2` and `fsg`. They hold the IMEI, calibration and the modem's file
  system. They can't be downloaded anywhere else and belong to this phone
  only. Keep the backup private and out of git.
- A **dump of its firmware folders** (`/vendor/firmware_mnt`,
  `/vendor/bt_firmware`, `/vendor/firmware`, `/vendor/dsp`), as described in
  [INSTALL-PMOS.md §1](INSTALL-PMOS.md#1-what-you-need). It's needed for the
  pmOS install and for the boot tail below.

## 2. Install the postmarketOS port first

The tested way to Denial goes through the postmarketOS port. Its installer
writes the pieces of slot A that Denial reuses and that are hard to make
any other way:

- `dtbo_a` with an overlay that applies to the port's device tree
- `vbmeta_a` with verification disabled
- `vendor_boot_a` with the loader device tree and Motorola's command line,
  which `build-boot.sh` keeps and only swaps the ramdisk of

Follow [INSTALL-PMOS.md](INSTALL-PMOS.md) to its first boot. That guide needs
LineageOS on slot B, but only for writing pmOS's root; Denial writes its own
root without it.

> Going straight from Android to Denial would need those three pieces made
> by hand: `pmaports/device-motorola-hawao/dtbo.img`, a vbmeta from
> `avbtool make_vbmeta_image --flags 2 --padding_size 4096`, and a
> `vendor_boot` built with `mkbootimg --header_version 3` from linux-perpetua's
> `sm6225-motorola-hawao-loader.dtb` and
> `pmaports/device-motorola-hawao/kernel-cmdline.conf`. That path **has not
> been tried**.

## 3. Get the sources

Put everything in one folder. The commands below assume `~/hawao`.

```sh
mkdir ~/hawao && cd ~/hawao
git clone -b review/hawao-v2 https://github.com/polhdez/linux-perpetua
git clone -b hawao https://github.com/polhdez/phonewave
git clone -b systemd https://github.com/polhdez/moto-g42-nura-mainline hawao-mainline
```

| Repository | Branch | Holds |
|---|---|---|
| linux-perpetua | `review/hawao-v2` | the kernel: drivers, `sm6225.dtsi`, `sm6225-motorola-hawao.dts`, the config fragments in `devices/hawao/` and `arch/arm64/configs/sm6225.config` |
| phonewave | `hawao` | `devices/hawao/`: the boot image builder and the boot tail (systemd units, sensor and modem setup, performance settings) |
| hawao-mainline | `systemd` | this documentation, the postmarketOS packages, the firmware tools |

`review/hawao-v2` is the series as sent for review, with the reviewers'
fixes (camss, smp2p names, Bluetooth binding, dpu). `perpetua-build`'s
`hawao-v2` carries the same changes before that review. Build
`review/hawao-v2`: it's the kernel that has been tested on the phone.

## 4. Get a Denial release

A release is a folder with:

| File | What |
|---|---|
| `userdata.img` | the root filesystem (sparse, ~4 GB) |
| `init_boot.img` | the early userspace, the same for every phone |
| `flash.sh` | writes `userdata.img` through the installer's fastboot |
| `SHA256SUMS` | |

Download one as described in the Denial manual,
[Install on a phone](https://manual.denialwm.org/docs/install-on-a-phone/),
and check it with `sha256sum -c SHA256SUMS`. The port was brought up with
release `denial-mobile-2026.11.15`. Or build an image yourself with
phonewave's `image/build` (see `phonewave/image/README.md`).

The `init_boot.img` must come from the same release as the `userdata.img`
you install. A new release needs a new boot image (§6).

## 5. Make the vault

The vault holds the private inputs of the boot image builder: things from
your phone that can't be published. Its layout:

```
device-vault/hawao/
├── stock/
│   ├── boot.img          # template: boot_a header + AVB footer
│   ├── vendor_boot.img   # template: vendor_boot_a header, command line, device tree
│   └── SHA256SUMS
├── firmware/tail/        # firmware the boot tail carries, as under /lib/firmware
│   └── SHA256SUMS
└── boot/                 # the built images (written by build-boot.sh)
```

### Templates, from the pmOS install

With pmOS running and the phone on USB (`172.16.42.1`):

```sh
V=~/hawao/device-vault/hawao
mkdir -p $V/stock $V/firmware/tail $V/boot
ssh -t <user>@172.16.42.1 "sudo sh -c 'for p in boot_a vendor_boot_a; do dd if=/dev/disk/by-partlabel/\$p of=/tmp/\$p.img bs=1M status=none; done; chmod 644 /tmp/*_a.img'"
scp <user>@172.16.42.1:/tmp/boot_a.img <user>@172.16.42.1:/tmp/vendor_boot_a.img /tmp/
ssh <user>@172.16.42.1 'sudo rm /tmp/boot_a.img /tmp/vendor_boot_a.img'
cp /tmp/vendor_boot_a.img $V/stock/vendor_boot.img
```

`stock/boot.img` is `boot_a` cut down to its header and kernel, with an
empty (algorithm `NONE`) AVB footer over the full 96 MiB partition. With
header version 3 the header is one 4096-byte page and the kernel size is a
32-bit value at offset 8:

```sh
python3 - /tmp/boot_a.img /tmp/boot-cut.img <<'EOF'
import struct, sys
d = open(sys.argv[1], "rb").read()
kernel = struct.unpack_from("<I", d, 8)[0]
end = 4096 + (kernel + 4095) // 4096 * 4096
open(sys.argv[2], "wb").write(d[:end])
EOF
avbtool add_hash_footer --image /tmp/boot-cut.img --partition_name boot \
    --partition_size 100663296 --algorithm NONE
mv /tmp/boot-cut.img $V/stock/boot.img
(cd $V/stock && sha256sum boot.img vendor_boot.img > SHA256SUMS)
```

`avbtool` puts a random salt in the footer, so your `boot.img` hash differs
from anyone else's. The data before the footer is the same; checked against
the original template. `build-boot.sh` checks both against `SHA256SUMS` on
every run. Keep the
templates: a later pmOS reinstall changes `vendor_boot_a`.

### Firmware the tail carries

The modem, DSP, GPU zap and Wi-Fi firmware stay in the phone's `modem`
partition and are used from there. The boot tail carries only what the
kernel loads from `/lib/firmware` before the root is up, or what the image
lacks. From your firmware dump:

| Into `firmware/tail/` | From the dump |
|---|---|
| `qca/cmbtfw13.tlv` | `bt_firmware/image/cmbtfw13.tlv` (Bluetooth patch, WCN3950) |
| `qca/cmnv13.bin` | `bt_firmware/image/cmnv13.bin` |
| `qca/cmnv13s.bin` | `bt_firmware/image/cmnv13s.bin` |
| `qca/cmnv13t.bin` | `bt_firmware/image/cmnv13.bin` (same file) |
| `aw882xx_pid_2113_acf.bin` | `firmware/aw882xx_pid_2113_acf.bin` (speaker amps) |
| `qcom/a630_sqe.fw` | `firmware/a630_sqe.fw` (GPU microcode) |
| `ath10k/WCN3990/hw1.0/motorola/hawao/board.bin` | `firmware_mnt/image/bdwlan_hawao_ipa.bin` (Wi-Fi board data) |
| `ath10k/WCN3990/hw1.0/firmware-5.bin` | linux-firmware's (the image has no linux-firmware package) |

```sh
cd $V/firmware/tail && find . -type f ! -name SHA256SUMS -print0 | xargs -0 sha256sum > SHA256SUMS
```

## 6. Build the kernel and the boot images

One command builds the kernel with the hawao configuration, installs its
modules into the tail, packs the tail, and writes both images:

```sh
cd ~/hawao
PHONEWAVE_KERNEL=$PWD/linux-perpetua \
PERPETUA_OUT=$PWD/build-hawao \
PHONEWAVE_VAULT=$PWD/device-vault \
phonewave/devices/hawao/boot/build-boot.sh /path/to/release/init_boot.img --name first
```

It writes `device-vault/hawao/boot/boot-first.img` and
`vendor_boot-first.img`, and their hashes into `boot/SHA256SUMS`. A name is
used only once; the vault never rewrites an image. A build log is in
`build-hawao/build-boot.log`.

What it does:

1. `devices/config hawao build-hawao`: `defconfig`, then `mobile.config`,
   `qcom.config`, `sm6225.config` and `devices/hawao/kernel.config` merged
   in that order. It fails if Kconfig drops an option a fragment asks for.
2. `make ARCH=arm64 LLVM=1 Image modules dtbs`. The hawao tree is built into
   the kernel (`CONFIG_BUILTIN_DTB_NAME`). Its `chosen/bootargs` holds the
   command line, including `ssbd=force-on`.
3. The boot tail: an EROFS image with the stripped modules, the vault's
   `firmware/tail/` and `phonewave/devices/hawao/boot/tail/`.
4. `boot.img`: the template's header with this kernel (uncompressed), the
   tail in the page after it, the template's AVB footer.
5. `vendor_boot.img`: the template's header, device tree and command line
   (without its `pmos_*` arguments), with the release's init_boot ramdisk.

To build only the kernel, for example while changing it:

```sh
cd ~/hawao/linux-perpetua
ARCH=arm64 LLVM=1 devices/config hawao ../build-hawao
make ARCH=arm64 LLVM=1 O=../build-hawao -j$(nproc) Image modules dtbs
```

## 7. Flash

1. Power the phone off, then hold **Volume Down + Power** until the
   bootloader menu appears. (`adb reboot bootloader` and `reboot
   bootloader` boot normally on this phone.)
2. Check that it's slot A, then write the two images:

   ```sh
   fastboot getvar current-slot          # must say: a
   fastboot flash vendor_boot_a device-vault/hawao/boot/vendor_boot-first.img
   fastboot flash boot_a device-vault/hawao/boot/boot-first.img
   fastboot reboot
   ```

3. The phone boots Denial's early userspace. `userdata` still holds pmOS,
   not a Denial root, so it stops on the **install screen** and serves its
   own fastboot. It can write `userdata`, which Motorola's bootloader
   refuses.
4. From the release folder:

   ```sh
   ./flash.sh
   ```

   It waits for the install screen (`fastboot getvar denial-install` says
   `yes`), writes `userdata.img` to `userdata` and reboots.

To have SSH from the first start, do `flash.sh`'s work by hand and flash
your public key after the root, before the reboot:

```sh
fastboot getvar denial-install          # must say: yes
fastboot flash userdata userdata.img
fastboot flash ssh-key ~/.ssh/id_ed25519.pub
fastboot reboot
```

The key is stored in the new root, so it has to come after `userdata`. The
phone gives it to the account that setup creates.

## 8. First start

- The first start goes through Denial's setup, which creates your account.
- **USB network:** the phone is `10.77.71.2`, the PC `10.77.71.1`. With a
  key flashed: `ssh <user>@10.77.71.2`.
- **Wi-Fi** comes up once the modem has started (`hawao-modem.service`
  starts it, read-only on `modemst`/`fsg`); it takes a few seconds after
  boot.
- **Rescue:** hold a volume key from the bootloader logo until the install
  screen. It serves the same fastboot (`ssh-key`, `package`, `userdata`)
  and, on images built with `--dev-access`, SSH at `10.77.71.2`.
  `fastboot reboot` starts the system again.
- What works and what doesn't: the hawao table in
  [phonewave's FEATURES.md](https://github.com/polhdez/phonewave/blob/hawao/FEATURES.md).

## 9. Updating

| What changed | What to do |
|---|---|
| Packages (Denial, apps, phonewave services) | on the phone: `sudo pacman -Syu` |
| The kernel, its config, or the hawao device tree | rebuild with a new `--name`, then `fastboot flash boot_a boot-NAME.img` |
| The boot tail (`phonewave/devices/hawao/boot/tail/`) | same: it's inside `boot_a` |
| A new release's init_boot | rebuild, then flash both `vendor_boot_a` and `boot_a` |

The bootloader is reached only with Volume Down + Power from power-off.
`reboot bootloader` boots normally: the phone's tree has no reboot-mode
node.

`fastboot boot boot-NAME.img` would start a kernel without writing it, but
the early userspace then finds no modules: it mounts them from the boot
partition that holds the running kernel's.

**Rollback:** keep the previous image in the vault and flash it back to
`boot_a`. If `vendor_boot_a` is broken, flash the vault's
`stock/vendor_boot.img`.

## 10. What the port changes for performance

Measured on GTK app launches (details in
[perpetua/gtk-perf.md](perpetua/gtk-perf.md)): the calculator went from
1440 ms to ~950 ms to its first frame.

| Change | Where |
|---|---|
| `ssbd=force-on`: the Spectre-v4 mitigation stays on instead of calling the firmware (~29000 cycles) on every kernel entry and exit | linux-perpetua, `sm6225-motorola-hawao.dts` |
| CPU→DDR bandwidth votes with the CPU clock (stock's computemon floors) | linux-perpetua, `sm6225.dtsi` |
| CPU floors 691.2 / 1056 MHz, schedutil `rate_limit_us` 0 | phonewave tail, `hawao-cpu-floors.service` |

A launch boost, udisks2 at boot and the Vulkan loader settings took the
calculator to ~850 ms. They are on phonewave's unmerged
`launch-apps-fast` branch, not in the `hawao` tail.
