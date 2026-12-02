# Roadmap

## Upstream-ish base: libre-tegra (codeberg.org/libre-tegra)
- `linux` (branch `stable`): Linux 7.3.1 + experimental Tegra patches, `grate_defconfig` / `pmos.config`. Use this as the kernel base instead of vanilla mainline: it carries the grate host1x/GR3D work the Mesa driver needs.
- `mesa` (branch `grate-wip`): Gallium driver "grate", with **"grate: support Tegra114"** (Sep 2026). Possible OpenGL acceleration on the Surface 2. Experimental.
- `fusee-tools` / `fusee-launcher-new` / `tegrarcm`: RCM (USB recovery) tooling for T114. Worth checking whether the Surface 2 can enter RCM, which would make kernel testing unbrickable.
- `user-documentation`, `firmware`: reference material.

## Mainline kernel (next)
Goal: replace Open-RT's 5.17-next `boot.efi` with a current mainline kernel.

1. Diff Open-RT's Surface 2 tree against `next-20220217` to list out-of-tree patches (expected: Type Cover `i2c-cover`, DSI panel, WM8962 sound-card glue, EFI-stub `cmdline.txt` reader).
2. Boot without the stub patch: `CONFIG_CMDLINE="dtb=… root=/dev/mmcblk0p2 …"` + `CMDLINE_FORCE`; debug with `CONFIG_FB_EFI` + `earlycon=efifb` (no serial console on this device).
3. Forward-port the DT: `dtc -I dtb -O dts tegra114-microsoft-surface-2.dtb` → rebase on current `tegra114.dtsi`.
4. Enable Tegra114 DFLL + `tegra124-cpufreq` (upstream since 2025): add the DFLL node and CPU rail → CPU 1224 MHz → ~1.7 GHz.
5. Re-test: USB host, Type Cover, touch, Wi-Fi, audio, sensors, Landlock (then drop `DisableSandbox`).

Keep `boot-5.17.efi` + its modules on the ESP/rootfs as a fallback.

## Battery
- `tps65090-charger` DT node → AC online / charging status.
- Find the fuel gauge (not on any Tegra I²C bus as SBS/bq27xxx; check the HID sensor hub).

## GPU
- No 3D (Tegra114 GR3D undocumented). 2D via GR2D/host1x might be possible.
