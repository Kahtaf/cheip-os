#!/usr/bin/env python3
"""Minimal Android boot image (header v0) writer, enough for the angler bootloader."""
import argparse, hashlib, struct

ap = argparse.ArgumentParser()
ap.add_argument("--kernel", required=True)
ap.add_argument("--ramdisk", required=True)
ap.add_argument("--cmdline", default="")
ap.add_argument("--base", type=lambda x: int(x, 0), default=0)
ap.add_argument("--kernel_offset", type=lambda x: int(x, 0), default=0x8000)
ap.add_argument("--ramdisk_offset", type=lambda x: int(x, 0), default=0x2000000)
ap.add_argument("--tags_offset", type=lambda x: int(x, 0), default=0x1E00000)
ap.add_argument("--second_offset", type=lambda x: int(x, 0), default=0)
ap.add_argument("--pagesize", type=int, default=4096)
ap.add_argument("-o", "--output", required=True)
a = ap.parse_args()

kernel = open(a.kernel, "rb").read()
ramdisk = open(a.ramdisk, "rb").read()
cmd = a.cmdline.encode()
if len(cmd) > 512:
    raise SystemExit("cmdline longer than 512 bytes")

sha = hashlib.sha1()
for blob in (kernel, ramdisk, b""):  # kernel, ramdisk, second
    sha.update(blob)
    sha.update(struct.pack("<I", len(blob)))
img_id = sha.digest() + b"\0" * 12

hdr = struct.pack(
    "<8s10I16s512s32s1024s",
    b"ANDROID!",
    len(kernel), a.base + a.kernel_offset,
    len(ramdisk), a.base + a.ramdisk_offset,
    0, a.base + a.second_offset,
    a.base + a.tags_offset, a.pagesize,
    0, 0,  # header_version 0, os_version
    b"", cmd, img_id, b"",
)

def pad(b):
    return b + b"\0" * ((-len(b)) % a.pagesize)

with open(a.output, "wb") as f:
    f.write(pad(hdr))
    f.write(pad(kernel))
    f.write(pad(ramdisk))
print(f"wrote {a.output}: kernel {len(kernel)} B, ramdisk {len(ramdisk)} B")
