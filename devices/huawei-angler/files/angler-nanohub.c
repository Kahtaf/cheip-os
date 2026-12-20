// SPDX-License-Identifier: GPL-2.0-only
/* Angler VN2, runtime version and bounded event diagnostics.
 * Wire format and timings from downstream drivers/staging/nanohub.
 */
#include <linux/delay.h>
#include <linux/gpio/consumer.h>
#include <linux/module.h>
#include <linux/regulator/consumer.h>
#include <linux/spi/spi.h>
#include <linux/unaligned.h>

#define HUB_VERSION	0x1000
#define HUB_READ	0x1090
#define HUB_WRITE	0x1091
#define HUB_HEADER	10
#define HUB_OVERHEAD	(HUB_HEADER + 4)
#define HUB_MAX		(HUB_OVERHEAD + 255)
#define HUB_FIRST	(HUB_MAX + 544)
#define HUB_NEXT	512

/* The MCU feeds little-endian words to the MSB-first STM32 CRC unit.
 * Only the CRC calculation pads the final word with zeros.
 */
static u32 hub_crc(const u8 *buf, unsigned int n)
{
	u32 crc = ~0U;
	unsigned int i, bit;

	for (i = 0; i < n; i++) {
		crc ^= (u32)buf[i] << (8 * (i % 4));
		if (i % 4 == 3 || i + 1 == n)
			for (bit = 0; bit < 32; bit++)
				crc = (crc << 1) ^ ((crc >> 31) * 0x04c11db7);
	}
	return crc;
}

struct hub {
	struct spi_device *spi;
	struct gpio_desc *select, *wake, *ready, *reset;
	struct mutex lock;
	u32 seq;
	u8 tx[HUB_FIRST];
	u8 rx[HUB_MAX + HUB_FIRST];
	u8 reply[255];
};

/* The fast handler replies directly. Older firmware sends an ACK first. */
static int hub_parse(struct hub *hub, u32 cmd, size_t *used, bool *ack)
{
	u8 *p = hub->rx;
	size_t left = *used;

	while (left) {
		size_t len;
		u32 reason;

		if (*p == 0xff) {
			p++;
			left--;
			continue;
		}
		if (*p != 0x31)
			return -EPROTO;
		if (left < HUB_HEADER)
			break;
		len = HUB_OVERHEAD + p[9];
		if (left < len)
			break;
		if (hub_crc(p, len - 4) != get_unaligned_le32(p + len - 4))
			return -EBADMSG;
		if (get_unaligned_le32(p + 1) != hub->seq)
			return -EILSEQ;
		reason = get_unaligned_le32(p + 5);
		if (!*ack && reason == 0) {
			*ack = true;
		} else if (reason == cmd) {
			memcpy(hub->reply, p + HUB_HEADER, p[9]);
			return p[9];
		} else {
			dev_warn(&hub->spi->dev, "NanoHub unexpected reason=%x len=%u\n",
				 reason, p[9]);
			return -EPROTO;
		}
		p += len;
		left -= len;
	}
	memmove(hub->rx, p, left);
	*used = left;
	return -EAGAIN;
}

