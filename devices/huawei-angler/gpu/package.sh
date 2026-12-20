#!/bin/sh
# Run from the configured Linux tree after Image.gz. No local Wi-Fi data.
set -eu
D=$(cd "$(dirname "$0")/.." && pwd)
: "${OUT:?}" "${W:?}" "${CMDLINE:?}"
R=$W/gpu-initramfs
rm -rf "$R"
mkdir -p "$R/bin" "$R/lib/firmware/qcom" "$OUT"
sh "$D/gpu/stage.sh" "$R"
install -m755 "$D/gpu/init" "$R/init"
install -m755 "$D/gpu/check" "$R/bin/gpu-check"
cp /bin/busybox.static "$R/bin/busybox"
"$R/bin/busybox" sh -n "$R/init"
"$R/bin/busybox" sh -n "$R/bin/gpu-check"
gcc -Wall -Wextra -Werror -static -O2 -D__user= -Iinclude/uapi/drm "$D/gpu/ring.c" -o "$R/bin/ring"
chroot "$R" /bin/ring 2>&1 | grep 'renderD128: No such file'
(cd "$R" && find . | cpio -o -H newc --quiet | gzip -9) > "$W/gpu-initramfs.gz"
python3 "$D/files/mkbootimg.py" --kernel "$OUT/Image-gpu.gz-dtb" --ramdisk "$W/gpu-initramfs.gz" \
	--base 0x00000000 --kernel_offset 0x00008000 --ramdisk_offset 0x02000000 \
	--tags_offset 0x01e00000 --pagesize 4096 --cmdline "$CMDLINE" -o "$OUT/angler-gpu.img"
sha256sum "$OUT/angler-gpu.img"
