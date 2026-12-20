# Angler camera graph

Apply 0040–0043, merge config-0040-camera and config-0042-camss after
config-additions, and build the msm8994-huawei-angler-camss DT target.
Use the stock 6.16 device packaging with that DTB. Build the modules
listed in files/angler-camss-test.sh plus their media dependencies and
compile files/angler-capture.c as a static aarch64 executable named capture.
Run the script as root from the directory containing these files after
USB serial is up. VERSIONS=1 reads camera revisions. REAR=1 attempts the
rear ID. RAM boot only.

The 2026-12-20 hardware test showed /dev/media0 and /dev/video0–2. PHY2
returned 0x10, CSID2 0x30010003 and VFE0 0x60000000. The front sensor
returned 8179 and reset dimensions 3280 by 2464. Registers 0112–0114
were zero, so no wire format was established. Rear 0x1a returned zeros,
which does not identify the sensor. The stage 2 graph deliberately blocks
buffer allocation pending VFE46 and SMMU validation.
