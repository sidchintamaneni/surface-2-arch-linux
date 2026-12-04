// SPDX-License-Identifier: GPL-2.0
/*
 * Secondary CPU bring-up for Microsoft Surface RT / Surface 2 booted from
 * Windows' UEFI.
 *
 * Linux runs non-secure under Microsoft's TrustZone monitor, so the usual
 * Tegra method (EVP reset vector + flow controller) is not available. The
 * firmware parks the secondary cores using the ACPI "Multiprocessor Startup
 * for ARM platforms" parking protocol: each core polls a 4 KiB mailbox and
 * jumps to mailbox->entry_point once mailbox->cpu_id matches its MPIDR and
 * it receives an interrupt.
 *
 * Reconstructed from the Open Surface RT 5.17 kernel (which hard-codes the
 * same mailbox addresses the firmware's ACPI MADT reports) and modelled on
 * arch/arm64/kernel/acpi_parking_protocol.c.
 */
#include <linux/io.h>
#include <linux/of.h>
#include <linux/printk.h>
#include <linux/sizes.h>
#include <linux/smp.h>

#include <asm/cputype.h>
#include <asm/mach/arch.h>
#include <asm/memory.h>
#include <asm/smp.h>
#include <asm/smp_plat.h>

#define SURFACE_MAILBOX_BASE	0x82001000	/* CPU n: base + n * 4 KiB */

struct parking_protocol_mailbox {
	__le32 cpu_id;
	__le32 reserved;
	__le32 entry_point_lo;
	__le32 entry_point_hi;
};

static struct parking_protocol_mailbox __iomem *surface_mailbox[NR_CPUS];

static int surface_boot_secondary(unsigned int cpu, struct task_struct *idle)
{
	u32 hwid = MPIDR_AFFINITY_LEVEL(cpu_logical_map(cpu), 0);
	struct parking_protocol_mailbox __iomem *mb;

	mb = ioremap(SURFACE_MAILBOX_BASE + hwid * SZ_4K, sizeof(*mb));
	if (!mb)
		return -EIO;

	/* the firmware sets cpu_id to ~0 while the core is parked and idle */
	if (readl_relaxed(&mb->cpu_id) != ~0U) {
		pr_err("CPU%u: parking mailbox busy (cpu_id %#x)\n",
		       cpu, readl_relaxed(&mb->cpu_id));
		iounmap(mb);
		return -EBUSY;
	}
	surface_mailbox[cpu] = mb;

	writel_relaxed(__pa_symbol(secondary_startup), &mb->entry_point_lo);
	writel_relaxed(0, &mb->entry_point_hi);
	/* writel() orders the entry point before the cpu_id that releases the core */
	writel(hwid, &mb->cpu_id);

	arch_send_wakeup_ipi_mask(cpumask_of(cpu));
	return 0;
}

static void surface_secondary_init(unsigned int cpu)
{
	struct parking_protocol_mailbox __iomem *mb = surface_mailbox[cpu];

	/* the firmware is supposed to clear the entry point once the core left */
	if (mb && (readl_relaxed(&mb->entry_point_lo) ||
		   readl_relaxed(&mb->entry_point_hi)))
		pr_warn_once("CPU%u: firmware did not clear the parking entry point\n",
			     cpu);
}

static const struct smp_operations surface_smp_ops __initconst = {
	.smp_secondary_init	= surface_secondary_init,
	.smp_boot_secondary	= surface_boot_secondary,
};

bool __init tegra_surface_smp_init(void)
{
	if (!of_machine_is_compatible("microsoft,surface-2") &&
	    !of_machine_is_compatible("microsoft,surface-rt"))
		return false;

	pr_info("Surface: starting secondary CPUs via the parking protocol\n");
	smp_set_ops(&surface_smp_ops);
	return true;
}
