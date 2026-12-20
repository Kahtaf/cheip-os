#!/bin/sh
# Compile the actual register logic against simulated SPMI/SCM and MMIO.
# From cpuclk, run sh qa/test-s8.sh with a host C compiler.
set -eu
tmp=$(mktemp -d qa/s8.XXXXXX)
trap 'rm -rf "$tmp"' EXIT
cat > "$tmp/test.c" <<'C'
#include <assert.h>
#include <errno.h>
#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>
typedef uint32_t u32;
typedef uint64_t u64;
#define __iomem
#define BIT(x) (1U<<(x))
#define U32_MAX UINT32_MAX
#define DIV_ROUND_UP(a,b) (((a)+(b)-1)/(b))
#define DIV_ROUND_UP_ULL DIV_ROUND_UP
#define min(a,b) ((a)<(b)?(a):(b))
#define max(a,b) ((a)>(b)?(a):(b))
#define ARRAY_SIZE(a) (sizeof(a)/sizeof(*(a)))
#define num_online_cpus() 4
#define cpumask_bits(x) ((int[]){15})
#define readl(p) (*(u32*)(p))
#define ioremap(a,b) cci
#define iounmap(p) ((void)0)
#define device_lock(d) ((void)0)
#define device_unlock(d) ((void)0)
#define dev_get_regmap(d,n) (&mock)
#define capable(c) 1
#define smp_load_acquire(p) (*(p))
#define kstrtouint(s,b,p) (sscanf(s,"%u",p)!=1)
#define sysfs_emit sprintf
#define pr_info printf
struct kernel_param;
struct reg_default { unsigned int reg, def; };
struct regmap { unsigned int data[0x3000]; } mock;
struct driver { const char *name; } driver = {"pmic-spmi"};
struct device { struct driver *driver; };
struct spmi_device { struct device dev; } device = {{&driver}};
static u32 cci[8], select_reg, waited, writes, ignore;
static int qcom_scm_io_readl(u32 addr,u32 *sel) {
    assert(addr==0xf911211c); *sel=select_reg; return 0;
}
static int regmap_read(struct regmap *m,u32 addr,u32 *val) {
    *val=m->data[addr]; return 0;
}
static int regmap_write(struct regmap *m,u32 addr,u32 val) {
    assert(addr==0x2941); ++writes;
    if (!ignore) m->data[addr]=val;
    return 0;
}
static void udelay(u32 us) { waited=us; }
C
sed -n '/^#define S8_VSET/,/^static const struct kernel_param_ops uv_ops/{ /kernel_param_ops uv_ops/!p; }' mx/angler_s8.c >> "$tmp/test.c"
cat >> "$tmp/test.c" <<'C'
int main(void) {
    u32 a[1024]={0}, b[1024]={0}, c[1024]={0}, hz, sel;
    char buf[32];
    saw=a; mux=b; pll0=c; pmic=&device;
    a[0xfd0/4]=0x30000000; a[1]=0x2010086f;
    b[0x54/4]=0x80000004; c[0]=0x80000007; c[1]=80; c[4]=0x11f;
    mock.data[0x2904]=28; mock.data[0x2905]=9; mock.data[0x2941]=184;
    mock.data[0x2945]=64; mock.data[0x2961]=130;
    assert(read_cci(&hz,&sel)==-EINVAL);
    select_reg=0x18; cci[0]=BIT(31); cci[1]=28; cci[4]=0x109;
    assert(!read_cci(&hz,&sel) && hz==537600);
    cci[1]=31; cci[3]=64; cci[4]|=BIT(24);
    assert(!read_cci(&hz,&sel) && hz==600000);
    /* The captured mux alone cannot identify the boot VCO. */
    select_reg=0x80000010;
    assert(!read_cci(&hz,&sel) && hz==300000);
    cci[1]=40; cci[3]=0; cci[4]=0x109;
    assert(!read_cci(&hz,&sel) && hz==384000);
    cci[0]=7;
    assert(read_cci(&hz,&sel)==-ENOLCK);
    cci[0]=BIT(31); cci[1]=53;
    assert(read_cci(&hz,&sel)==-ERANGE);
    cci[1]=40; cci[4]=0x1109;
    assert(read_cci(&hz,&sel)==-EOPNOTSUPP);
    cci[4]=0x108;
    assert(read_cci(&hz,&sel)==-ENXIO);
    cci[4]=0x309;
    assert(read_cci(&hz,&sel)==-EOPNOTSUPP);
    /* out/cci-pll.txt and the secure mux in out/cci-probe.txt. */
    cci[0]=0x80000007; cci[1]=28; cci[2]=0; cci[3]=0; cci[4]=0x00200009;
    assert(!read_cci(&hz,&sel) && hz==537600);
    cci[1]=40;
    assert(read_cci(&hz,&sel)==-EOPNOTSUPP);
    cci[1]=28; cci[4]=0x00200109;
    assert(!read_cci(&hz,&sel) && hz==268800);
    cci[4]=0x00200009;
    select_reg=0x2a;
    assert(!read_cci(&hz,&sel) && hz==300000);
    select_reg=0x80000010;
    assert(!read_cci(&cci_khz,&cci_mux) && cci_khz==537600);
    assert(set_uv("1035000",NULL)==-EPERM);
    ready=true;
    assert(get_uv(buf,NULL)>0 && !strcmp(buf,"1000000\n"));
    assert(set_uv("995000",NULL) && set_uv("1185000",NULL));
    assert(set_uv("1000001",NULL) && set_uv("1180000",NULL));
    b[0x54/4]=0x8000000c;
    assert(set_uv("1035000",NULL)==-EBUSY);
    b[0x54/4]=0x80000004; a[8]=1;
    assert(set_uv("1035000",NULL)==-EBUSY);
    a[8]=0; select_reg=0x0a;
    assert(set_uv("1035000",NULL)==-EBUSY);
    select_reg=0x80000010; mock.data[0x2940]=1;
    assert(set_uv("1035000",NULL)==-ENODEV);
    mock.data[0x2940]=0;
    assert(writes==0);
    const char *targets[]={"1035000","1065000","1105000","1125000"};
    u32 codes[]={191,197,205,209}, waits[]={15,28,44,53};
    for (int i=0;i<4;i++) {
        assert(!set_uv(targets[i],NULL));
        assert(mock.data[0x2941]==codes[i] && waited==waits[i]);
        assert(!set_uv("1000000",NULL));
        assert(mock.data[0x2941]==184 && waited==waits[i]);
    }
    assert(writes==8);
    ignore=1;
    assert(set_uv("1125000",NULL)==-EIO);
    puts("PASS: simulated CCI decode, S8 guards, VSET, slew and readback");
}
C
cc -Wall -Werror -o "$tmp/test" "$tmp/test.c"
"$tmp/test"
