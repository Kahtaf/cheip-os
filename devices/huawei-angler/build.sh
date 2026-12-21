#!/bin/sh
# Nexus 6P (huawei-angler): the mainline kernel and boot.img that start Cheip OS
# from userdata. Runs on aarch64 Alpine (a container is fine; the kernel tree
# needs a case-sensitive filesystem):
#   docker run --rm -v "$PWD":/src -w /src alpine:3.22 sh devices/huawei-angler/build.sh
# Output in devices/huawei-angler/out (or $OUT): boot.img, Image.gz-dtb, mem, cyc,
# angler_mx.ko, angler_s8.ko.
# Default VN2 boots include the A430 with software fallback and Q6 speakers.
# GPU_UI=0 selects the CPU recovery build for the original board list.
# GPU_TEST=1 builds only the RAM-bootable board 8023 render test.
set -eu
HERE=$(cd "$(dirname "$0")" && pwd)
OUT=${OUT:-$HERE/out}
W=${WORK:-/tmp/angler-build}
KVER=6.16
# pmaports linux-postmarketos-qcom-msm8994 6.16 config (commit a34ca2ee)
PMA=https://gitlab.postmarketos.org/postmarketOS/pmaports/-/raw/a34ca2eeb66d7874d4f6193bc832e058457b3f00/device/testing/linux-postmarketos-qcom-msm8994
CMDLINE=${CMDLINE:-console=tty0 nr_cpus=4 lk2nd.angler-smp clk_ignore_unused pd_ignore_unused nokaslr panic=10 lk2nd.pass-ramoops rdinit=/init}

apk add --no-cache build-base bison flex clang lld llvm elfutils-dev openssl-dev \
	perl python3 linux-headers findutils bash bc cpio xz gzip dtc busybox-static wireless-regdb curl >/dev/null
GPU_TEST=${GPU_TEST:-0}
if [ "$GPU_TEST" = 1 ]; then
	GPU_UI=${GPU_UI:-0}
else
	GPU_UI=${GPU_UI:-1}
fi
case "$GPU_TEST:$GPU_UI" in
	0:0) gpu=0 ;;
	1:0|0:1) gpu=1 ;;
	*) echo "Select either GPU_TEST=1 or GPU_UI=1" >&2; exit 1 ;;
esac
if [ "$gpu" = 1 ]; then
	apk add --no-cache kmod >/dev/null
fi
if [ "$GPU_UI" = 1 ]; then
	apk add --no-cache libdrm-dev mesa-dev pkgconf >/dev/null
fi
mkdir -p "$W" "$OUT"
cd "$W"
rm -rf linux-$KVER
[ -f linux-$KVER.tar.gz ] || wget -q https://git.kernel.org/torvalds/t/linux-$KVER.tar.gz
tar xzf linux-$KVER.tar.gz
cd linux-$KVER
. "$HERE/kernel/everyday.sh"
for p in "$HERE"/kernel/*.patch; do
	case $(basename "$p") in
		000[1-9]-*|001[0-6]-*) ;;
		001[789]-*|002[0123]-*) [ "$gpu" = 1 ] || continue ;;
		*) [ "$GPU_TEST" = 0 ] && everyday_patch "$(basename "$p")" || continue ;;
	esac
	echo "applying $(basename "$p")"
	patch -p1 -s < "$p"
done
wget -q -O .config $PMA/config-postmarketos-qcom-msm8994.aarch64
set -- "$HERE/kernel/config-additions"
if [ "$gpu" = 1 ]; then
	set -- "$@" "$HERE/gpu/config"
	[ "$GPU_UI" = 0 ] || set -- "$@" "$HERE/gpu/ui-config"
fi
if [ "$GPU_TEST" = 1 ]; then
	./scripts/kconfig/merge_config.sh -m .config "$@" >/dev/null
else
	merge_everyday_config "$HERE/kernel" "$@"
fi
MK="make ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld"
$MK olddefconfig >/dev/null
[ "$GPU_TEST" = 1 ] || check_everyday_config "$HERE/kernel"
if [ "$gpu" = 1 ]; then
	$MK -j"$(nproc)" Image.gz
	export OUT W CMDLINE
	if [ "$GPU_UI" = 1 ]; then
		exec sh "$HERE/gpu/ui-package.sh"
	fi
	exec sh "$HERE/gpu/package.sh"
fi
$MK -j"$(nproc)" Image.gz qcom/msm8994-huawei-angler-rev-101.dtb qcom/msm8994-huawei-angler-camera.dtb
# The A53 clock helpers (cpuclk/mx) are built against this exact kernel.
$MK modules_prepare >/dev/null
cp vmlinux.symvers Module.symvers
build_camera_modules
sh "$HERE/files/angler-speaker-package.sh" "$OUT/audio"
rm -rf "$W/mx"; cp -r "$HERE/cpuclk/mx" "$W/mx"
$MK M="$W/mx" modules
for m in angler_mx angler_s8; do llvm-strip --strip-debug "$W/mx/$m.ko" -o "$OUT/$m.ko"; done

# The angler bootloader picks an appended DTB by qcom,board-id. Mainline only
# carries 8026; the stock kernel ships 8001 and 8019-8026, and no
# qcom,pmic-id. Append one copy per board revision, without pmic-id.
DTB=arch/arm64/boot/dts/qcom/msm8994-huawei-angler-rev-101.dtb
cp arch/arm64/boot/Image.gz "$OUT/Image.gz-dtb"
for id in 8001 8019 8020 8021 8022 8023 8024 8025 8026; do
	if [ "$id" = 8023 ]; then
		cp arch/arm64/boot/dts/qcom/msm8994-huawei-angler-camera.dtb "$W/v.dtb"
	else
		cp "$DTB" "$W/v.dtb"
	fi
	fdtput -d "$W/v.dtb" / qcom,pmic-id
	fdtput -t u "$W/v.dtb" / qcom,board-id $id 0
	cat "$W/v.dtb" >> "$OUT/Image.gz-dtb"
done

# initramfs: busybox and mount-init (mounts userdata, switch_root to its /init)
R=$W/initramfs; rm -rf "$R"; mkdir -p "$R/bin"
cp /bin/busybox.static "$R/bin/busybox"
# Built-in cfg80211 and brcmfmac load these before switch_root: the BCM4358
# firmware, the board calibration (fetched, SHA-256 pinned) and the signed
# regulatory database. WIFI_MAC_LOG=<lk2nd log> keeps the handset's own MAC.
sh "$HERE/files/install-wifi-fw.sh" "$R"
sh "$HERE/files/install-bt-fw.sh" "$R"
cp /lib/firmware/regulatory.db /lib/firmware/regulatory.db.p7s "$R/lib/firmware/"
install -m755 "$HERE/files/mount-init" "$R/init"
(cd "$R" && find . | cpio -o -H newc --quiet | gzip -9) > "$W/initramfs.gz"
python3 "$HERE/files/mkbootimg.py" --kernel "$OUT/Image.gz-dtb" --ramdisk "$W/initramfs.gz" \
	--base 0x00000000 --kernel_offset 0x00008000 --ramdisk_offset 0x02000000 \
	--tags_offset 0x01e00000 --pagesize 4096 --cmdline "$CMDLINE" -o "$OUT/boot.img"

# Static helpers for the rootfs: mem (MDP/PLL registers), cyc (CPU clock check)
gcc -static -O2 -o "$OUT/mem" "$HERE/files/mem.c"
gcc -static -O2 -o "$OUT/cyc" "$HERE/cpuclk/cyc.c"
ls -l "$OUT"
