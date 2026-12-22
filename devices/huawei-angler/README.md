# Google Nexus 6P (huawei-angler)

Work in progress. Cheip OS boots from the internal memory without a computer
(lk2nd and the Cheip OS boot image in `boot`), the shell shows and takes
touch, and the phone charges. `reboot` comes back to Cheip OS.

Tested on one ANGLER-VN2 (board-id 8023), mainline Linux 6.16.

| Works | Notes |
|---|---|
| Display | simpledrm on the bootloader framebuffer at 720x1280 XRGB8888. MDP scales 2x to 1440x2560. The 60 Hz refresh kick in `files/rootfs-init` is independent of rendering speed. |
| GPU | Adreno 430 at 180 MHz. Slint uses FemtoVG OpenGL through Mesa freedreno and KMSRO, with software fallback. |
| Touch | Synaptics S3718AR over RMI4 (`kernel/0006`) |
| Charging, battery | PMI8994 SMBCHG and fuel gauge (`kernel/0008`-`0010`), conservative limits: 4.2 V, 1 A |
| CPU | four A53 cores (lk2nd patch in `lk2nd/`), 1555.2 MHz, the stock maximum (`cpuclk/`) |
| Wi-Fi | BCM4358 on PCIe RC1 (`kernel/0011`-`0015`, brcmfmac): scans on 2.4 and 5 GHz, connected and loaded web pages |
| Bluetooth | same chip: turns on and finds devices from Settings (`kernel/0032`, `0033`, `0035`) |
| Cameras | front IMX179 (8 MP), rear IMX377 (12 MP): preview at about 20 fps, photos, video ([camera.md](camera.md)) |
| Speakers | Q6 DSP and two MAX98925 ([audio.md](audio.md)), checked by hardware pointer |
| Brightness | DCS commands to the panel (`kernel/0070`): the panel sleeps with the screen off, and every wake runs the stock start sequence |
| Sensors | accelerometer and gyroscope through the NanoHub ([sensors-modem.md](sensors-modem.md)) |
| Vibration, clock | PMI8994 motor, felt by the accelerometer (`kernel/0030`, `0031`); PMIC RTC |
| Power key, USB | USB gadget: network and a serial console |
| Reset | through the PM8994 PMIC watchdog (`kernel/0004`, `0005`, `0007`), the only reset that works |

[Adreno 430](gpu/README.md) passed two DRM submissions and GPU memory readback. The [default VN2 image](gpu/UI.md) passed both FD430 pixel tests. On the writable rootfs the shell used FemtoVG without a restart. The tester reported smoother interaction and successful browsing. No frame rate was measured in that trial.

Missing: headphones, microphone (videos are silent), modem, rear focus,
stabilizer and flash, suspend, cpufreq, the A57 cores, a calibrated fuel
gauge (the percentage is estimated from the battery voltage while the gauge
reads zero, `kernel/0016`).

The panel once lost its settings while running: black screen, then red and
blue swapped. The cause is unknown. A forced panel reset shows the same fault,
and the driver recovers from it: it sets the panel up at start and on every wake, reads its
power mode every two seconds while the screen is on, and sets it up again if
it dropped out. `/sys/class/backlight/angler/device/stats` counts frames,
packets, errors and repairs.

The display reads memory through `MMSS_S0_AXI`, and `kernel/0001` holds that
clock. Without it the camera driver turned it off while starting, and the
screen went black as Cheip OS came up. The panel still answered that it was on and the
display controller still finished frames, so neither proves a picture. The
battery current does: a white screen draws about 370 mA more than a black one at full
brightness.

Not checked by a person yet: speaker sound beyond the lock clicks, brightness,
pairing a Bluetooth device, auto-rotate, and a rear photo of a lit scene. The
light sensor has only ever read 0 lux.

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
   Include the packages from `files/camera-packages` for Camera and its checks.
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
4. Clear Android's pending boot command and remove its recovery:
   `fastboot erase misc`, `fastboot erase recovery`. Android leaves a
   `boot-recovery` command in `misc` (for example after RescueParty); with
   it the bootloader tries recovery at every start and, with recovery
   empty, stops in fastboot.
5. Install lk2nd (the SMP build) in `boot`: `fastboot flash boot lk2nd.img`,
   then `fastboot reboot`. With nothing behind it yet, lk2nd stays in its
   own fastboot (product `lk2nd-msm8994`).
6. From lk2nd's fastboot: `fastboot flash boot out/boot.img`. lk2nd writes it
   512 KiB into `boot`, after itself. `fastboot reboot` starts Cheip OS; so
   does Power from now on. The screen stays black until the shell starts.

To start a test image from a computer instead: hold Volume Down + Power for
the bootloader, `fastboot boot lk2nd.img`, then `fastboot boot` the image
from lk2nd's fastboot.

The way back: flash a factory image from Google (`flash-all`).

## Known issues

- `touch /etc/angler-usb-shell` makes `files/rootfs-init` open a root shell
  over USB (serial and telnet) without a password. The bring-up tests need
  it; it is off by default. For unattended tests, `/etc/angler-limit` (seconds of uptime) makes the phone
  reboot itself.
- Wi-Fi: no `clm_blob` exists for this chip in linux-firmware, so the
  firmware may offer fewer channels; no SAR or country tables from Android.
  PCIe keeps S4, L12 and L28 on, which costs idle power.
- There is no thermal governor and no CPU temperature reading: the A53
  cores run at 1555.2 MHz all the time (`echo 960 > /etc/angler-mhz` for
  less, `touch /etc/angler-768` to stay at the boot clock).
- A computer's USB port gives at most 500 mA. Connected to Wi-Fi, the battery
  gained about 20 mA with the screen off and lost about 200 mA with it on. Use a
  wall charger to fill it.
- Wi-Fi power save stays on whatever Cheip OS asks for (`kernel/0036`):
  without it the idle phone draws 230 mA more.
- GPU power stays on at a fixed operating point (about 37 mA idle). There is no working GPU
  thermal throttling. Use /etc/angler-gpu-off to skip GPU startup.

## Next

1. Native panel driver and GPU power management.
2. Suspend, microphone and headset audio, rear focus, modem.
3. The A57 cluster: one core starts with an experimental, opt-in lk2nd patch
   (`lk2nd/A57.md`); rail management and the other three are missing. Then
   cpufreq instead of a fixed clock.
