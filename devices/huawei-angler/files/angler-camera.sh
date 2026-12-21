#!/bin/sh
# ui-start starts this in the background. OpenRC skips global coldplug on VN2.
set -eu
cd /angler-gpu/camera
case "${1:-}" in
load)
	exec >>load.log 2>&1
	for m in mc videodev v4l2-async v4l2-fwnode videobuf2-common videobuf2-memops \
		 videobuf2-dma-sg videobuf2-v4l2 i2c-qcom-cci angler-imx179 qcom-camss; do
		[ -d "/sys/module/$(echo "$m" | tr - _)" ] || insmod "./$m.ko"
	done
	echo "Camera modules loaded"
	;;
*)
	for i in $(seq 1 90); do
		if [ -S /run/udev/control ]; then
			mkdir -p /run/udev/rules.d
			echo 'ACTION=="add", SUBSYSTEM=="platform", ENV{OF_COMPATIBLE_0}=="huawei,angler-camera", RUN+="/bin/sh /angler-gpu/camera/angler-camera.sh load"' \
				>/run/udev/rules.d/89-angler-camera.rules
			udevadm control --reload-rules
			for node in /sys/bus/platform/devices/*camera; do
				[ -f "$node/uevent" ] || continue
				grep -qx 'OF_COMPATIBLE_0=huawei,angler-camera' "$node/uevent" || continue
				echo add >"$node/uevent"
				exit 0
			done
			echo "Missing Angler camera platform device"
			exit 1
		fi
		sleep 1
	done
	echo "udev did not start"
	exit 1
	;;
esac
