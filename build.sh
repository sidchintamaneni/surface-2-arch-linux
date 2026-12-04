#!/usr/bin/env bash
# Build a USB installer that puts Arch Linux ARM on a Microsoft Surface 2's internal storage.
#
# Runs on any x86_64/arm64 Linux box (tested on Ubuntu 24.04). Needs root only for
# installing build dependencies; the build itself is unprivileged except where noted.
#
# Inputs (downloaded automatically from the Open Surface RT file mirror unless present in ./downloads):
#   archlinux-surface2.img.xz                                  - Arch Linux ARM rootfs for Surface 2
#   surface-2-rpi-bookworm-bootfiles.zip                       - Surface 2 boot chain + Linux 5.17 kernel
#   rpi-bookworm-bootable-usb-winpe-installer-surface2.img.xz  - Open-RT WinPE installer (WinPE + RPi OS rootfs)
#
# Output:
#   out/arch-emmc.img                      - whole-disk image that gets written to the Surface 2's eMMC
#   out/surface2-arch-installer.img.xz     - flash this to a USB stick (balenaEtcher / dd)
set -euo pipefail

MIRROR="https://files.open-rt.party/Linux/Distro"
ARCH_XZ="archlinux-surface2.img.xz"
BOOT_ZIP="surface-2-rpi-bookworm-bootfiles.zip"
WINPE_XZ="rpi-bookworm-bootable-usb-winpe-installer-surface2.img.xz"
KVER="5.17.0-rc4-next-20220217-g21d89a4d51a7"

HERE="$(cd "$(dirname "$0")" && pwd)"
DL="$HERE/downloads"; WORK="$HERE/work"; OUT="$HERE/out"
mkdir -p "$DL" "$WORK" "$OUT"

log() { printf '\n\033[1;32m==> %s\033[0m\n' "$*"; }
# Print "start size" (in 512-byte sectors) of partition N from a GPT disk image (or just its first MiB).
gptpart() {
  python3 - "$1" "$2" <<'PY'
import struct, sys
b = open(sys.argv[1], 'rb').read(1048576); n = int(sys.argv[2])
h = b[512:1024]; assert h[:8] == b'EFI PART', 'not a GPT disk'
lba, cnt, sz = struct.unpack('<Q', h[72:80])[0], struct.unpack('<I', h[80:84])[0], struct.unpack('<I', h[84:88])[0]
e = b[lba*512 + (n-1)*sz : lba*512 + n*sz]
first, last = struct.unpack('<QQ', e[32:48])
print(first, last - first + 1)
PY
}
need() { for t in "$@"; do command -v "$t" >/dev/null || { echo "missing tool: $t"; MISSING=1; }; done; }

MISSING=0
need xz unzip curl sfdisk debugfs e2fsck mformat mcopy mdir ntfscat ntfsls readelf python3 dd truncate sha256sum hivexsh
if [ "$MISSING" = 1 ]; then
  echo "Install with (Debian/Ubuntu):  sudo apt install xz-utils unzip curl fdisk e2fsprogs mtools ntfs-3g binutils python3"
  exit 1
fi

# ---------------------------------------------------------------- downloads
for f in "$ARCH_XZ" "$BOOT_ZIP" "$WINPE_XZ"; do
  if [ ! -s "$DL/$f" ]; then log "Downloading $f"; curl -fL -o "$DL/$f.part" "$MIRROR/$f" && mv "$DL/$f.part" "$DL/$f"; fi
done
log "Checking archives"; xz -t "$DL/$ARCH_XZ"; xz -t "$DL/$WINPE_XZ"; unzip -tq "$DL/$BOOT_ZIP"

# ---------------------------------------------------------------- 1. Arch root filesystem
log "Extracting Arch Linux ARM root filesystem (partition 2 of $ARCH_XZ)"
xz -dc "$DL/$ARCH_XZ" > "$WORK/arch.img"
# Partition 2 of the Open-RT Arch image is the ext4 rootfs (partition 1 is a U-Boot FAT we don't use)
read -r P2START P2SIZE < <(gptpart "$WORK/arch.img" 2)
dd if="$WORK/arch.img" of="$WORK/root.img" bs=512 skip="$P2START" count="$P2SIZE" status=none
rm "$WORK/arch.img"
e2fsck -fn "$WORK/root.img" >/dev/null

# ---------------------------------------------------------------- 2. Surface 2 boot files
log "Unpacking Surface 2 boot chain"
rm -rf "$WORK/boot"; mkdir -p "$WORK/boot"; unzip -q "$DL/$BOOT_ZIP" -d "$WORK/boot"
BOOT="$WORK/boot/surface-2-rpi-bookworm-bootfiles"
[ -f "$BOOT/boot.efi" ] && [ -f "$BOOT/test.efi" ] && [ -f "$BOOT/efi/boot/bootarm.efi" ] || { echo "unexpected boot zip layout"; exit 1; }

