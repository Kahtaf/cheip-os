#!/bin/sh
# Optional, for a local copy of Angler's /vendor/firmware/BCM4358A3_RFSW.hcd.
# No redistributable source verified. Never download or bundle a vendor blob by default.
# Install in both the initramfs and real root for subsequent HCI power cycles.
set -eu
root=${1:?Usage: BT_FIRMWARE=/path/to/BCM4358A3_RFSW.hcd install-bt-fw.sh ROOT}
[ -n "${BT_FIRMWARE:-}" ] || exit 0
if command -v sha256sum >/dev/null 2>&1; then
    digest=$(sha256sum < "$BT_FIRMWARE")
else
    digest=$(shasum -a 256 < "$BT_FIRMWARE")
fi
# Angler vendor images, 52,675 and 55,935 byte revisions respectively.
case "${digest%% *}" in
    38e339116c474b2f501982d78fe88504b662bc0b6a05ad051b85ab53015aeddc|\
    64bfc238b7c410552e4ee49b976ed3226f18cf976303579b24048ec4d8281d4a) ;;
    *) echo 'Unexpected Angler Bluetooth firmware digest' >&2; exit 1 ;;
esac
dest="$root/lib/firmware/brcm"
mkdir -p "$dest"
install -m644 "$BT_FIRMWARE" "$dest/BCM.huawei,angler.hcd"
