// SPDX-License-Identifier: GPL-2.0
/*
 * legion_ai_mode - Lenovo Legion "Intelligent Sub Mode" (LLT AI Engine) control
 *
 * LLT's AI Engine (Balance mode) sets LENOVO_GAMEZONE_DATA.SetIntelligentSubMode
 * (WmiMethodId 57) to 1 while a game is running. That is what allows the GPU
 * to use up to 130 W in Balanced mode instead of 115 W.
 *
 * Exposes /proc/legion_ai_mode:
 *   cat /proc/legion_ai_mode        -> current value (GetIntelligentSubMode, method 58)
 *   echo 1 > /proc/legion_ai_mode   -> enable  (SetIntelligentSubMode, method 57)
 *   echo 0 > /proc/legion_ai_mode   -> disable
 */
#include <linux/module.h>
#include <linux/kernel.h>
#include <linux/fs.h>
#include <linux/acpi.h>
#include <linux/wmi.h>
#include <linux/proc_fs.h>
#include <linux/uaccess.h>
#include <linux/kstrtox.h>

#define GAMEZONE_GUID "887B54E3-DDDC-4B2C-8B88-68A26A8835D0"
#define METHOD_SET_INTELLIGENT_SUBMODE 57
#define METHOD_GET_INTELLIGENT_SUBMODE 58

static int wmi_get_u32(u32 method_id, u32 *val)
{
	struct acpi_buffer in = { 0, NULL };
	struct acpi_buffer out = { ACPI_ALLOCATE_BUFFER, NULL };
	union acpi_object *obj;
	acpi_status status;

	if (!wmi_has_guid(GAMEZONE_GUID))
		return -ENODEV;

	status = wmi_evaluate_method(GAMEZONE_GUID, 0, method_id, &in, &out);
	if (ACPI_FAILURE(status))
		return -EIO;

	obj = out.pointer;
	if (!obj || obj->type != ACPI_TYPE_INTEGER) {
		kfree(out.pointer);
		return -EIO;
	}
	*val = (u32)obj->integer.value;
	kfree(out.pointer);
	return 0;
}

static int wmi_set_u32(u32 method_id, u32 val)
{
	struct acpi_buffer in = { sizeof(val), &val };

	if (!wmi_has_guid(GAMEZONE_GUID))
		return -ENODEV;

	if (ACPI_FAILURE(wmi_evaluate_method(GAMEZONE_GUID, 0, method_id, &in, NULL)))
		return -EIO;
	return 0;
}

static ssize_t legion_ai_mode_read(struct file *file, char __user *ubuf,
				   size_t count, loff_t *ppos)
{
	char buf[16];
	u32 val = 0;
	int ret, len;

	ret = wmi_get_u32(METHOD_GET_INTELLIGENT_SUBMODE, &val);
	if (ret)
		return ret;

	len = scnprintf(buf, sizeof(buf), "%u\n", val);
	return simple_read_from_buffer(ubuf, count, ppos, buf, len);
}

static ssize_t legion_ai_mode_write(struct file *file, const char __user *ubuf,
				    size_t count, loff_t *ppos)
{
	char buf[16];
	u32 val;
	int ret;

	if (count == 0 || count >= sizeof(buf))
		return -EINVAL;
	if (copy_from_user(buf, ubuf, count))
		return -EFAULT;
	buf[count] = '\0';

	ret = kstrtou32(buf, 10, &val);
	if (ret)
		return ret;
	ret = wmi_set_u32(METHOD_SET_INTELLIGENT_SUBMODE, val);
	if (ret)
		return ret;
	return count;
}

static const struct proc_ops legion_ai_mode_pops = {
	.proc_read = legion_ai_mode_read,
	.proc_write = legion_ai_mode_write,
};

static struct proc_dir_entry *legion_ai_mode_entry;

static int __init legion_ai_mode_init(void)
{
	if (!wmi_has_guid(GAMEZONE_GUID)) {
		pr_err("Lenovo GAMEZONE WMI GUID not found\n");
		return -ENODEV;
	}
	legion_ai_mode_entry = proc_create("legion_ai_mode", 0644, NULL,
					   &legion_ai_mode_pops);
	if (!legion_ai_mode_entry) {
		pr_err("failed to create /proc/legion_ai_mode\n");
		return -ENOMEM;
	}
	pr_info("loaded (/proc/legion_ai_mode)\n");
	return 0;
}

static void __exit legion_ai_mode_exit(void)
{
	if (legion_ai_mode_entry)
		remove_proc_entry("legion_ai_mode", NULL);
}

module_init(legion_ai_mode_init);
module_exit(legion_ai_mode_exit);
MODULE_LICENSE("GPL");
MODULE_AUTHOR("backi");
MODULE_DESCRIPTION("Lenovo Legion Intelligent Sub Mode (LLT AI Engine) WMI control");
MODULE_ALIAS("wmi:" GAMEZONE_GUID);
