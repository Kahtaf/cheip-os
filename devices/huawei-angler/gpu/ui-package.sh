#!/bin/sh
# Build both VN2 Cheip images from the same kernel and GPU modules.
set -eu
GPU_UI=1
D=$(cd "$(dirname "$0")/.." && pwd)
: "${OUT:?}" "${W:?}" "${CMDLINE:?}"
R=$W/ui-initramfs
rm -rf "$R"
mkdir -p "$R/bin" "$R/ui" "$OUT"
for option in BRCMFMAC BRCMFMAC_PCIE OVERLAY_FS PM8916_WATCHDOG DRM_SIMPLEDRM; do
	grep -qx "CONFIG_$option=y" .config
done
. "$D/kernel/everyday.sh"
check_everyday_config "$D/kernel"
# The camera tree extends rev-101. Make the GPU tree inherit that same
# board once, without changing the standalone GPU_TEST device tree.
dt=arch/arm64/boot/dts/qcom
sed 's/"msm8994-huawei-angler-rev-101.dts"/"msm8994-huawei-angler-camera.dts"/' \
	"$dt/msm8994-huawei-angler-gpu.dts" >"$dt/msm8994-huawei-angler-ui.dts"
sh "$D/gpu/stage.sh" "$R/ui" msm8994-huawei-angler-ui
dtb=$OUT/angler-gpu-8023.dtb
test "$(fdtget "$dtb" /soc@0/cci@fda0c000/i2c-bus@1/camera@10 compatible)" = sony,imx179
for compatible in huawei,angler-haptics brcm,bcm4358-bt huawei,angler-nanohub; do
	dtc -q -I dtb -O dts "$dtb" | grep -Fq "$compatible"
done
MK='make ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld'
$MK -s modules_prepare
cp vmlinux.symvers Module.symvers
build_camera_modules "$R/ui/camera"
install -m755 "$D/files/angler-camera.sh" "$D/files/angler-camera-check.sh" "$R/ui/camera/"
sh "$D/files/angler-sensors-package.sh" "$R/ui"
sh "$D/files/angler-speaker-package.sh" "$R/ui/audio"
rm -rf "$W/mx"
cp -r "$D/cpuclk/mx" "$W/mx"
$MK -s M="$W/mx" modules
for m in angler_mx angler_s8; do
	llvm-strip --strip-debug "$W/mx/$m.ko" -o "$OUT/$m.ko"
	cp "$OUT/$m.ko" "$R/ui/"
done
# First installs need the display kicker and CPU clock check on userdata.
gcc -static -O2 -o "$OUT/mem" "$D/files/mem.c"
gcc -static -O2 -o "$OUT/cyc" "$D/cpuclk/cyc.c"
gcc -Wall -Wextra -Werror -O2 "$D/gpu/gles.c" -o "$R/ui/gles" \
	$(pkg-config --cflags --libs libdrm gbm egl glesv2)
cp /bin/busybox.static "$R/bin/busybox"
sh "$D/files/install-wifi-fw.sh" "$R"
sh "$D/files/install-bt-fw.sh" "$R"
cp /lib/firmware/regulatory.db /lib/firmware/regulatory.db.p7s "$R/lib/firmware/"
install -m755 "$D/gpu/ui-mount" "$R/init"
install -m755 "$D/gpu/init" "$R/rescue"
for script in ui-start ui-probe ui-status; do
	install -m755 "$D/gpu/$script" "$R/ui/$script"
	"$R/bin/busybox" sh -n "$R/ui/$script"
done
# Load camera modules in the background and retry udev events across restart.
sed -i '2i sh /angler-gpu/camera/angler-camera.sh </dev/null >/angler-gpu/camera/trigger.log 2>\&1 \&' "$R/ui/ui-start"
"$R/bin/busybox" sh -n "$R/ui/ui-start"
"$R/bin/busybox" sh -n "$R/init"
for name in boot gpu-ui-test; do
	[ "$name" != gpu-ui-test ] || touch "$R/ui/overlay"
	(cd "$R" && find . | cpio -o -H newc --quiet | gzip -9) > "$W/ui-initramfs.gz"
	python3 "$D/files/mkbootimg.py" --kernel "$OUT/Image-gpu.gz-dtb" --ramdisk "$W/ui-initramfs.gz" \
		--base 0x00000000 --kernel_offset 0x00008000 --ramdisk_offset 0x02000000 \
		--tags_offset 0x01e00000 --pagesize 4096 --cmdline "$CMDLINE" -o "$OUT/$name.img"
	sha256sum "$OUT/$name.img"
done
