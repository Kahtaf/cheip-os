# Angler VN2 Adreno 430 render test

This opt-in RAM image exercises Linux 6.16 drm/msm on board 8023. The default build uses these patches for the [Cheip UI](UI.md). GPU_UI=0 skips patches 0017 through 0023. The test uses the bootloader framebuffer and a separate DRM render node. It does not mount userdata, start the shell, or enable Wi-Fi. It exposes a root shell over USB ACM. Use a trusted host and cable.

On VN2, run 4 passed CP_ME_INIT and both distinct fences with interrupt status 0x00100000, no errors, scratch 0x4301c0de and all 1023 guards unchanged. The phone returned to fastboot. Continue with the [Cheip UI trial](UI.md).

## Build

From the checkout root on an arm64 Docker host, run

~~~sh
docker run --rm -v "$PWD":/src -w /src -e GPU_TEST=1 alpine:3.22 \
    sh devices/huawei-angler/build.sh
~~~

The output is `devices/huawei-angler/out/angler-gpu.img`. The [package script](package.sh) checks board resources and fetches the two A420 firmware files, license and notice from [linux-firmware 20250627](https://gitlab.com/kernel-firmware/linux-firmware/-/tree/20250627/qcom). [SHA256SUMS](SHA256SUMS) pins all four. GPU_FW can point to a directory of the four pinned files inside the container.

## Hardware gate

Use the VN2 four-core lk2nd RAM boot path, with the PMIC watchdog armed for 127 seconds before launch and ramoops passed through. Never flash this test. The [initramfs](init) starts a 30-second watchdog petter and a 240-second boot limit. The USB shell must be up before any GPU module loads. Run this once through ACM and save the result on the host.

~~~sh
setsid /bin/gpu-check </dev/null >/tmp/gpu.log 2>&1 &
cat /tmp/gpu.log
dmesg | sed -n '/angler-gpu begin/,$p'
~~~

Repeat only the two reads until `gpu-check exit=` appears or 72 seconds have elapsed. Keep collecting through kernel diagnostics. In particular, the driver core reports extending the deferred probe timeout while modules load. This records an extension of the deadline. [The check](check) starts an independent reset after 90 seconds. Request an earlier reset with `/sbin/wdreboot` once the trace is saved. A black or static panel is expected. If the device stops answering, wait for the watchdog and recover pstore on the next known-good boot. A hang or external abort may prevent cleanup. Keep logs private and remove device identifiers before sharing.

Require the 180 MHz corner 4 message, checked PTBL and SCM restore 18, both ARM_V7S contexts, OCMEM 8 ports / 4 regions / 32 macros, Loaded GMEM, Adreno A430.1 and Loaded firmware. [The DRM client](ring.c) must report distinct completed CP_NOP and CP_MEM_WRITE fences, scratch=4301c0de, 1023 unchanged guards, zero errors and gpu-check exit=0. Reject kernel errors, timeouts, IOMMU faults and GPU recovery even with a matching scratch value.

## Command processor diagnostics

The test passes `a430_diag=1` to [msm](../kernel/0022-drm-msm-adreno-430-1.patch) for this boot. The parameter defaults to off. Check the following in the kernel log or ramoops.

* `angler-ring` records the open, parameter queries, allocations, submissions, waits and readback. The render node open triggers firmware and CP initialization.
* `CP_ME_INIT` should progress from begin to flushed to idle. A fresh 18-word packet puts the software write pointer at 18. Compare the hardware read and write pointers, RBBM_STATUS and interrupt bits. The diagnostic path allows two extra seconds for the first fetch before the normal idle check.
* Each submit reports a hardware sequence number and samples the memory fence for up to 10 ms. Pending means the sample window ended. The normal IRQ and DRM fence path still decides completion. Check IRQ errors and compare the sequence number to the GPU-written fence. Userspace fence IDs are separate. CPU preparation and fence waits each have a ten-second deadline.

## Scope and limitations

The [MSM8994 power supplier](../kernel/0020-soc-qcom-msm8994-gpu-power.patch) keeps rails, source, branches, SP/TP and the EBI vote active through reset. It depends on the RPM interconnect handoff and requires no other SMD RPM bandwidth voter. The test kernel enables devfreq cooling registration. Its one fixed operating point offers no frequency reduction. This intentionally has no DVFS or runtime collapse. The settings are unsuitable for persistent use until power management, thermals and repeated rendering have been tested.

The [SMMU driver](../kernel/0021-iommu-qcom-msm8994-gpu.patch) uses the same table for CB0 and CB1. Firmware owns stream routing. The [OCMEM driver](../kernel/0019-soc-qcom-msm8994-ocmem.patch) follows the [Angler local control configuration](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/arch/arm64/configs/angler_defconfig) and [bank staging order](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/soc/qcom/ocmem_core.c). On VN2, region 0 came up at 0x2222, with all four banks powered on. The driver records regions 0 through 2, accepts bank states 2 (on), 4 (off) and 6 (retention), and requires the SCM graphics lock even when every bank is on. It powers up only banks that need it and verifies all three regions before use. After a successful unlock it restores the original bank states. Region 3 stays reserved for video. The measured HW_VERSION and HW_PROFILE are 0x10060000 and 0x00022008.

A successful ring test demonstrates command processing and memory writes. Hardware GLES rendering, buffer sharing with the display and the Slint FemtoVG backend each require a separate test.

Run `python3 devices/huawei-angler/gpu/test-ocmem.py` from the repository root with a host C compiler to exercise the allocation and release code against simulated registers and SCM calls. The test covers every supported handoff, invalid states, lock errors and failed power writes.
