#!/bin/sh
# Run in the background after GPU startup. All payload files live in tmpfs.
set -eu
cd /angler-gpu/audio
trap 'test -e ready || touch failed' EXIT
ANGLER_FW_DIR=/angler-gpu/lib/firmware sh ./angler-adsp-test.sh start
for m in snd-q6dsp-common q6core q6afe q6asm q6adm q6routing q6asm-dai q6afe-dai snd-soc-qcom-common snd-soc-max98925 angler; do
	echo "Loading $m"
	insmod "./$m.ko"
done
for i in $(seq 1 100); do
	[ -c /dev/snd/pcmC0D0p ] && [ -e /proc/asound/Angler ] && break
	sleep 0.1
done
test -c /dev/snd/pcmC0D0p
test "$(cat /proc/asound/card0/id)" = Angler
cat /proc/asound/cards /proc/asound/pcm

# Keep existing drop-ins and let Cheip's later Bluetooth override win.
# On reboot the installed ALSA configuration is visible again.
mkdir -p /etc/alsa/conf.d conf.d
cp -a /etc/alsa/conf.d/. conf.d/
rm -f conf.d/50-angler.conf
cp angler-alsa.conf conf.d/50-angler.conf
mount -o bind "$PWD/conf.d" /etc/alsa/conf.d
set_ctl() { amixer -q -c Angler cset "name=$1" "$2"; }
set_ctl "Left Speaker Volume" 0
set_ctl "Right Speaker Volume" 0
set_ctl "Left DAI IN MUX" 0
set_ctl "Right DAI IN MUX" 1
set_ctl "QUAT_MI2S_RX Audio Mixer MultiMedia1" 1
# softvol creates Master on first open. Prime it with silence at minimum gain.
timeout 8 aplay -q -D Speaker -t raw -f S16_LE -c 2 -r 48000 -d 1 \
	--period-size=1024 --buffer-size=4096 /dev/zero
amixer -q -c Angler -M set Master 50%
set_ctl "Left Speaker Volume" 6
set_ctl "Right Speaker Volume" 6
touch ready
