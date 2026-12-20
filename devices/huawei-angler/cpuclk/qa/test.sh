#!/bin/sh
# Run from cpuclk on Linux with BusyBox. Fixtures live on tmpfs.
set -eu
src=$PWD
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
cd "$tmp"
mkdir -p dt debug/regmap/0-01
printf '\000\000\037\127\000\000\000\000' > dt/qcom,board-id
printf 'huawei,angler\000qcom,msm8994\000' > dt/compatible
echo 0-3 > online
sed -e 's@/proc/device-tree@dt@g;s@/sys/devices/system/cpu/online@online@g;s@/usr/local/bin/mem@./mem@g;s@/sys/kernel/debug@debug@g' "$src/probe.sh" > probe.sh
sed -e 's@/sys/module/angler_s8/parameters@s8@g;s@printf .* > "$s8dir/s8_uv"@sh write_s8 "$1"@' -e 's@/sys/devices/system/cpu/cpufreq/policy0@policy0@g;s@/sys/devices/system/cpu/possible@online@g;s@/sys/module/angler_mx/parameters/corner@mx_vote@g;s@/dev/.angler-a53-clock.lock@clock.lock@g;s@/proc/self/status@affinity@g' "$src/setfreq.sh" > setfreq.sh
mkdir -p dt/reserved-memory/spin-table@31000000 debug/pm_genpd/mx_ao
printf '\000\000\000\016' > dt/reserved-memory/spin-table@31000000/lk2nd,acc-mask
echo 'Cpus_allowed_list: 0' > affinity
# Replay raw phone inputs, not derived values. The fixture contains no live I/O.
awk '$2 ~ /^0x/ && $3 == "=" {print substr($2,3),$4}' "$src/qa/boot.txt" |
while read -r addr raw; do echo "$raw" > "$addr"; done
pmic=debug/regmap/0-01/registers
setbyte() {
    printf '%s: %s\n' "$1" "$2" | dd of="$pmic" bs=9 seek=$((0x$1)) conv=notrunc 2>/dev/null
}
awk '$1 == "PM8994" { print substr($4,1,4),$5 }' "$src/qa/boot.txt" |
while read -r addr raw; do setbyte "$addr" "$raw"; done
cat > write_s8 <<'END'
#!/bin/sh
set -eu
[ "$(cat f900d054)" = 0x80000004 ] || { echo 'unsafe VSET' >> unexpected; exit 7; }
echo "S8 $1" >> writes
[ "${DENY:-0}" != 1 ] || exit 1
echo "$1" > s8/s8_uv
if [ "${BADREAD:-0}" != 1 ]; then
    printf '2941: %02x\n' "$((($1-80000)/5000))" | dd of=debug/regmap/0-01/registers bs=9 seek=$((0x2941)) conv=notrunc 2>/dev/null
fi
END
cat > mem <<'END'
#!/bin/sh
set -eu
addr=$(printf '%08x' "$2")
[ -f "$addr" ] || { echo "$addr" >> unexpected; exit 7; }
old=$(cat "$addr")
if [ "$1" = r ]; then printf '0x%08x\n' "$old"; exit 0; fi
echo "$@" >> writes
case "$1:$addr" in
    w:f9015040|w:f9015044|w:f9015048|w:f9015050|w:f9015054|w:f9015060|w:f9015064)
        [ $(($(cat f900d054))) = $((0x80000004)) ] || { echo 'PLL1 still selected' >> unexpected; exit 7; }
        n=$(($3))
        if [ "$addr" = f9015040 ]; then
            if [ "$n" = 0 ]; then n=$((0x40000000)); fi
            if [ "${STICKY:-0}" = 1 ]; then n=1; fi
            if [ "$n" -ge 14 ] && [ "$n" -le 15 ] && [ "${NOLOCK:-0}" = 0 ]; then n=$((n|0x80000000)); fi
            if [ "$n" = $((0x8000000e)) ] && [ "${BUSY:-0}" = 1 ]; then echo 1 > f9065020; fi
        fi;;
    s:f900d054)
        case "$(($3)):$4" in
            6:2|6:4|24:0) ;;
            24:8)
                [ "$old" = 0x80000004 ] || exit 7
                case "$(cat f9015044):$(cat s8/s8_uv)" in
                    0x00000041:1035000|0x00000046:1065000|0x0000004d:1105000|0x00000051:1125000) ;;
                    *) echo 'unsafe EARLY' >> unexpected; exit 7;;
                esac
                if [ "${LATE:-0}" = 1 ]; then echo 1 > f9065020; fi;;
            *) echo 'unexpected mux' >> unexpected; exit 7;;
        esac
        n=$(((old & ~$3) | $4))
        if [ "${STUCKMUX:-0}" = 1 ]; then n=$((old)); fi;;
    *) echo "$@" >> unexpected; exit 7;;
