# VN2 A53 clock test

Offline-tested only. Use the four-core lk2nd boot from `out/cheip-boot.img`, a serviced watchdog and a physical reset option. Keep storage quiet, A57 off, and suspend, hotplug and other clock or rail control disabled. Run as root from one directory containing `probe.sh`, `setfreq.sh`, `mx/angler_mx.ko` copied as `angler_mx.ko`, and executable `out/cyc` copied as `cyc`. Use the installed `mem`.

**Stop at any failed check.** Run one block at a time. If a live transition fails, reset through the watchdog. Never retry, force sync, force-load or unload the module.

## Check the boot before loading anything

```sh
uname -r
sha256sum -c <<'SUM'
eb6cd1d513cdf1f02b8972f470d1db69145efd9ce501831d4432557a5179f1a6  /sys/kernel/notes
646e3138817146eb7b5d4cf87ede621101de81380ff8bad94ddd1e025e205189  angler_mx.ko
SUM
zcat /proc/config.gz | sha256sum
cat /sys/bus/platform/drivers/qcom-rpmpd/*/state_synced
dmesg | grep -Ei 'rpm|scm|failed to sync'
sh probe.sh
/usr/bin/taskset -c 0 ./cyc
```

Require 6.16.0, two OKs, config `f4e7e6260802db769dac8cf7eb93bc3572369a400a9178ee4e9ad87c6e5922cb`, sync 1, and no RPM/SCM errors. Match the [recorded boot](qa/boot.txt) including PLL0 at 768, PLL1 MODE 0x41000000, idle SAW, S8 at 1000000 µV and both MX domains off-0. Require the watchdog to remain active and a working baseline counter. Expect roughly 764–768 MHz when quiet.

## Hold MX until reboot

```sh
insmod ./angler_mx.ko
cat /sys/module/angler_mx/parameters/corner
pd=/sys/kernel/debug/pm_genpd/mx_ao
cat "$pd/current_state" "$pd/perf_state" "$pd/devices"
dmesg | tail -40
```

Require successful load, then `6`, `on`, `6`, `angler_mx_hold` and no errors. This changes the RPM power request for MX. Linux can confirm the request only. The normal `mx` domain can remain off-0.

## First round trip

```sh
/usr/bin/taskset -c 0 sh setfreq.sh -n 864
```

Require exit 0, no BLOCKED or REFUSED, L=0x5a and LF mask 0x06 value 0x02. Dry-run prints proposed writes. It cannot predict whether PLL1 MODE will clear or lock.

```sh
/usr/bin/taskset -c 0 sh setfreq.sh 864 &&
sh probe.sh &&
/usr/bin/taskset -c 0 ./cyc
```

Expect `Verified 864000 kHz`, HF=0 LF=1, PLL1 MODE 0x8000000f and nominal 864.000 MHz. Check S8 and MX are unchanged. Return promptly even if the counter is low.

```sh
/usr/bin/taskset -c 0 sh setfreq.sh -n 768 &&
/usr/bin/taskset -c 0 sh setfreq.sh 768 &&
sh probe.sh &&
/usr/bin/taskset -c 0 ./cyc
```

Require `Verified 768000 kHz`, HF=0 LF=2, PLL0 MODE 0x80000007, PLL1 MODE zero and baseline cycles again. Check for heat or new errors before continuing.

## Second round trip

Only after a clean first round trip, repeat with L=0x64 and nominal 960.000 MHz.

```sh
/usr/bin/taskset -c 0 sh setfreq.sh -n 960 &&
/usr/bin/taskset -c 0 sh setfreq.sh 960 &&
sh probe.sh &&
/usr/bin/taskset -c 0 ./cyc
```

```sh
/usr/bin/taskset -c 0 sh setfreq.sh -n 768 &&
/usr/bin/taskset -c 0 sh setfreq.sh 768 &&
sh probe.sh &&
/usr/bin/taskset -c 0 ./cyc
```

`cyc` counts one second of user cycles, so preemption can lower its reading. Expect it close to each nominal rate. Reboot after testing to release MX. See [PLAN](PLAN.md) for evidence and limits.
