# Nexus 6P front camera

The front IMX179 on board 8023 uses CCI master 1 at 0x10. The sensor
reports 0x8179 at 0x0002. The VN2 RAM image passed ten separate opens with eight changing
3264×2448 RAW10 frames per open. CCI, the sensor, CAMSS and the VFE
IOMMU returned to runtime suspend between captures. The GPU stayed
ready. The test ran with PM logging enabled. Earlier capture tests
verified that gain changes affected the recorded samples.
These checks do not establish binned capture, automatic exposure,
the Cheip preview or JPEG saving. The rear sensor remains unverified.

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
