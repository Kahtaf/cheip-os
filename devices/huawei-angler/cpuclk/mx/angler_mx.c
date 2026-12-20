// SPDX-License-Identifier: GPL-2.0
// Optional one-boot MX vote. No PMIC, clock or ACC writes. See PLAN.md.
#include <linux/firmware/qcom/qcom_scm.h>
#include <linux/module.h>
#include <linux/of_platform.h>
#include <linux/platform_device.h>
#include <linux/pm_domain.h>
#include <linux/pm_runtime.h>
#include <dt-bindings/power/qcom-rpmpd.h>

static bool held;
static int report(char *buf, const struct kernel_param *kp)
{
	/* Also provide a barrier to a caller pinned to the CPU doing MMIO. */
	mb();
	return sysfs_emit(buf, "%u\n", held ? 6 : 0);
}
static const struct kernel_param_ops status_ops = { .get = report };
module_param_cb(corner, &status_ops, NULL, 0444);

static int __init angler_mx_init(void)
{
	struct of_phandle_args pd = { .args_count = 1, .args = { MSM8994_VDDMX_AO } };
	struct platform_device *provider;
	struct device *holder;
	u32 id[2], val;
	int ret, i;

	if (!qcom_scm_is_available() ||
	    !of_machine_is_compatible("huawei,angler") ||
	    !of_machine_is_compatible("qcom,msm8994") ||
	    of_property_read_u32_array(of_root, "qcom,board-id", id, 2) ||
	    id[0] != 8023 || id[1] || num_online_cpus() != 4 ||
	    cpumask_bits(cpu_online_mask)[0] != 15)
		return -ENODEV;

	/* Fuse corners 3 and 4 have identical MEM-ACC values. Never fix up. */
	for (i = 0; i < 4; i++) {
		ret = qcom_scm_io_readl(0xf900d084 + i * 4, &val);
		if (ret || val)
			return -EPERM;
	}
	pd.np = of_find_compatible_node(NULL, NULL, "qcom,msm8994-rpmpd");
	if (!pd.np)
		return -ENODEV;
	provider = of_find_device_by_node(pd.np);
	ret = -ENODEV;
	if (!provider)
		goto put_node;
	/* Before sync the provider can clamp the vote to state 5. */
	device_lock(&provider->dev);
	if (provider->dev.driver && provider->dev.state_synced)
		ret = 0;
	device_unlock(&provider->dev);
	put_device(&provider->dev);
	if (ret)
		goto put_node;
	holder = root_device_register("angler_mx_hold");
	if (IS_ERR(holder)) {
		ret = PTR_ERR(holder);
		goto put_node;
	}
	ret = of_genpd_add_device(&pd, holder);
	if (ret)
		goto unregister;
	pm_runtime_enable(holder);
	ret = pm_runtime_resume_and_get(holder);
	if (ret < 0)
		goto disable;
	ret = dev_pm_genpd_set_performance_state(holder, 6);
	if (!ret) {
		/* No module_exit. Losing this vote at a raised rate is unsafe. */
		held = true;
		goto put_node;
	}
	pm_runtime_put_sync(holder);
disable:
	pm_runtime_disable(holder);
	pm_genpd_remove_device(holder);
unregister:
	root_device_unregister(holder);
put_node:
	of_node_put(pd.np);
	return ret;
}
module_init(angler_mx_init);
MODULE_LICENSE("GPL");
MODULE_DESCRIPTION("Angler VN2 one-boot VDDMX_AO hold for manual A53 testing");
