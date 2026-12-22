# Nexus 6P front camera

The front IMX179 on board 8023 uses CCI master 1 at 0x10. The sensor
reports 0x8179 at 0x0002. The VN2 RAM image passed ten separate
opens with eight changing 3264×2448 RAW10 frames per open. CCI, the
sensor, CAMSS and the VFE IOMMU returned to runtime suspend between captures. The GPU stayed
ready. The test ran with PM logging enabled. Earlier capture tests
verified that gain changes affected the recorded samples.
A second boot with PM logging removed passed control readback and
eight changing frames at each of 3264×2448, 1632×1224 and 3264×2448
again. The initial libcamera test chose CSID0 for PHY2 and timed out.
The front route must use CSID2, ISPIF0 and VFE0 RDI0. With only that
route offered, `angler-camera-check.sh` passed: a 1280×960 preview and a
3256×2448 still, ten reopens, 60 frames at 20.9 fps with 30% of one core,
and automatic exposure settling at its limits (33 ms, 8×) in a dark room.
The Camera app, JPEG saving and the rear sensor remain unverified.

## Hardware path

The stock sony_imx179 EEPROM sequence uses PM8994 L25 at 1.2 V, L29
at 2.7 V, LVS1, reset GPIO104 and a 24 MHz MCLK2 on GPIO15. CCI1
uses GPIO19/20. Keep CCI0 present for controller reset completion.
L2 is shared with the bootloader display and must remain on.

PHY2 uses data lanes 0 and 2 around clock lane 1. The 20 nm receiver
needs a 200 MHz timer, settle 27 and physical lane programming in order.
CSID2 uses 240 MHz, lane assignment 0x4320 and CTRL1 0x4000f.
ISPIF connects it to VFE0 RDI0. The observed revisions were 0x10,
0x30010003 and 0x60000000 respectively for PHY2, CSID2 and VFE0.

VFE0 uses the nonsecure context at 0xfda4c000 with stream IDs 0 and 1.
Use short ARM_V7S descriptors, 4 KiB pages and 32-bit DMA. Long
descriptors produced FSR 0x40000004. GPU and VFE share one secure
page table initialization. On this firmware the SEC_CAMERA feature
query returns zero and Linux owns VFE routing. **Do not call
RESTORE_SEC_CFG for device 19**. That call reset the handset. The GPU
keeps its own restore for device 18.

## Userspace

Add the packages listed in `files/camera-packages` to the Angler
rootfs package set. The tools and Python support the checks below.
The shell discovers V4L2 subdevices by their orientation
and uses the DT path as camera ID. Check with Camera closed.

    cam -l
    gst-inspect-1.0 libcamerasrc
    sh /angler-gpu/camera/angler-camera-check.sh

The software ISP takes SRGGB10P from CAMSS. The full mode loses four
border columns at each edge during debayering, giving a 3256×2448
RGBA still. Cheip requests a 1280×960 preview. The 1632×1224 binned
mode uses the same active crop as full resolution. Alpine libcamera
0.8.0 falls back to uncalibrated tuning and interprets gain directly
without a sensor helper. The driver exposes linear whole multiples
from 1× through 8× and converts to Sony gain codes.

The check reports the final exposure in lines and milliseconds, analogue
gain and the last eight samples. A dark room may saturate both controls.
Compare samples under different lighting before judging adaptation.

OpenRC can restart udev while the modules load. The background loader
replays media and video4linux add events until the camera nodes have
group video and mode 0660. The check waits up to 60 seconds for this.
It prints recent exposure and gain samples without a brightness threshold.

Open Camera and take a photo. Verify the saved JPEG, orientation,
indoor exposure and another preview after returning from Gallery.
Inspect /angler-gpu/camera/trigger.log and load.log if no sensor
appears. A clean close should leave CCI, the IMX179, CAMSS and its
IOMMU runtime suspended. Check for context faults and verify that the
GPU still renders. The rear camera, actuator and flash remain separate.
