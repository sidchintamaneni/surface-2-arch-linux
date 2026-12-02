# Mainline kernel for the Surface 2 (experimental)

Linux **7.4-rc5** + a Surface 2 device tree ported from Open-RT's 5.17 DTB + two local patches.
Status: **builds; not yet booted on hardware.**

## What's in here
| File | What |
|---|---|
| `dts/tegra114-microsoft-surface-2.dts` | Board DT: PMICs, I²C devices (touch, sensor hub, codec, temp), eMMC/SD/SDIO Wi-Fi, USB host, keys, Hall sensor, backlight, sound, Type Cover |
| `dts/tegra114-microsoft-surface-2-dfll.dts` | Same + DFLL CPU DVFS (`vdd_cpu` = Palmas SMPS123 on PWR_I2C) |
| `patches/` | `i2c-hotplug-gpio` (posted upstream Oct 2025, not merged) + allow I²C address 0x00 (the Type Cover lives there) |
| `surface2.config` | Fragment on top of `tegra_defconfig` |
| `make-kit.sh` | Builds `boot-safe.efi`, `boot-fast.efi`, DTBs, `modules.tar` |
| `kswitch` | On the tablet: install a kit and pick which kernel boots |

## How it boots without Open-RT's stub patch
`CONFIG_CMDLINE_FORCE` makes the EFI stub use the built-in command line, including
`dtb=` (see `drivers/firmware/efi/libstub/file.c`, the `do_builtin` path). So each
`.efi` carries its own DTB name: `boot-safe.efi` → `s2-mainline.dtb`,
`boot-fast.efi` → `s2-mainline-dfll.dtb`.

## Known differences from the 5.17 kernel
- **Display:** UEFI framebuffer (`efifb`), no Tegra DRM. `samsung,106hl02` has no mainline panel driver. Same speed as before for X (no GPU accel either way).
- **USB:** Open-RT described the port as a *device* (UDC, `dr_mode = "otg"`). Here it's an EHCI **host** with `usb2_vbus` (GPIO K1) on, which might fix USB.

## Test plan
1. `kswitch install <kit>` → `kswitch safe` → reboot. Expect penguins on the framebuffer, then login.
   Check: touch, Wi-Fi (`wifi-connect`), Type Cover (attach/detach), sound, `lsusb` with a stick plugged in.
2. If good: `kswitch fast` → reboot. Check `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq`
   and `scaling_available_frequencies`; run something heavy and watch for crashes.
3. Back to the old kernel any time: `kswitch old`.

## If it doesn't boot
Boot the USB installer stick (Volume Down + Power). In the WinPE prompt:
```
diskpart
  sel dis 0
  sel par 1
  assign letter=S
  exit
copy /y S:\boot-5.17.efi S:\boot.efi
exit
```
(unplug the stick before `exit`; WinPE restarts the tablet into the old kernel)
