// SPDX-License-Identifier: GPL-2.0
// Angler VN2 only. One PMIC register, only while parked on PLL0 MAIN.
// See RUN.md for sources and the exclusive-writer assumptions.
#include <linux/capability.h>
#include <linux/delay.h>
#include <linux/firmware/qcom/qcom_scm.h>
#include <linux/io.h>
#include <linux/module.h>
#include <linux/of.h>
#include <linux/regmap.h>
#include <linux/spmi.h>

#define S8_VSET		0x2941
#define OFFSET_UV	80000
#define STEP_UV		5000
#define BOOT_UV		1000000
#define MAX_UV		1180000
/* STEP_CTRL 0x82: step exponent 0, delay exponent 2, 20% derating. */
#define SLEW_UV_US	(19200 * STEP_UV / (1000 * (8 << 2)) * 4 / 5)

static struct spmi_device *pmic;
static void __iomem *saw, *mux, *pll0;
static unsigned int last_uv = BOOT_UV;
static unsigned int cci_khz, cci_mux;
static bool ready;

/* clock-cpu-8994.c:319, 1120-1206. Only the mux/divider needs SCM.
 * Read the CCI PLL only when selected. Round fractional kHz up.
 */
static int read_cci(unsigned int *khz, u32 *sel)
{
	void __iomem *p;
	u32 hf, lf, div, l, user, mode, lo, hi, alpha = 0;
	u64 rate;
	int ret;

	ret = qcom_scm_io_readl(0xf911211c, sel);
	if (ret)
		return ret;
	hf = (*sel >> 3) & 3;
	lf = (*sel >> 1) & 3;
	div = ((*sel >> 5) & 3) + 1;
	if (hf == 1) {
		if (lf > 1)
			return -EINVAL;
		rate = lf ? 600000 : 19200; /* GPLL0 or XO */
	} else if (hf == 2 || hf == 3) {
		p = ioremap(0xf9011000, 0x1000);
		if (!p)
			return -ENOMEM;
		/* msm8994.dtsi:2259 and clock-alpha-pll.c:428-459.
		 * Capture the handoff even if a guard below rejects it.
		 */
		mode = readl(p);
		l = readl(p + 4);
		hi = readl(p + 12);
		lo = readl(p + 8);
		user = readl(p + 0x10);
		iounmap(p);
		if (!smp_load_acquire(&ready))
			pr_info("angler_s8: CCI %s /%u MODE=%#x L=%#x ALPHA_LO=%#x ALPHA_HI=%#x USER_CTL=%#x\n",
				hf == 2 ? "MAIN" : "EARLY", div, mode, l, lo, hi, user);
		if (!(mode & BIT(31)))
			return -ENOLCK;
		if (l > 52)
			return -ERANGE;
		if (user & BIT(12))
			return -EOPNOTSUPP;
		if (user & BIT(24))
			alpha = (hi << 24) | (lo >> 8);
		rate = 19200 * l + ((19200ULL * alpha + U32_MAX) >> 32);
		if (rate < 500000 || rate > 1000000)
			return -ERANGE;
		if (hf == 2) {
			if (!(user & BIT(0)))
				return -ENXIO;
			/* USER_CTL[11:8] 0 => /1, 1 => /2 (Linux 6.16
			 * clk-alpha-pll.c:1205). Downstream configures /2
			 * during init, but the bootloader left /1. Admit
			 * /1 only for the captured locked integer handoff.
			 */
			if ((user & 0xf00) == 0x100)
				div *= 2;
			else if (*sel != 0x80000010 || user != 0x00200009 ||
				 (mode & ~BIT(30)) != 0x80000007 ||
				 l != 28 || hi || lo)
				return -EOPNOTSUPP;
		} else if (!(user & BIT(3))) {
			return -ENXIO;
		}
	} else {
		return -EINVAL;
	}
	*khz = DIV_ROUND_UP_ULL(rate, div);
	return 0;
}

static bool parked(void)
{
	return num_online_cpus() == 4 && cpumask_bits(cpu_online_mask)[0] == 15 &&
		readl(mux + 0x54) == 0x80000004 &&
		readl(pll0) == 0x80000007 && readl(pll0 + 4) == 80 &&
		!readl(pll0 + 8) && readl(pll0 + 0x10) == 0x11f &&
		readl(saw + 0xfd0) == 0x30000000 && readl(saw + 4) == 0x2010086f &&
		!readl(saw + 0x14) && !readl(saw + 0x1c) &&
		!readl(saw + 0x20) && !readl(saw + 0x4c);
}

/* Caller holds device_lock for regmap lifetime. No regcache on pmic-spmi. */
static int read_uv(struct regmap *map, unsigned int *uv)
{
	static const struct reg_default expected[] = {
		{ 0x2904, 0x1c }, { 0x2905, 0x09 }, { 0x2940, 0 },
		{ 0x2945, 0x40 }, { 0x2961, 0x82 },
	};
	unsigned int val, i;
	int ret;

	for (i = 0; i < ARRAY_SIZE(expected); i++) {
		ret = regmap_read(map, expected[i].reg, &val);
		if (ret)
			return ret;
		if (val != expected[i].def)
			return -ENODEV;
	}
	ret = regmap_read(map, S8_VSET, &val);
	if (ret)
		return ret;
	*uv = OFFSET_UV + STEP_UV * val;
	return 0;
}