# ---------------------------------------------------------------- 3. pieces from the Open-RT Raspberry Pi OS rootfs
log "Extracting WinPE + Raspberry Pi OS rootfs from $WINPE_XZ (needs ~30 GB free, takes 5-15 min)"
# Stream-decompress so we never hold the whole 16 GB image on disk.
( xz -dc "$DL/$WINPE_XZ" || true ) | head -c 1048576 > "$WORK/winpe-head.bin"
read -r W1S W1Z < <(gptpart "$WORK/winpe-head.bin" 1)
read -r W2S W2Z < <(gptpart "$WORK/winpe-head.bin" 2)
rm "$WORK/winpe-head.bin"
[ -n "$W1S" ] && [ -n "$W2S" ] || { echo "could not read WinPE installer partition table"; exit 1; }
( xz -dc -T0 "$DL/$WINPE_XZ" || true ) | dd of="$WORK/winpe_p1.img" bs=1M skip=$((W1S*512)) count=$((W1Z*512)) iflag=fullblock,skip_bytes,count_bytes conv=sparse status=none
( xz -dc -T0 "$DL/$WINPE_XZ" || true ) | dd of="$WORK/ntfs_p2.img" bs=1M skip=$((W2S*512)) count=$((W2Z*512)) iflag=fullblock,skip_bytes,count_bytes conv=sparse status=none
( ntfscat "$WORK/ntfs_p2.img" bookworm.img || true ) | head -c 1048576 > "$WORK/bw-head.bin"
read -r B2S B2Z < <(gptpart "$WORK/bw-head.bin" 2)
rm "$WORK/bw-head.bin"
[ -n "$B2S" ] || { echo "could not read bookworm.img partition table"; exit 1; }
( ntfscat "$WORK/ntfs_p2.img" bookworm.img || true ) | dd of="$WORK/rpi_root.img" bs=1M skip=$((B2S*512)) count=$((B2Z*512)) iflag=fullblock,skip_bytes,count_bytes conv=sparse status=none
rm "$WORK/ntfs_p2.img"

log "Collecting kernel modules, Wi-Fi firmware, wpa_supplicant and i2c-tools"
P="$WORK/payload"; rm -rf "$P"; mkdir -p "$P/usr/lib/modules" "$P/usr/lib/firmware/mrvl" "$P/opt/wpa/bin" "$P/opt/wpa/lib" "$P/usr/local/bin"
dbg() { debugfs -R "$1" "$WORK/rpi_root.img" 2>/dev/null; }
dbg "rdump /usr/lib/modules/$KVER $P/usr/lib/modules"
dbg "dump /usr/lib/firmware/mrvl/sd8797_uapsta.bin $P/usr/lib/firmware/mrvl/sd8797_uapsta.bin"
dbg "dump /usr/lib/firmware/regulatory.db-debian $P/usr/lib/firmware/regulatory.db"
dbg "dump /usr/lib/firmware/regulatory.db.p7s-debian $P/usr/lib/firmware/regulatory.db.p7s"
for b in /usr/sbin/wpa_supplicant /usr/bin/wpa_passphrase /usr/sbin/wpa_cli /usr/sbin/i2cdetect /usr/sbin/i2cdump /usr/sbin/i2cget; do
  dbg "dump $b $P/opt/wpa/bin/$(basename $b)"
done
chmod 755 "$P/opt/wpa/bin/"*
[ -s "$P/usr/lib/modules/$KVER/kernel/drivers/net/wireless/marvell/mwifiex/mwifiex_sdio.ko" ] || { echo "mwifiex module not found"; exit 1; }
[ -s "$P/usr/lib/firmware/mrvl/sd8797_uapsta.bin" ] || { echo "sd8797 firmware not found"; exit 1; }

# Copy every shared library the Debian binaries need, except glibc itself (Arch's newer glibc is backwards compatible).
python3 - "$WORK/rpi_root.img" "$P/opt/wpa" <<'EOF'
import subprocess, os, sys
img, base = sys.argv[1], sys.argv[2]
SKIP = {'libc.so.6','libm.so.6','ld-linux-armhf.so.3','libpthread.so.0','libdl.so.2','librt.so.1','libresolv.so.2'}
def needed(p):
    o = subprocess.run(['readelf','-d',p], capture_output=True, text=True).stdout
    return [l.split('[')[1].split(']')[0] for l in o.splitlines() if '(NEEDED)' in l]
def dump(src, dst):
    subprocess.run(['debugfs','-R',f'dump {src} {dst}',img], capture_output=True)
    return os.path.exists(dst) and os.path.getsize(dst) > 0
