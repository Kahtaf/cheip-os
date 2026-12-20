// SPDX-License-Identifier: GPL-2.0-only
/* Query CAMSS nodes. With a destination stem, capture eight one-plane frames. */
#include <errno.h>
#include <fcntl.h>
#include <linux/media.h>
#include <linux/videodev2.h>
#include <poll.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <unistd.h>

static void fail(const char *what)
{
	perror(what);
	exit(1);
}

static void check(int fd, unsigned long op, void *arg, const char *name)
{
	int rc;

	do {
		rc = ioctl(fd, op, arg);
	} while (rc < 0 && errno == EINTR);
	if (rc < 0)
		fail(name);
}
#define CALL(op, arg) check(fd, op, &(arg), #op)

static int graph(int fd)
{
	struct media_device_info info = {0};
	struct media_entity_desc e = {0};
	int sensors = 0, videos = 0;

	CALL(MEDIA_IOC_DEVICE_INFO, info);
	printf("media model=%s driver=%s\n", info.model, info.driver);
	for (;;) {
		e.id |= MEDIA_ENT_ID_FLAG_NEXT;
		if (ioctl(fd, MEDIA_IOC_ENUM_ENTITIES, &e) < 0) {
			if (errno != EINVAL)
				fail("MEDIA_IOC_ENUM_ENTITIES");
			break;
		}
		printf("entity %u %s pads=%u links=%u\n", e.id, e.name, e.pads, e.links);
		if (e.type == MEDIA_ENT_F_CAM_SENSOR && strstr(e.name, "imx179"))
			sensors++;
		if (e.type == MEDIA_ENT_F_IO_V4L && strstr(e.name, "msm_vfe0_video"))
			videos++;
	}
	return sensors && videos ? 0 : 1;
}

int main(int argc, char **argv)
{
	unsigned type = V4L2_BUF_TYPE_VIDEO_CAPTURE_MPLANE;
	struct v4l2_capability cap = {0};
	struct v4l2_format fmt = { .type = type };
	struct v4l2_pix_format_mplane *pix = &fmt.fmt.pix_mp;
	struct v4l2_requestbuffers req = { .count = 4, .type = type,
		.memory = V4L2_MEMORY_MMAP };
	struct v4l2_plane plane = {0};
	struct v4l2_buffer b = { .type = type, .memory = req.memory,
		.length = 1, .m.planes = &plane };
	unsigned char *map[4], *first = NULL;
	unsigned size[4], first_len = 0;
	int changed = 0;

	if (argc != 2 && argc != 3)
		return 2;
	setbuf(stdout, NULL);
	int fd = open(argv[1], O_RDWR | O_NONBLOCK);
	if (fd < 0)
		fail(argv[1]);
	if (strstr(argv[1], "/media"))
		return graph(fd);
	CALL(VIDIOC_QUERYCAP, cap);
	if (argc == 3) {
		pix->width = 3280;
		pix->height = 2464;
		pix->pixelformat = V4L2_PIX_FMT_SRGGB10P;
		pix->field = V4L2_FIELD_NONE;
		CALL(VIDIOC_S_FMT, fmt);
		if (pix->width != 3280 || pix->height != 2464 ||
		    pix->pixelformat != V4L2_PIX_FMT_SRGGB10P)
			return 2;
	}
	CALL(VIDIOC_G_FMT, fmt);
	printf("%s driver=%s card=%s format=%.4s %ux%u stride=%u\n", argv[1],
	       cap.driver, cap.card, (char *)&pix->pixelformat, pix->width, pix->height,
	       pix->plane_fmt[0].bytesperline);
	if (argc == 2)
		return 0;
	if (pix->num_planes != 1)
		return 2;
	CALL(VIDIOC_REQBUFS, req);
	if (req.count < 2 || req.count > 4)
		return 2;
	for (unsigned i = 0; i < req.count; i++) {
		b.index = i;
		CALL(VIDIOC_QUERYBUF, b);
		size[i] = plane.length;
		map[i] = mmap(NULL, size[i], PROT_READ | PROT_WRITE, MAP_SHARED,
			      fd, plane.m.mem_offset);
		if (map[i] == MAP_FAILED)
			fail("mmap");
		memset(map[i], 0, size[i]);
		CALL(VIDIOC_QBUF, b);
	}
	puts("Starting VFE0 RDI0");
	CALL(VIDIOC_STREAMON, type);
	for (int n = 0; n < 8; n++) {
		struct pollfd p = { .fd = fd, .events = POLLIN };
		char path[512];

		if (poll(&p, 1, 3000) <= 0) {
			fprintf(stderr, "no frame within 3s\n");
			return 1;
		}
		CALL(VIDIOC_DQBUF, b);
		if (b.index >= req.count || (b.flags & V4L2_BUF_FLAG_ERROR) ||
		    plane.bytesused > size[b.index] || plane.data_offset >= plane.bytesused)
			return 1;
		unsigned char *data = map[b.index] + plane.data_offset;
		unsigned len = plane.bytesused - plane.data_offset;
		unsigned nz = 0, diff = 0;

		if (!n) {
			first = malloc(len);
			if (!first)
				fail("malloc");
			first_len = len;
			memcpy(first, data, len);
		}
		if (len != first_len)
			return 1;
		for (unsigned j = 0; j < len; j++) {
			nz += data[j] != 0;
			diff += data[j] != first[j];
		}
		printf("seq=%u bytes=%u nonzero=%u changed=%u\n", b.sequence, len, nz, diff);
		if (nz < 4100 * 2464 / 100 || len < 4100 * 2464)
			return 1;
		/* Require more changes than the trailing alignment slack. */
		changed |= diff > 16384;
		if (n != 0 && n != 7) {
			CALL(VIDIOC_QBUF, b);
			continue;
		}
		if (snprintf(path, sizeof(path), "%s-%d.raw", argv[2], n) >= (int)sizeof(path))
			return 2;
		FILE *f = fopen(path, "wbx");
		if (!f || fwrite(data, 1, len, f) != len || fclose(f))
			fail(path);
		CALL(VIDIOC_QBUF, b);
	}
	CALL(VIDIOC_STREAMOFF, type);
	free(first);
	return !changed;
}
