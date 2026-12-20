// SPDX-License-Identifier: GPL-2.0-only
/* Configure the front camera sensor link to VFE0 RDI0. */
#include <fcntl.h>
#include <linux/media.h>
#include <linux/v4l2-subdev.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/ioctl.h>
#include <sys/stat.h>
#include <sys/sysmacros.h>
#include <unistd.h>

static void die(const char *s)
{
	perror(s);
	exit(1);
}

int main(int argc, char **argv)
{
	const char *names[] = { "imx179", "msm_csiphy2", "msm_csid2",
				"msm_ispif0", "msm_vfe0_rdi0" };
	struct media_entity_desc e = {0}, nodes[5] = {0};
	int fd;

	setbuf(stdout, NULL);
	if (argc != 2)
		return 2;
	fd = open(argv[1], O_RDWR);
	if (fd < 0)
		die(argv[1]);
	while (1) {
		e.id |= MEDIA_ENT_ID_FLAG_NEXT;
		if (ioctl(fd, MEDIA_IOC_ENUM_ENTITIES, &e))
			break;
		for (int i = 0; i < 5; i++)
			if ((i == 0 && strstr(e.name, names[i])) || !strcmp(e.name, names[i]))
				nodes[i] = e;
	}
	for (int i = 0; i < 5; i++)
		if (!nodes[i].id) {
			fprintf(stderr, "Missing %s\n", names[i]);
			return 1;
		}
	/* Sensor to PHY is an immutable enabled link. */
	for (int i = 1; i < 4; i++) {
		struct media_link_desc link = {
			.source = { .entity = nodes[i].id, .index = 1,
				    .flags = MEDIA_PAD_FL_SOURCE },
			.sink = { .entity = nodes[i+1].id, .index = 0,
				  .flags = MEDIA_PAD_FL_SINK },
			.flags = MEDIA_LNK_FL_ENABLED,
		};
		printf("link %s -> %s\n", names[i], names[i+1]);
		if (ioctl(fd, MEDIA_IOC_SETUP_LINK, &link))
			die("MEDIA_IOC_SETUP_LINK");
	}
	for (int i = 0; i < 5; i++) {
		char path[64];
		int sd = -1;
		for (int j = 0; j < 128; j++) {
			struct stat st;
			snprintf(path, sizeof(path), "/dev/v4l-subdev%d", j);
			if (!stat(path, &st) && st.st_rdev == makedev(nodes[i].dev.major, nodes[i].dev.minor)) {
				sd = open(path, O_RDWR);
				break;
			}
		}
		if (sd < 0)
			die(names[i]);
		for (int pad = 0; pad < (i ? 2 : 1); pad++) {
			struct v4l2_subdev_format fmt = {
				.which = V4L2_SUBDEV_FORMAT_ACTIVE,
				.pad = pad,
				.format = { .width = 3280, .height = 2464,
					    .code = MEDIA_BUS_FMT_SRGGB10_1X10,
					    .field = V4L2_FIELD_NONE },
			};
			if (ioctl(sd, VIDIOC_SUBDEV_S_FMT, &fmt))
				die(names[i]);
			printf("%s:%d %ux%u code=%04x\n", names[i], pad,
			       fmt.format.width, fmt.format.height, fmt.format.code);
			if (fmt.format.width != 3280 || fmt.format.height != 2464 ||
			    fmt.format.code != MEDIA_BUS_FMT_SRGGB10_1X10)
				return 1;
		}
		close(sd);
	}
	return 0;
}
