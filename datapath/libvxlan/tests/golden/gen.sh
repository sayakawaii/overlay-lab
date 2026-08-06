#!/usr/bin/env bash
# Regenerate golden_frames.h from captures/verify-vxlan.pcap (real bytes only).
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/../../../.." && pwd)"
PCAP="${ROOT}/captures/verify-vxlan.pcap"
OUT="$(cd "$(dirname "$0")" && pwd)"

python3 - "$PCAP" "$OUT" <<'PY'
import subprocess, sys, pathlib
pcap, outdir = sys.argv[1], pathlib.Path(sys.argv[2])

def frame_hex(n):
    p = subprocess.run(['tshark','-r',pcap,'-Y',f'frame.number=={n}','-x'],
                       capture_output=True, text=True, check=True)
    hexbytes=[]
    for line in p.stdout.splitlines():
        if len(line)>=6 and all(c in '0123456789abcdefABCDEF' for c in line[:4]) and line[4]==' ':
            parts=line[6:].split('  ')[0].split()
            for x in parts:
                if len(x)==2 and all(c in '0123456789abcdefABCDEF' for c in x):
                    hexbytes.append(int(x,16))
                else:
                    break
    return bytes(hexbytes)

info=subprocess.check_output(
    ['tshark','-r',pcap,'-T','fields','-e','frame.number','-e','frame.len','-e','vxlan.vni'],
    text=True)
c100=[]; c200=[]
for line in info.strip().splitlines():
    parts=line.split('\t')
    if len(parts)<3 or not parts[2]:
        continue
    n, ln, vni = int(parts[0]), int(parts[1]), int(parts[2])
    if vni == 100 and ln >= 140:
        c100.append(n)
    if vni == 200 and ln >= 140:
        c200.append(n)
if not c100 or not c200:
    sys.exit('need VNI 100 and 200 frames in pcap — run make verify first')
f100 = frame_hex(c100[0])
f200 = frame_hex(c200[0])
(outdir / 'frame_vni100.bin').write_bytes(f100)
(outdir / 'frame_vni200.bin').write_bytes(f200)

def arr(name, b):
    lines = []
    for i in range(0, len(b), 12):
        lines.append('    ' + ', '.join(f'0x{x:02x}' for x in b[i:i+12]) + ',')
    body = '\n'.join(lines)
    return (
        f'static const uint8_t {name}[] = {{\n{body}\n}};\n'
        f'static const size_t {name}_LEN = sizeof({name});\n'
    )

hdr = (
    '#ifndef GOLDEN_FRAMES_H\n#define GOLDEN_FRAMES_H\n'
    '#include <stdint.h>\n#include <stddef.h>\n\n'
    + arr('GOLDEN_VNI100', f100) + '\n' + arr('GOLDEN_VNI200', f200) + '\n#endif\n'
)
(outdir / 'golden_frames.h').write_text(hdr)
print(f'wrote {len(f100)}+{len(f200)} bytes from {pcap}')
PY
