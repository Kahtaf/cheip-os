# VN2 NanoHub IIO and hardware probes on Linux 6.16

**Status** — The earlier one-shot probe passed on board 8023. The hub returned
hardware 0x416e, bootloader 1, OS 0 and variant 0x310 with valid CRC. It
delivered all four sensor types. The read-only modem and DSI checks passed.
The everyday IIO driver passed there too: live acceleration and rotation
rates, unbind and bind, idle with no polling, and five minutes of shell
sampling (4614 reads, no error, worker 0.3% CPU). Light always read 0 lux,
so it counts as unverified, and nobody has checked auto-rotate by hand.

## Rebuild

From the spike directory, run the host test with a C compiler supporting
AddressSanitizer and UBSan. The test compiles the actual parser and cache
functions from the patch and feeds them captured first samples and synthetic
packets. It does not emulate SPI, kernel scheduling or device registration.

~~~sh
python3 cheip-os/devices/huawei-angler/files/test-nanohub.py
out="$PWD/out/sensors2"
mkdir -p "$out/src"
rsync -a --exclude=.git cheip-os/ "$out/src/"
docker run --rm -v "$out/src":/src:ro -v "$out":/out -e OUT=/out -w /src alpine:3.22 sh devices/huawei-angler/build.sh
docker run --rm -v "$out/src":/src:ro -v "$out":/out -e OUT=/out -w /src alpine:3.22 sh -ec 'apk add --no-cache python3 cpio gzip >/dev/null; sh devices/huawei-angler/files/angler-sensors-soak.sh'
~~~

The ordinary build includes 0060 and 0061 on the 8023 board through the
shared camera DT. The built-in SPI driver probes asynchronously, requests
no external firmware and registers no IIO devices on version query failure.
No module or user service is required. The final command makes a separate
test image from the local overlay. Keep boot.img for the installed
writable rootfs. RAM boot only, never flash.

## Unattended checks

### Still phone, idle and rebind

The ordinary overlay mounts userdata read-only with journal replay disabled
and resets after 150 seconds. Test with auto-rotate and auto-brightness off
(the shell defaults). If either setting is already on, its client may keep
that stream active. The check does not change installed preferences.

~~~sh
WD=127 SHELLWAIT=200 ./dev-boot.sh out/sensors2/gpu-ui-test.img
./phone.py 'cat /angler-gpu/sample'
./phone.py '/angler-gpu/angler-check hub'
./phone.py '/angler-gpu/angler-check samples'
./phone.py '/angler-gpu/angler-check idle'
./phone.py '/angler-gpu/angler-check cycle'
./phone.py '/angler-gpu/angler-check idle'
./phone.py 'cat /angler-gpu/sample'
~~~

* After OpenRC starts, check watchdog, wlan0, hci0, RTC, RGB, vibrator,
  1555.200 MHz, GPU ready and FemtoVG. See [GPU checks](gpu/UI.md) and
  [camera ID](camera-stage1.md).
* Require `NanoHub PASS crc=ok`, four devices and three sample lines.
  Expect 25/25/5/5 Hz, accel scale 0.004790039 and gyro scale 0.000001000.
  With the phone face up expect positive Z and a vector magnitude near
  2048 counts. The probe saw (35, 303, 2169). Still gyro should be near
  zero in µrad/s, light nonnegative in lux and proximity in cm. The
  probe saw 0 lux and 5 cm. No particular room light level is required.
* `PASS idle` requires no active streams, two seconds without polling
  after a six-second grace period, and zero errors. `cycle` unbinds
  and binds the SPI driver, rediscovers IIO names and repeats sampling.
  Require a new worker PID, readable samples and no kernel warning.
  Use this only on the short overlay. The shell caches its IIO paths.

### Five-minute shell test

After returning to the bootloader, run the following from the host.
The extra overlay has a 420-second reset timer. Its test session uses
XDG_DATA_HOME under the user's runtime directory with autorotate and
autobright enabled and screen_timeout=5 (no automatic blanking). This
keeps the saved preferences untouched. The ordinary images retain their
own settings. During the interval, avoid manual IIO reads because they
change the last reader PID. The long sleep is on the host.

