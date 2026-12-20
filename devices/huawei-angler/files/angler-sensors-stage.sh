#!/bin/sh
# Run only in a disposable source copy before invoking the ordinary GPU UI build.
set -eu
d=$(cd "$(dirname "$0")/.." && pwd)
cd "$d"
if [ -e ../../.git ]; then
	echo "Use a disposable source copy without .git" >&2
	exit 1
fi
if grep -q '0060-angler-nanohub' kernel/everyday.sh; then
	grep -q 'angler-sensors-package' gpu/ui-package.sh
	exit
fi
sed -i 's/003\[0-5\]-\*\.patch|/0060-angler-nanohub.patch|003[0-5]-*.patch|/; s/"\$k\/config-0040-camera"/& "$k\/config-0060-sensors-modem"/; s/config-0040-camera; do/config-0040-camera config-0060-sensors-modem; do/' kernel/everyday.sh
sed -i 's/msm8994-huawei-angler-camera.dts/msm8994-huawei-angler-sensors.dts/; /^build_camera_modules$/a\
sh "$D/files/angler-sensors-package.sh" "$R/ui"
' gpu/ui-package.sh
grep -q '0060-angler-nanohub' kernel/everyday.sh
grep -q 'angler-sensors-package' gpu/ui-package.sh
