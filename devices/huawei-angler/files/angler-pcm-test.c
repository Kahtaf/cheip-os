// SPDX-License-Identifier: GPL-2.0-only
// Static test for a rootfs without ALSA tools. Send only digital silence.
#include <stdio.h>
#include <sys/ioctl.h>
#include <time.h>
#include <unistd.h>
#include <sound/asound.h>
#include <string.h>
#include <stdint.h>
#include <tinyalsa/asoundlib.h>

static int set_control(struct mixer *m, const char *name, int value)
{
	struct mixer_ctl *c = mixer_get_ctl_by_name(m, name);

	if (!c || mixer_ctl_set_value(c, 0, value) < 0 ||
	    mixer_ctl_get_value(c, 0) != value) {
		fprintf(stderr, "Cannot verify %s = %d\n", name, value);
		return -1;
	}
	printf("%s = %d\n", name, value);
	return 0;
}

int main(void)
{
	static const char route[] = "QUAT_MI2S_RX Audio Mixer MultiMedia1";
	static const int16_t silence[1024 * 2];
	struct pcm_config cfg = {
		.channels = 2, .rate = 48000, .format = PCM_FORMAT_S16_LE,
		.period_size = 1024, .period_count = 4,
		.start_threshold = 2048, .stop_threshold = 4096,
	};
	struct mixer *m = mixer_open(0);
	struct pcm *p;
	int rc = 1, fd;
	struct timespec start, now;
	unsigned long last = 0;

	if (!m || !strstr(mixer_get_name(m), "Angler")) {
		fprintf(stderr, "Angler card 0 unavailable\n");
		if (m)
			mixer_close(m);
		return 1;
	}
	for (unsigned i = 0; i < mixer_get_num_ctls(m); ++i) {
		const char *n = mixer_ctl_get_name(mixer_get_ctl(m, i));
		if (strstr(n, "Speaker") || strstr(n, "QUAT_MI2S_RX") ||
		    strstr(n, "DAI IN"))
			puts(n);
	}
	if (set_control(m, "Left Speaker Volume", 0) ||
	    set_control(m, "Right Speaker Volume", 0) ||
	    set_control(m, route, 1))
		goto out;
	p = pcm_open(0, 0, PCM_OUT | PCM_NORESTART, &cfg);
	if (!p || !pcm_is_ready(p)) {
		fprintf(stderr, "Open: %s\n", p ? pcm_get_error(p) : "allocation failed");
		goto close;
	}
	fd = pcm_get_file_descriptor(p);
	if (pcm_get_config(p)->period_size != 1024 ||
	    pcm_get_config(p)->period_count != 4) {
		fprintf(stderr, "Unexpected period geometry\n");
		goto close;
	}
	if (ioctl(fd, SNDRV_PCM_IOCTL_PREPARE) < 0) {
		perror("prepare");
		goto close;
	}
	clock_gettime(CLOCK_MONOTONIC, &start);
	for (int i = 1; i <= 470; ++i) {
		struct snd_pcm_status st = {};
		long elapsed;

		if (write(fd, silence, sizeof(silence)) != sizeof(silence)) {
			fprintf(stderr, "Incomplete write at period %d\n", i);
			goto close;
		}
		if (i % 47)
			continue;
		if (ioctl(fd, SNDRV_PCM_IOCTL_STATUS, &st) < 0) {
			perror("status");
			goto close;
		}
		clock_gettime(CLOCK_MONOTONIC, &now);
		elapsed = (now.tv_sec - start.tv_sec) * 1000 +
			  (now.tv_nsec - start.tv_nsec) / 1000000;
		printf("period=%d state=%d appl=%lu hw=%lu ms=%ld\n",
		       i, st.state, st.appl_ptr, st.hw_ptr, elapsed);
		if (st.state != SNDRV_PCM_STATE_RUNNING || st.appl_ptr != i * 1024UL ||
		    st.hw_ptr <= last || st.hw_ptr > st.appl_ptr ||
		    st.appl_ptr - st.hw_ptr > 4096 ||
		    (i == 470 && (elapsed < 9500 || elapsed > 11000))) {
			fprintf(stderr, "Playback progress unverified\n");
			goto close;
		}
		last = st.hw_ptr;
	}
	rc = 0;
close:
	if (p)
		pcm_close(p);
	if (set_control(m, route, 0))
		rc = 1;
out:
	mixer_close(m);
	return rc;
}
