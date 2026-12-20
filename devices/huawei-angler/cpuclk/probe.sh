#!/bin/sh
# VN2, Linux 6.16, BusyBox ash (64-bit arithmetic). No writes or mounts.
set -eu
export LC_ALL=C
die() { printf 'REFUSED: %s\n' "$*" >&2; exit 1; }
dt=/proc/device-tree
hexfile() { od -An -v -tx1 "$1" | tr -d ' \n'; }
[ "$(hexfile "$dt/qcom,board-id")" = 00001f5700000000 ] || die 'need board 8023, subtype 0'
tr '\000' '\n' < "$dt/compatible" | grep -qx 'huawei,angler' || die 'need huawei,angler'
tr '\000' '\n' < "$dt/compatible" | grep -qx 'qcom,msm8994' || die 'need MSM8994'
[ "$(cat /sys/devices/system/cpu/online)" = 0-3 ] || die 'need CPUs 0-3 only'
mem=/usr/local/bin/mem
[ -x "$mem" ] || mem=/bin/mem
[ -x "$mem" ] || die 'missing mem'
# Preserve the raw words in the report even if a later read fails.
word() {
    raw=$("$mem" r "$2") || die "cannot read $1"
    case "$raw" in
        0x????????) case "${raw#0x}" in *[!0-9a-fA-F]*) die "invalid $1";; esac ;;
        *) die "short read $1" ;;
    esac
    printf '%-20s 0x%08x = %s\n' "$1" "$2" "$raw"
    value=$((raw + 0))
}
pll() {
    p=PLL$1
    base=$((0xf9015000 + 64 * $1))
    word "$p.MODE" "$base"; mode=$value
    word "$p.L_VAL" "$((base+4))"; l=$value
    word "$p.ALPHA" "$((base+8))"; alpha=$value
    word "$p.USER_CTL" "$((base+16))"; user=$value
    word "$p.CONFIG_CTL" "$((base+20))"; cfg=$value
    word "$p.STATUS" "$((base+28))"
    word "$p.TEST_CTL_LO" "$((base+32))"; lo=$value
    word "$p.TEST_CTL_HI" "$((base+36))"; hi=$value
    case $(((user>>8)&3)) in 0) div=1;; 1) div=2;; 3) div=4;; *) div=0;; esac
    lock=$(((mode>>31)&1))
    freq=0
    if [ $((user & 0x1001000)) -eq 0 ] && [ "$alpha" -eq 0 ]; then
        printf '%s integer VCO=%s kHz, MAIN divisor=%s, lock=%s\n' "$p" "$((l*19200))" "$div" "$lock"
        if [ "$lock" = 1 ] && [ $((mode&7)) = 7 ] && [ "$l" -ge 63 ] && [ "$l" -le 104 ]; then
            freq=$((l*19200))
        fi
    else
        echo "$p fractional/pre-divided or stale ALPHA, unsupported by stock A53 path"
    fi
}
word A53.MUX 0xf900d054; mux=$value
pll 0
m0=$mode u0=$user f0=$freq d0=$div cfg0=$cfg lo0=$lo hi0=$hi
pll 1
m1=$mode u1=$user f1=$freq d1=$div l1=$l alpha1=$alpha cfg1=$cfg lo1=$lo hi1=$hi
hf=$(((mux>>3)&3)) lf=$(((mux>>1)&3)) khz=0
case "$hf:$lf" in
    0:0) khz=19200;;
    0:1) if [ "$d1" -gt 0 ] && [ $((u1&1)) = 1 ]; then khz=$((f1/d1)); fi;;
    0:2) if [ "$d0" -gt 0 ] && [ $((u0&1)) = 1 ]; then khz=$((f0/d0)); fi;;
    0:3) khz=600000;;
    1:*) if [ $((u1&8)) = 8 ]; then khz=$f1; fi;;
    3:*) if [ $((u0&8)) = 8 ]; then khz=$f0; fi;;
