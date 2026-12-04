#!/bin/bash
# Build the Surface 2 boot-menu files from Open-RT's test.efi and BCD:
#   make-bootmenu.sh <test.efi> <bcd> <outdir>
# Outputs:
#   test-try.efi  copy of test.efi that loads \btry.efi instead of \boot.efi (signature dropped, PE checksum fixed)
#                 the TEST entry has nointegritychecks (16000048) because the copy is unsigned
#   bcd.menu      BCD with two entries: "Arch Linux" (default, \test.efi) and a TEST entry (\test-try.efi), 5 s timeout
#   bcd.try       same + a one-time bootsequence pointing at the TEST entry (cleared by bootmgr when it boots)
# Needs: hivexsh (libhivex-bin), python3.
set -euo pipefail
T=${1:?test.efi}; B=${2:?bcd}; O=$(mkdir -p "${3:?outdir}" && cd "$3" && pwd)
python3 - "$T" "$O/test-try.efi" <<'PY'
import sys
d = open(sys.argv[1], 'rb').read()
a, b = '\\boot.efi'.encode('utf-16-le'), '\\btry.efi'.encode('utf-16-le')
assert d.count(a) >= 1, 'test.efi does not reference \\boot.efi'
d = bytearray(d.replace(a, b))
# test.efi is test-signed; the edit breaks that signature, so drop it (the TEST entry gets
# nointegritychecks instead). Security directory = data directory #4 (file offset + size).
pe = int.from_bytes(d[0x3c:0x40], 'little')
magic = int.from_bytes(d[pe+24:pe+26], 'little')
dd = pe + 24 + (96 if magic == 0x10b else 112) + 4 * 8
soff = int.from_bytes(d[dd:dd+4], 'little')
if soff:
    del d[soff:]
    d[dd:dd+8] = bytes(8)
n = len(d)
# Fix the PE checksum: Microsoft's boot manager refuses a mismatch (status 0xc0000221)
off = int.from_bytes(d[0x3c:0x40], 'little') + 4 + 20 + 64
d[off:off+4] = bytes(4)
buf = d + (b'\0' if n % 2 else b'')
c = 0
for i in range(0, len(buf), 2):
    c += buf[i] | (buf[i+1] << 8)
    c = (c & 0xffff) + (c >> 16)
c = ((c & 0xffff) + (c >> 16)) & 0xffff
d[off:off+4] = (c + n).to_bytes(4, 'little')
open(sys.argv[2], 'wb').write(bytes(d))
PY
G='{c0ffee02-5ade-4a2b-9e57-5ec0d2a7b0e1}'; GOOD='{7619dcc9-fafe-11d9-b411-000476eba25f}'; BM='{9dea862c-5cdd-4e70-acc1-f32b344d4795}'
u16()   { python3 -c "import sys;print(','.join('%02x'%x for x in (sys.argv[1]+'\0').encode('utf-16-le')))" "$1"; }
multi() { python3 -c "import sys;print(','.join('%02x'%x for x in ('\0'.join(sys.argv[1:])+'\0\0').encode('utf-16-le')))" "$@"; }
DEV=$(printf 'cd \\Objects\\%s\\Elements\\11000001\nlsval\n' "$GOOD" | hivexsh "$B" | sed -n "s/.*hex(3):\\(.*\\)/\\1/p" | tr -d ' \n')
[ -n "$DEV" ] || { echo "could not read the device element of $GOOD"; exit 1; }
gen() {  # $1 out, $2 = 1 to arm the one-time boot
cp "$B" "$1"
{
echo "cd \\Objects"; echo "add $G"; echo "cd $G"
echo "add Description"; echo "cd Description"; echo "setval 1"; echo "Type"; echo "dword:0x1020000a"; echo "cd .."
echo "add Elements"; echo "cd Elements"
for kv in "11000001|hex:3:$DEV" "12000002|hex:1:$(u16 '\test-try.efi')" "12000004|hex:1:$(u16 'Arch Linux - TEST kernel (one boot only)')" \
          "12000005|hex:1:$(u16 en-US)" "14000006|hex:7:$(multi '{7ea2e1ac-2e61-4728-aaa3-896d9d0a9f0e}')" "16000048|hex:3:01" "16000049|hex:3:01" "16000060|hex:3:01"; do
	echo "add ${kv%%|*}"; echo "cd ${kv%%|*}"; echo "setval 1"; echo "Element"; echo "${kv#*|}"; echo "cd .."
done
echo "cd \\Objects\\$GOOD\\Elements\\12000004"; echo "setval 1"; echo "Element"; echo "hex:1:$(u16 'Arch Linux')"
echo "cd \\Objects\\$BM\\Elements\\24000001"; echo "setval 1"; echo "Element"; echo "hex:7:$(multi $GOOD $G)"
echo "cd \\Objects\\$BM\\Elements\\25000004"; echo "setval 1"; echo "Element"; echo "hex:3:05"
[ "$2" = 1 ] && { echo "cd \\Objects\\$BM\\Elements"; echo "add 24000002"; echo "cd 24000002"; echo "setval 1"; echo "Element"; echo "hex:7:$(multi $G)"; }
echo "commit"
} | hivexsh -w "$1" >/dev/null
}
gen "$O/bcd.menu" 0; gen "$O/bcd.try" 1
echo "boot menu files in $O"
