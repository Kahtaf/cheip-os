#!/bin/sh
# Build an additional RAM test from a trusted local gpu-ui-test.img.
# Use an Alpine container with cpio and Python, from the checkout root.
set -eu
D=$(cd "$(dirname "$0")" && pwd)
out=${OUT:?set OUT to the GPU output directory}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/root"
python3 - "$out" "$work" <<'PY'
import gzip, pathlib, struct, sys
out, work = map(pathlib.Path, sys.argv[1:])
image = (out / 'gpu-ui-test.img').read_bytes()
magic, ks, ka, rs, ra, ss, sa, ta, page = struct.unpack_from('<8s8I', image)
assert (magic, ka, ra, ss, sa, ta, page) == (b'ANDROID!', 0x8000, 0x2000000, 0, 0, 0x1e00000, 4096)
assert image[page:page+ks] == (out / 'Image-gpu.gz-dtb').read_bytes()
offset = page + (ks + page - 1) // page * page
(work / 'cmdline').write_bytes(image[64:576].split(b'\0', 1)[0])
(work / 'init.cpio').write_bytes(gzip.decompress(image[offset:offset+rs]))
PY
(
	cd "$work/root"
	cpio --quiet --no-absolute-filenames -idm < "$work/init.cpio"
	test -f ui/overlay
	test -x ui/angler-check
	# The session hook runs as the shell user in the RAM overlay. Leave
	# the installed data.json and the ordinary overlay timeout unchanged.
	cat > ui/sensor-prefs <<'PREFS'
export XDG_DATA_HOME="$XDG_RUNTIME_DIR/angler-sensor-test"
mkdir -p "$XDG_DATA_HOME/cheip"
echo '{"prefs":{"autorotate":"1","autobright":"1","screen_timeout":"5"}}' > "$XDG_DATA_HOME/cheip/data.json"
PREFS
	sed -i 's/sleep 150;/sleep 420;/; s@i \[ -e /angler-gpu/ready@i . /angler-gpu/sensor-prefs\\n[ -e /angler-gpu/ready@' ui/ui-start
	grep -q 'sleep 420;' ui/ui-start
	grep -Fq '. /angler-gpu/sensor-prefs' ui/ui-start
	sh -n ui/ui-start
	sh -n ui/sensor-prefs
	find . | cpio -o -H newc --quiet > "$work/soak.cpio"
	gzip -9 "$work/soak.cpio"
)
python3 "$D/mkbootimg.py" --kernel "$out/Image-gpu.gz-dtb" \
	--ramdisk "$work/soak.cpio.gz" --cmdline "$(cat "$work/cmdline")" \
	--output "$out/sensors-soak.img"
sha256sum "$out/sensors-soak.img"
