#!/usr/bin/env bash
# Start observation console (needs privileges for netns ping + pcap).
set -euo pipefail
ROOT="${OVERLAY_LAB_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
BIN="${ROOT}/server/overlay-lab-server"
WEB_DIST="${ROOT}/web/dist"

if [[ ! -x "${BIN}" ]]; then
  echo "server binary missing; run: make build-server" >&2
  exit 1
fi

STATIC_ARGS=()
if [[ -d "${WEB_DIST}" ]]; then
  STATIC_ARGS=(-static "${WEB_DIST}")
else
  echo "web dist missing; API-only mode (run make build-web for UI)"
fi

run() {
  exec "${BIN}" -addr :8080 -root "${ROOT}" "${STATIC_ARGS[@]}"
}

if [[ "${EUID}" -ne 0 ]]; then
  exec sudo -E OVERLAY_LAB_ROOT="${ROOT}" bash "$0" "$@"
fi
run
