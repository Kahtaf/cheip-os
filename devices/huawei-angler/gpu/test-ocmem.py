#!/usr/bin/env python3
"""Compile the MSM8994 allocation path with simulated firmware and registers."""
from pathlib import Path
import subprocess
import tempfile

here = Path(__file__).resolve().parent
patch = (here.parent / 'kernel/0019-soc-qcom-msm8994-ocmem.patch').read_text()
src = '\n'.join(line[1:] for line in patch.splitlines() if line.startswith('+'))
helpers = src[src.index('#define GFX_BYTES'):src.index('put_device(&pdev->dev)')]
allocation = src[src.index('if (size != GFX_BYTES)'):src.index('return_ptr(buf);')]

test = r'''
#include <assert.h>
#include <stdint.h>
#include <stdbool.h>
#include <errno.h>
#include <string.h>
typedef uint32_t u32;
enum { CORE_ON = 2, CLK_OFF = 4, SZ_1M = 1048576, SZ_512K = 524288,
       QCOM_SCM_OCMEM_GRAPHICS_ID = 1, WIDE_MODE = 0 };
struct ocmem { u32 gfx_initial[3]; };
#define ARRAY_SIZE(x) (sizeof(x) / sizeof(*x))
#define dev_info(...) ((void)0)
#define dev_err(...) ((void)0)
#define ERR_PTR(x) (x)
static u32 regs[3], saved[3];
static int locks, unlocks, writes, lose_write, deny_lock, deny_unlock;
static int index_of(u32 reg)
{
    assert(reg == 0x3c || reg == 0x40 || reg == 0x44);
    return (reg - 0x3c) / 4;
}
static u32 ocmem_read(struct ocmem *o, u32 reg) { return regs[index_of(reg)]; }
static void ocmem_write(struct ocmem *o, u32 reg, u32 value)
{
    unsigned int r = index_of(reg), changed = 0;
    assert(locks == 1 && !deny_lock && !deny_unlock);
    for (int i = 0; i < 16; i += 4) {
        u32 old = regs[r] >> i & 15, next = value >> i & 15;
        if (old == next) continue;
        changed++;
        assert((saved[r] >> i & 15) != CORE_ON);
        if (!unlocks)
            assert((old == 4 && next == 6) || (old == 6 && next == 2));
        else
            assert(next == (saved[r] >> i & 15));
    }
    assert(changed == 1);
    if (++writes != lose_write) regs[r] = value;
}
static int qcom_scm_ocmem_lock(int id, int start, int len, int mode)
{
    assert(id == 1 && !start && len == 0x180000 && !mode && !writes && !locks++);
    return deny_lock ? -EBUSY : 0;
}
static int qcom_scm_ocmem_unlock(int id, int start, int len)
{
    assert(id == 1 && !start && len == 0x180000 && locks == 1 && !unlocks++);
    return deny_unlock ? -EIO : 0;
}
''' + helpers + r'''
static int allocate(struct ocmem *ocmem, unsigned long size)
{
    int ret;
''' + allocation + r'''
    return 0;
err_unlock:
    return ret;
}
static void setup(void)
{
    locks = unlocks = writes = lose_write = deny_lock = deny_unlock = 0;
    memcpy(saved, regs, sizeof(regs));
}
int main(void)
{
    struct ocmem o;
    /* All 3^12 combinations, including already-on regions at boot. */
    for (int code = 0; code < 531441; code++) {
        int n = code, expected = 0;
        memset(regs, 0, sizeof(regs));
        for (int b = 0; b < 12; b++, n /= 3) {
            unsigned int state = 2 + 2 * (n % 3);
            regs[b/4] |= state << (4 * (b%4));
            expected += state == 4 ? 2 : state == 6;
        }
        setup();
        assert(!allocate(&o, GFX_BYTES) && locks == 1 && writes == expected);
        for (int r = 0; r < 3; r++) assert(regs[r] == 0x2222);
        assert(!gfx_release(&o) && unlocks == 1 && !memcmp(regs, saved, sizeof(regs)));
    }
    for (int r = 0; r < 3; r++) {
        regs[r] = 0x2220;
        setup();
        assert(allocate(&o, GFX_BYTES) == -EIO && !locks && !writes);
        regs[r] = 0x10004444;
        assert(allocate(&o, GFX_BYTES) == -EIO && !locks && !writes);
        regs[r] = 0x4444;
    }
    for (int i = 1; i <= 24; i++) {
        setup();
        lose_write = i;
        assert(allocate(&o, GFX_BYTES) == -EIO && unlocks == 1);
        assert(!memcmp(saved, regs, sizeof(regs)));
    }
    setup();
    assert(allocate(&o, GFX_BYTES + 1) == -EINVAL && !locks);
    deny_lock = 1;
    assert(allocate(&o, GFX_BYTES) == -EBUSY && !writes && !unlocks);
    setup();
    assert(!allocate(&o, GFX_BYTES));
    deny_unlock = 1;
    assert(gfx_release(&o) == -EIO && writes == 24);
}
'''
with tempfile.TemporaryDirectory(dir=here) as tmp:
    binary = Path(tmp) / 'ocmem'
    subprocess.run(['cc', '-O2', '-std=c11', '-Wall', '-Werror', '-x', 'c', '-',
                    '-o', str(binary)], input=test, text=True, check=True)
    subprocess.run([binary], check=True)
print('PASS 531441 handoffs, reserved states, lock errors and 24 power-write failures')
