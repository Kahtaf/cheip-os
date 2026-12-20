# Angler speaker bring-up on Linux 6.16

On VN2, submitting the first PCM buffer without the ADSP shared-heap
grant caused watchdog resets. The diagnostic build confirmed that the
stock PIL shared-heap command (service 2, command 11, processor 1, RW)
allowed a 4096-byte write to complete and advanced the hardware pointer
by 1024 frames. Audible playback still needs a physical check.

The first 512 KiB of audio_mem is a dedicated no-map coherent DMA pool.
The remaining 7.5 MiB stays reserved. The grant lasts beyond module
removal. Keep this range reserved and never reuse it for non-audio data.
Q6ASM checks that the fixed PCM allocation matches the shared range.
This pool supports one playback ring. Capture will need its own space.

Apply 0050, 0051, 0052, 0053, 0055, 0058 and both 0059-audio patches
in filename order after the 0001–0016 base. Rebuild the kernel, DTB and
modules together because the SCM helper is built in. Merge
config-0050-audio last. The normal device builder
deliberately skips this experiment. In the prepared kernel tree after
building Image.gz, build these modules together.

```sh
q=sound/soc/qcom
set -- "$q/angler.ko" "$q/snd-soc-qcom-common.ko" sound/soc/codecs/snd-soc-max98925.ko
for m in snd-q6dsp-common q6core q6afe q6afe-dai q6adm q6routing q6asm q6asm-dai; do
    set -- "$@" "$q/qdsp6/$m.ko"
done
make ARCH=arm64 LLVM=1 HOSTLDFLAGS=-fuse-ld=lld "$@"
```

On a fresh RAM boot, use files/angler-adsp-test.sh start as root.
It loads the handset's split firmware from vendor via a read-only ext4
mount. Require a running ADSP and a bound apr_audio_svc. Load the
matching modules from a flat transfer directory in this order.

```sh
for m in snd-q6dsp-common q6core q6afe q6asm q6adm q6routing q6asm-dai q6afe-dai snd-soc-qcom-common snd-soc-max98925 angler; do
    insmod "./$m.ko" || break
done
cat /proc/asound/cards /proc/asound/pcm
```

Check both I²C clients report revision 0x8b and the playback PCM
exists. The stock Angler MAX98925 probe reads register 0xff on both
clients and accepts revisions at least 0x51. The mainline exception
is limited to 0x8b at addresses 0x31 and 0x34 on Angler.

Compile files/angler-pcm-test.c with linux-headers, tinyalsa-dev and tinyalsa-static
on aarch64 Alpine using `gcc -Os -static -s angler-pcm-test.c -ltinyalsa -o pcm-test`.
Run `timeout 15 ./pcm-test` on the handset. The helper sets both gains
to zero, enables the route, writes silence and disables the route.

The silent test writes 470 periods of 1024 frames and checks ALSA status
every 47 periods. Require a running stream, a steadily advancing hardware
pointer, 481280 submitted frames, at least 477184 consumed frames and
9.5–11 seconds elapsed. Earlier short tests that checked only write
return values could pass with the PCM still in PREPARED state.
