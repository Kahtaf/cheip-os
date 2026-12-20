# VN2 A53 clock test

Hardware result (ANGLER-VN2, 2026-12-20): every row below passed on the tested kernel: verified rate, cycle count within 2%, a clean 10 s four-core MD5 stress, and a clean return to 768 MHz. 1555.2 MHz also passed 75 s of stress. `files/rootfs-init` now sets 1555.2 MHz at boot. The notes below were written before that test and are kept as the procedure.

Only 864 and 960 MHz have run on this phone. Both returned to 768 and 960 passed 75 seconds of four-core MD5. **1248 through 1555.2 and the S8 helper have only offline tests.** Keep the boot default at 960 or below until hardware validation. There is no thermal governor or usable CPU temperature reading. A steady 30 °C does not establish safe operation. Use a serviced watchdog, external temperature monitoring, reliable power and a physical reset option. Keep storage quiet, A57 off, and suspend, hotplug and all other clock or rail writers disabled.

**Stop on any error, heat, hang, unexpected readback, or hash mismatch.** If a clock or voltage transaction fails, reset via the watchdog. Never force sync, force-load, unload, retry a failed transaction, or write the parameter manually. After a failed upward switch the setter attempts to verify or restore PLL0 while holding its lock. It leaves S8 and PLL1 alone on error. A loss of PLL0 lock, unknown mux, unreadable MMIO, kill or hang can prevent recovery.

## Preflight

Use a fresh four-core lk2nd boot of this project's `out/cheip-boot.img` with automatic clock changes disabled. Install `probe.sh`, `setfreq.sh`, `stress.sh`, `angler-cpufreq.sh`, both modules from `mx/` and executable `out/cyc` together in `/usr/local/lib/angler/`. Use the installed `mem` and util-linux `taskset`. Run as root with debugfs mounted. Execute each block separately and inspect its output before continuing.

```sh
cd /usr/local/lib/angler
uname -r
sha256sum -c <<'SUM'
eb6cd1d513cdf1f02b8972f470d1db69145efd9ce501831d4432557a5179f1a6  /sys/kernel/notes
646e3138817146eb7b5d4cf87ede621101de81380ff8bad94ddd1e025e205189  angler_mx.ko
46dd138cfb4d521c02f23e4b793b89bb687f93c8252bb4b315a21bc05c923bd7  angler_s8.ko
SUM
zcat /proc/config.gz | sha256sum
cat /sys/bus/platform/drivers/qcom-rpmpd/*/state_synced
dmesg | grep -Ei 'rpm|scm|failed to sync'
sh probe.sh
/usr/bin/taskset -c 0 ./cyc
```

Require 6.16.0, three OKs, config `f4e7e6260802db769dac8cf7eb93bc3572369a400a9178ee4e9ad87c6e5922cb`, settled sync 1 and no RPM/SCM errors. Match [the boot capture](qa/boot.txt) including mux 0x80000004, PLL0 locked at 768 MHz, idle SAW, S8 0xb8 and both MX domains off-0. Expect about 764–768 MHz when quiet. If already at the verified 960 with MX held, return with `/usr/bin/taskset -c 0 sh setfreq.sh 768` and check the restored state below before loading S8. Skip the MX insertion if already held.

```sh
insmod ./angler_mx.ko
cat /sys/module/angler_mx/parameters/corner
pd=/sys/kernel/debug/pm_genpd/mx_ao
cat "$pd/current_state" "$pd/perf_state" "$pd/devices"
dmesg | tail -40
```

Require successful load, then 6, on, 6, angler_mx_hold and no errors. Keep this request until reboot. For tests only up to 960, skip S8 insertion and omit the two parameter reads below.

```sh
insmod ./angler_s8.ko
p=/sys/module/angler_s8/parameters
cat "$p/cci_khz" "$p/s8_uv"
dmesg | tail -20
```

Loading only reads. Require CCI above zero and at most 600000 kHz, S8 1000000 and a matching `angler_s8` kernel log including the raw CCI mux. The probe reports the live module rate when loaded. If CCI cannot be decoded, changes, or exceeds this bound, **do not attempt EARLY**. If the read-only preflight fails, 960 remains the highest hardware-tested option on a fresh boot.

### CCI preflight diagnostics

The secure mux capture and the five PLL words came from separate boots. The latter used dev-smp5 with only four cores online. Verify both together on the target kernel before raising S8. Expect

