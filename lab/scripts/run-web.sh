#!/usr/bin/env bash
# Placeholder until Phase 2 wires the console.
set -euo pipefail
ROOT="${OVERLAY_LAB_ROOT:-$(cd "$(dirname "$0")/../.." && pwd)}"
BIN="${ROOT}/server/overlay-lab-server"
WEB_DIST="${ROOT}/web/dist"

if [[ ! -x "${BIN}" ]]; then
  echo "server binary missing; run: make build-server" >&2
  exit 1
fi

if [[ ! -d "${WEB_DIST}" ]]; then
  echo "web dist missing; run: make build-web (Phase 2)" >&2
  echo "Starting API-only on :8080..."
  exec "${BIN}" -addr :8080 -static ""
fi

exec "${BIN}" -addr :8080 -static "${WEB_DIST}"
