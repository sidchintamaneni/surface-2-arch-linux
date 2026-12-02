#!/bin/bash
# Surface 2 Arch health check. Run as root on the tablet. Read-only: changes nothing.
sec() { printf '\n===== %s =====\n' "$*"; }
sec system;   uname -a; cat /etc/os-release 2>/dev/null | head -2; uptime; date; timedatectl 2>/dev/null | head -6
sec storage;  lsblk -o NAME,SIZE,FSTYPE,MOUNTPOINT 2>/dev/null; df -h /; cat /var/log/grow-root.log 2>/dev/null | tail -5
sec network;  ip -br addr; ip route; cat /etc/resolv.conf 2>/dev/null | grep -v '^#'; ping -c2 -W3 archlinux.org 2>&1 | tail -2
sec wifi;     iw dev 2>/dev/null || ls /sys/class/net; cat /proc/net/wireless 2>/dev/null
sec services; systemctl --failed --no-legend; systemctl is-enabled wifi-start grow-root sshd systemd-networkd 2>&1 | paste -sd' '
sec cpu;      nproc; cat /sys/devices/system/cpu/cpu*/cpufreq/scaling_cur_freq 2>/dev/null | paste -sd' '; cat /sys/devices/system/cpu/cpufreq/policy0/scaling_available_governors 2>/dev/null
sec thermal;  for z in /sys/class/thermal/thermal_zone*; do echo "$(cat $z/type 2>/dev/null) $(cat $z/temp 2>/dev/null)"; done
sec power;    ls -l /sys/class/power_supply/ 2>&1; for p in /sys/class/power_supply/*; do echo "-- $p"; cat $p/uevent 2>/dev/null; done
sec hwmon;    for h in /sys/class/hwmon/hwmon*; do echo "$h $(cat $h/name 2>/dev/null)"; done
sec i2c-devices; for d in /sys/bus/i2c/devices/*; do printf '%s  name=%s  driver=%s  of=%s\n' "$(basename $d)" "$(cat $d/name 2>/dev/null)" "$(basename "$(readlink $d/driver 2>/dev/null)" 2>/dev/null)" "$(cat $d/of_node/compatible 2>/dev/null | tr '\0' ' ')"; done
sec i2c-adapters; for a in /sys/class/i2c-adapter/i2c-*; do echo "$(basename $a): $(cat $a/name) $(cat $a/of_node/name 2>/dev/null) $(readlink -f $a/of_node 2>/dev/null | sed 's|.*/base||')"; done
sec i2cdetect
if command -v i2cdetect >/dev/null; then
  for a in /sys/class/i2c-adapter/i2c-*; do n=${a##*-}; echo "-- bus $n ($(cat $a/name))"; timeout 20 i2cdetect -y -r "$n" 2>&1; done
else echo "i2cdetect not found"; fi
sec input;    grep -E '^(N|H):' /proc/bus/input/devices
sec usb;      ls /sys/bus/usb/devices/ 2>&1; dmesg | grep -iE 'usb|ehci|tegra-phy' | tail -15
sec modules;  lsmod | head -40
sec dmesg-errors; dmesg --level=err,warn 2>/dev/null | tail -60
sec dt;       cat /proc/device-tree/model 2>/dev/null; echo; cat /proc/cmdline
sec pacman;   pacman -Q 2>/dev/null | wc -l; ls /etc/pacman.d/gnupg 2>&1 | head -3
sec done
