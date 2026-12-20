# VN2 hardware probes on Linux 6.16

Status is build and host validation only. Test board 8023 using the installed
GPU rootfs. Keep the everyday image as the fallback. The diagnostic DT enables
QUP5 in SPI mode and describes the hub and two supplies. The module alone
drives the control GPIOs. The everyday profile still excludes audio and
camera streaming.

## Rebuild

From the spike directory, use a fresh disposable copy. The staging script
edits only that copy's kernel selection and GPU packaging scripts. Use Alpine
for its sed implementation.

~~~sh
out="$PWD/out/sensors"
mkdir -p "$out/src"
rsync -a --exclude=.git cheip-os/ "$out/src/"
docker run --rm -v "$out/src":/src -w /src alpine:3.22 sh devices/huawei-angler/files/angler-sensors-stage.sh
docker run --rm -v "$out/src":/src:ro -v "$out":/out -e OUT=/out -w /src alpine:3.22 sh devices/huawei-angler/build.sh
~~~

## Unattended checks

Only RAM boot the overlay image. It mounts userdata read-only with journal
replay disabled and schedules a reset 150 seconds after early init. Run
these separately via USB. Skip samples if the version query fails.

~~~sh
WD=127 SHELLWAIT=200 ./dev-boot.sh out/sensors/gpu-ui-test.img
./phone.py 'cat /angler-gpu/sample'
./phone.py '/angler-gpu/angler-check hub'
./phone.py '/angler-gpu/angler-check samples'
./phone.py '/angler-gpu/angler-check modem'
./phone.py '/angler-gpu/angler-check display'
./phone.py '/angler-gpu/angler-check power'
./phone.py 'cat /angler-gpu/sample'
~~~

| Check | Pass evidence and limits |
|---|---|
| Baseline | After OpenRC starts, expect overlay, watchdog and kicker PIDs, wlan0, RTC, hci0, haptics, RGB, 1555.200 MHz, GPU ready and FemtoVG with stable PID. See [GPU checks](gpu/UI.md) and [camera ID](camera-stage1.md). |
| hub | `NanoHub PASS crc=ok` with hardware, bootloader and OS versions. Module insertion alone is insufficient. On failure inspect IRQ1, regulator and QUP logs before another boot. |
| samples | `accel=1 gyro=1 light=1 prox=1` means a complete event of each type with valid framing and CRC. First sample bytes are little endian. A zero means no matching event in the bounded poll. Check installed hub apps, rate acceptance and batched events before inferring a missing sensor. |
| modem | `PASS modem files and rmtfs client=1` with nonempty MBA and MDT, at least one split segment and a 1.5 MiB shared region at 0xc6400000. Missing tools and partition labels are reported separately. No modem boot, network, EFS or location request. |
| display | `PASS DSI status snapshot` requires both hosts enabled in command mode with MDP done set and error clear. These bits can be stale. No DCS writes or brightness proof. |
| power | Five voltage/current pairs and `PASS mean_net_battery_mW`. Positive is net charging. USB input can mask system draw. This measures the current operating state only. |

## Findings and next work

Estimates are engineering days to a first usable path after hardware access,
assuming the required firmware is present. The probes leave those paths off.

### Sensors — 2–5 days, medium risk

The stock 8023 DT and [VN2 source](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/arch/arm64/boot/dts/huawei/huawei_msm8994_angler_vn2/huawei-sensors.dtsi)
put NanoHub at 0xf9927000, BLSP1 QUP5 SPI CS0, IRQ 99. GPIOs 21/22/24
carry SPI, 23 is software CS, 39 wake, 41 active-low IRQ1, 93 reset and
94 BOOT0. The I2C6 ADUX1050 at 0x2c is a separate capacitive device.
The [Angler HAL](https://github.com/LineageOS/android_device_huawei_angler/blob/lineage-15.1/sensorhal/sensorlist.cpp)
identifies BMI160 accel/gyro and TMD27723 light/proximity, all served through
[the NanoHub HAL](https://github.com/LineageOS/android_device_huawei_angler/blob/lineage-15.1/device.mk#L256-L267).
Direct BLSP IIO drivers for those chips cannot reach them.

[Stock SPI](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/drivers/staging/nanohub/spi.c)
overrides mode 3 in DT with mode 0 at 10 MHz. Use the available 9.6 MHz QUP
rate, PIO and manual CS. The diagnostic holds BOOT0 low and resets into the
installed runtime. It implements version 0x1000 and optional volatile
[ConfigCmd and event reads](https://android.googlesource.com/device/google/contexthub/+/refs/heads/oreo-release/sensorhal/hubconnection.cpp)
using 0x1091/0x1090. It requests 25 Hz motion and 5 Hz light/proximity,
then disables all four or resets the hub on error. It has no upload commands.
Unknown event types stop decoding that batch. Confirm raw accel type 32 or
float type 1, gyro type 6 and scalar types 12/13.

Next cache coherent samples behind IIO with integer conversion and validated
mount matrix. In shell/src, ctl_rotate.rs polls in_accel_{x,y,z}_raw and
in_mount_matrix. ctl_bright.rs reads in_illuminance_input or raw as lux.
Both fall back to net.hadess.SensorProxy through sensorproxy.rs. There is
no corresponding active gyro or proximity consumer. Add call blanking later.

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
capture route against mixer settings. [Tomtom ID](audio-slimbus.md)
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
