#!/usr/bin/env bash
# Shared helpers for lab scripts.
set -euo pipefail

ROOT="${OVERLAY_LAB_ROOT:-$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)}"
TOPOLOGY="${ROOT}/lab/topology.yaml"
RUNTIME_DIR="${ROOT}/lab/.runtime"

die() { echo "ERROR: $*" >&2; exit 1; }

need_root() {
  if [[ "${EUID}" -ne 0 ]]; then
    exec sudo -E OVERLAY_LAB_ROOT="${ROOT}" bash "$0" "$@"
  fi
}

need_cmd() {
  command -v "$1" >/dev/null 2>&1 || die "missing command: $1"
}

ensure_ovs() {
  need_cmd ovs-vsctl
  need_cmd ovs-ofctl
  if ! ovs-vsctl show >/dev/null 2>&1; then
    systemctl start openvswitch-switch 2>/dev/null || service openvswitch-switch start 2>/dev/null || true
  fi
  ovs-vsctl show >/dev/null || die "ovs-vswitchd / ovsdb not reachable"
}

mkdir -p "${RUNTIME_DIR}"
