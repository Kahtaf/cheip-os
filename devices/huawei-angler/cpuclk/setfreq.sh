#!/bin/sh
# One measured VN2 boot. PLL0 stays locked. Only angler_s8 may change VSET. No cluster-1 writes.
set -eu
dry=0
if [ "${1-}" = -n ]; then dry=1; shift; fi
usage() { echo "usage: sh $0 [-n] 768|864|960|1248|1344|1478.4|1555.2" >&2; exit 2; }
[ "$#" -eq 1 ] || usage
case "$1" in
    768) target=768000; mult=80;;
    864) target=864000; mult=90;;
    960) target=960000; mult=100;;
    1248) target=1248000; mult=65;;
    1344) target=1344000; mult=70;;
    1478.4) target=1478400; mult=77;;
    1555.2) target=1555200; mult=81;;
    *) usage;;
esac
here=$(dirname "$0")
guard=/sys/module/angler_mx/parameters/corner
s8dir=/sys/module/angler_s8/parameters
lockdir=/dev/.angler-a53-clock.lock
if [ "$dry" = 0 ]; then
    mkdir "$lockdir" || { echo 'clock operation busy' >&2; exit 1; }
    trap 'rmdir "$lockdir"' EXIT
    trap 'exit 1' HUP INT TERM
fi
. "$here/probe.sh"
[ "$(hexfile "$dt/reserved-memory/spin-table@31000000/lk2nd,acc-mask")" = 0000000e ] || die 'need A53-only lk2nd handoff'
[ "$(cat /sys/devices/system/cpu/possible)" = 0-3 ] || die 'need nr_cpus=4'
[ ! -d "$dt/psci" ] || die 'unexpected PSCI firmware'
[ ! -d /sys/devices/system/cpu/cpufreq/policy0 ] || die 'cpufreq already owns A53'
[ "$rev:$sel:$ro:$v2:$v3:$v4" = 4:0:0:34:41:42 ] || die 'unexpected VN2 fuse tuple'
rails() {
    [ "$version" = $((0x30000000)) ] && [ "$sawid" = $((0x2010086f)) ] &&
        [ "$saw_idle" = 1 ] || die 'need exact idle SAW v3 boot state'
    [ "$type:$subtype:$range:$smode:$stepctl" = 28:9:0:64:130 ] &&
        [ "$s8" = "$1" ] || die "need S8 at $1 uV in unchanged range, mode and STEP_CTRL"
}
# Use the fuse-derived stock CPR ceiling. Keep the boot floor for CCI.
required() {
    corner "$1"
    need=$uv
    if [ "$need" -lt 1000000 ]; then need=1000000; fi
    [ "$need" -le "$ceiling" ] || die "S8 outside bounds for $1 kHz"
}
required "$khz"
rails "$need"
[ "$m0" = $((0x80000007)) ] && [ "$u0" = $((0x11f)) ] &&
    [ "$f0" = 1536000 ] && [ "$cfg0" = $((0x4d6968)) ] &&
    [ "$lo0" = $((0x80000000)) ] && [ "$hi0" = 1 ] || die 'unexpected boot PLL0'
[ "$cfg1" = $((0x4d6968)) ] && [ "$hi1" = 1 ] && [ "$alpha1" = 0 ] || die 'unexpected PLL1 configuration'
boot=$((0x80000004))
main=$((0x80000002))
early=$((0x8000000c))
alt=$main
if [ "$target" -gt 960000 ]; then alt=$early; fi
spare=0xf9015040
if [ "$mux" = "$boot" ] && [ "$khz" = 768000 ]; then
    if [ "$target" = 768000 ]; then echo 'Already at 768 MHz. No writes.'; exit 0; fi
    if [ "$m1" = $((0x41000000)) ]; then
        [ "$u1:$l1" = 8:0 ] && [ "$lo1" = $((0x80000000)) ] || die 'unexpected PLL1 handoff'
    elif [ $((m1 & 0x3fffffff)) = 0 ]; then
        [ "$u1" = 265 ] && [ "$lo1" = $((0x800000c0)) ] || die 'unexpected disabled PLL1'
        case "$l1" in 65|70|77|81|90|100) ;; *) die 'unexpected disabled PLL1 L';; esac
    else
        die 'unrecognized spare MODE'
    fi
