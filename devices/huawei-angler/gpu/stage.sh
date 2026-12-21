#!/bin/sh
# Shared Linux build outputs for the VN2 render test and Cheip UI.
set -eu
D=$(cd "$(dirname "$0")/.." && pwd)
R=${1:?staging directory}
target=${2:-msm8994-huawei-angler-gpu}
mkdir -p "$R/lib/firmware/qcom"
set -- drivers/gpu/drm/display/drm_display_helper.ko drivers/gpu/drm/drm_exec.ko \
	drivers/gpu/drm/scheduler/gpu-sched.ko \
	drivers/soc/qcom/msm8994-gpu-power.ko drivers/soc/qcom/ocmem.ko drivers/gpu/drm/msm/msm.ko
if grep -qx CONFIG_QCOM_MDT_LOADER=m .config; then
	set -- "$@" drivers/soc/qcom/mdt_loader.ko
fi
make -s -j"$(nproc)" ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld qcom/"$target".dtb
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
dtb=$OUT/angler-gpu-8023.dtb
cp arch/arm64/boot/dts/qcom/"$target".dtb "$dtb"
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
