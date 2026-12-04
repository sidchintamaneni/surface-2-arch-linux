// SPDX-License-Identifier: GPL-2.0
/*
 * Surface 2 bring-up markers: with s2mark=early or s2mark=late on the command
 * line, reboot the machine at that point. With no serial port and no working
 * display, "did it reboot by itself?" is the only signal available.
 */
#include <linux/efi.h>
#include <linux/init.h>
#include <linux/printk.h>
#include <linux/reboot.h>
#include <linux/string.h>

static char s2mark[16];

static int __init s2mark_setup(char *s)
{
	strscpy(s2mark, s, sizeof(s2mark));
	return 1;
}
__setup("s2mark=", s2mark_setup);

static void __init s2mark_reboot(const char *where)
{
	pr_emerg("s2mark: reached %s, rebooting\n", where);
	if (efi_enabled(EFI_RUNTIME_SERVICES))
		efi_reboot(REBOOT_COLD, NULL);
	machine_restart(NULL);
}

static int __init s2mark_early(void)
{
	if (!strcmp(s2mark, "early"))
		s2mark_reboot("early_initcall");
	return 0;
}
early_initcall(s2mark_early);

static int __init s2mark_late(void)
{
	if (!strcmp(s2mark, "late"))
		s2mark_reboot("late_initcall_sync");
	return 0;
}
late_initcall_sync(s2mark_late);
