#!/bin/sh
# Report each layer independently. Does not start ADSP or change mixers.
set -eu
for r in /sys/class/remoteproc/remoteproc*; do
	[ -r "$r/name" ] || continue
	echo "$(cat "$r/name"): $(cat "$r/state")"
done
for d in /sys/bus/aprbus/devices/* /sys/bus/slimbus/devices/* \
	/sys/bus/i2c/devices/*-0031 /sys/bus/i2c/devices/*-0034; do
	[ -d "$d" ] || continue
	driver=$(readlink "$d/driver" || echo unbound)
	echo "${d##*/} -> ${driver##*/}"
done
cat /proc/asound/cards /proc/asound/pcm 2>/dev/null || :
grep -iE 'sound|q6|slim|fe12f|f9963|0031|0034|tomtom' /sys/kernel/debug/devices_deferred 2>/dev/null || :
grep -iE 'slim|adsp|fe12f|lpass|smp2p' /proc/interrupts || :
dmesg | grep -iE 'q6(afe|asm|adm|core|routing)|slim|ngd|tomtom|asoc|angler-audio|max98925|f9963000|fe12f000|fe104000|aprsvc|pcm|lvs2' |
	grep -vE 'no pinctrl handle|really_probe|driver_bound|bus: .*add device' | tail -80
for svc in q6core q6afe q6asm q6adm; do
	found=no
	for d in /sys/bus/aprbus/drivers/qcom-"$svc"/*; do
		case ${d##*/} in aprsvc*) [ ! -L "$d" ] || found=yes ;; esac
	done
	echo "$svc bound: $found"
done
if grep -q Angler /proc/asound/cards && [ -c /dev/snd/pcmC0D0p ]; then
	echo "Angler playback PCM available"
else
	echo "Angler playback PCM missing"
	exit 1
fi
