#!/bin/sh
# ui-start launches this in the background. OpenRC restarts udev during boot.
set -eu
ready() {
	[ -c /dev/media0 ] && [ -c /dev/video0 ] && [ -c /dev/v4l-subdev0 ] || return 1
	for node in /dev/media0 /dev/video0 /dev/v4l-subdev*; do
		[ "$(stat -c '%G:%a' "$node" 2>/dev/null)" = video:660 ] || return 1
	done
}
if [ "${1:-}" != wait ]; then
	cd /angler-gpu/camera
	exec >>load.log 2>&1
	for m in mc videodev v4l2-async v4l2-fwnode videobuf2-common videobuf2-memops \
		 videobuf2-dma-sg videobuf2-v4l2 i2c-qcom-cci angler-imx179 qcom-camss; do
		[ -d "/sys/module/$(echo "$m" | tr - _)" ] || insmod "./$m.ko"
	done
	echo "Camera modules loaded"
fi
deadline=$(($(cut -d. -f1 /proc/uptime) + 60))
while [ "$(cut -d. -f1 /proc/uptime)" -lt "$deadline" ]; do
	if ready; then exit 0; fi
	if [ "${1:-}" != wait ] && [ -S /run/udev/control ] && [ -c /dev/media0 ]; then
		timeout 3 udevadm trigger --action=add --subsystem-match=media \
			--subsystem-match=video4linux || :
	fi
	sleep 1
done
echo "Camera nodes did not become accessible to group video" >&2
exit 1
