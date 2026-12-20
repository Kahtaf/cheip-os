// SPDX-License-Identifier: GPL-2.0-only
/* A430 DRM render-node smoke test. No direct hardware access. */
#include <err.h>
#include <errno.h>
#include <fcntl.h>
#include <stdint.h>
#include <stdio.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <time.h>
#include <unistd.h>
#include <msm_drm.h>

enum { SIZE = 4096, WORD = 32 };
#define SENTINEL 0xa5a5a5a5u
#define RESULT 0x4301c0deu

struct buffer {
	uint32_t handle;
	uint32_t *cpu;
};

static int fd;
static int kmsg;

/* Keep progress in ramoops even if the USB log cannot be fetched. */
static void progress(const char *step, uint32_t value)
{
	if (kmsg >= 0)
		dprintf(kmsg, "<6>angler-ring %s value=%u\n", step, value);
	else
		printf("angler-ring %s value=%u\n", step, value);
}

static void call(unsigned long request, void *args, const char *name)
{
	int ret;

	do {
		ret = ioctl(fd, request, args);
	} while (ret < 0 && errno == EINTR);
	if (ret < 0)
		err(1, "%s", name);
}

static struct drm_msm_timespec deadline(void)
{
	struct timespec t;

	if (clock_gettime(CLOCK_MONOTONIC, &t))
		err(1, "clock");
	return (struct drm_msm_timespec){ t.tv_sec + 10, t.tv_nsec };
}

static void expect(uint32_t key, uint64_t value)
{
	struct drm_msm_param p = { .pipe = MSM_PIPE_3D0, .param = key };

	progress("query parameter", key);
	call(DRM_IOCTL_MSM_GET_PARAM, &p, "GET_PARAM");
	if (p.value != value)
		errx(1, "param %u returned %#llx", key, (unsigned long long)p.value);
}

static struct buffer allocate(uint32_t flags)
{
	struct drm_msm_gem_new b = { .size = SIZE, .flags = MSM_BO_WC | flags };
	struct drm_msm_gem_info info = { .info = MSM_INFO_GET_OFFSET };
	void *ptr;

	call(DRM_IOCTL_MSM_GEM_NEW, &b, "GEM_NEW");
	info.handle = b.handle;
	call(DRM_IOCTL_MSM_GEM_INFO, &info, "GEM_INFO");
	ptr = mmap(NULL, SIZE, PROT_READ | PROT_WRITE, MAP_SHARED, fd, info.value);
	if (ptr == MAP_FAILED)
		err(1, "mmap");
	return (struct buffer){ b.handle, ptr };
}

static void begin(struct buffer b, unsigned int op)
{
	struct drm_msm_gem_cpu_prep p = {
		.handle = b.handle, .op = op, .timeout = deadline(),
	};

	call(DRM_IOCTL_MSM_GEM_CPU_PREP, &p, "CPU_PREP");
}

static void end(struct buffer b)
{
	struct drm_msm_gem_cpu_fini p = { .handle = b.handle };

	call(DRM_IOCTL_MSM_GEM_CPU_FINI, &p, "CPU_FINI");
}

static uint32_t submit(struct buffer cmd, struct buffer scratch, int write)
{
	struct drm_msm_gem_submit_bo bo[] = {
		{ .flags = MSM_SUBMIT_BO_READ, .handle = cmd.handle },
		{ .flags = MSM_SUBMIT_BO_WRITE, .handle = scratch.handle },
	};
	/* Let the kernel relocate only the address of our own scratch word. */
	struct drm_msm_gem_submit_reloc reloc = {
		.submit_offset = 4, .reloc_idx = 1, .reloc_offset = WORD * 4,
	};
	struct drm_msm_gem_submit_cmd ib = {
		.type = MSM_SUBMIT_CMD_BUF, .size = write ? 12 : 8,
		.nr_relocs = write, .relocs = write ? (uintptr_t)&reloc : 0,
	};
	struct drm_msm_gem_submit sub = {
		.flags = MSM_PIPE_3D0, .nr_bos = write ? 2 : 1, .nr_cmds = 1,
		.bos = (uintptr_t)bo, .cmds = (uintptr_t)&ib,
	};
	struct drm_msm_wait_fence wait = {0};

	begin(cmd, MSM_PREP_WRITE);
	/* Type 3 CP_MEM_WRITE (two words) or CP_NOP (one word). */
	cmd.cpu[0] = write ? 0xc0013d00 : 0xc0001000;
	cmd.cpu[1] = 0;
	cmd.cpu[2] = write ? RESULT : 0;
	end(cmd);
	progress(write ? "submit CP_MEM_WRITE" : "submit CP_NOP", ib.size);
	call(DRM_IOCTL_MSM_GEM_SUBMIT, &sub, "GEM_SUBMIT");
	progress("wait for fence", sub.fence);
	wait.fence = sub.fence;
	wait.timeout = deadline();
	call(DRM_IOCTL_MSM_WAIT_FENCE, &wait, "WAIT_FENCE");
	progress("completed fence", sub.fence);
	printf("%s fence=%u complete\n", write ? "CP_MEM_WRITE" : "CP_NOP", sub.fence);
	return sub.fence;
}

int main(void)
{
	struct buffer cmd, scratch;
	uint32_t first, second;

	setbuf(stdout, NULL);
	kmsg = open("/dev/kmsg", O_WRONLY | O_CLOEXEC);
	progress("opening render node", 128);
	fd = open("/dev/dri/renderD128", O_RDWR | O_CLOEXEC);
	if (fd < 0)
		err(1, "renderD128");
	expect(MSM_PARAM_GPU_ID, 430);
	expect(MSM_PARAM_CHIP_ID, 0x04030001);
	expect(MSM_PARAM_GMEM_SIZE, 0x180000);
	expect(MSM_PARAM_MAX_FREQ, 180000000);
	expect(MSM_PARAM_FAULTS, 0);
	puts("DRM A430.1 GMEM=1572864 max=180000000");
	progress("allocate buffers", SIZE);
	cmd = allocate(MSM_BO_GPU_READONLY);
	scratch = allocate(0);
	begin(scratch, MSM_PREP_WRITE);
	for (unsigned int i = 0; i < SIZE / 4; i++)
		scratch.cpu[i] = SENTINEL;
	end(scratch);
	first = submit(cmd, scratch, 0);
	second = submit(cmd, scratch, 1);
	if (second == first)
		errx(1, "reused fence");
	progress("read back scratch", WORD);
	begin(scratch, MSM_PREP_READ);
	for (unsigned int i = 0; i < SIZE / 4; i++)
		if (scratch.cpu[i] != (i == WORD ? RESULT : SENTINEL))
			errx(1, "scratch mismatch at word %u", i);
	end(scratch);
	expect(MSM_PARAM_FAULTS, 0);
	munmap(scratch.cpu, SIZE);
	munmap(cmd.cpu, SIZE);
	close(fd);
	progress("scratch verified", WORD);
	puts("PASS scratch=4301c0de guards=1023 errors=0");
	return 0;
}
