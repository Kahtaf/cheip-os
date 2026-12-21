#!/usr/bin/env python3
"""Run the patched C parser and demand/cache logic on a little-endian host."""
import os
from pathlib import Path
import struct
import subprocess
import tempfile

device = Path(__file__).resolve().parents[1]
patch = (device / "kernel/0061-iio-angler-nanohub.patch").read_text()
body = patch.split("+++ b/drivers/iio/common/angler-nanohub.c\n")[1].splitlines()[1:]
assert all(line.startswith("+") for line in body)
source = "\n".join(line[1:] for line in body)


def section(start, end):
    return source[source.index(start):source.index(end)]


def packet(reason, data):
    frame = struct.pack("<BIIB", 0x31, 1, reason, len(data)) + data
    crc = 0xffffffff
    for word, in struct.iter_unpack("<I", frame + bytes(-len(frame) % 4)):
        crc ^= word
        for _ in range(32):
            crc = ((crc << 1) ^ (0x04c11db7 if crc >> 31 else 0)) & 0xffffffff
    return frame + struct.pack("<I", crc)


def event(kind, payload, count=1, flags=0):
    return struct.pack("<IQBBBB", 0x200 + kind, 0, count, 0, flags, 0) + payload


def vector(name, data):
    return "static const u8 %s[] = {%s};\n" % (name, ",".join(map(str, data)))


# VN2 first samples from the stage-one log, plus synthetic multi-event framing.
events = (event(32, bytes.fromhex("23 00 2f 01 79 08")) +
          event(6, bytes.fromhex("8f e4 e2 3b 63 14 9d bb 58 a0 0b ba")) +
          event(12, bytes(4)) + event(13, bytes.fromhex("00 00 a0 40")))
# Skip a trailing bias, retain the last actual sample, skip empty flushes.
batched = (event(32, bytes(10) + struct.pack("<hhh", -20, 50, 2048) + bytes(10), 3, 10) +
           event(6, b"", 0) + event(12, struct.pack("<f", 239.625)))

mock = r"""
#include <assert.h>
#include <stdbool.h>
#include <stdint.h>
#include <errno.h>
#include <limits.h>
#include <stdio.h>
#include <string.h>
#include <sys/types.h>
typedef uint32_t u32;
typedef uint64_t u64;
typedef uint8_t u8;
typedef int16_t s16;
typedef int64_t s64;
struct mutex { int locked; };
struct iio_mount_matrix { int unused; };
typedef int wait_queue_head_t;
static unsigned long jiffies = 1;
#define HZ 1000
#define msecs_to_jiffies(x) (x)
#define time_before(a,b) ((long)((a)-(b)) < 0)
#define time_after_eq(a,b) (!time_before(a,b))
#define time_after(a,b) time_before(b,a)
#define BIT(i) (1u << (i))
#define BIT_ULL(i) (1ull << (i))
#define DIV_ROUND_CLOSEST(n,d) (((n)+((n)<0 ? -(d)/2 : (d)/2))/(d))
#define dev_warn(...) ((void)0)
#define dev_warn_ratelimited(...) ((void)0)
#define READ_ONCE(x) (x)
#define WRITE_ONCE(x,y) ((x)=(y))
#define mutex_lock(m) assert(!(m)->locked++)
#define mutex_unlock(m) assert(--(m)->locked == 0)
#define wake_up_interruptible(q) ((void)0)
#define wait_event_interruptible_timeout(q,ok,t) ((ok) ? 1L : 0L)
#define task_tgid_nr(task) 123
static u32 get_unaligned_le32(const void *p){u32 v; memcpy(&v,p,4);return v;}
static unsigned short get_unaligned_le16(const void *p){unsigned short v; memcpy(&v,p,2);return v;}
"""
code = (mock + section("#define HUB_VERSION", "static int hub_query") +
        section("static const u8 types", "static int hub_drain") +
        section("static unsigned int hub_demand", "static int hub_sync") +
        section("static int hub_sample", "static int hub_read_raw") +
        vector("ack", packet(0, bytes(32))) + vector("frame", packet(0x1090, events)) +
        vector("multi", batched))
