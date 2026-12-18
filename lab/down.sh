#!/usr/bin/env bash
# Tear down overlay-lab resources (idempotent).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "${SCRIPT_DIR}/scripts/common.sh"
need_root "$@"
ensure_ovs
need_cmd python3

TOPO_PY="${ROOT}/lab/scripts/topo.py"
[[ -f "${TOPOLOGY}" ]] || die "missing ${TOPOLOGY}"

echo "==> destroying workload netns / veths"
while read -r name host ip mac vni tenant; do
  [[ -z "${name:-}" ]] && continue
  ip netns del "ns-${name}" 2>/dev/null || true
  ip link del "${name}-br" 2>/dev/null || true
done < <(python3 "${TOPO_PY}" "${TOPOLOGY}" workloads)

echo "==> destroying OvS bridges / ports"
while read -r br; do
  [[ -z "${br:-}" ]] && continue
  ovs-vsctl --if-exists del-br "${br}"
done < <(python3 "${TOPO_PY}" "${TOPOLOGY}" bridges)

# Extra safety for leftover lab bridges
for br in br-h1 br-h2 br-underlay; do
  ovs-vsctl --if-exists del-br "${br}"
done

echo "==> destroying leftover underlay interfaces"
for ifc in vtep-h1 vtep-h2 vfwd-t-h1 vfwd-t-h2 vfwd-u-h1 vfwd-u-h2; do
  ip link del "${ifc}" 2>/dev/null || true
done
for br in br-underlay br-t-h1 br-t-h2; do
  ip link del "${br}" 2>/dev/null || true
done
pkill -f 'datapath/vxlanfwd/vxlanfwd' 2>/dev/null || true
rm -f /run/overlay-lab/vxlanfwd-*.pid 2>/dev/null || true

# Clean any leftover ns from previous runs
while read -r ns; do
  [[ -z "${ns:-}" ]] && continue
  ip netns del "${ns}" 2>/dev/null || true
done < <(python3 "${TOPO_PY}" "${TOPOLOGY}" netns-list)

rm -rf "${RUNTIME_DIR}"
mkdir -p "${RUNTIME_DIR}"

echo "==> post-down check"
echo "netns:"
ip netns list || true
echo "ovs:"
ovs-vsctl show || true
echo "down: OK"