~~~sh
WD=127 SHELLWAIT=200 ./dev-boot.sh out/sensors2/sensors-soak.img
sleep 20
./phone.py 'cat /angler-gpu/sample; /angler-gpu/angler-check start'
sleep 305
./phone.py '/angler-gpu/angler-check finish; cat /angler-gpu/sample'
./phone.py 'dmesg | grep -Ei "nanohub|f9927000|spi_qup|spi-qup|BUG:|WARNING:|Oops:" | tail -25'
~~~

Require both PASS lines, stable worker and shell PIDs, errors=0 and no
QUP errors or kernel warnings. Expect about 4,500 axis reads and 100 light
reads over 300 seconds. The check allows scheduling jitter and requires at
least nine axis reads and 0.2 light reads per second. The driver reports
the last reading process's TGID and event batches per device. Active mask
bits 0–3 are accel, gyro, light and prox, so 5 is the expected shell mask.
CPU figures use ARM64 /proc process ticks (100 per second) as a percentage
of one core. Worker time excludes interrupt handlers and the shell figure
includes other UI work. Record both. Brightness output still requires a
backlight device and separate panel verification.

### Other manual USB commands

~~~sh
./phone.py '/angler-gpu/angler-check modem'
./phone.py '/angler-gpu/angler-check display'
./phone.py '/angler-gpu/angler-check power'
~~~

* Modem checks MBA, MDT, segments and RMTFS client 1 at 0xc6400000
  (1.5 MiB). Missing tools and partition labels are reported separately.
  The check never boots the modem or accesses EFS.
* Display checks both hosts enabled in command mode with MDP done set
  and error clear. These bits can be stale. No DCS writes.
* Power reports five voltage/current pairs and mean net battery mW.
  Positive means charging. USB can mask system draw.

## Sensor mapping

