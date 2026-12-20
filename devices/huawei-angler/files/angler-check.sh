#!/bin/sh
# One bounded check per USB shell invocation. No firmware installation.
set -eu
dir=$(dirname "$0")
fail() { echo "FAIL $*" >&2; exit 1; }
load() {
	[ -d "/sys/module/$1" ] || insmod "$dir/$2.ko"
}
hub() {
	load angler_nanohub angler-nanohub
	dmesg | grep -Ei 'NanoHub|f9927000' | tail -12
	for dev in /sys/bus/spi/drivers/angler-nanohub/spi*.*; do
		[ ! -L "$dev" ] || return 0
	done
	grep -iE 'spi|f9927000' /sys/kernel/debug/devices_deferred 2>/dev/null || :
	fail "no validated NanoHub reply"
}
samples() {
	for file in /sys/bus/spi/drivers/angler-nanohub/spi*.*/samples; do
		[ -r "$file" ] || fail "run hub first"
		result=$(cat "$file") || result=error
		dmesg | grep -i nanohub | tail -8
		echo "$result"
		[ "$result" = "accel=1 gyro=1 light=1 prox=1" ] || fail "incomplete sample set"
	done
}
firmware() (
	dev=$(readlink -f /dev/disk/by-partlabel/modem || :)
	if [ ! -b "$dev" ]; then
		for u in /sys/class/block/mmcblk*p*/uevent; do
			grep -qx PARTNAME=modem "$u" || continue
			dev=/dev/$(basename "$(dirname "$u")")
			break
		done
	fi
	[ -b "$dev" ] && grep -qx PARTNAME=modem "/sys/class/block/${dev##*/}/uevent" ||
		fail "expected modem partition"
	mnt=$(mktemp -d /run/angler-modem.XXXXXX)
	mounted=no
	cleanup() {
		if [ "$mounted" = yes ]; then umount "$mnt" || exit 1; fi
		rmdir "$mnt"
	}
	trap cleanup EXIT
	trap 'exit 1' HUP INT TERM
	mount -t vfat -o ro,nosuid,nodev,noexec "$dev" "$mnt"
	mounted=yes
	mdt=$(find "$mnt" -type f -iname modem.mdt | head -1)
	mba=$(find "$mnt" -type f \( -iname mba.mbn -o -iname mba.b00 -o -iname mba.img \) | head -1)
	[ -s "$mdt" ] && [ -s "$mba" ] || fail "missing modem.mdt or MBA"
	n=$(find "${mdt%/*}" -type f -iname 'modem.b[0-9][0-9]' | wc -l)
	[ "$n" -gt 0 ] || fail "no modem segments"
	echo "firmware mdt=${mdt#"$mnt"/} mba=${mba#"$mnt"/} segments=$n"
)
modem() {
	for cmd in rmtfs qrtr-lookup mmcli nmcli qmicli; do
		command -v "$cmd" || echo "$cmd absent"
	done
	grep -hE '^PARTNAME=(modemst[12]|fsg|fsc)$' /sys/class/block/mmcblk*p*/uevent || :
	firmware
	load rmtfs_mem rmtfs_mem
	r=/sys/class/rmtfs/qcom_rmtfs_mem1
	[ -c /dev/qcom_rmtfs_mem1 ] && [ -r "$r/client_id" ] || fail "rmtfs client missing"
	addr=$(cat "$r/phys_addr")
	size=$(cat "$r/size")
	[ "$(cat "$r/client_id")" = 1 ] && [ "$((addr))" = "$((0xc6400000))" ] &&
		[ "$((size))" = "$((0x180000))" ] || fail "unexpected rmtfs region"
	echo "PASS modem files and rmtfs client=1 addr=$addr size=$size"
}
display() {
	[ -n "$(pidof mem)" ] || fail "no display kicker"
	[ -e /proc/device-tree/soc@0/spi@f9927000/sensorhub@0 ] || fail "wrong DT"
	for base in 0xfd998000 0xfd9a0000; do
		ctrl=$(/usr/local/bin/mem r $((base + 4)))
		intr=$(/usr/local/bin/mem r $((base + 0x110)))
		echo "DSI $base ctrl=$ctrl intr=$intr"
		[ $((ctrl & 5)) -eq 5 ] && [ $((intr & 0x01000100)) -eq 256 ] ||
			fail "expected command mode, MDP done and no error"
	done
	echo "PASS DSI status snapshot"
}
power() {
	for f in /sys/power/state /sys/power/mem_sleep /sys/class/rtc/rtc0/device/power/wakeup /sys/class/watchdog/watchdog0/timeout; do
		[ ! -r "$f" ] || echo "$f $(cat "$f")"
	done
	b=/sys/class/power_supply/battery
	echo "battery=$(cat "$b/status")"
	for i in 1 2 3 4 5; do
		v=$(cat "$b/voltage_now")
		a=$(cat "$b/current_now")
		echo "$v $a"
		sleep 1
	done | awk 'NF==2 && $1>0 && $2 ~ /^-?[0-9]+$/ { print "uV=" $1, "uA=" $2; p+=$1*$2/1e9; n++ }
	END { if (n!=5) exit 1; printf "PASS mean_net_battery_mW=%.1f (positive charging)\n", p/n }'
}
case ${1:-} in
	hub) hub ;;
	samples) samples ;;
	modem) modem ;;
	display) display ;;
	power) power ;;
	*) fail "usage: $0 hub|samples|modem|display|power" ;;
esac
