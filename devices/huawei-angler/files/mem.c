/* mem: read/write physical memory through /dev/mem (32-bit words).
 * mem r <addr> [count]      print count words from addr
 * mem w <addr> <value>      write one word
 * mem s <addr> <mask> <val> read-modify-write: (old & ~mask) | val
 * mem k <hz> <addr>...      write 1 to each addr hz times a second, forever
 *                           (MDP CTL_START kicks for a command-mode panel) */
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <sys/mman.h>
#include <unistd.h>
#include <time.h>

static volatile uint32_t *map(int fd, unsigned long addr)
{
	volatile uint32_t *p = mmap(0, 4096, PROT_READ | PROT_WRITE, MAP_SHARED, fd, addr & ~0xfffUL);
	if (p == MAP_FAILED) { perror("mmap"); exit(1); }
	return p + (addr & 0xfff) / 4;
}

int main(int argc, char **argv)
{
	if (argc < 3) { fprintf(stderr, "usage: mem r|w|s addr [count|value] [val]\n"); return 2; }
	if (argv[1][0] == 'k') {
		int fd = open("/dev/mem", O_RDWR | O_SYNC), n = argc - 3;
		if (fd < 0 || n < 1) { perror("/dev/mem"); return 1; }
		volatile uint32_t *r[16];
		for (int i = 0; i < n && i < 16; i++) r[i] = map(fd, strtoul(argv[3 + i], 0, 0));
		long ns = 1000000000L / strtoul(argv[2], 0, 0);
		struct timespec ts = { ns / 1000000000L, ns % 1000000000L };
		for (;;) { for (int i = 0; i < n && i < 16; i++) *r[i] = 1; nanosleep(&ts, 0); }
	}
	unsigned long addr = strtoul(argv[2], 0, 0), pg = addr & ~0xfffUL;
	unsigned long n = (argv[1][0] == 'r' && argc > 3) ? strtoul(argv[3], 0, 0) : 1;
	size_t len = ((addr - pg) + n * 4 + 0xfff) & ~0xfffUL;
	int fd = open("/dev/mem", O_RDWR | O_SYNC);
	if (fd < 0) { perror("/dev/mem"); return 1; }
	volatile uint32_t *p = mmap(0, len, PROT_READ | PROT_WRITE, MAP_SHARED, fd, pg);
	if (p == MAP_FAILED) { perror("mmap"); return 1; }
	p += (addr - pg) / 4;
	switch (argv[1][0]) {
	case 'r':
		for (unsigned long i = 0; i < n; i++)
			printf("%s0x%08x", i % 4 ? " " : (i ? "\n" : ""), p[i]);
		printf("\n");
		break;
	case 'w': p[0] = strtoul(argv[3], 0, 0); break;
	case 's': p[0] = (p[0] & ~strtoul(argv[3], 0, 0)) | strtoul(argv[4], 0, 0); break;
	}
	return 0;
}
