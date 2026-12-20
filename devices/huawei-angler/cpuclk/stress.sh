#!/bin/sh
# Hash the same 16 MiB on each A53. Any mismatch or failed worker fails the run.
set -eu
seconds=${1:-60}
case "$seconds" in ''|*[!0-9]*|0) exit 2;; esac
blob=$(mktemp /tmp/angler-md5.XXXXXX)
trap 'rm -f "$blob"' EXIT
dd if=/dev/urandom of="$blob" bs=1M count=16 2>/dev/null
ref=$(md5sum < "$blob")
worker() {
    runs=0
    bad=0
    end=$(( $(cut -d. -f1 /proc/uptime) + seconds ))
    while [ "$(cut -d. -f1 /proc/uptime)" -lt "$end" ]; do
        sum=$(taskset -c "$1" md5sum < "$blob")
        runs=$((runs+1))
        if [ "$sum" != "$ref" ]; then bad=$((bad+1)); break; fi
    done
    echo "cpu$1 runs=$runs bad=$bad"
    [ "$runs" -gt 0 ] && [ "$bad" = 0 ]
}
pids=
for c in 0 1 2 3; do
    worker "$c" &
    pids="$pids $!"
done
sleep $((seconds / 2))
echo "mid temps: $(cat /sys/class/thermal/thermal_zone*/temp | tr '\n' ' ')"
rc=0
for pid in $pids; do wait "$pid" || rc=1; done
echo "end temps: $(cat /sys/class/thermal/thermal_zone*/temp | tr '\n' ' ')"
exit "$rc"