todo = [n for b in os.listdir(f'{base}/bin') for n in needed(f'{base}/bin/{b}')]
seen = set()
while todo:
    n = todo.pop()
    if n in SKIP or n in seen: continue
    seen.add(n); dst = f'{base}/lib/{n}'
    ok = dump(f'/usr/lib/arm-linux-gnueabihf/{n}', dst)
    if not ok:  # resolve a symlink
        st = subprocess.run(['debugfs','-R',f'stat /usr/lib/arm-linux-gnueabihf/{n}',img], capture_output=True, text=True).stdout
        tgt = [l.split('"')[1] for l in st.splitlines() if 'Fast link dest' in l]
        ok = bool(tgt) and dump(f'/usr/lib/arm-linux-gnueabihf/{tgt[0]}', dst)
    if not ok: sys.exit(f'library not found: {n}')
    todo += needed(dst)
print('bundled libraries:', ' '.join(sorted(seen)))
EOF
rm "$WORK/rpi_root.img"
for t in i2cdetect i2cdump i2cget; do printf '#!/bin/sh\nLD_LIBRARY_PATH=/opt/wpa/lib exec /opt/wpa/bin/%s "$@"\n' "$t" > "$P/usr/local/bin/$t"; done

# Our own config files / scripts
cp -a "$HERE/overlay/." "$P/"
# kswitch + boot menu files (safe kernel testing with a one-boot TEST entry)
mkdir -p "$P/usr/local/share/kswitch"
install -m755 "$HERE/kernel/kswitch" "$P/usr/local/bin/kswitch"
"$HERE/kernel/make-bootmenu.sh" "$BOOT/test.efi" "$BOOT/efi/microsoft/boot/bcd" "$P/usr/local/share/kswitch" >/dev/null
chmod 755 "$P/usr/local/bin/"*
find "$P/etc" -type f -exec chmod 644 {} +

# ---------------------------------------------------------------- 4. inject payload into the Arch rootfs
log "Writing payload into the Arch root filesystem"
python3 - "$P" > "$WORK/debugfs.cmds" <<'EOF'
import os, sys
R = sys.argv[1]
dirs = sorted({os.path.relpath(d, R) for d, _, _ in os.walk(R)} - {'.'}, key=lambda x: x.count('/'))
out = [f'mkdir /{d}' for d in dirs]
for d, _, fs in os.walk(R):
    for f in fs:
        src = os.path.join(d, f); rel = '/' + os.path.relpath(src, R)
        mode = os.stat(src).st_mode & 0o7777
        out += [f'rm {rel}', f'write {src} {rel}', f'sif {rel} mode 0{(0o100000 | mode):o}', f'sif {rel} uid 0', f'sif {rel} gid 0']
for d in dirs:
    out += [f'sif /{d} mode 040755', f'sif /{d} uid 0', f'sif /{d} gid 0']
for svc in ('wifi-start.service', 'grow-root.service'):
    out.append(f'symlink /etc/systemd/system/multi-user.target.wants/{svc} /etc/systemd/system/{svc}')
print('\n'.join(out))
EOF
debugfs -w -f "$WORK/debugfs.cmds" "$WORK/root.img" >/dev/null 2>&1
e2fsck -fn "$WORK/root.img"
# spot-check
debugfs -R "dump /usr/local/bin/wifi-connect $WORK/chk" "$WORK/root.img" 2>/dev/null; cmp "$WORK/chk" "$HERE/overlay/usr/local/bin/wifi-connect"; rm "$WORK/chk"

# ---------------------------------------------------------------- 5. EFI system partition with the Surface 2 boot chain
# Firmware -> efi/boot/bootarm.efi (Microsoft bootmgr) -> efi/microsoft/boot/bcd -> \test.efi -> \boot.efi (Linux 5.17, reads \cmdline.txt)
log "Building EFI system partition"
truncate -s 0 "$WORK/esp.img"; truncate -s 256M "$WORK/esp.img"
mformat -i "$WORK/esp.img" -F -v SYSTEM -H 2048 ::
(cd "$BOOT" && mcopy -s -i "$WORK/esp.img" efi boot.efi test.efi tegra114-microsoft-surface-2.dtb ::/)
mcopy -i "$WORK/esp.img" "$BOOT/efi/boot/bootarm.efi" ::/efi/microsoft/boot/bootmgfw.efi
# boot menu from day one: default "Arch Linux" + a one-boot "TEST kernel" entry (see kernel/kswitch)
mcopy -i "$WORK/esp.img" "$BOOT/boot.efi" ::/boot-5.17.efi
mcopy -i "$WORK/esp.img" "$BOOT/efi/microsoft/boot/bcd" ::/efi/microsoft/boot/bcd.orig
mcopy -o -i "$WORK/esp.img" "$P/usr/local/share/kswitch/bcd.menu" ::/efi/microsoft/boot/bcd
mcopy -i "$WORK/esp.img" "$P/usr/local/share/kswitch/test-try.efi" ::/test-try.efi
for f in bcd.LOG bcd.LOG1 bcd.LOG2; do mdel -i "$WORK/esp.img" ::/efi/microsoft/boot/$f 2>/dev/null || true; done
printf 'dtb=tegra114-microsoft-surface-2.dtb root=/dev/mmcblk0p2 rootwait rw console=tty1 cpuidle.off=1\n' > "$WORK/cmdline.txt"
mcopy -i "$WORK/esp.img" "$WORK/cmdline.txt" ::/cmdline.txt

