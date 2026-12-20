#!/bin/sh
# Run in the same Alpine container after the isolated huawei-angler build.
# Package only the diagnostic modules, outside the boot image and /lib/modules.
set -eu
: "${OUT:?set OUT to the absolute build output directory}"
files=$(cd "$(dirname "$0")" && pwd)
cd "${WORK:-/tmp/angler-build}/linux-6.16"
grep -qx CONFIG_SLIM_QCOM_NGD_CTRL=m .config
grep -qx CONFIG_SND_SOC_ANGLER=m .config
cp .config "$OUT/config-built"
q=sound/soc/qcom
set -- "$q/angler.ko" "$q/angler-tomtom.ko" "$q/snd-soc-qcom-common.ko" \
	sound/soc/codecs/snd-soc-max98925.ko drivers/slimbus/slimbus.ko \
	drivers/slimbus/slim-qcom-ngd-ctrl.ko
for m in snd-q6dsp-common q6core q6afe q6afe-dai q6adm q6routing q6asm q6asm-dai; do
	set -- "$@" "$q/qdsp6/$m.ko"
done
make ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld -j"$(nproc)" "$@"
stage=$(mktemp -d)
trap 'rm -rf "$stage"' EXIT
mkdir "$stage/modules"
for m; do
	llvm-strip --strip-debug "$m" -o "$stage/modules/${m##*/}"
done
cp "$files/angler-adsp-test.sh" "$files/angler-audio-status.sh" \
	"$files/angler-audio-step.sh" "$stage/"
(cd "$stage" && tar -czf "$OUT/audio-diag.tar.gz" modules angler-*.sh)
