# Google Nexus 6P (huawei-angler)

Work in progress. Cheip OS boots from the internal memory, the shell shows and
takes touch, and the phone charges. It still needs a computer to start: the
boot image is sent with `fastboot boot` every time (see "Next").

Tested on one ANGLER-VN2 (board-id 8023), mainline Linux 6.16.

| Works | Notes |
|---|---|
| Display | simpledrm on the bootloader framebuffer at 720x1280 XRGB8888. MDP scales 2x to 1440x2560. The 60 Hz refresh kick in `files/rootfs-init` is independent of rendering speed. |
| GPU | Adreno 430 at 180 MHz. Slint uses FemtoVG OpenGL through Mesa freedreno and KMSRO, with software fallback. |
| Touch | Synaptics S3718AR over RMI4 (`kernel/0006`) |
| Charging, battery | PMI8994 SMBCHG and fuel gauge (`kernel/0008`-`0010`), conservative limits: 4.2 V, 1 A |
| CPU | four A53 cores (lk2nd patch in `lk2nd/`), 1555.2 MHz, the stock maximum (`cpuclk/`) |
| Wi-Fi | BCM4358 on PCIe RC1 (`kernel/0011`-`0015`, brcmfmac): scans on 2.4 and 5 GHz, connected and loaded web pages |
| Power key, USB | USB gadget: network and a serial console |
| Reset | through the PM8994 PMIC watchdog (`kernel/0004`, `0005`, `0007`), the only reset that works |

[Adreno 430](gpu/README.md) passed two DRM submissions and GPU memory readback. The [default VN2 image](gpu/UI.md) passed both FD430 pixel tests. On the writable rootfs the shell used FemtoVG without a restart. The tester reported smoother interaction and successful browsing. No frame rate was measured in that trial.

The rootfs profiles now include the RTC, RGB indicator, vibrator and Bluetooth controller with ROM LE discovery. [Front camera identification](camera-stage1.md) is a manual test. The three matching modules are built in the camera subdirectory of the output.

Missing: audio, modem, camera streaming, brightness,
suspend, cpufreq, the A57 cores, a calibrated fuel gauge (the percentage is
estimated from the battery voltage while the gauge reads zero, `kernel/0016`).

## Install

You need an unlocked bootloader (`fastboot flashing unlock`), fastboot on a
computer and a USB cable. Everything on the phone is erased.

1. Build: `sh devices/huawei-angler/build.sh` on aarch64 Alpine (see the
   comment at its top) gives `out/boot.img`, `out/mem` and `out/cyc`.
   The default targets board 8023. Set `GPU_UI=0` to build a CPU recovery
   image for the original board list. The boot image carries the Wi-Fi firmware (fetched from linux-firmware,
   the board calibration from the Angler device tree, both SHA-256 pinned
   in `files/install-wifi-fw.sh`) and the signed regulatory database. The
   handset's own MAC is not in the calibration: brcmfmac makes up a local
   one unless `WIFI_MAC_LOG` points at an lk2nd log with
   `androidboot.wifimacaddr`.
   Build lk2nd 23.1 for msm8994 with `lk2nd/0001-msm8994-smp.patch`
   (`lk2nd/SMP.md`).
2. Make a Cheip OS rootfs (postmarketOS edge for huawei-angler with
   `postmarketos-ui-cheip`, which brings the browser's WebKit, GTK 4 and
   PyGObject, plus `tzdata` for Settings > Date & time) as an ext4 image.
   Include `mesa-dri-gallium mesa-gbm mesa-egl mesa-gles libdrm mesa-utils`.
   With only `cheip-shell` the browser closes at start and the clock
   stays on UTC. Add to it: `files/rootfs-init` as
   `/init`, `out/mem` and `out/cyc` in `/usr/local/bin`, `cpuclk/setfreq.sh`,
   `probe.sh`, `stress.sh`, `out/angler_mx.ko` and `out/angler_s8.ko` in
   `/usr/local/lib/angler`, `files/angler-rtc` as `/usr/local/sbin/angler-rtc`
   (the clock survives power-off through the PMIC RTC), `SLINT_SCALE_FACTOR=2` in
   `/var/lib/cheip/shell.env`, and an fstab line for `/dev/mmcblk1p44`.
   Alpine edge moved `udevd` to `/usr/bin`: link it as `/sbin/udevd` or udev
   never starts and the touchscreen is ignored.
   Add `rc_coldplug="NO"` to `/etc/conf.d/udev-trigger`: the full coldplug
   walk keeps the shell from starting for about 70 s (11 s without it).
3. Start fastboot (Volume Down + Power) and write the rootfs:
   `fastboot flash userdata cheip-root.simg` (a sparse image, `img2simg`).
4. Erase `boot` and `recovery` so a reset lands in fastboot and not in
   Android: `fastboot erase boot`, `fastboot erase recovery`.
5. Every start: `fastboot boot lk2nd.img`, wait for lk2nd's fastboot, then
   `fastboot boot out/boot.img`.

The way back: flash a factory image from Google (`flash-all`).

## Known issues

- `files/rootfs-init` is bring-up code: it opens a root shell on the USB
  serial port without a password. Remove it before daily use. For
  unattended tests, `/etc/angler-limit` (seconds of uptime) makes the phone
  reboot itself.
- A reboot from the running system takes 4-6 minutes to reach fastboot.
- Wi-Fi: no `clm_blob` exists for this chip in linux-firmware, so the
  firmware may offer fewer channels; no SAR or country tables from Android.
  PCIe keeps S4, L12 and L28 on, which costs idle power.
- There is no thermal governor and no CPU temperature reading: the A53
  cores run at 1555.2 MHz all the time (`echo 960 > /etc/angler-mhz` for
  less, `touch /etc/angler-768` to stay at the boot clock).
- GPU power stays on at a fixed operating point. There is no working GPU
  thermal throttling. Use /etc/angler-gpu-off to skip GPU startup.

## Next

1. Boot without a computer: lk2nd in `boot`, the Cheip OS boot image after it.
2. Native panel driver, brightness and GPU power management.
3. Suspend, audio and modem.
4. The A57 cluster: one core starts with an experimental, opt-in lk2nd patch
   (`lk2nd/A57.md`); rail management and the other three are missing. Then
   cpufreq instead of a fixed clock.
