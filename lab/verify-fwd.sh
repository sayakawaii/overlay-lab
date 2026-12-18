#!/usr/bin/env bash
# Verify vxlanfwd datapath — same assertions as verify.sh, capture from vxlanfwd.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "${SCRIPT_DIR}/scripts/common.sh"
need_root "$@"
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
  python3 "${TOPO_PY}" "${TOPOLOGY}" workload-iface "${ns#ns-}"
}

ping_ns() {
  local ns="$1" dst="$2" expect="$3" label="$4"
  if ip netns exec "${ns}" ping -c 3 -W 1 -i 0.2 "${dst}" >/tmp/overlay-lab-ping.out 2>&1; then
    if [[ "${expect}" == "pass" ]]; then ok "${label} (${ns} -> ${dst})"
    else bad "${label} expected isolation but ping succeeded"; fi
  else
    if [[ "${expect}" == "fail" || "${expect}" == "fail-mac" ]]; then ok "${label} isolated"
    else bad "${label} ping failed"; sed 's/^/  /' /tmp/overlay-lab-ping.out || true; fi
  fi
}

# Ensure fwd is up
if ! ip netns list | grep -q ns-a1; then
  bash "${ROOT}/lab/up-fwd.sh"
fi

echo "==> connectivity / isolation (vxlanfwd)"
while read -r expect ns dst mac tag rest; do
  [[ -z "${expect:-}" ]] && continue
  ifc="$(iface_for_ns "${ns}")"
  if [[ "${expect}" == "pass" ]]; then
    ip netns exec "${ns}" ip neigh replace "${dst}" lladdr "${mac}" dev "${ifc}" nud permanent
    ping_ns "${ns}" "${dst}" pass "${tag} ${rest}"
  elif [[ "${expect}" == "fail-mac" ]]; then
    ip netns exec "${ns}" ip neigh replace "${dst}" lladdr "${mac}" dev "${ifc}" nud permanent
    ping_ns "${ns}" "${dst}" fail-mac "${tag} ${rest}"
  fi
done < <(python3 "${TOPO_PY}" "${TOPOLOGY}" verify-pairs)

while read -r expect ns dst mac tag rest; do
  [[ "${expect}" == "pass" ]] || continue
  ifc="$(iface_for_ns "${ns}")"
  ip netns exec "${ns}" ip neigh replace "${dst}" lladdr "${mac}" dev "${ifc}" nud permanent
done < <(python3 "${TOPO_PY}" "${TOPOLOGY}" verify-pairs)

echo "==> VXLAN capture on underlay (must be produced by vxlanfwd)"
CAP="${ROOT}/captures/verify-vxlanfwd.pcap"
rm -f "${CAP}"
tcpdump -i br-underlay -nn -U -w "${CAP}" "udp port ${UDP_PORT}" >/tmp/fwd-tcpdump.out 2>&1 &
TPID=$!
sleep 1
ip netns exec ns-a1 ping -c 4 -W 1 -i 0.2 10.0.0.2 >/dev/null 2>&1 || true
ip netns exec ns-b1 ping -c 4 -W 1 -i 0.2 10.0.0.2 >/dev/null 2>&1 || true
sleep 0.5
kill -INT "${TPID}" 2>/dev/null || true
wait "${TPID}" 2>/dev/null || true

# Fallback to lo if bridge saw nothing (short-circuit)
if [[ ! -s "${CAP}" ]]; then
  tcpdump -i lo -nn -U -w "${CAP}" "udp port ${UDP_PORT}" >/tmp/fwd-tcpdump.out 2>&1 &
  TPID=$!
  sleep 1
  ip netns exec ns-a1 ping -c 4 10.0.0.2 >/dev/null 2>&1 || true
  ip netns exec ns-b1 ping -c 4 10.0.0.2 >/dev/null 2>&1 || true
  sleep 0.5
  kill -INT "${TPID}" 2>/dev/null || true
  wait "${TPID}" 2>/dev/null || true
fi

if [[ ! -s "${CAP}" ]]; then
  bad "no VXLAN pcap from vxlanfwd"
else
  VNIS="$(tshark -r "${CAP}" -T fields -e vxlan.vni 2>/dev/null | sort -u | tr '\n' ' ')"
  echo "    VNIs seen: ${VNIS}"
  echo "${VNIS}" | grep -qw 100 && ok "VNI 100 in verify-vxlanfwd.pcap" || bad "missing VNI 100"
  echo "${VNIS}" | grep -qw 200 && ok "VNI 200 in verify-vxlanfwd.pcap" || bad "missing VNI 200"
fi

echo "==> MTU sanity"
if ip netns exec ns-a1 ping -c 1 -W 1 -s 1400 10.0.0.2 >/dev/null 2>&1; then
  ok "ICMP 1400 ok (overlay MTU ${OL_MTU})"
else
  bad "ICMP 1400 failed"
fi

# Confirm vxlanfwd processes still alive (encap source)
if pgrep -f 'datapath/vxlanfwd/vxlanfwd' >/dev/null; then
  ok "vxlanfwd processes running"
else
  bad "vxlanfwd not running"
fi

echo
echo "RESULT: ${PASS} passed, ${FAIL} failed"
[[ "${FAIL}" -eq 0 ]] || exit 1
echo "verify-fwd: OK"
