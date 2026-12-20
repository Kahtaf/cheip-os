#!/bin/sh
# Fresh RAM boot. Egress stays local to the phone.
set -eu
cd "$(dirname "$0")"
report() {
	dmesg | grep -Ei 'angler-pipe|angler-bisect|angler-ptbl|iommu sec: pgtable|VFE46|CSI[DP]|phy2 version|VFE0 version|mode_select|rear (standby|model|[0-9a-f]+ ID)|front ID|vfe-bus|fda4|secure init|Unhandled context|iommu fault|unhandled fault|camss.*(failed|timeout|error)|Oops|paging request|unknown symbol|overflow|violation' | tail -165 || :
	grep -Ei 'camss|fda0|fda4|001[0a]|angler' /sys/kernel/debug/devices_deferred 2>/dev/null || :
	grep -Ei 'cci|csid|csiphy|vfe|ispif|qcom-iommu' /proc/interrupts || :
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
dmesg | grep -E 'rear (standby|model|[0-9a-f]+ ID)|front ID|reg 034c' || :
dmesg | grep -q 'front ID 8179 accepted'
[ "${SENSOR_ONLY:-0}" != 1 ] || exit 0
stop=${STOP_AT:-14}
case "$stop" in 0|[1-9]|1[0-9]|2[0-2]) ;; *) echo 'STOP_AT must be 0..22'; exit 2;; esac
restore=${ALLOW_RESTORE:-0}
[ "${SKIP_MMIO:-0}" = 0 ] && [ "${PTBL_ONLY:-0}" = 0 ] || exit 2
[ "$restore" = 0 ] || [ "$restore/$stop" = 1/16 ] || exit 2
# Give the serial wrapper time to persist each breadcrumb before entering the kernel.
before() {
	echo "BEGIN $*"
	sleep 1
}
finish() {
	echo "STOP_AT=$stop completed"
	exit 0
}
before 0 bind
load angler-vfe-bus stop_at="$stop" allow_restore="$restore"
set -- /sys/bus/platform/drivers/angler-vfe-bus/*/step
[ "$#" = 1 ] && [ -w "$1" ] || { echo 'bus step attribute missing'; exit 1; }
attr=$1
echo 'DONE 0 bind'
[ "$stop" != 0 ] || finish
n=0
for action in rpm_ahb mmssnoc_axi s0_axi misc_ahb top top_ahb camss_ahb micro_ahb vfe vfe_ahb vfe_axi vfe_src vfe0 csi_vfe0 VFE0_VERSION vfe_ownership CB0_FSR_read CB0_FSR_clear populate_iommu; do
	n=$((n+1))
	before "$n" "$action"
	echo "$n" > "$attr"
	dmesg | grep -E "angler-bisect (0?$n |VFE0_VERSION=|CB0_FSR=)" | tail -16 || :
	if [ "$n" = 19 ]; then dmesg | grep -q 'VFE parent owns configuration'; fi
	echo "DONE $n $action"
	[ "$n" -ne "$stop" ] || finish
done
before 20 camss_attach
load qcom-camss
sleep 2
dmesg | grep -q 'VFE46 translated DMA domain attached'
media=
for d in /dev/media[0-9]*; do
	[ -c "$d" ] || continue
	if ./capture "$d"; then media=$d; break; fi
done
[ -n "$media" ]
node=
for n in /sys/class/video4linux/video*/name; do
	[ -f "$n" ] || continue
	if [ "$(cat "$n")" = msm_vfe0_video0 ]; then
		d=${n%/name}
		node=/dev/${d##*/}
		break
	fi
done
[ -n "$node" ]
echo "$media -> $node"
echo 'DONE 20 camss_attach'
[ "$stop" != 20 ] || finish
before 21 route
./route "$media"
echo 'DONE 21 route'
[ "$stop" != 21 ] || finish
[ "${ROUTE_ONLY:-0}" != 1 ] || exit 0
before 22 stream
timeout 25 ./capture "$node" ./front
ls -l front-*.raw
echo 'PASS: eight nonzero buffers with variation. Inspect the RAW10 files.'
