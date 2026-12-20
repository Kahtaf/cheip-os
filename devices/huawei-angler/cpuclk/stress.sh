# stress.sh <seconds>: hash the same 16 MB on each A53 core; any mismatch = corruption
T=${1:-60}
dd if=/dev/urandom of=/tmp/blob bs=1M count=16 2>/dev/null
ref=$(md5sum < /tmp/blob)
for c in 0 1 2 3; do
	( n=0; bad=0; end=$(( $(cut -d. -f1 /proc/uptime) + T ))
	  while [ "$(cut -d. -f1 /proc/uptime)" -lt "$end" ]; do
		[ "$(taskset -c $c md5sum < /tmp/blob)" = "$ref" ] || bad=$((bad+1)); n=$((n+1))
	  done; echo "cpu$c runs=$n bad=$bad" ) &
done
sleep $((T / 2)); echo "mid temps: $(cat /sys/class/thermal/thermal_zone*/temp | tr '\n' ' ')"
wait; echo "end temps: $(cat /sys/class/thermal/thermal_zone*/temp | tr '\n' ' ')"