esac
printf 'HF=%s LF=%s A53 nominal=' "$hf" "$lf"
if [ "$khz" -gt 0 ]; then printf '%d.%03d MHz\n' "$((khz/1000))" "$((khz%1000))"; else echo UNKNOWN; fi

# MSM8994 never uses the MSM8992 PTE[57:56] selector. Only the low
# word is read by the 8994 driver. Never read cluster-1 MMIO.
word PTE.raw 0xfc4b80b0
echo 'A53 clock table=bin0-v0 (fixed), CPR speed=wildcard PVS=0'
word CPR.rev.row62_hi 0xfc4bc1f4; rev=$(((value>>16)&7))
word CPR.sel.row140_hi 0xfc4bc464; sel=$(((value>>29)&7))
if [ "$sel" = 1 ]; then
    word CPR.red.row56_hi 0xfc4bc1c4; a=$value
    word CPR.red.row57_hi 0xfc4bc1cc; b=$value
    # Virtual row 1000 bits 32..46.
    data=$(((a>>21)|(((b>>23)&15)<<11)))
    v2=$((data&63)) v3=$(((data>>6)&63)) v4=$(((data>>6)&63)) ro=$(((data>>12)&7))
else
    word CPR.pri.row138_lo 0xfc4bc450; data=$value
    v2=$((data&63)) v3=$(((data>>6)&63)) v4=$(((data>>12)&63)) ro=$(((data>>18)&7))
fi
printf 'CPR revision=%s redundancy_selector=%s RO=%s initial_fields=%s,%s,%s,%s\n' "$rev" "$sel" "$ro" "$v2" "$v2" "$v3" "$v4"
# Fuse voltages and virtual corners in uV, frequency in kHz.
clamp() {
    uv=$1
    if [ "$uv" -lt "$2" ]; then uv=$2; elif [ "$uv" -gt "$3" ]; then uv=$3; fi
}
anchor() {
    n=$(($1&31))
    if [ $(($1&32)) -ne 0 ]; then n=$((-n)); fi
    clamp $(($2+n*10000+$3)) "$4" "$5"
}
corner() {
    case "$1" in
        384000)  c=3 floor=700000 ceiling=900000;;
        460800)  c=4 floor=725000 ceiling=900000;;
        600000)  c=5 floor=780000 ceiling=1000000;;
        672000)  c=6 floor=800000 ceiling=1000000;;
        768000)  c=7 floor=825000 ceiling=1000000;;
        864000)  c=8 floor=835000 ceiling=1115000;;
        960000)  c=9 floor=850000 ceiling=1115000;;
        1248000) c=10 floor=915000 ceiling=1180000;;
        1344000) c=11 floor=970000 ceiling=1180000;;
        1478400) c=12 floor=980000 ceiling=1180000;;
        1555200) c=13 floor=1000000 ceiling=1180000;;
        *) die 'no stock A53 corner';;
    esac
    if [ "$c" -le 4 ]; then uv=$fc2; return; fi
    if [ "$c" -le 7 ]; then
        top=768000 bottom=460800 high=$fc3 low=$fc2
    else
        top=1555200 bottom=768000 high=$fc4 low=$fc3
    fi
    drop=0
    if [ "$high" -gt "$low" ]; then
        drop=$(((top-$1)*(high-low)/(top-bottom)))
        limit=$(((top-$1)*2))
        if [ "$drop" -gt "$limit" ]; then drop=$limit; fi
    fi
    clamp $((((high-drop+4999)/5000)*5000)) "$floor" "$ceiling"
}
matched=1
case "$rev:$ro" in
    1:0|2:0) adj=0 last=-25000;;
    3:0) adj=-25000 last=20000;;
    4:0) adj=-25000 last=0;;
    *) matched=0; adj=0 last=0; echo 'UNMATCHED fuse map, zero-adjustment diagnostic only';;
