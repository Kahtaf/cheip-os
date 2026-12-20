# Angler SLIMbus control on Linux 6.16

Layer these changes on the isolated audio build described in audio-speaker.md.
Apply 0054-angler-ngd-check, 0057-angler-manual-ngd, 0059-angler-ngd-irq
and 0059-angler-ngd-pio in order. Merge config-0054-slimbus. The NGD
driver matches the MSM8994 compatible directly and requires a manual
start. It does not depend on the diagnostic console layout.

The VN2 handset reset just after posting BAM RX descriptors and starting
the TX channel request. The faulting operation remains unknown.
[Stock NGD](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/drivers/slimbus/slim-msm-ngd.c#L1066-L1094)
starts in direct mode for the master announcement. We keep direct mode
throughout, using NGD + 0x70 for RX and + 0x30 for TX. The BAM description
remains in the DT, but the controller requests neither DMA channel.

Build the bus and controller modules together in the prepared kernel tree.

```sh
make ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld drivers/slimbus/slimbus.ko drivers/slimbus/slim-qcom-ngd-ctrl.ko
```

On a fresh RAM boot, start ADSP with angler-adsp-test.sh start. From
the directory containing the matching modules, run these steps as root.

```sh
insmod ./slimbus.ko
insmod ./slim-qcom-ngd-ctrl.ko
echo 1 > /sys/bus/platform/devices/qcom,slim-ngd.1/angler_start
dmesg | grep -Ei 'ngd|slim'
```

The tested phone reported NGD version 0x104, CFG 1, master capability,
TX sent IRQ 0x80000000, controller registration and enable result 0.
Stop if the interrupt guard trips or a timeout occurs. Reboot before
another attempt. This checks message transport only.
