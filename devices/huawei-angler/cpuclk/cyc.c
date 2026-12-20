/* cyc: CPU clock estimate. Counts CPU cycles (perf) over a busy loop of
 * about one second of wall time and prints MHz. */
#include <linux/perf_event.h>
#include <stdio.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/syscall.h>
#include <time.h>
#include <unistd.h>
static double now(void) { struct timespec t; clock_gettime(CLOCK_MONOTONIC, &t); return t.tv_sec + t.tv_nsec / 1e9; }
int main(void) {
	struct perf_event_attr a; memset(&a, 0, sizeof a);
	a.type = PERF_TYPE_HARDWARE; a.size = sizeof a; a.config = PERF_COUNT_HW_CPU_CYCLES;
	a.disabled = 1; a.exclude_kernel = 1; a.exclude_hv = 1;
	int fd = syscall(SYS_perf_event_open, &a, 0, -1, -1, 0);
	if (fd < 0) { perror("perf_event_open"); return 1; }
	ioctl(fd, PERF_EVENT_IOC_RESET, 0); ioctl(fd, PERF_EVENT_IOC_ENABLE, 0);
	double t0 = now(); volatile unsigned long x = 0;
	while (now() - t0 < 1.0) for (int i = 0; i < 100000; i++) x++;
	ioctl(fd, PERF_EVENT_IOC_DISABLE, 0); double t = now() - t0;
	long long c = 0; read(fd, &c, sizeof c);
	printf("%.0f MHz (cycles %lld in %.3f s; lower bound if preempted)\n", c / t / 1e6, c, t);
	return 0;
}