static int hub_query(struct hub *hub, u32 cmd, const u8 *data, u8 len)
{
	struct spi_device *spi = hub->spi;
	u8 *tx = hub->tx, *rx = hub->rx;
	size_t used = 0;
	bool ack = false;
	int i, ret;

	memset(tx, 0xff, HUB_FIRST);
	tx[0] = 0x31;
	put_unaligned_le32(++hub->seq, tx + 1);
	put_unaligned_le32(cmd, tx + 5);
	tx[9] = len;
	if (len)
		memcpy(tx + HUB_HEADER, data, len);
	put_unaligned_le32(hub_crc(tx, HUB_HEADER + len), tx + HUB_HEADER + len);

	gpiod_set_value_cansleep(hub->wake, 1);
	for (i = 0; i < 250; i++) {
		ret = gpiod_get_value_cansleep(hub->ready);
		if (ret)
			break;
		usleep_range(1000, 1500);
	}
	if (ret <= 0) {
		gpiod_set_value_cansleep(hub->wake, 0);
		dev_warn(&spi->dev, "NanoHub IRQ1 not ready\n");
		return ret ?: -ETIMEDOUT;
	}
	spi_bus_lock(spi->controller);
	udelay(40);
	gpiod_set_value_cansleep(hub->select, 1);
	udelay(30);
	for (i = 0; i < 64; i++) {
		struct spi_transfer xfer = {
			.tx_buf = tx,
			.rx_buf = rx + used,
			.len = i ? HUB_NEXT : HUB_FIRST,
		};
		struct spi_message msg;

		spi_message_init_with_transfers(&msg, &xfer, 1);
		ret = spi_sync_locked(spi, &msg);
		if (ret)
			break;
		used += xfer.len;
		if (!i) {
			/* The hub first consumes a full maximum-sized slot. */
			memmove(rx, rx + HUB_MAX, used - HUB_MAX);
			used -= HUB_MAX;
			memset(tx, 0xff, HUB_FIRST);
		}
		ret = hub_parse(hub, cmd, &used, &ack);
		if (ret != -EAGAIN)
			break;
		usleep_range(500, 1000);
	}
	gpiod_set_value_cansleep(hub->select, 0);
	spi_bus_unlock(spi->controller);
	gpiod_set_value_cansleep(hub->wake, 0);
	usleep_range(500, 1000);
	if (ret < 0)
		dev_warn(&spi->dev, "NanoHub exchange failed rc=%d ack=%d partial=%zu\n",
			 ret, ack, used);
	return ret == -EAGAIN ? -ETIMEDOUT : ret;
}

static void hub_reset(struct hub *hub)
{
	gpiod_set_value_cansleep(hub->reset, 1);
	usleep_range(30, 50);
	gpiod_set_value_cansleep(hub->reset, 0);
	msleep(800);
}

/* Packed Sensor HAL ConfigCmd. Zero latency, Q10 Hz, no calibration. */
static int hub_enable(struct hub *hub, u8 type, bool enable)
{
	u8 cfg[20] = {};
	int ret;

	put_unaligned_le32(0x300, cfg);
	put_unaligned_le32((type < 12 ? 25 : 5) * 1024, cfg + 12);
	cfg[16] = type;
	cfg[17] = enable;
	ret = hub_query(hub, HUB_WRITE, cfg, sizeof(cfg));
	if (ret < 0)
		return ret;
	return ret == 1 && hub->reply[0] ? 0 : -EIO;
}

static const u8 types[] = { 1, 6, 12, 13 };
static const char * const names[] = { "accel", "gyro", "light", "prox" };

/* One reply can contain multiple events. Never interpret floats in kernel. */
static void hub_events(struct hub *hub, int left, unsigned int *seen)
{
	const u8 *p = hub->reply;

	while (left >= 16) {
		u32 type = get_unaligned_le32(p) - 0x200;
		bool raw = type == 32;
		int stride = raw ? 10 : (type < 12 ? 16 : 8);
		int count = p[12], len = 12 + count * stride;
		int i;

		if (!count || len > left)
			break;
		for (i = 0; i < ARRAY_SIZE(types); i++)
			if (types[i] == (raw ? 1 : type))
				break;
		if (i == ARRAY_SIZE(types))
			break;
		if (!(*seen & BIT(i))) {
			dev_info(&hub->spi->dev, "NanoHub %s type=%u samples=%d first-le=%*ph\n",
				 names[i], type, count, stride - 4, p + 16);
			*seen |= BIT(i);
		}
		p += len;
		left -= len;
	}
}