/* The module parameter lock serializes requests. A drifted or uncertain
 * setpoint blocks further writes. Reads always report the hardware value.
 */
static int access_s8(unsigned int target, unsigned int *uv)
{
	struct device *dev = &pmic->dev;
	struct regmap *map;
	unsigned int khz, delta;
	u32 sel;
	int ret = -ENODEV;

	device_lock(dev);
	if (!dev->driver || strcmp(dev->driver->name, "pmic-spmi"))
		goto out;
	map = dev_get_regmap(dev, NULL);
	if (!map)
		goto out;
	ret = read_uv(map, uv);
	if (ret || !target)
		goto out;
	ret = read_cci(&khz, &sel);
	if (ret)
		goto out;
	if (khz != cci_khz || sel != cci_mux || *uv != last_uv || !parked()) {
		ret = -EBUSY;
		goto out;
	}
	if (*uv == target)
		goto out;
	delta = max(target, *uv) - min(target, *uv);
	/* FTS2.5 uses direct VSET in SPM bypass, no FTS2 PWM workaround. */
	ret = regmap_write(map, S8_VSET, (target - OFFSET_UV) / STEP_UV);
	udelay(DIV_ROUND_UP(delta, SLEW_UV_US));
	if (ret)
		goto out;
	ret = read_uv(map, uv);
	if (!ret && *uv != target)
		ret = -EIO;
	if (!ret)
		last_uv = target;
out:
	device_unlock(dev);
	return ret;
}

static int get_uv(char *buf, const struct kernel_param *kp)
{
	unsigned int uv;
	int ret;

	if (!smp_load_acquire(&ready))
		return -ENODEV;
	ret = access_s8(0, &uv);
	return ret ? ret : sysfs_emit(buf, "%u\n", uv);
}

static int set_uv(const char *val, const struct kernel_param *kp)
{
	unsigned int target, uv;

	/* Reject insmod arguments and require a privileged sysfs writer. */
	if (!smp_load_acquire(&ready) || !capable(CAP_SYS_RAWIO))
		return -EPERM;
	if (kstrtouint(val, 10, &target) || target < BOOT_UV ||
	    target > MAX_UV || (target - OFFSET_UV) % STEP_UV)
		return -EINVAL;
	switch (target) {
	case BOOT_UV:
	case 1035000:
	case 1065000:
	case 1105000:
	case 1125000:
		return access_s8(target, &uv);
	default:
		return -ERANGE;
	}
}

static const struct kernel_param_ops uv_ops = { .get = get_uv, .set = set_uv };
module_param_cb(s8_uv, &uv_ops, NULL, 0600);

static int get_cci(char *buf, const struct kernel_param *kp)
{
	unsigned int khz;
	u32 sel;
	int ret;

	if (!smp_load_acquire(&ready))
		return -ENODEV;
	ret = read_cci(&khz, &sel);
	if (ret)
		return ret;
	if (khz != cci_khz || sel != cci_mux)
		return -EBUSY;
	return sysfs_emit(buf, "%u\n", khz);
}
static const struct kernel_param_ops cci_ops = { .get = get_cci };
module_param_cb(cci_khz, &cci_ops, NULL, 0444);

static int __init angler_s8_init(void)
{
	struct device_node *np;
	unsigned int uv;
	u32 id[2], sid;
	int ret;

	if (!qcom_scm_is_available() || !of_machine_is_compatible("huawei,angler") ||
	    !of_machine_is_compatible("qcom,msm8994") ||
	    of_property_read_u32_array(of_root, "qcom,board-id", id, 2) ||
	    id[0] != 8023 || id[1])
		return -ENODEV;

	for_each_compatible_node(np, NULL, "qcom,pm8994") {
		if (!of_property_read_u32(np, "reg", &sid) && sid == 1) {
			pmic = spmi_find_device_by_of_node(np);
			of_node_put(np);
			break;
		}
	}
	if (!pmic || pmic->usid != 1 || strcmp(dev_name(&pmic->dev), "0-01")) {
		ret = -ENODEV;
		goto fail;
	}
	saw = ioremap(0xf9065000, 0x1000);
	mux = ioremap(0xf900d000, 0x1000);
	pll0 = ioremap(0xf9015000, 0x1000);
	if (!saw || !mux || !pll0) {
		ret = -ENOMEM;
		goto fail;
	}
	ret = access_s8(0, &uv);
	if (ret)
		goto fail;
	if (uv != BOOT_UV || !parked()) {
		ret = -EBUSY;
		goto fail;
	}
	ret = read_cci(&cci_khz, &cci_mux);
	pr_info("angler_s8: CCI mux %#x, %u kHz, rc %d, S8 %u uV\n",
		cci_mux, cci_khz, ret, uv);
	/* v2 CCI through corner 9 needs <=945000 uV on this fuse tuple. */
	if (ret || cci_khz > 600000) {
		ret = ret ?: -ERANGE;
		goto fail;
	}
	smp_store_release(&ready, true);
	return 0;
fail:
	if (saw)
		iounmap(saw);
	if (mux)
		iounmap(mux);
	if (pll0)
		iounmap(pll0);
	spmi_device_put(pmic);
	return ret;
}
module_init(angler_s8_init);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Angler VN2 guarded PM8994 S8 VSET for A53 experiments");
