# Sourced by the normal rootfs and GPU UI builds. Diagnostics stay modular.
# Keep the list explicit so new experimental patches do not enter boot.img.
everyday_patch() {
	case "$1" in
		0070-angler-backlight.patch) return 0 ;;
		005[012358]-*.patch|0059-audio-[12]-*.patch) return 0 ;;
		003[0-5]-*.patch|0039-angler-usb-icl.patch|004[01]-*.patch|0060-angler-nanohub.patch|0061-iio-angler-nanohub.patch) return 0 ;;
		*) return 1 ;;
	esac
}

merge_everyday_config() {
	local k=$1
	shift
	set -- "$@" "$k/config-0070-backlight"
	set -- "$@" "$k/config-0050-audio" "$k/config-0030-rtc" "$k/config-0031-haptics" \
		"$k/config-0034-leds" "$k/config-0035-bluetooth" "$k/config-0040-camera" \
		"$k/config-0060-sensors-modem"
	./scripts/kconfig/merge_config.sh -m .config "$@" >/dev/null
}

check_everyday_config() {
	local f line
	for line in CONFIG_VIDEO_QCOM_CAMSS; do
		if grep -q "^$line=[ym]" .config; then
			echo "$line should be disabled" >&2; return 1
		fi
	done
	for f in config-0070-backlight config-0050-audio config-0030-rtc config-0031-haptics config-0034-leds config-0035-bluetooth config-0040-camera config-0060-sensors-modem; do
		while read -r line; do
			case "$line" in CONFIG_*=*) grep -Fxq "$line" .config || {
				echo "Missing $line after olddefconfig" >&2; return 1
			} ;; esac
		done <"$1/$f"
	done
}

# Stage 1 is an ID diagnostic only. No module auto-loading or sensor startup.
build_camera_modules() {
	local dir=drivers/i2c/busses module
	mkdir -p "$OUT/camera"
	make -s -j"$(nproc)" ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld \
		"$dir/i2c-qcom-cci.ko" "$dir/angler-rails.ko" "$dir/angler-front.ko"
	for module in i2c-qcom-cci angler-rails angler-front; do
		llvm-strip --strip-debug "$dir/$module.ko" -o "$OUT/camera/$module.ko"
	done
}