```text
angler_s8: CCI MAIN /1 MODE=0x80000007 L=0x1c ALPHA_LO=0 ALPHA_HI=0 USER_CTL=0x200009
angler_s8: CCI mux 0x80000010, 537600 kHz, rc 0, S8 1000000 uV
```

- For 0x80000010, [HF bits 4:3](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-cpu-8994.c#1162) select 2, CCI PLL MAIN. LF is bypassed. [Bits 6:5](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-cpu-8994.c#1188) are 0 for a [final divisor of 1](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-cpu-8994.c#319).
- MODE bit 31 confirms lock. L=28, [ALPHA disabled](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-alpha-pll.c#446), and 19200 × 28 = 537600 kHz. USER_CTL bit 0 enables MAIN. [Postdivider bits 11:8](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-cpu-8994.c#1105) contain zero, which [Linux 6.16 decodes as /1](https://github.com/torvalds/linux/blob/v6.16/drivers/clk/qcom/clk-alpha-pll.c#L1205-L1226). Both divisors are 1. CCI therefore needs corner 7, 885000 µV on this chip.
- The first decoder required [the downstream /2 setting](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-cpu-8994.c#1126) that [initialization programs](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-alpha-pll.c#415). This rejected the inherited /1 handoff and logged an unset zero rate. Only the captured locked integer tuple is admitted for /1. [Register replay](qa/cci-test.log) includes the capture, a wrong L refusal and the /2 case.
- For an independent raw cross-check, use `sh probe.sh --cci-pll`. The five words come from [the CCI PLL base](https://github.com/torvalds/linux/blob/038d61fd642278bab63ee8ef722c50d10ab01e8f/arch/arm64/boot/dts/qcom/msm8994.dtsi#2259) and [downstream offsets](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-alpha-pll.c#29). The helper logs them before validation. Only SCM reads the secure mux. Normal probe and setter runs use the live module rate, which rechecks the selected PLL and mux. No CCI writes are needed.

## One step at a time

Run the following procedure for each row, beginning at 768 each time. Assign `f` to the exact MHz string in that row. Never loop through the table unattended.

| f | Verified kHz | PLL1 L | HF / LF | S8 µV | VSET | minimum rise from boot |
|---|---:|---:|---|---:|---|---:|
| 864 | 864000 | 90 | 0 / 1 | 1000000 | b8 | — |
| 960 | 960000 | 100 | 0 / 1 | 1000000 | b8 | — |
| 1248 | 1248000 | 65 | 1 / 2 | 1035000 | bf | 15 µs |
| 1344 | 1344000 | 70 | 1 / 2 | 1065000 | c5 | 28 µs |
| 1478.4 | 1478400 | 77 | 1 / 2 | 1105000 | cd | 44 µs |
| 1555.2 | 1555200 | 81 | 1 / 2 | 1125000 | d1 | 53 µs |

```sh
f=864
/usr/bin/taskset -c 0 sh setfreq.sh -n "$f"
```

Require exit 0, no BLOCKED or REFUSED, correct L, and for EARLY an S8 increase before the mux write. MAIN uses LF mask 0x06 value 0x02. EARLY uses HF mask 0x18 value 0x08 and retains LF=2. Dry-run cannot prove SPMI write access, slew, lock or stability.

```sh
/usr/bin/taskset -c 0 sh setfreq.sh "$f" &&
sh probe.sh &&
/usr/bin/taskset -c 0 ./cyc
```

Require `Verified` at the listed kHz, mux 0x80000002 for MAIN or 0x8000000c for EARLY, PLL1 MODE 0x8000000f ignoring bit 30, PLL0 still locked, matching S8, unchanged CCI and MX_AO on at 6. Expect cycles near nominal. Preemption lowers the estimate. If uncertain, skip stress and return to 768.

```sh
sh stress.sh 10
```

Require exit 0 and four reports for CPUs 0–3, each with positive runs and bad=0. Under external thermal observation, repeat with `sh stress.sh 75` only if the short run is clean and temperature is controlled. A brief clean run does not qualify unattended sustained use. Return promptly after each test. For any stress failure, abandon escalation and return to 768 if responsive.

```sh
/usr/bin/taskset -c 0 sh setfreq.sh -n 768 &&
/usr/bin/taskset -c 0 sh setfreq.sh 768 &&
sh probe.sh &&
/usr/bin/taskset -c 0 ./cyc
dmesg | tail -40
```

Require verified 768000 kHz, mux 0x80000004, PLL0 MODE 0x80000007, PLL1 MODE bits 29:0 clear (0x40000000 is normal), S8 back at 0xb8, MX_AO still 6, baseline cycles and no new errors. Cool down before changing `f`. To test rollback to 960 from a successful EARLY run, substitute 960 in both return commands, check the 960 row, then repeat the return block for 768. Every PLL1-to-PLL1 change passes through confirmed PLL0 before disabling PLL1 or adjusting S8. Reboot to release MX.

## Boot service

After mounting procfs, sysfs and debugfs and making /run and /var/log writable, invoke once on a fresh boot, for example

```sh
sh /usr/local/lib/angler/angler-cpufreq.sh 960
tail -30 /var/log/angler-cpufreq.log
```

The argument uses the table or 768. The script checks the kernel notes and boot baseline, waits up to 120 seconds for rpmpd sync, loads MX and only loads S8 for EARLY, then runs the guarded setter pinned to CPU0. Require exit 0 and the requested verified rate. On error inspect the log for fallback status and reset before retry. Do not run another clock service in parallel. This script sets a fixed rate for one boot and installs no persistent policy.

## Evidence and limits

- [DT S8](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/arch/arm/boot/dts/qcom/msm8994-regulator.dtsi#539) caps the rail at 1180000 µV. [DT CPR](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/arch/arm/boot/dts/qcom/msm8994-regulator.dtsi#700) selects [interpolated open-loop ceilings](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/regulator/cpr-regulator.c#1947). [Initial voltages](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/regulator/cpr-regulator.c#3235) start there and closed-loop can request less. Added margin is **0 mV** for EARLY. The helper accepts only the five table values. The 1 V floor protects the inherited shared supply.
- [S8 driver](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/regulator/spm-regulator.c#145) writes a single VSET byte on SPM bypass or failure. The temporary PWM workaround is specific to subtype 08. This is [FTS2.5](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/regulator/spm-regulator.c#314), subtype 09, AUTO 0x40, [range 0](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/regulator/spm-regulator.c#58), 80000 + 5000 × VSET µV. [STEP_CTRL](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/regulator/spm-regulator.c#453) 0x82 gives 19200 × 5000 / (1000 × 8 × 4) × 4/5 = 2400 µV/µs. The module waits ceil(abs(delta)/2400) µs in either direction and checks readback. The setter waits another millisecond and checks the parameter and debugfs. VSET confirms programming only. No ADC or droop measurement is available.
- [CCI shares APC0](https://github.com/torvalds/linux/blob/038d61fd642278bab63ee8ef722c50d10ab01e8f/arch/arm64/boot/dts/qcom/msm8994.dtsi#2265). [CCI frequency ceilings](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/arch/arm/boot/dts/qcom/msm8994-v2.dtsi#117) of 300, 384, 537.6 and 600 MHz select corners 4, 5, 7 and 9, requiring 855, 870, 885 and 945 mV on these fuses. 729.6 and 787.2 need 1035 and 1065 mV and are excluded. Both [clients](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-cpu-8994.c#1400) pass [INT_MAX as the upper bound](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock.c#90), allowing the A53 to raise the shared vote. The module reads [the secure mux](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-cpu-8994.c#1138), [divider](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-cpu-8994.c#319) and, only if selected, [CCI PLL](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-alpha-pll.c#446). It assumes the stock 600 MHz GPLL0 and 19.2 MHz XO. The downstream driver [requests 300 MHz](https://android.googlesource.com/kernel/msm/+/9142a68b659e77c2f8830927fe3f53720a49c810/drivers/clk/qcom/clock-cpu-8994.c#2111) after handoff. That does not identify the inherited rate here.
- `../build.sh` builds both modules against the kernel it has just built. The hashes in this file (kernel notes, modules, config) are those of the tested build; a rebuild gives new ones, so take them from your own build. [Build log](qa/cci-build.log) records vermagic and hashes. CONFIG_MODVERSIONS is off. [Offline replay](qa/test.sh) mocks hardware and never tests physical regulator ownership, SCM permissions, timing or thermal limits. Linux's PMIC regmap is shared. The helper serializes its own parameter operations and checks for drift. It cannot exclude another firmware or kernel writer.