# ---------------------------------------------------------------- 6. whole-eMMC image
log "Assembling out/arch-emmc.img"
RS=$(( $(stat -c %s "$WORK/root.img") / 512 ))
truncate -s 0 "$OUT/arch-emmc.img"; truncate -s $(( (526336 + RS + 2048) * 512 )) "$OUT/arch-emmc.img"
printf 'label: gpt\nunit: sectors\n\nstart=2048, size=524288, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B, name="EFI system partition"\nstart=526336, size=%s, type=0FC63DAF-8483-4772-8E79-3D69D8477DE4, name="ArchLinux"\n' "$RS" \
  | sfdisk --no-reread "$OUT/arch-emmc.img" >/dev/null
dd if="$WORK/esp.img"  of="$OUT/arch-emmc.img" bs=512 seek=2048   conv=notrunc status=none
dd if="$WORK/root.img" of="$OUT/arch-emmc.img" bs=512 seek=526336 conv=notrunc status=none
rm "$WORK/esp.img" "$WORK/root.img"

# ---------------------------------------------------------------- 7. WinPE USB installer
log "Building WinPE USB installer"
rm -rf "$WORK/pe"; mkdir -p "$WORK/pe"
mcopy -s -n -i "$WORK/winpe_p1.img" ::/* "$WORK/pe/"
rm "$WORK/winpe_p1.img"
sed 's/$/\r/' "$HERE/winpe/go.bat" > "$WORK/pe/CustomPE/go.bat"
sed 's/$/\r/' "$HERE/winpe/fix.bat" > "$WORK/pe/CustomPE/fix.bat"
python3 - "$WORK/pe/CustomPE/CustomPE.cmd" <<'EOF'
import sys
p = sys.argv[1]; s = open(p, 'rb').read().decode('latin1')
if 'type:  fix' not in s:
    s = s.replace('REM ====== Do Stuff Here ======',
                  'REM ====== Do Stuff Here ======\r\n'
                  'echo  Tablet won\'t boot after a kernel test? Type:  fix   (keeps all your files)\r\n'
                  'echo  Fresh install of Arch Linux (ERASES everything)? Type:  go\r\necho.', 1)
open(p, 'wb').write(s.encode('latin1'))
EOF
FATSZ_MB=$(( ($(stat -c %s "$OUT/arch-emmc.img") + $(du -sb "$WORK/pe" | cut -f1)) / 1048576 + 300 ))
truncate -s 0 "$WORK/fat.img"; truncate -s "${FATSZ_MB}M" "$WORK/fat.img"
mformat -i "$WORK/fat.img" -F -v ARCHINST -H 2048 ::
mcopy -s -i "$WORK/fat.img" "$WORK"/pe/* ::/
mcopy -i "$WORK/fat.img" "$OUT/arch-emmc.img" ::/arch-emmc.img
FS=$(( $(stat -c %s "$WORK/fat.img") / 512 ))
truncate -s 0 "$WORK/installer.img"; truncate -s $(( (2048 + FS + 2048) * 512 )) "$WORK/installer.img"
printf 'label: gpt\nunit: sectors\n\nstart=2048, size=%s, type=EBD0A0A2-B9E5-4433-87C0-68B6B72699C7, name="Basic data partition"\n' "$FS" \
  | sfdisk --no-reread "$WORK/installer.img" >/dev/null
dd if="$WORK/fat.img" of="$WORK/installer.img" bs=512 seek=2048 conv=notrunc status=none
rm -rf "$WORK/fat.img" "$WORK/pe"

log "Compressing"
xz -T0 -1 -c "$WORK/installer.img" > "$OUT/surface2-arch-installer.img.xz"
rm "$WORK/installer.img"
(cd "$OUT" && sha256sum arch-emmc.img surface2-arch-installer.img.xz | tee SHA256SUMS)
log "Done. Flash out/surface2-arch-installer.img.xz to a USB stick (balenaEtcher, or: xz -dc ... | sudo dd of=/dev/sdX bs=4M)."
