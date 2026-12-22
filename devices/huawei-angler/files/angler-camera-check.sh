#!/bin/sh
# Run as the shell user, with Camera closed. No image leaves the device.
set -eu
sh /angler-gpu/camera/angler-camera.sh wait
while [ "$(cut -d. -f1 /proc/uptime)" -lt 17 ]; do sleep 1; done
umask 077
dst=$(mktemp -d /tmp/angler-camera.XXXXXX)
echo "Private output $dst"
cd "$dst"
temp() {
	for z in /sys/class/thermal/thermal_zone*; do
		[ -r "$z/temp" ] || continue
		v=$(cat "$z/temp" 2>/dev/null) || continue
		echo "$(cat "$z/type") $v"
	done | sort -k2,2nr | head -4
}
front=/base/soc@0/cci@fda0c000/i2c-bus@1/camera@10
back=/base/soc@0/cci@fda0c000/i2c-bus@0/camera@1a
case "${1:-both}" in
	front|back) sides=$1 ;;
	both) sides="back front" ;;
	*) echo "Usage: $0 [front|back|both]" >&2; exit 2 ;;
esac
if ! cam -l >cam.log 2>&1; then cat cam.log; exit 1; fi
cat cam.log
grep -F "Internal front camera" cam.log | grep -Fq "$front"
grep -F "Internal back camera" cam.log | grep -Fq "$back"
for plugin in libcamerasrc identity pngenc multifilesink; do
	gst-inspect-1.0 "$plugin" >/dev/null
done
temp
stream() {
	width=$1 height=$2 count=$3
	shift 3
	timeout 25 gst-launch-1.0 -q libcamerasrc camera-name="$camera" ! \
		"video/x-raw,format=RGBA,width=$width,height=$height" ! \
		identity eos-after="$((count+1))" ! "$@"
}
photo() {
	stem=$1
	stream "$2" "$3" 6 pngenc compression-level=1 ! multifilesink location="$stem-%d.png" max-files=1 sync=false
	test -s "$stem-5.png"
	mv "$stem-5.png" "$stem.png"
	python3 - "$stem.png" "$2" "$3" <<'PY'
import struct,sys
with open(sys.argv[1],'rb') as f:
    s=f.read(24)
if s[:8]!=b'\x89PNG\r\n\x1a\n' or struct.unpack('>II',s[16:24])!=tuple(map(int,sys.argv[2:])):
    raise SystemExit('wrong PNG dimensions')
print('PASS',*sys.argv[1:])
PY
}
for side in $sides; do
	echo "Checking $side"
	if [ "$side" = back ]; then
		camera=$back
		photo back-reduced 1352 760
		photo back-full 4072 3028
	else
		camera=$front
		photo front-full 3256 2448
	fi
	photo "$side-preview" 1280 960
	for i in $(seq 1 10); do
		stream 1280 960 4 fakesink sync=false
		echo "PASS open/close $i"
	done
	# Include startup and teardown in this conservative throughput measurement.
	# Sample read-only controls during the sustained run, without brightness gating.
python3 - "$camera" <<'PY'
import fcntl, pathlib, resource, struct, subprocess, sys, time
names = pathlib.Path('/sys/class/video4linux').glob('v4l-subdev*/name')
model = 'imx377' if sys.argv[1].endswith('@1a') else 'imx179'
node = next(p.parent.name for p in names if model in p.read_text())
def control(cid):
    data = bytearray(struct.pack('Ii', cid, 0))
    fcntl.ioctl(fd, 0xc008561b, data)  # VIDIOC_G_CTRL
    return struct.unpack('Ii', data)[1]
cmd = ['timeout', '35', 'gst-launch-1.0', '-q', 'libcamerasrc', 'camera-name='+sys.argv[1],
       '!', 'video/x-raw,format=RGBA,width=1280,height=960', '!', 'identity',
       'eos-after=61', '!', 'fakesink', 'sync=false']
samples = []
with open('/dev/'+node, 'rb', buffering=0) as fd:
    start = time.monotonic()
    with subprocess.Popen(cmd) as proc:
        while proc.poll() is None:
            time.sleep(0.1)
            samples.append((control(0x980911), control(0x9e0903), control(0x9e0901), control(0x9e0902)))
        if proc.returncode:
            raise SystemExit(proc.returncode)
elapsed = time.monotonic()-start
cpu = resource.getrusage(resource.RUSAGE_CHILDREN)
print('60 frames in %.2f s, %.2f fps, CPU %.1f%% (100%% per core)' %
      (elapsed, 60/elapsed, 100*(cpu.ru_utime+cpu.ru_stime)/elapsed))
lines, gain, vb, hb = samples[-1]
height, rate, length, margin, limit = {
    176:(2448,176800000,3440,4,8), 1808:(1224,131200000,3440,4,8),
    30:(3028,431919900,4110,8,22), 200:(760,436176000,1560,8,22)
}[hb]
print('AE final exposure %d/%d lines (%.2f ms), analogue gain %dx/%dx' %
      (lines, height+vb-margin, lines*length*1000/rate, gain, limit))
print('AE last samples (lines, gain)', [x[:2] for x in samples[-8:]])
PY

	temp
	echo "PASS $side caps, PNGs and ten reopen cycles"
done
if [ "${1:-both}" = both ]; then
	# Wait for actual frames before attempting to acquire the shared pipeline.
	timeout 30 gst-launch-1.0 -q libcamerasrc camera-name="$front" ! \
		video/x-raw,format=RGBA,width=1280,height=960 ! identity eos-after=101 ! \
		multifilesink location=busy-%d.raw max-files=1 sync=true >first.log 2>&1 &
	pid=$!
	for n in $(seq 1 80); do
		ls busy-*.raw >/dev/null 2>&1 && break
		sleep 0.1
	done
	ls busy-*.raw >/dev/null 2>&1 || { cat first.log; exit 1; }
	camera=$back
	rc=0
	stream 1280 960 2 fakesink sync=false >second.log 2>&1 || rc=$?
	[ "$rc" -ne 0 ] && [ "$rc" -ne 124 ] && kill -0 "$pid" || { cat second.log; exit 1; }
	wait "$pid" || { cat first.log; exit 1; }
	rm -f busy-*.raw
	stream 1280 960 4 fakesink sync=false
	echo "PASS concurrent stream rejected, front finished and back reopened"
fi
