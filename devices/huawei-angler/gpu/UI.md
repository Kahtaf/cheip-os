# Cheip on the A430 and simpledrm

On one ANGLER-VN2, the [DRM test](README.md) completed CP_ME_INIT, CP_NOP and CP_MEM_WRITE at 180 MHz with both interrupts, the expected scratch value and all 1023 guards intact. This next stage needs hardware verification. The fixed clock and power votes have no thermal throttling. Keep tests supervised until the watchdog and fallback have been verified on this build.

## Build

Use an arm64 Docker host and run from the checkout root.

~~~sh
docker run --rm -v "$PWD":/src -w /src -e GPU_UI=1 -e OUT=/src/devices/huawei-angler/out/gpu-ui \
    alpine:3.22 sh devices/huawei-angler/build.sh
~~~

This profile applies kernel patches 0001 through 0023 for board 8023. It retains the original display, touch, A53 helpers, Wi-Fi firmware and watchdog. It excludes subsequent peripheral experiments. The normal build without GPU_UI stays available.

Use the installed [Angler rootfs](../README.md) with its CPU hook, current cheip-session, scale factor 2 and USB shell. Mesa must supply freedreno for A4xx and KMSRO. On postmarketOS edge the package set is `mesa-dri-gallium mesa-egl mesa-gbm mesa-gles libdrm mesa-utils`. The cached rootfs already includes these. The shell uses Slint's LinuxKMS backend directly.

* `gpu-ui-test.img` mounts userdata read-only with journal replay disabled. A RAM overlay holds changes. The test runs eglinfo on GBM after both shader tests and starts a 150-second reset timer during pre-init.
* `boot.img` mounts userdata normally and allows persistent changes. It uses the installed rootfs timeout policy. Use this only after the overlay works.

Use lk2nd and the 127-second PMIC watchdog before RAM boot. Never flash either image. Use a trusted cable and host because the development rootfs exposes a root shell. The [mount stage](ui-mount) makes a temporary copy of the installed init, runs the GPU checks after USB and watchdog setup, and bind-mounts matching CPU helpers for this boot. The writable image may leave an empty /angler-gpu mount point. The normal shell, session, GPU modules and firmware files on disk are unchanged.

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

Require both readbacks, the same shell PID with DRM master on card0, an open renderD128, 720x1280 active, `SLINT_BACKEND=linuxkms-femtovg`, the FemtoVG OpenGL log, a stable gpu-ui-started timestamp and gpu-ui-fails=0. Confirm A53 nominal 1555.200 MHz, wlan0, configured USB and watchdog. The markers alone do not identify the renderer.

## Fallback

[Startup](ui-start) gates GL through a temporary bind mount of the installed session. Missing dependencies, a failed probe or a 40-second deadline select linuxkms-software. The existing session handles repeated short-lived crashes. The file /etc/angler-gpu-off skips the GPU on future boots, as does /var/lib/cheip/gpu-ui-off. A kernel hang or an unresponsive GL client can still require a watchdog reset. Use the regular CPU image for recovery. Preserve pstore before another experiment.