elif [ "$mux" = "$main" ] || [ "$mux" = "$early" ]; then
    [ $((m1 & 0xbfffffff)) = $((0x8000000f)) ] && [ "$u1" = 265 ] &&
        [ "$lo1" = $((0x800000c0)) ] || die 'unexpected running PLL1'
    case "$hf:$lf:$khz" in
        0:1:864000|0:1:960000|1:2:1248000|1:2:1344000|1:2:1478400|1:2:1555200) ;;
        *) die 'unrecognized PLL1 rate or path';;
    esac
    if [ "$khz" = "$target" ]; then die 'already on PLL1 at requested rate'; fi
else
    die 'need known boot or PLL1 mux'
fi
required "$target"
goal=$need
echo "Requested $target kHz, corner $c, open-loop $uv uV. S8 $s8 -> $goal uV."
mx_held() {
    [ -r "$guard" ] && [ "$(cat "$guard")" = 6 ] &&
        [ "$(cat "$dbg/pm_genpd/mx_ao/current_state")" = on ] &&
        [ "$(cat "$dbg/pm_genpd/mx_ao/perf_state")" = 6 ] &&
        [ "$(cat "$dbg/pm_genpd/mx_ao/devices")" = angler_mx_hold ]
}
blocked=0
if ! mx_held; then
    echo 'BLOCKED: MX_AO 6 hold and SCM MEM-ACC check required' >&2
    if [ "$dry" = 0 ]; then exit 1; fi
    blocked=1
fi
s8_ok() {
    [ "$(cat "$s8dir/s8_uv")" = "$s8" ] &&
        cci=$(cat "$s8dir/cci_khz") &&
        [ "$cci" -gt 0 ] && [ "$cci" -le 600000 ] &&
        echo "CCI $cci kHz (unchanged)"
}
control=0
if [ "$goal" -gt 1000000 ] || [ "$s8" -gt 1000000 ]; then
    control=1
    if ! s8_ok; then
        echo 'BLOCKED: need angler_s8 readback and known CCI <=600 MHz' >&2
        if [ "$dry" = 0 ]; then exit 1; fi
        blocked=1
    fi
fi
# Both project images support fractional sleep. Fail before any clock write.
sleep 0.001 || die 'need fractional sleep'
if [ "$dry" = 0 ]; then
    [ "$(awk '/^Cpus_allowed_list:/{print $2}' /proc/self/status)" = 0 ] || die 'run pinned to CPU0 with taskset -c 0'
else
    echo 'DRY RUN, conditional on all gates, readbacks and CPU0 affinity'
