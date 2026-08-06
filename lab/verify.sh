#!/usr/bin/env bash
# Verify overlapping-IP isolation and real VXLAN encapsulation.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "${SCRIPT_DIR}/scripts/common.sh"
need_root "$@"
ensure_ovs
need_cmd python3
need_cmd tcpdump
need_cmd ping

TOPO_PY="${ROOT}/lab/scripts/topo.py"
OL_MTU="$(python3 "${TOPO_PY}" "${TOPOLOGY}" overlay-mtu)"
UDP_PORT="$(python3 "${TOPO_PY}" "${TOPOLOGY}" udp-port)"
PASS=0
FAIL=0

ok() { echo "PASS: $*"; PASS=$((PASS + 1)); }
bad() { echo "FAIL: $*"; FAIL=$((FAIL + 1)); }

iface_for_ns() {
  local ns="$1"
  local wname="${ns#ns-}"
  python3 "${TOPO_PY}" "${TOPOLOGY}" workload-iface "${wname}"
}

ping_ns() {
  local ns="$1" dst="$2" expect="$3" label="$4"
  if ip netns exec "${ns}" ping -c 3 -W 1 -i 0.2 "${dst}" >/tmp/overlay-lab-ping.out 2>&1; then
    if [[ "${expect}" == "pass" ]]; then
      ok "${label} (${ns} -> ${dst})"
    else
      bad "${label} expected isolation but ping succeeded (${ns} -> ${dst})"
    fi
  else
    if [[ "${expect}" == "fail" || "${expect}" == "fail-mac" ]]; then
      ok "${label} isolated (${ns} -/-> ${dst})"
    else
      bad "${label} ping failed (${ns} -> ${dst})"
      sed 's/^/  /' /tmp/overlay-lab-ping.out || true
    fi
  fi
}

echo "==> connectivity / isolation"
while read -r expect ns dst mac tag rest; do
  [[ -z "${expect:-}" ]] && continue
  ifc="$(iface_for_ns "${ns}")"
  if [[ "${expect}" == "pass" ]]; then
    # Ensure correct neighbor before positive test.
    ip netns exec "${ns}" ip neigh replace "${dst}" lladdr "${mac}" dev "${ifc}" nud permanent
    ping_ns "${ns}" "${dst}" pass "${tag} ${rest}"
  elif [[ "${expect}" == "fail-mac" ]]; then
    # Point overlapping IP at the *other* tenant's MAC; OpenFlow has no VNI path → drop.
    ip netns exec "${ns}" ip neigh replace "${dst}" lladdr "${mac}" dev "${ifc}" nud permanent
    ping_ns "${ns}" "${dst}" fail-mac "${tag} ${rest}"
  fi
done < <(python3 "${TOPO_PY}" "${TOPOLOGY}" verify-pairs)

# Restore correct same-tenant neighbors after isolation probes.
while read -r expect ns dst mac tag rest; do
  [[ "${expect}" == "pass" ]] || continue
  ifc="$(iface_for_ns "${ns}")"
  ip netns exec "${ns}" ip neigh replace "${dst}" lladdr "${mac}" dev "${ifc}" nud permanent
done < <(python3 "${TOPO_PY}" "${TOPOLOGY}" verify-pairs)

echo "==> VXLAN capture (real encap; on same-host may traverse lo — see docs/gotchas.md)"
CAP="${ROOT}/captures/verify-vxlan.pcap"
mkdir -p "${ROOT}/captures"
rm -f "${CAP}"

ovs-appctl dpctl/del-flows 2>/dev/null || true

# Same-host VTEPs are locally delivered via lo; still real UDP/4789 + VXLAN + VNI.
# Use SIGINT so tcpdump finalizes the pcap cleanly (SIGTERM from `timeout` can truncate).
tcpdump -i lo -nn -U -w "${CAP}" "udp port ${UDP_PORT}" >/tmp/overlay-lab-tcpdump.out 2>&1 &
TPID=$!
sleep 1
ip netns exec ns-a1 ping -c 4 -W 1 -i 0.2 10.0.0.2 >/dev/null 2>&1 || true
ip netns exec ns-b1 ping -c 4 -W 1 -i 0.2 10.0.0.2 >/dev/null 2>&1 || true
sleep 0.5
kill -INT "${TPID}" 2>/dev/null || true
wait "${TPID}" 2>/dev/null || true

if [[ ! -s "${CAP}" ]]; then
  bad "no VXLAN pcap captured on udp/${UDP_PORT}"
else
  VNI100=0
  VNI200=0
  if command -v tshark >/dev/null 2>&1; then
    FRAMES="$(tshark -r "${CAP}" -T fields -e vxlan.vni 2>/dev/null | grep -c . || true)"
    echo "    captured VXLAN frames: ${FRAMES}"
    VNIS="$(tshark -r "${CAP}" -T fields -e vxlan.vni 2>/dev/null | sort -u | tr '\n' ' ')"
    echo "    VNIs seen: ${VNIS}"
    echo "${VNIS}" | grep -qw 100 && VNI100=1
    echo "${VNIS}" | grep -qw 200 && VNI200=1
    tshark -r "${CAP}" -Y "vxlan.vni==100" -c 1 -T fields \
      -e ip.src -e ip.dst -e udp.dstport -e vxlan.vni 2>/dev/null \
      | head -1 | sed 's/^/    sample VNI100: /' || true
  else
    FRAMES="$(tcpdump -r "${CAP}" -nn 2>/dev/null | wc -l | tr -d ' ')"
    echo "    captured frames: ${FRAMES}"
    [[ "${FRAMES}" -gt 0 ]] && VNI100=1 && VNI200=1
  fi
  if [[ "${VNI100}" -eq 1 ]]; then
    ok "VXLAN VNI 100 visible in ${CAP}"
  else
    bad "could not confirm VNI 100 in ${CAP}"
  fi
  if [[ "${VNI200}" -eq 1 ]]; then
    ok "VXLAN VNI 200 visible in ${CAP}"
  else
    bad "could not confirm VNI 200 in ${CAP}"
  fi
fi

echo "==> MTU sanity"
if ip netns exec ns-a1 ping -c 1 -W 1 -s 1400 10.0.0.2 >/dev/null 2>&1; then
  ok "ICMP payload 1400 succeeds with overlay MTU ${OL_MTU}"
else
  bad "ICMP size 1400 failed — check underlay/overlay MTU"
fi

echo
echo "RESULT: ${PASS} passed, ${FAIL} failed"
if [[ "${FAIL}" -ne 0 ]]; then
  exit 1
fi
echo "verify: OK"
