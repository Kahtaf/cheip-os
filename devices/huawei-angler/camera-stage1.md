# Angler front camera identification

The late2 RAM boot on 2026-12-20 read 11 56 81 79 a6 10 from registers
0000–0005 on CCI1 address 0x10 with 24 MHz MCLK2. Stock DT identifies the
front EEPROM as sony_imx179. Both normal bind and rebind accepted 8179.
An intentional failed probe returned ENODEV cleanly. This verifies control
access only. It does not establish a streaming mode or rear sensor identity.

For the diagnostic, merge kernel/config-0040-camera into the build config
after config-additions. Keep CCI modular. Build Image.gz and
qcom/msm8994-huawei-angler-camera.dtb in place of the rev-101 target,
use that DTB in the usual boot image packaging, copy vmlinux.symvers to
Module.symvers and build these targets with the same kernel configuration.

    make ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld \
      drivers/i2c/busses/i2c-qcom-cci.ko drivers/i2c/busses/angler-rails.ko \
      drivers/i2c/busses/angler-front.ko

RAM boot only. After USB serial is ready, transfer the modules to /tmp.
Load one at a time as root. Check the CCI version and rail binding before
continuing. The rails helper stays loaded until reboot.

    insmod /tmp/i2c-qcom-cci.ko
    dmesg | grep 'CCI: reset and init done'
    insmod /tmp/angler-rails.ko
    sleep 2
    readlink /sys/bus/platform/devices/angler-camera-rails/driver
    insmod /tmp/angler-front.ko
    dmesg | grep 'front ID 8179 accepted'

To exercise cleanup, unload angler_front, load angler-front.ko with
reject_id=1, verify the client stays unbound, then unload and load normally.
The consumer array must outlive probe because devres uses it on release.
