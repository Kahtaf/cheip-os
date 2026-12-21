#!/bin/sh
# The IIO driver is built in. Only the manual RMTFS diagnostic needs a module.
set -eu
files=$(cd "$(dirname "$0")" && pwd)
dest=$1
install -m755 "$files/angler-check.sh" "$dest/angler-check"
sh -n "$dest/angler-check"
make -s ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld drivers/soc/qcom/rmtfs_mem.ko
llvm-strip --strip-debug drivers/soc/qcom/rmtfs_mem.ko -o "$dest/rmtfs_mem.ko"
test -z "$(modinfo -F depends "$dest/rmtfs_mem.ko")"