The stock 8023 DT and [VN2 source](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/arch/arm64/boot/dts/huawei/huawei_msm8994_angler_vn2/huawei-sensors.dtsi)
put NanoHub at 0xf9927000, BLSP1 QUP5 SPI CS0, IRQ 99. GPIOs 21/22/24
carry SPI, 23 is software CS, 39 wake, 41 active-low IRQ1, 93 reset and
94 BOOT0. The I2C6 ADUX1050 at 0x2c is a separate capacitive device.
The [Angler HAL](https://github.com/LineageOS/android_device_huawei_angler/blob/lineage-15.1/sensorhal/sensorlist.cpp)
identifies BMI160 accel/gyro and TMD27723 light/proximity, all served through
[the NanoHub HAL](https://github.com/LineageOS/android_device_huawei_angler/blob/lineage-15.1/device.mk#L256-L267).
Direct BLSP IIO drivers for those chips cannot reach them.

[Stock SPI](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/drivers/staging/nanohub/spi.c)
overrides mode 3 in DT with mode 0 at 10 MHz. The driver uses the tested
9.6 MHz QUP rate, PIO, manual CS, BOOT0 low and version command 0x1000.
Volatile configuration and event reads use 0x1091 and 0x1090. There is
no upload command. The worker sleeps when no streams are requested,
polls at most about 10 times per second for motion and four for optical
sensors alone, and drains up to eight replies per pass. It resets on SPI,
CRC, sequence, configuration or known event format errors. Unrecognized
event types have no reliable length, so their batch ends there.

**Mount matrix** — Use identity on the hub's output. The [firmware's
copyTripleSamplesRaw](https://android.googlesource.com/device/google/contexthub/+/refs/heads/oreo-release/firmware/os/core/hostIntf.c#1012)
scales each input axis directly. The [HAL's raw accelerometer handler](https://android.googlesource.com/device/google/contexthub/+/refs/heads/oreo-release/sensorhal/hubconnection.cpp#648)
maps ix, iy, iz to Android x, y, z in order with no sign change.
[Angler's scale](https://github.com/LineageOS/android_device_huawei_angler/blob/lineage-15.1/sensorhal/sensorlist.cpp#L27-L30)
is 16 × 9.81 / 32768 m/s² per count. The gyro handler also preserves
XYZ. Applying an additional physical chip rotation would rotate phone-frame
data twice. The positive face-up Z measurement checks one axis. Confirm
both landscape directions by hand before considering the mapping verified.

Each IIO device has world-readable direct attributes and fixed
`sampling_frequency`. The SPI device's root-only stats file reports worker
state without starting streams. Node numbers may change at rebind.

| IIO name | Values | Shell usage |
|---|---|---|
| angler-accel | in_accel_{x,y,z}_raw, in_accel_scale, in_mount_matrix | ctl_rotate.rs reads XYZ every 200 ms while enabled with the screen on. It applies the matrix and waits for three matching orientations. |
| angler-gyro | in_anglvel_{x,y,z}_raw, in_anglvel_scale, in_mount_matrix | No current shell consumer. |
| angler-light | in_illuminance_input in lux | ctl_bright.rs checks every three seconds when detected on startup. A cold read waits up to 20 ms then returns EAGAIN so the UI can fall back to the clock until its next tick. |
| angler-proximity | in_proximity_input in cm | No current shell consumer. |

Type 32 is signed int16. Type 1 acceleration, type 6 gyro and types 12/13
use integer conversion from binary32. The driver takes the latest non-bias
sample in each batch and holds an XYZ snapshot for 75 ms. It rejects
motion data over one second old. Light and proximity may only report
changes. Requests expire after 800 ms for warm motion and four seconds
for optical sensors and cold starts. The driver disables each expired
sensor and joins its worker on removal. No shell or permissions changes
are required.

## Remaining work

Estimates below are engineering days after hardware access, assuming the
necessary firmware is present.

### Modem — 5–15 days for control, several weeks for data, high risk

Linux 6.16 [msm8994.dtsi](https://github.com/torvalds/linux/blob/v6.16/arch/arm64/boot/dts/qcom/msm8994.dtsi)
has MPSS, MBA and RMTFS reserves and modem SMP2P. It lacks an MSS remoteproc
node and modem SMD edge. [qcom_q6v5_mss](https://github.com/torvalds/linux/blob/v6.16/drivers/remoteproc/qcom_q6v5_mss.c)
has 8974 and 8996 matches, no 8994. The config selects it modularly.
[Stock](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/arch/arm/boot/dts/qcom/msm8994.dtsi)
uses q6v55 self-auth, non-ELF MBA, ACC override, Q6 at 0xfc880000, RMB at
0xfc820000, halt block at 0xfd485000, restart at 0xfc401680 and watchdog
SPI 24. Audit reset, PLL and MSS/CX/MX votes, PNOC, BIMC, GCC and SCM
ownership before adding a manual-start descriptor. Reconcile the SMD edge
0, SPI 25, APCS bit 12 and SMSM SPI 26 bit 13. Verify boot and ready
handshake before allowing any network operation.

Mount only this phone's modem vfat read-only at runtime. Check MBA,
modem.mdt and segments there. Never package them. The probe loads only
rmtfs_mem and checks sysfs. A future rmtfs daemon needs a deliberate
modemst1/2, fsg and fsc storage policy. Start with volatile copies. QRTR
and QRTR_SMD are built in. Check for IPCRTR and QMI services on the
working edge. If DATA5_CNTL appears, enable WWAN and RPMSG_WWAN_CTRL
(both outside this profile) for /dev/wwan0qmi*. The existing GPS fallback
requires that node and qmicli.

Stock uses rmnet-ipa over IPA 2.0 with BAM at 0xfd4c4000. DT version 3
is [the enum value for v2.0](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/include/uapi/linux/msm_ipa.h).
[6.16 IPA](https://github.com/torvalds/linux/blob/v6.16/drivers/net/ipa/ipa_main.c)
starts at MSM8998 IPA 3.1 with GSI. RMNET provides framing only. No stock
BAM-DMUX node was found. Require evidence of firmware DMUX support before
trying that driver. Prioritize QMI control, SMS and LOC before data.
shell/src/modem.rs uses mmcli for calls, SMS and GPS, nmcli for data.
system/cheip-helper implements the QMI LOC fallback. system/90-cheip.rules
groups WWAN and BAM-DMUX for ModemManager. No oFono path was found.
system.rs has_gps checks /dev/gnss*, so review that UI gate for QMI-only GPS.

### Audio — 1–3 days for receiver selection, 1–3 weeks for codec routes, high risk

The stock [MAX98925 driver](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/sound/soc/codecs/max98925.c)
switches the left amp between speaker (GPIO32 low) and receiver (high).
Start with the proven QUAT MI2S playback path, mute before switching and
verify receiver gain independently. Never apply speaker gain at the ear.
The [VN2 sound DT](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/arch/arm64/boot/dts/huawei/huawei_msm8994_angler_vn2/huawei-audio.dtsi) routes handset AMIC1 via bias 1 and headset AMIC2 via
bias 2, with PM8994 GPIO2 headset mic switching. Confirm the actual
capture route against mixer settings. [Tomtom ID](audio.md#slimbus-and-tomtom)
proves PIO control only. Mainline lacks WCD9330 ASoC support. Keep the
SCM grant and Q6ASM pool, add SLIMBUS_0 TX/RX backends, Q6ASM capture,
codec port mapping, ADC/decimator, headphone bias and MBHC jack detection.
First verify silent capture progress and jack state in the audio build.
shell/src/ctl_novagram.rs uses GStreamer alsasrc. voice.rs expects CS-Voice
mixer controls, cheip-voice and SLIMBUS_0 in both directions. Adapt the
board mixer mapping and UCM separately. No codec writes in this image.

### Brightness — 2–5 days, medium to high risk

system.rs reads the first backlight class device, scales brightness by
max_brightness and sets bl_power to 0/4. system/90-cheip.rules grants
video group access. [VN2 panel](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/arch/arm64/boot/dts/huawei/huawei_msm8994_angler_vn2/hw-panel-samsung-s6e3ha3x01-5p7-1440p-dual0-cmd.dtsi)
initializes 0x53 0x20. [Stock backlight](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/drivers/video/msm/mdss/mdss_dsi_panel.c#L195-L224)
sends DCS short write 0x51 with one byte (1–255), left host only, HS
DMA TPG. Simpledrm provides no DSI command host. Serialize left-host
commands with the 60 Hz MDP kicker and bound the idle and completion
waits before exposing backlight ops. Verify brightness and blank/unblank
independently. Avoid live unsynchronized MMIO writes.

### Sleep — 2–4 days for s2idle trials, weeks for deep sleep, high risk

ctl_sleep.rs requires /usr/libexec/cheip/cheip-sleep through cheip-helper
after 30 quiet seconds. No Angler helper ships. Patch 0002 removes PSCI.
clk_ignore_unused, pd_ignore_unused, fixed CPU/GPU votes, the display
kicker, watchdog and USB serial all affect the baseline. Confirm RTC
alarm wake and power-key wake, watchdog behavior and reset recovery before
attempting a short s2idle trial. Confirm elapsed time, suspend counters and
resumed USB, touch, Wi-Fi and GPU. Compare repeated unplugged current
samples for lit, panel blanked, kicker stopped and suspended states with
matched loads and temperature. Never infer sleep power from the USB run.

## Human checks after the respective paths work

Rotate in both directions, cover and uncover light and proximity, and verify
call blanking. With consent and a test SIM check SMS, calls, audio routing,
data and an outdoor GPS fix. Test mic and headset insertion, then receiver
at low gain away from the ear. Inspect both panel halves while adjusting
brightness. Test physical power-key wake with USB unplugged.