esac
anchor "$v2" 800000 0 700000 900000; fc1=$uv
anchor "$v2" 900000 "$adj" 700000 900000; fc2=$uv
anchor "$v3" 1000000 "$adj" 780000 1000000; fc3=$uv
anchor "$v4" 1225000 "$last" 835000 1180000; fc4=$uv
echo "CPR anchors (uV) $fc1 $fc2 $fc3 $fc4"
for rate in 384000 460800 600000 672000 768000 864000 960000 1248000 1344000 1478400 1555200; do
    corner "$rate"
    printf '%7d kHz  corner=%2d  S8_open_loop=%7d uV\n' "$rate" "$c" "$uv"
done

word SAW.VERSION 0xf9065fd0; version=$value
word SAW.ID 0xf9065004; sawid=$value
word SAW.PMIC_STS 0xf9065014; sts=$value
word SAW.VCTL 0xf906501c; vctl=$value
word SAW.AVS_CTL 0xf9065020; avs=$value
word SAW.PMIC_DATA3 0xf906504c; data3=$value
dbg=/sys/kernel/debug
for domain in mx mx_ao; do
    for field in current_state perf_state; do
        path=$dbg/pm_genpd/$domain/$field
        if [ -r "$path" ]; then printf '%s %s=%s\n' "$domain" "$field" "$(cat "$path")"; fi
    done
done
# Linux 6.16 PMIC regmap is linear. Seek to one nine-byte record only.
regs=$dbg/regmap/0-01/registers
[ -r "$regs" ] || die "cannot decode S8 without $regs (check debugfs)"
pmic() {
    addr=$(printf '%04x' "$2")
    row=$(dd if="$regs" bs=9 skip="$(($2))" count=1 2>/dev/null) || die "cannot seek $regs"
    printf 'PM8994 S8 %-10s %s\n' "$1" "$row"
    case "$row" in
        "$addr: "[0-9a-fA-F][0-9a-fA-F]) byte=$((0x${row#*: }));;
        *) die "unreadable or misaligned S8 register $addr";;
    esac
}
pmic TYPE 0x2904; type=$byte
pmic SUBTYPE 0x2905; subtype=$byte
pmic RANGE 0x2940; range=$byte
pmic VSET 0x2941; code=$byte
pmic MODE 0x2945; smode=$byte
pmic STEP_CTRL 0x2961; stepctl=$byte
case "$type:$subtype:$range" in
    28:8:0) offset=0 step=5000;;
    28:8:1) offset=0 step=10000;;
    28:9:0) offset=80000 step=5000;;
    28:9:1) offset=160000 step=10000;;
    *) die 'unsupported PM8994 S8 type/subtype/range';;
esac
s8=$((offset+code*step))
printf 'S8 programmed=%d uV, SAW last code=0x%02x, state=%d\n' "$s8" "$((sts&255))" "$(((sts>>16)&3))"
# SAW reports its own port-0 transactions, not direct SPMI writes.
saw_idle=0
if [ "$sts:$vctl:$avs:$data3" = 0:0:0:0 ]; then
    saw_idle=1
    echo 'SAW idle, no recorded port-0 code. Using S8 VSET.'
else
    echo 'WARNING: SAW differs from the unused boot state. Clock test blocked.'
fi
[ "$s8" -ge 700000 ] && [ "$s8" -le 1180000 ] || die 'S8 outside APC0 limits'
[ "$khz" -gt 0 ] && [ "$matched" = 1 ] || die 'clock or CPR map unresolved'

# Use the module for secure mux access. A separate, opt-in read of only
# the CCI PLL handoff words works even if the module rejected the handoff.
if [ -r /sys/module/angler_s8/parameters/cci_khz ]; then
    cci_rate=$(cat /sys/module/angler_s8/parameters/cci_khz) || die 'CCI readback changed'
    echo "CCI verified by angler_s8: $cci_rate kHz"
fi
if [ "${1-}" = --cci-pll ]; then
    # msm8994.dtsi:2259,2264 and clock-alpha-pll.c:29-39,446-455.
    word CCI.MODE 0xf9011000
    word CCI.L_VAL 0xf9011004
    word CCI.ALPHA_HI 0xf901100c
    word CCI.ALPHA_LO 0xf9011008
    word CCI.USER_CTL 0xf9011010
fi
