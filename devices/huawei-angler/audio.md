# Angler VN2 speakers

On board 8023, **playback verified by hardware pointer, not by ear**.
The full GPU UI image with the shared DMA pool consumed 477184 of
481280 silent frames in 9922 ms, with the shell still responsive on
the same boot. The automatic ALSA defaults and repeated-open test
below need a handset run. Receiver, jack and capture remain unavailable.

## Everyday image

Build with the default `build.sh`. The initramfs carries matching modules
and ALSA files under `/angler-gpu/audio`. After the GPU attempt a background
job starts the ADSP, waits for APR, loads the modules and configures the
card. PID 1 continues even if vendor is missing or the job stalls.
Check `/angler-gpu/audio/log` and the `ready` or `failed` marker.

Keep the handset's stock vendor partition. The loader checks its partition
label, mounts ext4 read-only with journal replay disabled, boots the signed
`firmware/adsp.mdt` and split segments through PAS, then unmounts it.
The tested modem partition lacked these files. No modem boot or firmware
installation is needed. Automatic remoteproc recovery is disabled because
the files disappear after boot. Reboot after a DSP crash.

Cheip uses ALSA directly. The startup job overlays the ALSA drop-in directory
for this boot, preserving existing entries. The `Speaker` PCM converts to
48 kHz stereo S16_LE and uses softvol on hardware PCM 0. The shell's volume
keys and slider use `amixer -M` with `Master`, initialized to 50 percent.
The later Bluetooth override in `/etc/asound.conf` still takes priority.
The media player uses GStreamer playbin and WebKit uses GStreamer for media.
The browser disables Web Audio separately. There is one playback ring and
no mixing daemon. Concurrent clients may get a busy device.

Both MAX98925 gains start at code 6 (0 dB), with a kernel cap of 8
(+2 dB). The shell adjusts attenuation, leaving amplifier gains fixed.
These are conservative bring-up settings. There is no speaker protection
or measured acoustic calibration.

## Check on the phone

As root with Bluetooth audio disconnected and media stopped, run

```sh
sh /angler-gpu/audio/angler-speaker-check.sh
```

Allow six minutes. Require the Speaker PCM, Master, gain caps, an advancing
hardware pointer during a ten-second silent WAV through ALSA default, both
DAPM Global Enable widgets on, ten playback open/close cycles, both widgets
off after power-down, a closed PCM and five minutes of running ADSP.
The final line is `PASS-ANGLER-SPEAKER`. This measures audio idle power
gating, not whole-phone suspend. Debugfs must be mounted.

With a listener, keep the phone away from ears and run

```sh
sh /angler-gpu/audio/angler-speaker-check.sh tone
```

Listen at both speakers for a faded 440 Hz tone lasting 2.5 seconds
(-24 dBFS peak). The helper respects the current Master setting.

## Hardware path

The [stock VN2 board](https://github.com/LineageOS/android_kernel_huawei_angler/blob/lineage-15.1/arch/arm64/boot/dts/huawei/huawei_msm8994_angler_vn2/huawei-audio.dtsi)
uses paired MAX98925 clients at 0x31 and 0x34, both reporting revision
0x8b. APR over SMD connects Q6ASM, ADM and AFE. MultiMedia1 routes to
quaternary MI2S at 3.072 MHz with 24 valid bits in 32-bit slots.
The left and right input muxes select channels 0 and 1 respectively.

The first ungranted PCM transfer reset the phone. The stock PIL shared-heap
operation (service 2, command 11, processor 1, read/write) allowed the
first WRITE_DONE. The grant outlives module removal. Keep the 512 KiB
no-map pool at 0xc7000000 reserved exclusively for the playback ring.
Q6ASM checks the DMA address and length. The remaining 7.5 MiB stays
reserved. Capture would require additional memory.

## SLIMbus and Tomtom

The independent WCD9330 path is excluded from everyday builds. The
diagnostic NGD driver uses direct messages because a BAM test reset
the phone. NGD 0x104 handed out a logical address and the codec returned
01 00 05 01 at element 0x804. This identifies the chip only.
Headphones and microphones still need power sequencing, DAPM routes
and SLIM channel mapping.

For a separate diagnostic build, add 0054, 0057, 0059-angler-ngd-irq,
0059-angler-ngd-pio and 0059-tomtom-id plus config-0054-slimbus.
Use files/angler-audio-package.sh against the matching kernel.
With the ADSP already running, use angler-audio-step.sh in the extracted
bundle for slimbus, slim-qcom-ngd-ctrl, ngd-start and angler-tomtom in order.
Stop after any timeout or interrupt guard.
