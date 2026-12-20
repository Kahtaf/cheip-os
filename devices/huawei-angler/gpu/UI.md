# Cheip on the A430 and simpledrm

On one ANGLER-VN2, the [DRM test](README.md) completed CP_ME_INIT, CP_NOP and CP_MEM_WRITE at 180 MHz with both interrupts, the expected scratch value and all 1023 guards intact. The first UI trial passed both pixel tests on FD430, reported OpenGL ES 3.0 with Mesa 26.3.2 and ran FemtoVG on the same shell PID with zero failed starts. The combined build also passed the overlay test. A writable boot ran GL with working RTC, indicator LEDs, vibrator and Bluetooth controller, but lost Wi-Fi when the early firmware directory disappeared. After the firmware handover fix, another overlay boot confirmed BCM4358 startup, retained files and wlan0 alongside the GL shell. Verify the writable boot separately. The fixed clock and power votes have no thermal throttling. Keep tests supervised until the watchdog and fallback have been verified on this build.

## Build

Use an arm64 Docker host and run from the checkout root.

~~~sh
docker run --rm -v "$PWD":/src -w /src -e OUT=/src/devices/huawei-angler/out/gpu-ui \
    alpine:3.22 sh devices/huawei-angler/build.sh
~~~

This profile applies patches 0001 through 0023, 0030 through 0035 and 0040 through 0041 for board 8023. It includes the PM8994 RTC, PMI8994 vibrator and RGB indicator, BCM4358 Bluetooth with the ROM fallback and the [stage 1 camera ID diagnostic](../camera-stage1.md). The three camera modules are in /angler-gpu/camera for manual loading after USB is ready. The build excludes CAMSS streaming and ADSP audio experiments. The initramfs carries the signed regulatory database, BCM4358 PCIe firmware and Angler calibration. The mount stage waits up to five seconds for wlan0 and copies the firmware to the temporary GPU directory before switching roots so delayed requests and CPU fallback boots still have access. This is the default build. Set GPU_UI=0 for the software-only recovery image. Set GPU_TEST=1 for the standalone DRM command test.

Use the installed [Angler rootfs](../README.md) with the updated /init and /usr/local/sbin/angler-rtc for wall clock restore and save, the A53 CPU hook, current cheip-session, scale factor 2 and USB shell. Mesa must supply freedreno for A4xx and KMSRO. On postmarketOS edge the package set is `mesa-dri-gallium mesa-egl mesa-gbm mesa-gles libdrm mesa-utils`. The cached rootfs already includes these. The shell uses Slint's LinuxKMS backend directly.

* `gpu-ui-test.img` mounts userdata read-only with journal replay disabled. A RAM overlay holds changes. The test runs eglinfo on GBM after both shader tests and starts a 150-second reset timer during pre-init.
* `boot.img` mounts userdata normally and allows persistent changes. It uses the installed rootfs timeout policy. Use this only after the overlay works.

Use lk2nd and the 127-second PMIC watchdog before RAM boot. Never flash either image. Use a trusted cable and host because the development rootfs exposes a root shell. The [mount stage](ui-mount) makes a temporary copy of the installed init, runs the GPU checks after USB and watchdog setup, and bind-mounts matching CPU helpers for this boot. No CPU module push is needed on a rootfs with both existing files in /usr/local/lib/angler. Matching angler_mx.ko and angler_s8.ko are also available beside boot.img. The writable image may leave an empty /angler-gpu mount point. The normal shell, session, GPU modules and firmware files on disk are unchanged.

## Observe the overlay boot

Read these through USB ACM. Allow OpenRC to start, take two samples ten seconds apart and reset once the trace is saved.

~~~sh
cat /angler-gpu/result /angler-gpu/probe.log
grep -Ei 'renderer|EGL vendor|EGL version' /angler-gpu/egl.log
cat /angler-gpu/sample
sleep 10
cat /angler-gpu/sample
/usr/local/sbin/wdreboot
~~~

The [probe](gles.c) checks an offscreen triangle on renderD128 and another triangle on a simpledrm GBM window. It creates and removes an XRGB8888 framebuffer without modesetting. Both must report FD430 or Adreno 430. Slint then presents through simpledrm while the original MDP scaler and 60 Hz kick continue running. The GPU IOVA is never programmed into the display pipes.

Require both readbacks, the same shell PID with DRM master on card0, an open renderD128, 720x1280 active, `SLINT_BACKEND=linuxkms-femtovg`, the FemtoVG OpenGL log, a stable gpu-ui-started timestamp and gpu-ui-fails=0. Confirm A53 nominal 1555.200 MHz, configured USB and watchdog. Check Wi-Fi on both images with the following commands after startup.

~~~sh
sh /angler-gpu/ui-status | grep '^wifi'
dmesg | grep -Ei 'brcmfmac.*(Firmware: BCM4358|Dongle setup failed|Firmware has halted or crashed)'
~~~

Require `wifi=wlan0`, `wifi-firmware=ready` and the BCM4358 firmware version. Reject dongle setup errors and firmware crashes. A missing board-specific binary alone is normal when the generic binary loads. These checks do not establish association or Internet access.

The markers alone do not identify the renderer. The collector ignores old log bytes from earlier boots. The gl-first-seen value is the uptime when this PID first reported GL to the sampler, with two-second sampling precision.

## Fallback

[Startup](ui-start) gates GL through a temporary bind mount of the installed session. Missing dependencies, a failed probe or a 40-second deadline select linuxkms-software. The existing session handles repeated short-lived crashes. The file /etc/angler-gpu-off skips the GPU on future boots, as does /var/lib/cheip/gpu-ui-off. A kernel hang or an unresponsive GL client can still require a watchdog reset. Use the GPU_UI=0 image for recovery. Preserve pstore before another experiment.
