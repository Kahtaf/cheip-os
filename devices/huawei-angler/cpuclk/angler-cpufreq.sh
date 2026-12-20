#!/bin/sh
# Once per fresh VN2 boot, after /proc, sysfs, debugfs, /run and /var/log.
set -eu
exec >>/var/log/angler-cpufreq.log 2>&1
echo "=== $(date) A53 boot request ${1-} MHz ==="
cd /usr/local/lib/angler
matched_kernel=0
failed() {
    rc=$?
    trap - EXIT
    if [ "$rc" -ne 0 ]; then
        if [ "$matched_kernel" = 0 ]; then echo 'Invalid request or kernel, no clock writes'; exit "$rc"; fi
        echo "FAILED (rc=$rc), checking boot parent"
        # setfreq handles post-switch failures while holding the clock lock.
        # Never attempt an unguarded second switch or a voltage drop.
        if ( . ./probe.sh; [ "$khz:$mux:$m0:$u0" = "768000:$((0x80000004)):$((0x80000007)):$((0x11f))" ] ); then
            echo 'A53 at 768 MHz. Reset before retry.'
        else
            echo 'CRITICAL: fallback unverified, reset required'
        fi
    fi
    exit "$rc"
}
trap failed EXIT
trap 'exit 1' HUP INT TERM
[ "$#" = 1 ] || exit 2
case "$1" in
    768|864|960) high=0;;
    1248|1344|1478.4|1555.2) high=1;;
    *) echo 'unsupported A53 MHz'; exit 2;;
esac
[ "$(uname -r)" = 6.16.0 ]
echo 'eb6cd1d513cdf1f02b8972f470d1db69145efd9ce501831d4432557a5179f1a6  /sys/kernel/notes' | sha256sum -c -
matched_kernel=1
( . ./probe.sh; [ "$khz:$mux:$s8" = "768000:$((0x80000004)):1000000" ] )
if [ "$1" = 768 ]; then echo 'Keeping 768 MHz'; exit 0; fi
i=0
until [ "$(cat /sys/bus/platform/drivers/qcom-rpmpd/*/state_synced 2>/dev/null)" = 1 ]; do
    [ "$i" -lt 120 ] || { echo 'rpmpd sync timed out'; exit 1; }
    sleep 1
    i=$((i+1))
done
# state_synced may become visible just before the callback runs.
sleep 1
echo "rpmpd synced after ${i}s"
[ -r /sys/module/angler_mx/parameters/corner ] || insmod ./angler_mx.ko
if [ "$high" = 1 ]; then
    [ -r /sys/module/angler_s8/parameters/s8_uv ] || insmod ./angler_s8.ko
fi
/usr/bin/taskset -c 0 sh ./setfreq.sh "$1"