esac
printf '0x%08x\n' "$n" > "$addr"
END
chmod +x mem
sh probe.sh > initial
cat initial
grep -q '960000 kHz  corner= 9  S8_open_loop= 945000 uV' initial
grep -q '864000 kHz  corner= 8  S8_open_loop= 915000 uV' initial
grep -q 'SAW idle' initial
# Explicit diagnostics only. No direct secure-mux MMIO.
for addr in f9011000 f9011004 f9011008 f901100c f9011010; do echo 0 > "$addr"; done
sh probe.sh --cci-pll > cci_diag
[ "$(grep -c '^CCI\.' cci_diag)" = 5 ]
rm f9011000 f9011004 f9011008 f901100c f9011010
# Keep diagnostic coverage for the alternate fuse map.
cp fc4bc464 selector
echo 0x20000000 > fc4bc464
echo 0x08000000 > fc4bc1c4
echo 0x00800000 > fc4bc1cc
sh probe.sh > red
grep -q 'initial_fields=0,0,33,33' red
mv selector fc4bc464
grep -q 'S8 programmed=1000000 uV' initial
refuse() {
    if sh setfreq.sh "$@" > refused 2>&1; then echo "unexpected success $*"; exit 3; fi
}
refuse -n 960
grep 'BLOCKED: MX' refused
refuse 864
echo 6 > mx_vote
echo 6 > debug/pm_genpd/mx_ao/perf_state
echo on > debug/pm_genpd/mx_ao/current_state
refuse 864
echo angler_mx_hold > debug/pm_genpd/mx_ao/devices
echo 5 > debug/pm_genpd/mx_ao/perf_state
refuse 864
echo 6 > debug/pm_genpd/mx_ao/perf_state
echo 'Cpus_allowed_list: 0-3' > affinity
refuse 864
echo 'Cpus_allowed_list: 0' > affinity
for rate in 1555 1555.2 1478.4 1344 1248 961 0 1248000 0xf9016000; do refuse "$rate"; done
for pair in f900d054:6 f9015008:1 f9015000:7 f9015040:0x40000000 f9015050:0x109 fc4bc464:0x40000000 fc4bc1f4:0 f9065014:0x10000 f9065014:184 f906501c:1 f9065020:1 f9065020:2 f906504c:1; do
    addr=${pair%:*}
    old=$(cat "$addr")
    echo "${pair#*:}" > "$addr"
    refuse 864
    echo "$old" > "$addr"
done
for raw in XX a0 b7; do setbyte 2941 "$raw"; refuse 864; done
setbyte 2941 b8
sh setfreq.sh 768 > noop
for rate in 864 960; do
    sh setfreq.sh -n "$rate" > trace
    [ "$(grep -c '^WRITE ' trace)" = 12 ]
    grep '^WRITE 0xf9015044' trace
done
[ ! -e writes ]
STICKY=1 refuse 864
grep 'readback failure' refused
[ "$(wc -l < writes)" = 1 ]
[ "$(cat f9015044)" = 0x00000000 ]
echo 0x41000000 > f9015040
for rate in 864 960; do
    sh setfreq.sh "$rate" > high || { tail -25 high; exit 4; }
    grep "Verified ${rate}000" high
    [ "$(cat f900d054)" = 0x80000002 ]
    refuse "$rate"
    sh setfreq.sh -n 768 > trace
    STUCKMUX=1 refuse 768
    [ "$(cat f9015040)" = 0x8000000f ]
    sh setfreq.sh 768 > restored
    grep 'Verified 768000' restored
    [ "$(cat f900d054)" = 0x80000004 ] && [ "$(cat f9015040)" = 0x40000000 ]
