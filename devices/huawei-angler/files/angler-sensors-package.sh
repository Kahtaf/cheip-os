#!/bin/sh
# Called inside the isolated kernel build after modules_prepare.
set -eu
files=$(cd "$(dirname "$0")" && pwd)
dest=$1
work=$W/nanohub
mkdir -p "$work"
cp "$files/angler-nanohub.c" "$work/"
echo 'obj-m := angler-nanohub.o' > "$work/Makefile"
make -s ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld M="$work" modules
llvm-strip --strip-debug "$work/angler-nanohub.ko" -o "$dest/angler-nanohub.ko"
test -z "$(modinfo -F depends "$dest/angler-nanohub.ko")"
install -m755 "$files/angler-check.sh" "$dest/angler-check"
sh -n "$dest/angler-check"
make -s ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld drivers/soc/qcom/rmtfs_mem.ko
llvm-strip --strip-debug drivers/soc/qcom/rmtfs_mem.ko -o "$dest/rmtfs_mem.ko"
test -z "$(modinfo -F depends "$dest/rmtfs_mem.ko")"
