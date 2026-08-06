#!/usr/bin/env bash
# Refresh the results section of docs/benchmarks.md from latest CSVs.
set -euo pipefail
ROOT="${OVERLAY_LAB_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
RAW="${ROOT}/bench/raw"
DOC="${ROOT}/docs/benchmarks.md"

KERNEL_CSV="${RAW}/kernel-latest.csv"
DPDK_CSV="${RAW}/dpdk-softpmd-latest.csv"

ENV_BLOCK="$(cat <<EOF
## Environment (this run)

\`\`\`
$(uname -a)
$(grep -m1 'model name' /proc/cpuinfo)
nproc=$(nproc)
MemTotal=$(awk '/MemTotal/{print $2}' /proc/meminfo) kB
$(ovs-vsctl --version | head -1)
HugePages_Total=$(awk '/HugePages_Total/{print $2}' /proc/meminfo)
\`\`\`

**Label:** WSL2 software path. Numbers are **not** hardware-accelerated NIC/DPU offload.
EOF
)"

RESULTS=""
if [[ -f "${KERNEL_CSV}" ]]; then
  RESULTS+="
### Kernel OvS datapath

\`\`\`
$(cat "${KERNEL_CSV}")
\`\`\`
"
fi
if [[ -f "${DPDK_CSV}" ]]; then
  RESULTS+="
### OVS-DPDK software-PMD probe

\`\`\`
$(cat "${DPDK_CSV}")
\`\`\`
"
fi

FLAME=""
LATEST_FLAME="$(ls -td "${RAW}"/kernel-*/flame-ascii.txt 2>/dev/null | head -1 || true)"
if [[ -n "${LATEST_FLAME}" ]]; then
  FLAME="
### Flame / stack sample (kernel path)

\`\`\`
$(head -n 40 "${LATEST_FLAME}")
\`\`\`
"
fi

cat > "${DOC}" <<EOF
# Benchmarks

${ENV_BLOCK}

## Results

${RESULTS}

${FLAME}

## Method

1. \`make up\` brings the multi-tenant VXLAN lab.
2. \`bench/run-kernel.sh\` measures TCP throughput (\`iperf3\`), TCP_RR latency (\`netperf\`), CPU (\`mpstat\`), and \`perf\` stacks while traffic crosses VXLAN.
3. \`bench/run-dpdk-softpmd.sh\` attempts \`openvswitch-switch-dpdk\` + hugepages + \`dpdk-init=try\`. On WSL2 this often stops at init or af_packet — failure is recorded, not disguised.

## Hardware target (Phase 3b — cloud/bare metal later)

| Use | Spec |
|---|---|
| Minimum credible compare | 4 vCPU, 8 GB RAM, 30 GB disk, Ubuntu 22.04/24.04 |
| Recommended | 8 vCPU, 16 GB RAM, pinned CPUs |
| Better | Two identical hosts + underlay NIC path |
| Hugepages | ≥ 1024 × 2 MB |
| NIC | virtio or SR-IOV/vfio when available; always label the datapath |

When a cloud host is available, re-run the same scripts and add a **cloud** column. Never relabel software-PMD numbers as hardware acceleration.

## Reproduce

\`\`\`bash
make up
make bench
\`\`\`
EOF

echo "updated ${DOC}"
