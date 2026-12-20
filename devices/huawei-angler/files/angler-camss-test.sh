#!/bin/sh
# Run on a fresh stage2 RAM boot after copying the bundle to /tmp.
set -eu
cd "$(dirname "$0")"
report() {
	dmesg | grep -Ei 'camss|fda0|imx179|angler-rails|CCI:|CCI HW|[0-9]+-001[0a]|Oops|paging request|Unknown symbol|deferred probe' | tail -100 || :
	grep -Ei 'camss|fda0|001[0a]|angler' /sys/kernel/debug/devices_deferred 2>/dev/null || :
}
trap report EXIT
load() {
	mod=$1; shift
	echo "Loading $mod $*"
	insmod "./$mod.ko" "$@"
}
for m in mc videodev v4l2-async v4l2-fwnode videobuf2-common videobuf2-memops videobuf2-dma-sg videobuf2-v4l2 i2c-qcom-cci angler-rails; do
	load "$m"
done
sleep 2
readlink /sys/bus/platform/devices/angler-camera-rails/driver
load angler-imx179 rear="${REAR:-0}"
sleep 1
dmesg | grep -E 'imx179|front ID|rear candidates' | tail -28 || :
load qcom-camss read_versions="${VERSIONS:-0}"
sleep 3
graph=0
for d in /dev/media[0-9]*; do
	[ -c "$d" ] || continue
	if ./capture "$d"; then graph=1; fi
done
nodes=0
for n in /sys/class/video4linux/video*/name; do
	[ -f "$n" ] || continue
	case $(cat "$n") in
		msm_vfe0_video*)
			d=${n%/name}
			./capture "/dev/${d##*/}"
			nodes=$((nodes+1))
			;;
	esac
done
echo "graph=$graph VFE0 video nodes=$nodes"
[ "$graph" = 1 ] && [ "$nodes" = 3 ] || exit 1
if [ "${VERSIONS:-0}" = 1 ]; then
	for block in CSID2 PHY2 VFE0; do dmesg | grep "$block version"; done
fi
echo 'PASS: front sensor graph and V4L2 enumeration only'
