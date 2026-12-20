#!/bin/sh
# One measured VN2 boot. PLL0 stays locked. No regulator or cluster-1 writes.
set -eu
dry=0
if [ "${1-}" = -n ]; then dry=1; shift; fi
usage() { echo "usage: sh $0 [-n] 768|864|960" >&2; exit 2; }
[ "$#" -eq 1 ] || usage
case "$1" in
    768) target=768000; mult=80;;
    864) target=864000; mult=90;;
    960) target=960000; mult=100;;
    *) usage;;
esac
here=$(dirname "$0")
guard=/sys/module/angler_mx/parameters/corner
lockdir=/run/angler-a53-clock.lock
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
    [ "$type:$subtype:$range:$code:$smode:$stepctl" = 28:9:0:184:64:130 ] &&
        [ "$s8" = 1000000 ] || die 'need unchanged S8 boot settings'
}
rails
[ "$m0" = $((0x80000007)) ] && [ "$u0" = $((0x11f)) ] &&
    [ "$f0" = 1536000 ] && [ "$cfg0" = $((0x4d6968)) ] &&
    [ "$lo0" = $((0x80000000)) ] && [ "$hi0" = 1 ] || die 'unexpected boot PLL0'
[ "$cfg1" = $((0x4d6968)) ] && [ "$hi1" = 1 ] && [ "$alpha1" = 0 ] || die 'unexpected PLL1 configuration'
boot=$((0x80000004))
alt=$((0x80000002))
spare=0xf9015040
if [ "$mux" = "$boot" ] && [ "$khz" = 768000 ]; then
    if [ "$target" = 768000 ]; then echo 'Already at 768 MHz. No writes.'; exit 0; fi
    if [ "$m1" = $((0x41000000)) ]; then
        [ "$u1:$l1" = 8:0 ] && [ "$lo1" = $((0x80000000)) ] || die 'unexpected PLL1 handoff'
    elif [ $((m1 & 0x3fffffff)) = 0 ]; then
        [ "$u1" = 265 ] && [ "$lo1" = $((0x800000c0)) ] &&
            { [ "$l1" = 90 ] || [ "$l1" = 100 ]; } || die 'unexpected disabled PLL1'
    else
        die 'unrecognized spare MODE'
    fi
elif [ "$target" = 768000 ] && [ "$mux" = "$alt" ]; then
    [ $((m1 & 0xbfffffff)) = $((0x8000000f)) ] && [ "$u1" = 265 ] && [ "$lo1" = $((0x800000c0)) ] &&
        { [ "$khz" = 864000 ] || [ "$khz" = 960000 ]; } || die 'unexpected running PLL1'
else
    die 'need known boot mux or return to 768 first'
fi
for rate in "$khz" "$target"; do
    corner "$rate"
    [ "$s8" -ge "$uv" ] && [ "$s8" -le "$ceiling" ] || die "S8 outside bounds for $rate kHz"
done
echo "Requested $target kHz, corner $c, open-loop $uv uV. S8 remains at $s8 uV."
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
switch_to() {
    if [ "$dry" = 0 ]; then
        mx_held || die 'lost MX'
        pmic RANGE 0x2940
        [ "$byte" = 0 ] || die 'S8 range changed'
        pmic VSET 0x2941
        [ "$byte" = "$code" ] || die 'S8 VSET changed'
        for reg in 0xf9065014 0xf906501c 0xf9065020 0xf906504c; do check "$reg" 0xffffffff 0; done
        boot_ok
        check 0xf900d054 0xffffffff "$mux"
        if [ "$1" = "$alt" ]; then
            check 0xf9015044 0xffffffff "$mult"
            check 0xf9015048 0xffffffff 0
            check 0xf9015050 0xffffffff 0x109
            check "$spare" 0xbfffffff 0x8000000f
        fi
    fi
    # Only LF[2:1] changes. Preserve bit 31 and HF=0.
    printf 'RMW 0xf900d054 mask=0x06 value=0x%02x\n' "$(($1&6))"
    if [ "$dry" = 0 ]; then
        "$mem" s 0xf900d054 0x06 "$(($1&6))"
        barrier
    fi
    delay
    check 0xf900d054 0xffffffff "$1"
}
if [ "$target" = 768000 ]; then
    switch_to "$boot"
    boot_ok
    check "$spare" 0xbfffffff 0x8000000f
    check 0xf900d054 0xffffffff "$boot"
    put 0 0
else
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
. "$here/probe.sh"
rails
mx_held || die 'lost MX'
[ "$khz" = "$target" ] || die 'unexpected final rate, reset'
echo "Verified $target kHz"
