#!/usr/bin/env bash
# Phase 3 entrypoint — see bench/ scripts once Phase 3 is implemented.
set -euo pipefail
ROOT="${OVERLAY_LAB_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
echo "bench: Phase 3 not fully wired yet. Looking for ${ROOT}/bench/run-kernel.sh"
if [[ -x "${ROOT}/bench/run-kernel.sh" ]]; then
  bash "${ROOT}/bench/run-kernel.sh"
else
  echo "Stub: implement Phase 3 benchmarks here." >&2
  exit 1
fi
