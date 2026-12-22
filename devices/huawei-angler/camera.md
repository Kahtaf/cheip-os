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
In the Camera app the preview, switching between front and rear, and
saving JPEG photos work. Video records without sound: the port has no
microphone yet.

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
GPU still renders.

## Rear camera and shared capture path

The rear RAM test read 0x0032 at 0x3044 and captured eight changing
4080×3028 RAW10 buffers. The combined build captured both rear
modes and the front camera, reopened each camera ten times and
rejected concurrent capture. No rear picture of a lit scene has been
checked yet. Focus, OIS and flash are not driven.

The stock Angler libmmcamera_imx377.so (32-bit little-endian, SHA-256
3c1f5d3583f88b3592eaf21afad8bd65b7b054a87ec178c74541f252b19d22bc)
has three mode descriptors at file offsets 0x3b9c, 0x3bb0 and 0x3bc4.
Their size records start at 0x3c88, 0x3cc0 and 0x3cf8. Crop records
at 0x4438, 0x4440 and 0x4448 each contain four 16-bit counts in
top, bottom, left, right order. The count at 0x4488 is three.

| Wire frame | Excluded edges | Active rectangle in wire pixels |
| --- | --- | --- |
| 4080×3028 | 2, 2, 48, 0 | (48, 2) 4032×3024 |
| 1360×760, both high-speed modes | 2, 2, 16, 0 | (16, 2) 1344×756 |

The array record at 0x3688 confirms the full active area. Both modes
report NATIVE_SIZE (0, 0) 4080×3028 and CROP_BOUNDS, CROP_DEFAULT
and CROP (48, 2) 4032×3024 in native coordinates. RDI retains every
wire pixel. Consumers must exclude the border themselves. The simple
pipeline in libcamera 0.8.0 passes analogCrop as ScalerCrop metadata.
Its soft ISP does not apply this selection to the picture. A 1280×960
request requires the full mode. EGL scales from the origin, while the
CPU debayer reads a centred window.

CCI0 address 0x1a uses L3 at 1.25 V, L17 at 2.8 V, shared LVS1,
GPIO92 reset, GPIO91 low and a 24 MHz MCLK0. PHY0 uses lanes 0, 2,
3 and 4 around clock lane 1. For mask 0x1f the stock 20 nm PHY
programs MISC1 in physical order as 00, 04, 28, 18, 08 (hex).
CSID0 and CSID2 share ISPIF0 and VFE0 RDI0. Only one can stream.
The simple handler acquires the pipeline exclusively and the kernel
rejects changes to active links.

The angler-imx179 module registers both Sony sensors. The rear tables
come from Angler IMX377 descriptors 0x3b9c and 0x3bb0. The latter
is a 1360×760 high-speed mode, with VMAX increased from 2330 to 9320
for 30 fps. There is no 4:3 reduced mode in these descriptors.
The clock and line length use the same factor of six to express the
sensor tick duration in V4L2 pixel units. Exposure uses VMAX minus SHR
with an eight-line margin. Gain uses 2048 minus 2048 divided by the
requested linear gain. The driver limits analogue gain to 22× and
leaves digital gain at unity.

Run the check with Camera closed. Both camera IDs must appear even
when testing one. The default also checks switching and contention.

    sh /angler-gpu/camera/angler-camera-check.sh front
    sh /angler-gpu/camera/angler-camera-check.sh back
    sh /angler-gpu/camera/angler-camera-check.sh both

### Separate hardware

Stock camera@0 references actuator@0 and ois@0 on CCI0, sharing
PM8994 L23 at 2.8 V. The cell indices are not I²C addresses. Establish
the actual module variant, bus addresses, calibrated focus endpoints,
step and park sequences before implementing a V4L2 lens subdevice.
Without it the lens may rest out of focus. A stock OIS reference alone
does not establish that stabilizer hardware is fitted. Confirm the
part and calibration requirements first. The flash node references
two flash sources, two torch sources and a switch. It needs separate
current limits, thermal handling, a hardware timeout and synchronized
strobe control. None of these devices is driven by this camera port.
