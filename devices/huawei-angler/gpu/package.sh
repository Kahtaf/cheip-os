#!/bin/sh
# Run from the configured Linux tree after Image.gz. No local Wi-Fi data.
set -eu
D=$(cd "$(dirname "$0")/.." && pwd)
: "${OUT:?}" "${W:?}" "${CMDLINE:?}"
R=$W/gpu-initramfs
rm -rf "$R"
mkdir -p "$R/bin" "$R/lib/firmware/qcom" "$OUT"
set -- drivers/gpu/drm/display/drm_display_helper.ko drivers/gpu/drm/drm_exec.ko \
	drivers/gpu/drm/scheduler/gpu-sched.ko drivers/soc/qcom/mdt_loader.ko \
	drivers/soc/qcom/msm8994-gpu-power.ko drivers/soc/qcom/ocmem.ko drivers/gpu/drm/msm/msm.ko
make -s -j"$(nproc)" ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld qcom/msm8994-huawei-angler-gpu.dtb
make -s -j"$(nproc)" ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld "$@"
for module do
	echo "$(basename "$module") requires $(modinfo -F depends "$module")"
	llvm-strip --strip-debug "$module" -o "$R/lib/$(basename "$module")"
done
for name in a420_pm4.fw a420_pfp.fw LICENSE.qcom NOTICE.txt; do
	case $name in
		LICENSE.qcom) remote=$name ;;
		*) remote=qcom/$name ;;
	esac
	if [ -n "${GPU_FW:-}" ]; then
		cp "$GPU_FW/$name" "$R/lib/firmware/qcom/"
	else
		curl -fLsS --retry 3 "https://gitlab.com/kernel-firmware/linux-firmware/-/raw/20250627/$remote" -o "$R/lib/firmware/qcom/$name"
	fi
done
(cd "$R/lib/firmware/qcom" && sha256sum -c "$D/gpu/SHA256SUMS")
install -m755 "$D/gpu/init" "$R/init"
install -m755 "$D/gpu/check" "$R/bin/gpu-check"
cp /bin/busybox.static "$R/bin/busybox"
"$R/bin/busybox" sh -n "$R/init"
"$R/bin/busybox" sh -n "$R/bin/gpu-check"
gcc -Wall -Wextra -Werror -static -O2 -D__user= -Iinclude/uapi/drm "$D/gpu/ring.c" -o "$R/bin/ring"
chroot "$R" /bin/ring 2>&1 | grep 'renderD128: No such file'
(cd "$R" && find . | cpio -o -H newc --quiet | gzip -9) > "$W/gpu-initramfs.gz"
dtb=$OUT/angler-gpu-8023.dtb
cp arch/arm64/boot/dts/qcom/msm8994-huawei-angler-gpu.dtb "$dtb"
fdtput -d "$dtb" / qcom,pmic-id
fdtput -t u "$dtb" / qcom,board-id 8023 0
gpu=/soc@0/gpu@fdb00000
smmu=/soc@0/iommu@fdb10000
oc=/soc@0/sram@fdd00000
ph=$(fdtget -t u "$dtb" "$smmu" phandle)
test "$(fdtget -t u "$dtb" "$gpu" iommus)" = "$ph 0 $ph 1"
test "$(fdtget -t u "$dtb" "$smmu" qcom,iommu-secure-id)" = 18
test "$(fdtget -t x "$dtb" "$smmu" ranges)" = "0 fdb18000 2000"
test "$(fdtget -t x "$dtb" "$oc/gmu-sram@0" reg)" = "0 180000"
test "$(fdtget "$dtb" "$gpu" sram)" = "$(fdtget "$dtb" "$oc/gmu-sram@0" phandle)"
test "$(fdtget -t u "$dtb" "$gpu/opp-table/opp-180000000" opp-hz)" = "0 180000000"
test "$(fdtget -t u "$dtb" "$gpu/opp-table/opp-180000000" opp-level)" = 4
for node in "$gpu" "$smmu" "$oc"; do
	test "$(fdtget "$dtb" "$node" power-domains)" = "$(fdtget "$dtb" /gpu-power phandle)"
done
cp .config "$OUT/config-gpu"
cat arch/arm64/boot/Image.gz "$dtb" > "$OUT/Image-gpu.gz-dtb"
python3 "$D/files/mkbootimg.py" --kernel "$OUT/Image-gpu.gz-dtb" --ramdisk "$W/gpu-initramfs.gz" \
	--base 0x00000000 --kernel_offset 0x00008000 --ramdisk_offset 0x02000000 \
	--tags_offset 0x01e00000 --pagesize 4096 --cmdline "$CMDLINE" -o "$OUT/angler-gpu.img"
sha256sum "$OUT/angler-gpu.img"
