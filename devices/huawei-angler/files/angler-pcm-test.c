// SPDX-License-Identifier: GPL-2.0-only
// Static test for a rootfs without ALSA tools. Send only digital silence.
#include <stdio.h>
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
	int rc = 1;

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
	p = pcm_open(0, 0, PCM_OUT, &cfg);
	if (!p || !pcm_is_ready(p)) {
		fprintf(stderr, "Open: %s\n", p ? pcm_get_error(p) : "allocation failed");
		goto close;
	}
	for (int i = 0; i < 24; ++i) {
		int n = pcm_writei(p, silence, 1024);
		if (n != 1024) {
			fprintf(stderr, "Period %d returned %d: %s\n", i, n, pcm_get_error(p));
			goto close;
		}
	}
	puts("PCM accepted 24576 silent frames");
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
