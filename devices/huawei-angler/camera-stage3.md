# Angler VFE0 and SMMU diagnostic

This is an opt-in RAM boot experiment. The everyday image remains unchanged.
On 2026-12-20, stage 3d passed through step 21 on a Nexus 6P. The front
IMX179 reported 8179, secure-camera version was zero, CB0 SCTLR and FSR
were zero and SMMU ID0/ID1 were 78034404/10000003. The test verified the
two VFE routes by readback, attached a translated DMA domain and set up
the media links. Opening the capture node failed with EINVAL at step 22.
No frame or rear sensor mode has been verified.

## Reproduce

Use the device Linux 6.16 build environment with patches 0001 through
0016, 0018, 0021 and 0040 through 0047 in order. The last four are
experimental. Merge config-additions, config-0040-camera and
config-0042-camss on the normal base config. Check CONFIG_QCOM_IOMMU=y.
Build Image.gz and qcom/msm8994-huawei-angler-raw.dtb and use this DTB
for the nine board variants in the normal boot image packaging.
Leave camera modules out of the initramfs.

Build the modules named in files/angler-vfe-test.sh against this kernel.
Place the .ko files, the test script, and static arm64 executables named
route and capture built from files/angler-route.c and files/angler-capture.c
in one directory. After a fresh RAM boot run as root in that directory.

    STOP_AT=16 REAR=0 sh angler-vfe-test.sh

Expect SEC_CAMERA=0x00000000 owner=HLOS and STOP_AT=16 completed.
Stop if firmware ownership differs or any operation fails. Do not enable
ALLOW_RESTORE on this handset. A previous explicit restore(19, 0)
hung until watchdog reset even after PTBL initialization. Stock 3.10
is_vfe_secure() queries INFO command 3 feature 0xd before using the DT
secure ID. A version below 1.0.0 leaves the VFE under Linux control.

Use a fresh RAM boot for each next stop. 17 reads CB0, 18 clears any
observed fault, 19 routes SIDs 0 and 1 to CB0 and registers the IOMMU,
20 loads CAMSS and 21 sets the front sensor route. The diagnostic holds
power and clock votes until reboot. It leaves CPP and CB2 untouched.

## Stage 3e

Apply 0048 after 0047 for the CSID2 power fix. The ISPIF routes CSID2
to the only enabled VFE, index 0. The original parent lookup used
index 2 and rejected video open with EINVAL. On hardware all four CAMSS
power callbacks, all four link checks and all four CAMSS stream starts
passed after 0048. The sensor stream start then returned EINVAL and
the pipeline shut down. Include angler-pipe in the kernel log filter.