static ssize_t samples_show(struct device *dev, struct device_attribute *attr, char *buf)
{
	struct hub *hub = dev_get_drvdata(dev);
	unsigned int seen = 0;
	int i, ret;

	if (!mutex_trylock(&hub->lock))
		return -EBUSY;
	for (i = 0; i < ARRAY_SIZE(types); i++) {
		ret = hub_enable(hub, types[i], true);
		if (ret)
			goto reset;
	}
	for (i = 0; i < 80 && seen != 15; i++) {
		u8 now[8];

		msleep(25);
		put_unaligned_le64(ktime_get_boottime_ns(), now);
		ret = hub_query(hub, HUB_READ, now, sizeof(now));
		if (ret < 0)
			goto reset;
		hub_events(hub, ret, &seen);
	}
	for (i = 0; i < ARRAY_SIZE(types); i++) {
		ret = hub_enable(hub, types[i], false);
		if (ret)
			goto reset;
	}
	mutex_unlock(&hub->lock);
	return sysfs_emit(buf, "accel=%d gyro=%d light=%d prox=%d\n",
			  !!(seen & 1), !!(seen & 2), !!(seen & 4), !!(seen & 8));
reset:
	/* Stop all streams even if a disable command lost its reply. */
	hub_reset(hub);
	mutex_unlock(&hub->lock);
	return ret;
}
static DEVICE_ATTR(samples, 0400, samples_show, NULL);

static struct attribute *hub_attrs[] = { &dev_attr_samples.attr, NULL };
static const struct attribute_group hub_group = { .attrs = hub_attrs };

static int angler_hub_probe(struct spi_device *spi)
{
	struct device *dev = &spi->dev;
	struct gpio_desc *boot;
	struct hub *hub;
	u8 *v;
	int ret;

	hub = devm_kzalloc(dev, sizeof(*hub), GFP_KERNEL);
	if (!hub)
		return -ENOMEM;
	hub->spi = spi;
	mutex_init(&hub->lock);
	spi_set_drvdata(spi, hub);
	ret = devm_regulator_get_enable(dev, "vdd");
	if (ret)
		return dev_err_probe(dev, ret, "NanoHub VDD\n");
	ret = devm_regulator_get_enable(dev, "vio");
	if (ret)
		return dev_err_probe(dev, ret, "NanoHub VIO\n");

	boot = devm_gpiod_get(dev, "boot", GPIOD_OUT_LOW);
	if (IS_ERR(boot))
		return dev_err_probe(dev, PTR_ERR(boot), "NanoHub BOOT0\n");
	hub->select = devm_gpiod_get(dev, "select", GPIOD_OUT_LOW);
	if (IS_ERR(hub->select))
		return dev_err_probe(dev, PTR_ERR(hub->select), "NanoHub CS\n");
	hub->wake = devm_gpiod_get(dev, "wake", GPIOD_OUT_LOW);
	if (IS_ERR(hub->wake))
		return dev_err_probe(dev, PTR_ERR(hub->wake), "NanoHub wake\n");
	hub->ready = devm_gpiod_get(dev, "ready", GPIOD_IN);
	if (IS_ERR(hub->ready))
		return dev_err_probe(dev, PTR_ERR(hub->ready), "NanoHub IRQ1\n");
	hub->reset = devm_gpiod_get(dev, "reset", GPIOD_OUT_HIGH);
	if (IS_ERR(hub->reset))
		return dev_err_probe(dev, PTR_ERR(hub->reset), "NanoHub reset\n");
	hub_reset(hub);
	ret = hub_query(hub, HUB_VERSION, NULL, 0);
	if (ret != 12)
		return dev_err_probe(dev, ret < 0 ? ret : -EPROTO, "NanoHub FAIL\n");
	v = hub->reply;
	dev_info(dev, "NanoHub PASS crc=ok hw=%04x rev=%04x bl=%04x os=%04x variant=%08x\n",
		 get_unaligned_le16(v), get_unaligned_le16(v + 2),
		 get_unaligned_le16(v + 4), get_unaligned_le16(v + 6),
		 get_unaligned_le32(v + 8));
	return devm_device_add_group(dev, &hub_group);
}

static const struct spi_device_id angler_hub_ids[] = {
	{ "angler-nanohub" }, {}
};
MODULE_DEVICE_TABLE(spi, angler_hub_ids);

static struct spi_driver angler_hub = {
	.driver.name = "angler-nanohub",
	.id_table = angler_hub_ids,
	.probe = angler_hub_probe,
};
module_spi_driver(angler_hub);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Angler NanoHub runtime version diagnostic");
