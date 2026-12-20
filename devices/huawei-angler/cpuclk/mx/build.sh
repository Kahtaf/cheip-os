#!/bin/sh
# Builds angler_mx.ko against the exact running kernel: a prepared kernel tree
# in the docker volume angler-work (see ../build.sh) and its boot image in ../../out.
set -eu
docker run --rm -v "$PWD":/mx -v "$PWD"/../../out:/out:ro -v angler-work:/work:ro alpine:3.22 sh -eu -c '
apk add --no-cache build-base clang llvm lld bison flex elfutils-dev openssl-dev perl bc >/dev/null
mkdir -p /tmp/k/arch
cd /work/linux-6.16
cmp .config /out/.config
# Verify the exact compressed kernel in the Android boot image, not just uname.
dd if=/out/cheip-boot.img bs=4096 skip=1 2>/dev/null | head -c "$(wc -c < arch/arm64/boot/Image.gz)" | cmp - arch/arm64/boot/Image.gz
cp -a Makefile .config scripts include /tmp/k/
cp -a arch/arm64 /tmp/k/arch/
cp vmlinux.symvers /tmp/k/Module.symvers
cd /tmp/k
clang -E -P -x assembler-with-cpp -D__ASSEMBLY__ -DLINKER_SCRIPT -include include/linux/kconfig.h -Iarch/arm64/include -Iarch/arm64/include/generated -Iinclude -Iinclude/uapi -Iinclude/generated/uapi scripts/module.lds.S -o scripts/module.lds
mkdir /tmp/mod
cp /mx/Makefile /mx/angler_mx.c /tmp/mod/
make ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld M=/tmp/mod modules
for module in angler_mx; do
    llvm-strip --strip-debug /tmp/mod/$module.ko -o /mx/$module.ko
    llvm-readelf -p .modinfo /mx/$module.ko | grep vermagic
done
sha256sum .config /work/linux-6.16/arch/arm64/boot/Image.gz /mx/angler_mx.ko
'