fi
check() {
    if [ "$dry" = 1 ]; then return; fi
    word verify "$1"
    [ $((value & $2)) = $(($3)) ] || die "readback failure $(printf '0x%08x' "$1"), stop and reset"
}
delay() {
    echo 'wait 1 ms'
    if [ "$dry" = 0 ]; then sleep 0.001; fi
}
barrier() {
    # Reading this module parameter executes mb() on the pinned CPU.
    [ "$(cat "$guard")" = 6 ] || die 'lost MX'
}
put() {
    addr=$((spare+$1))
    printf 'WRITE 0x%08x <- 0x%08x\n' "$addr" "$2"
    if [ "$dry" = 0 ]; then
        "$mem" w "$addr" "$2"
        barrier
    fi
    # v2 early init and divider programming require >=5 us settling.
    if [ "$1:$2" = 0:0 ] || [ "$1" = 16 ]; then delay; fi
    mask=0xffffffff
    # MODE[31] LOCK_DET and MODE[30] ACTIVE_FLAG are read-only status
    # (drivers/clk/qcom/clk-alpha-pll.c PLL_LOCK_DET, PLL_ACTIVE_FLAG). On
    # this phone ACTIVE_FLAG stays set after MODE <- 0 (seen 0x40000000), so
    # MODE writes are verified on bits 29:0; lock is checked explicitly below.
    if [ "$1" = 0 ]; then mask=0x3fffffff; fi
    check "$addr" "$mask" "$2"
}
boot_ok() {
    check 0xf9015000 0xffffffff 0x80000007
    check 0xf9015004 0xffffffff 80
    check 0xf9015008 0xffffffff 0
    check 0xf9015010 0xffffffff 0x11f
}
supply_ok() {
    mx_held || die 'lost MX'
    if [ "$control" = 1 ]; then s8_ok || die 'S8 or CCI changed'; fi
    pmic RANGE 0x2940
    [ "$byte" = 0 ] || die 'S8 range changed'
    pmic VSET 0x2941
    [ "$byte" = "$code" ] || die 'S8 VSET changed'
    for reg in 0xf9065014 0xf906501c 0xf9065020 0xf906504c; do check "$reg" 0xffffffff 0; done
}
set_s8() {
    if [ "$s8" = "$1" ]; then return; fi
    printf 'S8 %d -> %d uV (VSET 0x%02x), wait for slew and verify\n' "$s8" "$1" "$((($1-offset)/step))"
    if [ "$dry" = 0 ]; then
        boot_ok
        check 0xf900d054 0xffffffff "$boot"
        supply_ok
        printf '%s\n' "$1" > "$s8dir/s8_uv" || die 'S8 write failed'
        sleep 0.001
    fi
    s8=$1
    code=$(((s8-offset)/step))
    if [ "$dry" = 0 ]; then supply_ok; fi
}
# LF stays on PLL0 MAIN while HF selects EARLY. Change one field at a time.
select_mux() {
    mask=0x06
    if [ "$mux" = "$early" ] || [ "$1" = "$early" ]; then mask=0x18; fi
    printf 'RMW 0xf900d054 mask=0x%02x value=0x%02x\n' "$mask" "$(($1&mask))"
    if [ "$dry" = 0 ]; then
        "$mem" s 0xf900d054 "$mask" "$(($1&mask))"
        barrier
    fi
    delay
    check 0xf900d054 0xffffffff "$1"
    mux=$1
}
switch_to() {
    if [ "$dry" = 0 ]; then
        supply_ok
        boot_ok
        check 0xf900d054 0xffffffff "$mux"
        if [ "$1" = "$alt" ]; then
            check 0xf9015044 0xffffffff "$mult"
            check 0xf9015048 0xffffffff 0
            check 0xf9015050 0xffffffff 0x109
            check "$spare" 0xbfffffff 0x8000000f
        fi
    fi
    select_mux "$1"
}
# Only armed for transitions starting on the boot parent. Never disable a
# suspect PLL or lower S8 on an error. Require a fresh boot before retry.
recover() {
    boot_ok
    word recovery_mux 0xf900d054
    mux=$value
    if [ "$mux" = "$alt" ]; then
        check 0xf900d054 0xffffffff "$alt"
        select_mux "$boot"
    fi
    check 0xf900d054 0xffffffff "$boot"
    boot_ok
    echo 'Failure, verified 768 MHz. Leave rails and spare alone until reset.'
}
finish() {
    rc=$?
    trap - EXIT
    trap '' HUP INT TERM
    set +e
    if [ "$rc" -ne 0 ]; then
        (set -e; recover)
        if [ "$?" -ne 0 ]; then echo 'CRITICAL: cannot verify fallback, reset required' >&2; fi
    fi
    rmdir "$lockdir"
    exit "$rc"
}
if [ "$mux" != "$boot" ]; then
    switch_to "$boot"
    boot_ok
    check "$spare" 0xbfffffff 0x8000000f
    check 0xf900d054 0xffffffff "$boot"
    put 0 0
    if [ "$dry" = 0 ]; then
        word disabled "$spare"
        m1=$value
        [ $((m1 & 0x3fffffff)) = 0 ] || die 'PLL1 enabled again'
    fi
fi
if [ "$dry" = 0 ]; then trap finish EXIT; fi
set_s8 "$goal"
if [ "$target" != 768000 ]; then
    boot_ok
    check 0xf900d054 0xffffffff "$boot"
    check "$spare" 0xffffffff "$m1"
    # clock-cpu-8994.c:2224-2239. Require MODE[29:0] to clear before
    # touching any other field (bit 30 is the read-only ACTIVE_FLAG).
    put 0 0
    put 16 0x109
    put 4 "$mult"
    put 8 0
    put 20 0x004d6968
    put 32 0x80000000
    put 36 1
    put 0 8
    put 32 0x800000c0
    put 0 10
    delay
    put 0 14
    delay
    echo 'Require two MODE[31] locks at least 1 us apart'
    check "$spare" 0xbfffffff 0x8000000e
    delay
    check "$spare" 0xbfffffff 0x8000000e
    put 0 15
    switch_to "$alt"
fi
if [ "$dry" = 1 ]; then exit "$blocked"; fi
expected_mux=$mux
. "$here/probe.sh"
rails "$goal"
supply_ok
boot_ok
[ "$mux" = "$expected_mux" ] || die 'unexpected final mux, reset'
[ "$khz" = "$target" ] || die 'unexpected final rate, reset'
echo "Verified $target kHz"
