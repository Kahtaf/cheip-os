#!/bin/sh
set -eu
files=$(cd "$(dirname "$0")" && pwd)
dest=$1
mkdir -p "$dest"
q=sound/soc/qcom
set -- "$q/snd-soc-qcom-common.ko" sound/soc/codecs/snd-soc-max98925.ko "$q/angler.ko"
for m in snd-q6dsp-common q6core q6afe q6asm q6adm q6routing q6asm-dai q6afe-dai; do
	set -- "$@" "$q/qdsp6/$m.ko"
done
make -s ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld -j"$(nproc)" "$@"
for m; do
	llvm-strip --strip-debug "$m" -o "$dest/${m##*/}"
done
cp "$files"/angler-adsp-test.sh "$files"/angler-alsa.conf "$files"/angler-speaker.sh \
	"$files"/angler-speaker-check.sh "$dest/"
for s in "$dest"/*.sh; do sh -n "$s"; done

# Test samples never play automatically. Keep only the WAV header for
# the silent sample and append zeroes in RAM during the test.
python3 - "$dest" <<'PY'
import io, math, struct, sys, wave
buf = io.BytesIO()
with wave.open(buf, "wb") as f:
    f.setparams((2, 2, 48000, 480000, "NONE", "NONE"))
    f.writeframes(bytes(480000 * 4))
with open(sys.argv[1] + "/silent.header", "wb") as header:
    header.write(buf.getvalue()[:44])
with wave.open(sys.argv[1] + "/tone.wav", "wb") as f:
    f.setparams((2, 2, 48000, 0, "NONE", "NONE"))
    frames = 120000
    def sample(i):
        fade = min(1, i / 480, (frames - 1 - i) / 480)
        return round(2048 * fade * math.sin(2 * math.pi * 440 * i / 48000))
    f.writeframes(b"".join(struct.pack("<h", sample(i)) * 2 for i in range(frames)))
PY
