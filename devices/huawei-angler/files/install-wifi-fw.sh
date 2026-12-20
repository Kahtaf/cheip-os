#!/bin/sh
# Install the Nexus 6P BCM4358 files in a staging root. Use WIFI_NVRAM to
# substitute this handset's original bcmdhd.cal, or WIFI_FIRMWARE for a local bin.
set -eu
root=${1:?Usage: install-wifi-fw.sh ROOT}
dest="$root/lib/firmware/brcm"
mkdir -p "$dest"
fw=brcmfmac4358-pcie
fetch() {
    url=$1
    sha=$2
    file=$3
    if command -v curl >/dev/null 2>&1; then
        curl -fsSL --retry 3 "$url" -o "$file"
    else
        wget -O "$file" "$url"
    fi
    if command -v sha256sum >/dev/null 2>&1; then
        echo "$sha  $file" | sha256sum -c -
    else
        echo "$sha  $file" | shasum -a 256 -c -
    fi
}
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
base=https://gitlab.com/kernel-firmware/linux-firmware/-/raw/20250627
if [ -z "${WIFI_FIRMWARE:-}" ]; then
    WIFI_FIRMWARE=$tmp/fw.bin
    fetch "$base/brcm/$fw.bin" \
        f04d8fdc0a0a301ccbbf543a2b470108c64ee341360f3450ed4fa9bbee04337c "$WIFI_FIRMWARE"
fi
if [ -z "${WIFI_LICENSE:-}" ]; then
    WIFI_LICENSE=$tmp/LICENCE.broadcom_bcm43xx
    fetch "$base/LICENCE.broadcom_bcm43xx" \
        b16056fc91b82a0e3e8de8f86c2dac98201aa9dc3cbd33e8d38f1b087fcec30d "$WIFI_LICENSE"
fi
if [ -z "${WIFI_NVRAM:-}" ]; then
    WIFI_NVRAM=$tmp/bcmdhd.cal
    fetch https://raw.githubusercontent.com/LineageOS/android_device_huawei_angler/752aaf664ab079f4ce9cbdeae6978f615d39b783/bcmdhd.cal \
        ea0bb696bc28901dc1207d9c17ec4d5195aed12544cca0daed886c4fa76354ca "$WIFI_NVRAM"
fi
test -s "$WIFI_FIRMWARE"
test -s "$WIFI_LICENSE"
grep -q '^boardtype=' "$WIFI_NVRAM"
# Never silently include a handset identifier from a previous build.
if [ -n "${WIFI_MAC_LOG:-}" ]; then
    test -r "$WIFI_MAC_LOG" || { echo "Cannot read $WIFI_MAC_LOG" >&2; exit 1; }
    mac=$(sed -nE 's/.*androidboot[.]wifimacaddr=(([[:xdigit:]]{2}:){5}[[:xdigit:]]{2})([[:space:]].*|$)/\1/p' "$WIFI_MAC_LOG" | head -n 1)
    case "$mac" in
        00:00:00:00:00:00|?[13579bBdDfF]:*|'') echo "Invalid or absent WLAN MAC" >&2; exit 1 ;;
    esac
    grep -q '^macaddr=' "$WIFI_NVRAM"
    sed "s/^macaddr=.*/macaddr=$mac/" "$WIFI_NVRAM" > "$tmp/angler.txt"
    WIFI_NVRAM=$tmp/angler.txt
else
    # The stock Angler template has a shared address. Use the placeholder
    # brcmf_c_preinit_dcmds() randomizes if the chip has no OTP address.
    sed 's/^macaddr=00:90:4c:16:70:01$/macaddr=00:90:4c:c5:12:38/' "$WIFI_NVRAM" > "$tmp/angler.txt"
    WIFI_NVRAM=$tmp/angler.txt
fi
install -m644 "$WIFI_LICENSE" "$dest/LICENCE.broadcom_bcm43xx"
install -m644 "$WIFI_FIRMWARE" "$dest/$fw.bin"
install -m644 "$WIFI_NVRAM" "$dest/$fw.huawei,angler.txt"
