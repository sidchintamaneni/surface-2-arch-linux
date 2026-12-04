#!/bin/bash
# Apply the Surface 2 local patches to a kernel tree:  apply.sh <linux-src>
set -e
K=${1:?linux source dir}; P=$(cd "$(dirname "$0")" && pwd)
cp "$P/i2c-hotplug-gpio.c" "$K/drivers/i2c/muxes/"
grep -q I2C_HOTPLUG_GPIO "$K/drivers/i2c/muxes/Makefile" || \
  sed -i 's/^obj-$(CONFIG_I2C_MUX_GPIO)/obj-$(CONFIG_I2C_HOTPLUG_GPIO)\t+= i2c-hotplug-gpio.o\n&/' "$K/drivers/i2c/muxes/Makefile"
grep -q I2C_HOTPLUG_GPIO "$K/drivers/i2c/muxes/Kconfig" || \
  sed -i 's/^config I2C_MUX_GPIO$/config I2C_HOTPLUG_GPIO\n\ttristate "Hot-plugged I2C bus detected by GPIO"\n\tdepends on GPIOLIB \&\& OF\n\thelp\n\t  Hot-plugged I2C devices with presence detected by a GPIO\n\t  (ASUS Transformer dock, Microsoft Surface RT\/2 Type Cover).\n\nconfig I2C_MUX_GPIO/' "$K/drivers/i2c/muxes/Kconfig"
# Surface RT/2 Type Cover answers at 7-bit address 0x00 (the general call
# address), which the I2C core normally refuses. Allow it for DT-described clients.
grep -q 'surface: allow 0x00' "$K/drivers/i2c/i2c-core-base.c" || \
  sed -i 's|\t\t/\* 7-bit address, reject the general call address \*/\n||; s|\t\tif (addr == 0x00 \|\| addr > 0x7f)|\t\t/* surface: allow 0x00 (Type Cover) */\n\t\tif (addr > 0x7f)|' "$K/drivers/i2c/i2c-core-base.c"

# The EFI stub ignores dtb= unless it can confirm Secure Boot is off. On the Surface 2 the
# Yahallo jailbreak disables it from TrustZone, and the stub may not see that, so it boots
# with an EMPTY device tree (silent black screen). Always honour dtb= in this tree.
python3 - "$K/drivers/firmware/efi/libstub/fdt.c" <<'PY'
import sys
p = sys.argv[1]; s = open(p).read()
old = "\tif (!IS_ENABLED(CONFIG_EFI_ARMSTUB_DTB_LOADER) ||\n\t    efi_get_secureboot() != efi_secureboot_mode_disabled) {"
new = "\tif (!IS_ENABLED(CONFIG_EFI_ARMSTUB_DTB_LOADER)) {\t/* surface: dtb= even if Secure Boot state is unknown */"
if 'surface: dtb=' not in s:
    assert old in s, 'fdt.c: secure boot check not found'
    s = s.replace(old, new); open(p, 'w').write(s)
PY
echo "stub patch applied"
echo "patches applied"
