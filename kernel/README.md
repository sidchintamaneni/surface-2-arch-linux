# Mainline kernel for the Surface 2 (experimental)

Linux **7.4-rc5** + a Surface 2 device tree ported from Open-RT's 5.17 DTB + two local patches.
Status: **boots to the XFCE login on hardware** (2026-12-03): eMMC, Wi-Fi, Type Cover, touch, sensors, display (simpledrm on the UEFI framebuffer, X `modesetting`). **All 4 CPUs** via the ACPI parking protocol (`patches/platsmp-surface.c`). Not yet: sound (PLL_A won't lock), reboot (halts), DFLL CPU scaling, panel/backlight control.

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

## Testing kernels safely (boot menu + one-time boot)
The first mainline test showed a black screen, and recovering meant a full reinstall. Never again:
- `kswitch setup` (already done on new installs) adds a second boot-manager entry, **TEST kernel**,
  which loads `\btry.efi` via a patched copy of Open-RT's `test.efi` (`make-bootmenu.sh`).
- `kswitch try safe` sets the boot manager's one-time **bootsequence** to the TEST entry. The boot
  manager clears it as it boots, so a hanging test kernel only costs a forced power-off: the next
  boot is the default (working) kernel again. No USB stick, no keyboard.
- Last resort, if even the boot menu breaks: boot the USB stick and type `fix` (restores
  `boot-5.17.efi` and the original BCD, keeps all files). `go` now asks for `ERASE` first.

## Test plan
1. `kswitch install <kit>` → `kswitch try safe` → reboot. Expect penguins on the framebuffer, then login.
   Check: touch, Wi-Fi (`wifi-connect`), Type Cover (attach/detach), sound, `lsusb` with a stick plugged in.
2. If good: `kswitch try fast` → reboot. Check `cat /sys/devices/system/cpu/cpu0/cpufreq/scaling_cur_freq`
   and `scaling_available_frequencies`; run something heavy and watch for crashes.
3. Only when a kernel works: `kswitch promote safe|fast`. Back to Open-RT's kernel: `kswitch default-old`.

## Test log
- 2026-12-03 `boot-safe.efi`: **black screen** after the Surface logo, no Wi-Fi. Recovered by reinstalling (before the boot menu and `fix` existed).
  **Cause found:** `CONFIG_SYSFB_SIMPLEFB=y` turned the EFI framebuffer into a `simple-framebuffer` device, which `efifb` doesn't bind to, and neither `FB_SIMPLE` nor `SIMPLEDRM` was enabled, so nothing drew to the screen. Fixed in `surface2.config`. The cmdline now also has `earlycon=efifb ignore_loglevel`.

- 2026-12-03 mainline 7.4 boots with 4 CPUs (ACPI parking protocol) and simpledrm; reboot works.
- 2026-12-03 **Sound** (kit12 to kit14): three separate bugs. (1) The Tegra114 PLL_A table had no 564.48 MHz entry. (2) pll_p_out1 is left off by the Surface UEFI, so PLL_A had no valid input. (3) In wm8962, `configure_bclk()` switched SYSCLK off behind DAPM, which gave a silent DAC and "DC servo timed out". All fixed in `patches/apply.sh`. The speaker path also needs the SPKOUTL/R Mixer DAC switches on (saved with `alsactl store`).
- 2026-12-03 **Shutdown** hung at "reboot: Power down" with RCU stalls. arm32 never registered EFI power-off. Fixed (kit15).
- 2026-12-03 **CPU DVFS** (boot-fast): the DFLL failed with -EINVAL because `nvidia,sample-rate` is missing from tegra114.dtsi. With it added: cpufreq-dt, 17 OPPs, up to 1.9125 GHz. Promoted to default.
- 2026-12-03 boot-drm (tegra-drm + LTL106HL02 DSI panel): **the panel lights up at boot** (1920x1080, X on modesetting). But every later modeset (xrandr rotate, output off/on, and so DPMS too) leaves it black with the backlight on, and logs `tegra-dsi: MIPI calibration failed: -110`; the boot enable logs it too but works. Re-enable path still to debug (MIPI cal pads/clock, panel reset/power sequencing). Default reverted to boot-fast (simpledrm).
- Bridge lesson: a `device_commit_files` upload of cmd.sh can land late or not at all. Write cmd.sh directly into the shared folder and check its `# id=` line before waiting for output.

## Command bridge (bridge/)
The tablet runs `surface-bridge.service` (`bridge/agent.sh`). It polls a host over SSH for `cmd.sh`, runs each new `# id=N` once, and uploads `out/N.out`. On the host, `bridge/gate.sh` is the forced command for the tablet's key, so the key can only `get`, `put` and fetch `file`s. Set it up with `bridge/bootstrap.sh user@host`. Commands that reboot must guard themselves with a `/root/.done-N` marker.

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
- 2026-12-03 boot menu: the patched `test-try.efi` was refused by bootmgr with **0xc0000221**. `test.efi` is test-signed, and editing it breaks the signature (fixing the PE checksum alone wasn't enough). Fixed by dropping the signature plus `nointegritychecks` (`16000048`) on the TEST entry only. **Verified:** the TEST entry boots, and the one-time bootsequence is cleared even when the test kernel hangs (the next boot is the default kernel). Booting the 5.17 kernel through the TEST entry works.
- 2026-12-03 kit2–kit4 (`efifb` fix, `panic=15`, `rootdelay=15`, `regulator_ignore_unused`): still black, **no automatic panic reboot**, so it hangs before mounting root. No ramoops output survived (cold power-off).
- 2026-12-03 found: the EFI stub **ignores `dtb=` unless it can confirm Secure Boot is off** (`drivers/firmware/efi/libstub/fdt.c`). With Yahallo that state may read as unknown, and then the kernel gets an empty DT. Patched in `patches/apply.sh` (kit5). kit5 is **still black**, so either that wasn't it or there's a second problem. Next: reboot-markers (stub / early_initcall / late_initcall) to find how far it gets.
- 2026-12-03 **don't** read RAM at `0xf8000000` from the 5.17 kernel via `/dev/mem` (a ramoops reader service): it **blanked the 5.17 display** (backlight on, no picture) until disabled. Pick a ramoops region from the EFI memory map that 5.17 doesn't use, and only read it with pstore, not `/dev/mem`.
- 2026-12-03 **Reboot markers** (`patches/debug/s2mark.c`, plus a stub marker in `fdt.c`): the stub prints `Using DTB from command line` / `Exiting boot services...` (photo), then it hangs before `early_initcall`.
- 2026-12-03 **Root cause #1, TrustZone:** under Windows' UEFI the kernel runs **non-secure**. `tegra_init_early()` → `tegra_cpu_reset_handler_set()` writes the EVP CPU reset vector and `SB_CTRL` (secure-only) and faults before any console. Open-RT avoids this with Surface-specific `smp_ops`, chosen in `setup_arch()` by `of_machine_is_compatible("microsoft,surface-rt-efi" / "microsoft,surface-2")` (found by disassembling their `boot.efi`). Our patch skips the reset-handler setup on Surface machines; boot with `nosmp` until the firmware CPU-start method is ported.
- 2026-12-03 **Root cause #2, display clocks:** `clk-tegra114.c` `init_table` re-parents DISP1/DISP2 and DSIA/B-LP to PLL_P, so the efifb scanout tears (photo), then goes black. Patched out.
- 2026-12-03 **Root cause #3, backlight:** probing `pwm-tegra` resets the PWM and the backlight goes off. PWM + `pwm-backlight` are disabled in the DT for now (the firmware's brightness stays).
- 2026-12-03 **Root cause #4, PMC core domain:** everything (mmc, usb, sound, wifi pwrseq) waited on `/pmc@7000e400/core-domain`, which needs `core-supply`. Added `vdd_core` = Palmas SMPS457 (read back as 1.10 V), min 1.10 V so core DVFS can raise it but never lower it below the firmware's level.
- 2026-12-03 ✅ **7.4.0-rc5 boots to userspace.** Remaining: `clk_pll_wait_for_lock: Timed out waiting for pll pll_a lock` (no sound card), `WARNING clk.c:296 tegra_init_from_table`, no reboot (the PMC restart doesn't fire, so hangs need the power button), `nosmp`.
- 2026-12-03 Desktop: with only `efifb` (`/dev/fb0`) logind doesn't mark seat0 graphical and LightDM never starts X. Switched to `SYSFB_SIMPLEFB` + `DRM_SIMPLEDRM` (a real DRM device on the firmware framebuffer). ✅ LightDM + Xorg (`modesetting`, 1920x1080) on mainline. `rootdelay=15` back to `rootwait`.
- 2026-12-03 ✅ **4 CPUs.** Open-RT's Surface `smp_ops` (at `0xc0c005c8` in their image) implement the ACPI *parking protocol* with hard-coded mailboxes at `0x82001000 + n*4K`: check `cpu_id == ~0`, write `entry_point = __pa(secondary_startup)`, write `cpu_id`, then send a wakeup IPI. Re-implemented as `arch/arm/mach-tegra/platsmp-surface.c`, hooked via the machine's `.smp_init`. `nosmp` removed. Log: `smp: Brought up 1 node, 4 CPUs`.