code += r"""
int main(void)
{
    struct hub h = {.seq = 1};
    struct hub_sensor *a = &h.sensors[ACCEL], *l = &h.sensors[LIGHT];
    int v;
    bool got;
    size_t n;
    for (int id=0; id<NUM_SENSORS; id++) {
        h.sensors[id].hub=&h;
        h.sensors[id].id=id;
    }
    assert(!hub_demand(&h));
    assert(hub_sample(a,0,&v)==-EAGAIN && h.kick);
    assert(hub_sample(l,0,&v)==-EAGAIN && hub_demand(&h)==5);
    for (int mode=0; mode<2; mode++) {
        u8 input[512];
        memset(input,0xff,8);
        n=8;
        if(mode){memcpy(input+n,ack,sizeof ack);n+=sizeof ack;}
        memcpy(input+n,frame,sizeof frame);
        n+=sizeof frame;
        for(size_t cut=0;cut<n;cut++){
            size_t used=cut;
            got=false;
            memcpy(h.rx,input,cut);
            assert(hub_parse(&h,HUB_READ,&used,&got)==-EAGAIN);
            memcpy(h.rx+used,input+cut,n-cut);
            used+=n-cut;
            assert(hub_parse(&h,HUB_READ,&used,&got)==sizeof(frame)-HUB_OVERHEAD);
            assert(got==mode);
        }
    }
    n=sizeof frame;
    memcpy(h.rx,frame,n);
    h.rx[10]^=1;
    assert(hub_parse(&h,HUB_READ,&n,&got)==-EBADMSG);
    memcpy(h.rx,frame,n);
    h.seq++;
    assert(hub_parse(&h,HUB_READ,&n,&got)==-EILSEQ);
    assert(!hub_events(&h,sizeof(frame)-HUB_OVERHEAD,15));
    assert(!hub_sample(a,0,&v) && v==35);
    assert(a->latest[1]==303 && a->latest[2]==2169);
    assert(h.sensors[GYRO].latest[0]==6924);
    assert(h.sensors[GYRO].latest[1]==-4794);
    assert(h.sensors[GYRO].latest[2]==-533);
    assert(l->latest[0]==0 && h.sensors[PROX].latest[0]==5000);
    memcpy(h.reply,multi,sizeof multi);
    assert(hub_events(&h,sizeof(multi)-1,15)==-EPROTO);
    assert(!hub_events(&h,sizeof multi,15));
    assert(a->latest[0]==-20 && l->latest[0]==239625);
    assert(!hub_sample(a,1,&v) && v==303);
    assert(!hub_sample(a,2,&v) && v==2169);
    jiffies+=200;
    assert(!hub_sample(a,2,&v) && v==2048);
    jiffies+=801;
    assert(hub_demand(&h)==4 && !a->valid);
    assert(!hub_sample(l,0,&v) && v==239625);
    jiffies+=4001;
    assert(!hub_demand(&h) && !l->valid);
    assert(hub_fixed(0x7f800000,1000,&v)==-ERANGE);
    assert(hub_fixed(0x7fc00000,1000,&v)==-ERANGE);
    assert(hub_fixed(0x7f7fffff,1000,&v)==-ERANGE);
    assert(!hub_fixed(1,1000000,&v) && !v);
    h.stopping=true;
    assert(hub_sample(a,0,&v)==-ENODEV && !h.lock.locked);
    puts("PASS framing, CRC, VN2 samples, bias, truncation, XYZ cache, idle, removal");
}
"""
with tempfile.TemporaryDirectory() as tmp:
    binary = str(Path(tmp) / "nanohub-test")
    subprocess.run([os.environ.get("CC", "cc"), "-std=gnu11", "-O2", "-Wall",
                    "-Wno-unused-const-variable", "-fsanitize=address,undefined",
                    "-fno-sanitize-recover=all", "-x", "c", "-", "-o", binary],
                   input=code, text=True, check=True)
    subprocess.run([binary], check=True)
