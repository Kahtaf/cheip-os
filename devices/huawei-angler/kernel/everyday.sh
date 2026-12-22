# Sourced by the normal rootfs and GPU UI builds. Diagnostics stay modular.
# Keep the list explicit so new experimental patches do not enter boot.img.
everyday_patch() {
	case "$1" in
		004[23456]-*.patch) [ "${GPU_UI:-0}" = 1 ]; return ;;
		0070-angler-backlight.patch) return 0 ;;
		005[012358]-*.patch|0059-audio-[12]-*.patch) return 0 ;;
		003[0-6]-*.patch|0039-angler-usb-icl.patch|004[01]-*.patch|0060-angler-nanohub.patch|0061-iio-angler-nanohub.patch|0062-power-supply-pmi8994-fg-background.patch) return 0 ;;
		*) return 1 ;;
	esac
}

merge_everyday_config() {
	local k=$1
	shift
	[ "${GPU_UI:-0}" != 1 ] || set -- "$@" "$k/config-0042-camss"
	set -- "$@" "$k/config-0070-backlight"
	set -- "$@" "$k/config-0050-audio" "$k/config-0030-rtc" "$k/config-0031-haptics" \
		"$k/config-0034-leds" "$k/config-0035-bluetooth" "$k/config-0040-camera" \
		"$k/config-0060-sensors-modem"
	./scripts/kconfig/merge_config.sh -m .config "$@" >/dev/null
}

check_everyday_config() {
	local f line extra=
	[ "${GPU_UI:-0}" != 1 ] || extra=config-0042-camss
	for f in $extra config-0070-backlight config-0050-audio config-0030-rtc config-0031-haptics config-0034-leds config-0035-bluetooth config-0040-camera config-0060-sensors-modem; do
		while read -r line; do
			case "$line" in CONFIG_*=*) grep -Fxq "$line" .config || {
				echo "Missing $line after olddefconfig" >&2; return 1
			} ;; esac
		done <"$1/$f"
	done
}

build_camera_modules() {
	local dest=${1:-$OUT/camera} m
	[ "${GPU_UI:-0}" = 1 ] || return 0
	mkdir -p "$dest"
	set -- drivers/media/mc/mc.ko drivers/i2c/busses/i2c-qcom-cci.ko \
		drivers/media/i2c/angler-imx179.ko drivers/media/platform/qcom/camss/qcom-camss.ko
	for m in videodev v4l2-async v4l2-fwnode; do
		set -- "$@" "drivers/media/v4l2-core/$m.ko"
	done
	for m in common memops dma-sg v4l2; do
		set -- "$@" "drivers/media/common/videobuf2/videobuf2-$m.ko"
	done
	make -s -j"$(nproc)" ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld "$@"
	for m; do
		llvm-strip --strip-debug "$m" -o "$dest/${m##*/}"
	done
}
