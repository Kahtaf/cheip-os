#!/bin/sh
# Run as root with no media playing and Bluetooth audio disconnected.
set -eu
cd /angler-gpu/audio
for i in $(seq 1 30); do
	[ ! -e failed ] || { tail -25 log; exit 1; }
	[ ! -e ready ] || break
	sleep 1
done
test -e ready
case ${1:-check} in
	tone) exec timeout 8 aplay -D default --period-size=1024 --buffer-size=4096 tone.wav ;;
	check) ;;
	*) echo "usage: $0 [check|tone]" >&2; exit 2 ;;
esac
pcm=/proc/asound/card0/pcm0p/sub0/status
rp=
for r in /sys/class/remoteproc/remoteproc*; do
	if grep -qsx adsp "$r/name"; then rp=$r; fi
done
test -n "$rp"
alive() {
	grep -qx running "$rp/state"
	test "$(cat /proc/asound/card0/id)" = Angler
}
# A system sound may hold the mixer open: give it time to finish.
idle() {
	alive
	for _ in $(seq 1 15); do
		! grep -qx closed "$pcm" || return 0
		sleep 1
	done
	echo "speaker still open" >&2
	return 1
}
amps() {
	for side in Left Right; do
		widget=$(find /sys/kernel/debug/asoc -name "$side Global Enable" | head -1)
		test -n "$widget"
		grep "^$side Global Enable: $1 " "$widget"
	done
}
sink() {
	aplay -L | grep -x Speaker
	amixer -M get Master | grep '%'
	for side in Left Right; do
		amixer -c Angler cget "name=$side Speaker Volume" | grep 'max=8,'
	done
}
idle
sink
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cat silent.header >"$tmp/silent.wav"
dd if=/dev/zero bs=19200 count=100 >>"$tmp/silent.wav" 2>/dev/null
timeout 17 aplay -q -D default --period-size=1024 --buffer-size=4096 "$tmp/silent.wav" &
player=$!
last=0
for i in $(seq 1 8); do
	sleep 1
	alive
	ptr=$(awk '/^state: RUNNING/ {run=1} /^hw_ptr/ && run {print $3}' "$pcm")
	echo "second=$i hw_ptr=$ptr"
	test "$ptr" -gt "$last"
	last=$ptr
	[ "$i" != 3 ] || amps On
done
wait "$player"
test "$last" -gt 300000
idle
# Two clients at once: a system sound must be able to play over media.
timeout 9 aplay -q -D default -f S16_LE -r 44100 -c 2 -t raw -d 4 /dev/zero &
player=$!
sleep 1
timeout 6 aplay -q -D default -f S16_LE -r 48000 -c 2 -t raw -d 1 /dev/zero
wait "$player"
idle
echo "two clients mixed"
for i in $(seq 1 10); do
	timeout 6 aplay -q -D default -f S16_LE -r 48000 -c 2 -t raw -d 1 /dev/zero
	idle
	echo "cycle=$i closed"
done
# The ADSP stays resident. A closed PCM allows DAPM to power down the amps.
sleep 6
amps Off
for i in $(seq 1 60); do
	sleep 5
	idle
	[ $((i % 12)) != 0 ] || echo "idle=$((i * 5))s"
done
amps Off
sink
echo PASS-ANGLER-SPEAKER
