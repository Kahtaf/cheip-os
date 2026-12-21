#!/bin/sh
# One bounded check per USB shell invocation. No firmware installation.
set -eu
dir=$(dirname "$0")
fail() { echo "FAIL $*" >&2; exit 1; }
load() {
	[ -d "/sys/module/$1" ] || insmod "$dir/$2.ko"
}
driver=/sys/bus/spi/drivers/angler-nanohub
bound() {
	for dev in "$driver"/spi*.*; do
		[ ! -r "$dev/stats" ] || return 0
	done
	fail "NanoHub not bound"
}
hub() {
	dmesg | grep -Ei 'NanoHub PASS|NanoHub FAIL|NanoHub error|f9927000' | tail -8
	bound
	cat "$dev/stats"
}
samples() {
	bound
	for d in /sys/bus/iio/devices/iio:device*; do
		[ -r "$d/name" ] || continue
		case $(cat "$d/name") in
			angler-accel) acc=$d ;;
			angler-gyro) gyro=$d ;;
			angler-light) light=$d ;;
			angler-proximity) prox=$d ;;
		esac
	done
	: "${acc:?accel absent}" "${gyro:?gyro absent}" "${light:?light absent}" "${prox:?prox absent}"
	echo "matrix=$(cat "$acc/in_mount_matrix")"
	for d in "$acc" "$gyro" "$light" "$prox"; do
		echo "$(cat "$d/name") $(cat "$d/sampling_frequency") Hz"
	done
	echo "accel scale=$(cat "$acc/in_accel_scale") gyro scale=$(cat "$gyro/in_anglvel_scale")"
	# A cold light read starts the stream and can return EAGAIN.
	cat "$light/in_illuminance_input" >/dev/null 2>&1 || :
	for n in 1 2 3; do
		a=$(cat "$acc"/in_accel_[xyz]_raw)
		g=$(cat "$gyro"/in_anglvel_[xyz]_raw)
		p=$(cat "$prox/in_proximity_input")
		l=$(cat "$light/in_illuminance_input")
		printf 'accel=%s gyro=%s lux=%s prox_cm=%s\n' "$(echo "$a" | xargs)" "$(echo "$g" | xargs)" "$l" "$p"
		sleep 1
	done
	cat "$dev/stats"
}
cycle() {
	[ -e /angler-gpu/overlay ] || fail "rebind only on the RAM overlay"
	bound
	id=${dev##*/}
	echo "$id" > "$driver/unbind"
	[ ! -e "$dev/stats" ] || fail "old device still bound"
	echo "$id" > "$driver/bind"
	bound
	cat "$dev/stats"
	samples
}
idle() {
	bound
	sleep 6
	before=$(head -1 "$dev/stats")
	sleep 2
	after=$(head -1 "$dev/stats")
	cat "$dev/stats"
	[ "$before" = "$after" ] && echo "$after" | grep -q ' active=0 .* errors=0$' ||
		fail "polls continued or errors, check for other readers"
	echo "PASS idle"
}
field() {
	awk -v row="$1" -v key="$2" 'NR==row {for (i=1;i<=NF;i++) if (index($i,key "=")==1) print substr($i,length(key)+2)}' "$dev/stats"
}
ticks() {
	awk '{print $14+$15}' "/proc/$1/stat"
}
snapshot() {
	bound
	shell=$(pidof cheip-shell)
	worker=$(field 1 pid)
	acc_reads=$(field 2 reads)
	light_reads=$(field 4 reads)
	cat "$dev/stats" >&2
	[ "$(field 2 reader)" = "$shell" ] && [ "$(field 4 reader)" = "$shell" ] &&
		[ "$(field 1 errors)" = 0 ] && [ "$(field 2 batches)" -gt 0 ] &&
		[ "$(field 4 batches)" -gt 0 ] || fail "missing shell reads, events or nonzero errors"
	echo "$(cut -d' ' -f1 /proc/uptime) $worker $(ticks "$worker") $shell $(ticks "$shell") $acc_reads $light_reads"
}
soak() {
	[ -e /angler-gpu/sensor-prefs ] || fail "use the soak image"
	file=/run/angler-soak.start
	if [ "$1" = start ]; then
		start=$(snapshot)
		echo "$start" > "$file"
		echo "PASS shell reads, baseline saved"
	else
		end=$(snapshot)
		cat "$file" - <<END | awk '
			NR==1 {t=$1; w=$2; wc=$3; s=$4; sc=$5; a=$6; l=$7; next}
			NR==2 {
				dt=$1-t; if (dt<300 || w!=$2 || s!=$4) exit 1
				printf "seconds=%.1f worker_cpu_pct=%.3f shell_cpu_pct=%.2f accel_reads=%d light_reads=%d\n",dt,($3-wc)/dt,($5-sc)/dt,$6-a,$7-l
				if ($6-a < dt*9 || $7-l < dt/5) exit 1
				print "PASS five-minute shell sampling"
			}'
$end
END
	fi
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
	idle) idle ;;
	cycle) cycle ;;
	start|finish) soak "$1" ;;
	modem) modem ;;
	display) display ;;
	power) power ;;
	*) fail "usage: $0 hub|samples|idle|cycle|start|finish|modem|display|power" ;;
esac
