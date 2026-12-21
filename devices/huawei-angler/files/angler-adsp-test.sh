#!/bin/sh
# One-shot test. No modem boot, partition writes or firmware installation.
set -eu
fail() { echo "$*" >&2; exit 1; }
report() {
	for r in /sys/class/remoteproc/remoteproc*; do
		[ -r "$r/name" ] || continue
		echo "$r: $(cat "$r/name") $(cat "$r/state") $(cat "$r/firmware")"
	done
	for d in /sys/bus/rpmsg/devices/*; do
		[ -r "$d/name" ] || continue
		echo "$d: $(cat "$d/name") $(readlink "$d/driver" || true)"
	done
	grep -Ei 'smp2p|fe200000|lpass|adsp' /proc/interrupts || :
	grep -iE 'fe200000|remoteproc' /sys/kernel/debug/devices_deferred 2>/dev/null || :
	dmesg | grep -iE 'fe200000|remoteproc|adsp|q6v5|lpass|smp2p|qcom.smd|apr_audio|qcom.apr|qcom.scm' | tail -70
}
case ${1:-status} in
	status) report; exit ;;
	start) ;;
	*) fail "usage: $0 [status|start]" ;;
esac
rp=
for r in /sys/class/remoteproc/remoteproc*; do
	[ -r "$r/name" ] && [ "$(cat "$r/name")" = adsp ] && rp=$r
done
[ -n "$rp" ] || fail "ADSP not probed. Run status."
[ "$(cat "$rp/state")" = offline ] || fail "ADSP isn't offline"
dev=$(readlink -f /dev/disk/by-partlabel/vendor || :)
if [ ! -b "$dev" ]; then
	for u in /sys/class/block/mmcblk1p*/uevent; do
		grep -qx PARTNAME=vendor "$u" || continue
		dev=/dev/$(basename "$(dirname "$u")")
	done
fi
[ -b "$dev" ] && grep -qx PARTNAME=vendor "/sys/class/block/${dev##*/}/uevent" ||
	fail "Missing vendor partition. Check ls -l /dev/disk/by-partlabel"
fw=${ANGLER_FW_DIR:-/lib/firmware}
mkdir -p "$fw"
mnt=$(mktemp -d "$fw/angler-adsp.XXXXXX")
mounted=no
cleanup() {
	if [ "$mounted" = yes ]; then umount "$mnt" || return 1; fi
	rmdir "$mnt"
}
trap cleanup EXIT
trap 'exit 1' INT TERM HUP
mount -t ext4 -o ro,noload,nosuid,nodev,noexec "$dev" "$mnt"
mounted=yes
mdt=$mnt/firmware/adsp.mdt
[ -s "$mdt" ] || fail "No adsp.mdt on $dev"
dir=${mdt%/*}
segments=$(find "$dir" -iname 'adsp.b[0-9][0-9]' | wc -l)
[ "$segments" -gt 0 ] || fail "No split firmware beside $mdt"
echo "Reading $dev: $mdt and $segments segments"
# Firmware goes away after this synchronous boot. Don't restart on a crash.
echo disabled > "$rp/recovery"
echo "${dir#"$fw"/}/adsp.mdt" > "$rp/firmware"
if ! echo start > "$rp/state"; then report; fail "ADSP boot failed"; fi
for i in 1 2 3 4 5 6 7 8 9 10; do
	sleep 1
	for d in /sys/bus/rpmsg/devices/*; do
		[ -r "$d/name" ] && [ "$(cat "$d/name")" = apr_audio_svc ] || continue
		[ "$(readlink "$d/driver" | sed 's|.*/||')" = qcom,apr ] || continue
		[ "$(cat "$rp/state")" = running ] || break
		report
		echo "PASS: ADSP running, apr_audio_svc bound to qcom,apr"
		exit 0
	done
done
report
fail "No running ADSP with bound APR after 10 seconds"