done
mkdir s8
echo 1000000 > s8/s8_uv
echo 729600 > s8/cci_khz
refuse 1248
echo 537600 > s8/cci_khz
for pair in 1248:1035000 1344:1065000 1478.4:1105000 1555.2:1125000; do
    rate=${pair%:*}
    cp writes previous
    sh setfreq.sh -n "$rate" > trace
    cmp writes previous
    grep '^S8 1000000 ->' trace
    grep 'mask=0x18 value=0x08' trace
    sh setfreq.sh "$rate" > high || { tail -30 high; exit 4; }
    grep 'Verified' high
    [ "$(cat f900d054)" = 0x8000000c ]
    [ "$(cat s8/s8_uv)" = "${pair#*:}" ]
    STUCKMUX=1 refuse 768
    [ "$(cat s8/s8_uv)" = "${pair#*:}" ]
    sh setfreq.sh 960 > middle
    grep 'Verified 960000' middle
    [ "$(cat s8/s8_uv)" = 1000000 ]
    sh setfreq.sh "$rate" > high
    sh setfreq.sh 768 > restored
    grep 'Verified 768000' restored
    [ "$(cat s8/s8_uv)" = 1000000 ]
done
sh setfreq.sh 1248 > high
sh setfreq.sh 1555.2 > high
sh setfreq.sh 1344 > high
sh setfreq.sh 768 > restored
DENY=1 refuse 1248
grep 'verified 768 MHz' refused
BADREAD=1 refuse 1248
grep 'S8 VSET changed' refused
echo 1000000 > s8/s8_uv
LATE=1 refuse 1344
grep 'verified 768 MHz' refused
[ "$(cat f900d054)" = 0x80000004 ]
[ "$(cat s8/s8_uv)" = 1065000 ]
# Reset fixture after late failure. No unsafe voltage retry.
echo 0 > f9065020
echo 0 > f9015040
echo 1000000 > s8/s8_uv
setbyte 2941 b8
# Boot service replay. Keep the real setter and mock kernel ID, sync and loading.
sed -e 's@/var/log/angler-cpufreq.log@service.log@g;s@/usr/local/lib/angler@.@g' \
    -e 's@uname -r@echo 6.16.0@g;s@sha256sum -c -@cat >/dev/null@g' \
    -e 's@/sys/bus/platform/drivers/qcom-rpmpd/\*/state_synced@synced@g;s@sleep 1@true@g' \
    -e 's@/sys/module/angler_[^ ]*@missing@g;s@insmod @echo insmod @g;s@/usr/bin/taskset -c 0 @@g' \
    "$src/angler-cpufreq.sh" > service.sh
echo 0 > synced
if sh service.sh 1248; then exit 8; fi
grep 'sync timed out' service.log
grep 'A53 at 768 MHz' service.log
echo 1 > synced
sh service.sh 960
grep 'Verified 960000' service.log
if grep -q 'insmod ./angler_s8' service.log; then exit 8; fi
sh setfreq.sh 768 > restored
sh service.sh 1248
grep 'insmod ./angler_s8' service.log
grep 'Verified 1248000' service.log
sh setfreq.sh 768 > restored
if LATE=1 sh service.sh 1555.2; then exit 8; fi
tail -1 service.log | grep 'A53 at 768 MHz'
echo 0 > f9065020
echo 0 > f9015040
echo 1000000 > s8/s8_uv
setbyte 2941 b8
NOLOCK=1 refuse 864
grep 'readback failure' refused
[ "$(cat f900d054)" = 0x80000004 ]
echo 0 > f9015040
BUSY=1 refuse 864
grep 'readback failure' refused
[ "$(cat f900d054)" = 0x80000004 ]
[ ! -e unexpected ]
echo PASS
