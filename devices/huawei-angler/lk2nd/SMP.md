# Angler A53 spin-table bring-up

Built and checked offline against Linux 6.16. **No phone test yet.** No flash
or partition changes are needed. The test bootloader is `out/lk2nd-smp.img`.
Its SHA-256 is `cc3ed746137082f604af4654eccb9dfe730cb0fb265801f117220e0b61784d97`.
The patch is `lk2nd/0001-msm8994-smp.patch` against [lk2nd 23.1](https://github.com/msm8916-mainline/lk2nd/tree/e9c8b21735c13dd7ace808b1e35451638f0a0c6d).

## Test from the project directory

Start from **stock fastboot**. The commands below are for the hardware operator.
Use a fresh lk2nd boot for each run. The current dev-boot.sh loads the original
lk2nd if you run it from stock fastboot, so start the experimental one first.

```sh
SER=<your fastboot serial>
fastboot -s "$SER" boot out/lk2nd-smp.img
sleep 4
fastboot -s "$SER" getvar lk2nd:version
fastboot -s "$SER" oem log && fastboot -s "$SER" get_staged out/smp/preflight.log
grep -E 'Detected device|Angler SMP' out/smp/preflight.log
```

Expect `23.1-angler-smp`, `Detected device: Huawei Nexus 6P (compatible: huawei,angler)`
and `Angler SMP: A53 only, opt in with lk2nd.angler-smp nr_cpus=2..4`.
Check that before proceeding. The watchdog must be armed before the Linux
boot. The following wrapper recognizes a running lk2nd and arms it.

```sh
WD=127 SHELLWAIT=150 ./dev-boot.sh out/dev-smp2.img
./phone.py 'cat /proc/cmdline; cat /sys/devices/system/cpu/online; dmesg | grep -E "Booted secondary|SMP:|failed to boot|spin-table"'
./phone.py 'od -An -tx1 /proc/device-tree/reserved-memory/spin-table@31000000/lk2nd,acc-mask'
```

Expect `0-1`, `CPU1: Booted secondary processor 0x0000000001` and
`SMP: Total of 2 processors activated.` For the four-core run, reset the dev
init with `./phone-reset.sh`, repeat from stock fastboot and use
`out/dev-smp4.img`. Look for CPUs 1, 2 and 3, online range `0-3` and total 4.
Only after that, `out/cheip-boot-smp4.img` boots the installed Cheip system
on userdata. Use `SHELLWAIT=200` there. The dev images run from initramfs.

At handoff LK logs `Angler SMP: Booting CPU1 @ 0xf909b000`, then CPU2 at
`0xf90ab000` and CPU3 at `0xf90bb000` if requested. These occur **after**
the last fastboot command. A new lk2nd session has a fresh log. The
big-endian DT mask records which ACC sequences and wake clears finished,
e.g. `00 00 00 02` for CPU1 or `00 00 00 0e` for CPU1–3. This does not
prove the CPUs ran. Use Linux's online list and dmesg for that. A missing
node means the handler was skipped or could not reserve the page. A zero
mask suggests table setup, SCM, L2 or the final wake clear failed.

If it hangs, allow the PMIC watchdog to return to stock fastboot. Collect
the previous kernel log with the existing `./lk2nd-fetch.sh smp-failure`
if useful. A pre-kernel hang can leave only stale ramoops. A hang before
the watchdog is armed can require physical reset. For rollback use the
original `./dev-boot.sh out/dev.img` from stock fastboot. The original
single-core image also skips SMP under the experimental lk2nd.

## Design and limits

The exact four-core Linux command line used here is

```
console=tty0 nr_cpus=4 lk2nd.angler-smp clk_ignore_unused pd_ignore_unused nokaslr panic=10 lk2nd.pass-ramoops rdinit=/init
```

Replace 4 with 2 or 3 for smaller runs. Omit `maxcpus`. LK uses the explicit
`nr_cpus` value, so `maxcpus` alone would not limit LK's power-up operations.
The handler needs both the bare opt-in flag and a limit of 2–4. It gates on
the detected device, the kernel DT compatible, AArch64, absence of /psci,
boot MPIDR 0 and the SCM multicore API. It checks each requested CPU's
compatible and MPIDR before issuing per-core cold-boot calls. No A57
entry point, ACC, voltage or cluster start is programmed. No CPU hotplug,
retention voltage setup, power collapse or DVFS support is added.

Keep Linux patches 0001–0007, including the CPU nodes' original
`enable-method = "psci"` and patch 0002's deletion of /psci. No 0008 needed.
LK's normal [spin-table path](https://github.com/msm8916-mainline/lk2nd/blob/23.1/lk2nd/smp/spin-table/spin-table.c)
calls PSCI_VERSION even with force. The angler handler bypasses that path,
reuses its A64 WFE trampoline, reserves 4 KiB in the live DT at 0x31000000
and sets spin-table with release address 0x31000088 on the selected A53s.
This page is in ordinary DRAM in out/boot-I.ramoops.txt, above the end
of the download buffer and lk2nd's relocated ramoops at 0x30100000.
Recheck the map before using a different layout. Linux's
[spin-table driver](https://github.com/torvalds/linux/blob/v6.16/arch/arm64/kernel/smp_spin_table.c)
writes a common pen address and then selects each CPU by MPIDR.

[Android angler 3.10](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/)
on android-msm-angler-3.10-oreo-m5 supplies the hardware sequence.

- [cpu_ops.c](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/soc/qcom/cpu_ops.c),
  [scm-boot.c](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/soc/qcom/scm-boot.c)
  and [flags](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/include/soc/qcom/scm-boot.h)
  specify SCM BOOT 0x11 with arguments address, 1 shifted by CPU, 1, 1,
  all ones, 3 (AArch64 cold boot). LK calls through its 32-bit SCM interface.
- [cpu_pwr_ctl.c](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/soc/qcom/cpu_pwr_ctl.c)
  defines msm8994_unclamp_secondary_arm_cpu. ACC +0x14 gets 1, 3 and +4 gets
  0x79, 0x7d, 0x3d, 0x3c, 0x0c, 0x8c, with barriers and delays of
  1, 1, 2, 2, 0, 1, 0, 0 microseconds. Check L2 bits 9 and 28 first. If
  SPM is sleeping, use the secure wake bit with a bounded wait and clear it
  after unclamping. Fail closed if cluster 0 is off. This omits the separate
  downstream LDO retention programming because no retention is requested.
- [msm8994.dtsi](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/arch/arm/boot/dts/qcom/msm8994.dtsi)
  and [v2 PM](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/arch/arm/boot/dts/qcom/msm8994-v2-pm.dtsi)
  give the second ACC reg tuples, L2 control 0xf900d014, SPM status
  0xf901200c and secure wake 0xf911210c. Cross-checked against stock VN2.
  [Bullhead](https://github.com/torvalds/linux/blob/v6.16/arch/arm64/boot/dts/qcom/msm8992-lg-bullhead.dtsi)
  also removes PSCI. I found no ready angler SMP implementation in the
  [Lumia board support](https://github.com/torvalds/linux/blob/v6.16/arch/arm64/boot/dts/qcom/msm8994-msft-lumia-octagon.dtsi)
  or upstream lk2nd.

## Reproduce and verify

The build used an isolated Docker volume angler-work-smp and Alpine 3.22
on arm64. In a fresh case-sensitive working directory, mount the project
as /src and run the following inside that container.

```sh
apk add --no-cache build-base git gcc-arm-none-eabi python3 dtc dtc-dev tar patch bash gzip
git clone --depth 1 --branch 23.1 https://github.com/msm8916-mainline/lk2nd.git lk
cd lk
git apply /src/lk2nd/0001-msm8994-smp.patch
make -j6 LKLE_CFLAGS=-Werror TOOLCHAIN_PREFIX=arm-none-eabi- LK2ND_VERSION=23.1-angler-smp lk2nd-msm8994
cd build-lk2nd-msm8994
python3 /src/mkbootimg.py --kernel lk.bin-dtb --ramdisk ramdisk.img --cmdline lk2nd \
  --ramdisk_offset 0x1000000 --tags_offset 0x100 -o /src/out/lk2nd-smp-rebuilt.img
```

The final repack matches the existing all-revs header and omits the stock
make target's trailing SEANDROIDENFORCE marker. All ten appended LK DTBs
match the working all-revs image byte for byte, including the VN2 PMIC ID.
The linker emits the same RWX LOAD warning as the unmodified build.
Linux test images use the existing dev.img and cheip-boot.img with only
the command line changed. Their payloads are byte-identical to the originals.
No kernel rebuild or shared kernel volume was used.

Offline QA in out/smp includes verified.log, sha256sums.txt, source snapshots,
test-smp.sh and host.log. With out/smp mounted as /smp in the build
container, run `sh /smp/test-smp.sh`. The host test uses libfdt and the
handler source with hardware operations stubbed. It checks 13 cases on
each of 18 Linux DTBs, including CPU limits, opt-out, error paths, per-CPU
SCM masks and ACC writes. It cannot verify firmware behavior, cache
coherency, physical power transitions or Linux's actual secondary entry.
