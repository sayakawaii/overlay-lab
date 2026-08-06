#!/usr/bin/env bash
# Phase 3 entry — kernel datapath now; DPDK software-PMD when available.
set -euo pipefail
ROOT="${OVERLAY_LAB_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
export OVERLAY_LAB_ROOT="${ROOT}"

echo "==> ensuring lab is up"
bash "${ROOT}/lab/up.sh"

echo "==> kernel datapath benchmarks"
bash "${ROOT}/bench/run-kernel.sh"

if [[ -x "${ROOT}/bench/run-dpdk-softpmd.sh" ]]; then
  echo "==> DPDK software-PMD attempt"
  bash "${ROOT}/bench/run-dpdk-softpmd.sh" || {
    echo "WARN: DPDK software-PMD path failed (expected on some WSL2 setups); see docs/benchmarks.md"
  }
fi

echo "==> writing summary into docs/benchmarks.md extras"
bash "${ROOT}/bench/summarize.sh" || true
echo "bench: done"
