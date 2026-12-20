#!/bin/sh
# Run on the idle phone under nohup. All currents are in microamps.
set -eu
usb=/sys/class/power_supply/qcom-smbchg-usb
bat=/sys/class/power_supply/battery
limit=$usb/input_current_limit
guard() {
    v=$(cat "$bat/voltage_now")
    t=$(cat "$bat/temp")
    [ "$(cat "$usb/online")" = 1 ] && [ "$(cat "$usb/health")" = Good ] &&
    [ "$v" -gt 0 ] && [ "$v" -le 4250000 ] &&
    [ "$t" -ge 100 ] && [ "$t" -lt 450 ] ||
        { echo "STOP source or battery guard: uV=$v deciC=$t"; exit 1; }
}
sample() {
    sleep 4
    total=0
    for n in 1 2 3 4 5 6 7 8; do
        guard
        icl=$(cat "$limit")
        [ "$icl" = "$1" ] || { echo "STOP ICL changed to $icl"; exit 1; }
        i=$(cat "$bat/current_now")
        echo "phase=$(cat "$usb/charge_type") ICL=$icl uA=$i uV=$v deciC=$t"
        total=$((total + i))
        sleep 1
    done
    mean=$((total / 8))
    echo "ICL=$1 mean_uA=$mean"
}
restore() {
    echo 500000 > "$limit" && echo "restored $(cat "$limit") uA" ||
        echo "CHECK ICL manually: restore failed"
}
cat "$usb/usb_type" "$usb/constant_charge_current" "$usb/constant_charge_voltage"
cat "$usb/status" "$usb/charge_type" "$bat/voltage_now" "$bat/current_now"
[ "$(cat "$usb/constant_charge_current")" = 1000000 ]
[ "$(cat "$usb/constant_charge_voltage")" = 4200000 ]
guard
[ "$(cat "$limit")" = 500000 ] || { echo 'Expected 500 mA baseline, left unchanged'; exit 1; }
sample 500000
trap restore EXIT
trap 'exit 1' INT TERM
echo 900000 > "$limit"
sample 900000
if [ "$mean" -gt 200000 ]; then echo PASS; else echo FAIL; exit 1; fi
