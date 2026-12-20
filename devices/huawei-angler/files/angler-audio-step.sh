#!/bin/sh
# One action per USB command. Use a fresh diagnostic boot for each run.
set -eu
cd "$(dirname "$0")"
step=${1:-status}
mark() {
	printf '<3>angler-diag %s %s\n' "$step" "$1" >/dev/kmsg
}
report() {
	echo "== $step =="
	for r in /sys/class/remoteproc/remoteproc*; do
		[ -r "$r/name" ] || continue
		echo "$(cat "$r/name") $(cat "$r/state")"
	done
	for d in /sys/bus/aprbus/devices/* /sys/bus/slimbus/devices/* \
		/sys/bus/i2c/devices/*-0031 /sys/bus/i2c/devices/*-0034; do
		[ -d "$d" ] || continue
		driver=$(readlink "$d/driver" || echo unbound)
		echo "${d##*/} -> ${driver##*/}"
	done
	cat /proc/asound/cards /proc/asound/pcm 2>/dev/null || :
	grep -iE 'sound|q6|slim|fe12f|f9963|0031|0034|tomtom' /sys/kernel/debug/devices_deferred 2>/dev/null || :
	grep -E '^(q6|angler|slim|snd_)' /proc/modules | cut -d' ' -f1 | xargs echo
	dmesg | sed -n "/angler-diag $step begin/,$ p" | tail -40
}
case "$step" in
	status)
		dmesg | grep -iE 'ramoops|pstore|angler-diag|fe12f000|f9963000' | tail -25
		report
		exit ;;
	adsp|ngd-start) ;;
	snd-q6dsp-common|q6core|q6afe|q6asm|q6adm|q6routing|q6asm-dai|q6afe-dai|snd-soc-max98925|snd-soc-qcom-common|angler|slimbus|slim-qcom-ngd-ctrl|angler-tomtom)
		[ -f "modules/$step.ko" ] || { echo "Missing module $step"; exit 1; } ;;
	*) echo "Unknown step"; exit 2 ;;
esac
if [ "$step" != adsp ]; then
	[ "$(cat /sys/class/remoteproc/remoteproc0/name)" = adsp ] &&
	[ "$(cat /sys/class/remoteproc/remoteproc0/state)" = running ] ||
		{ echo "Start ADSP first"; exit 1; }
fi
mark begin
rc=0
case "$step" in
	adsp) sh ./angler-adsp-test.sh start || rc=$? ;;
	ngd-start)
		gate=/sys/bus/platform/devices/qcom,slim-ngd.1/angler_start
		if [ -e "$gate" ]; then echo 1 > "$gate" || rc=$?
		else echo "NGD gate missing"; rc=1; fi ;;
	*) insmod "./modules/$step.ko" || rc=$? ;;
esac
mark "returned rc=$rc"
sleep 3
mark "settled rc=$rc"
report
exit "$rc"
