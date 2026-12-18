#!/usr/bin/env bash
# Bring up multi-tenant overlay using vxlanfwd (DPDK) instead of OvS VXLAN.
# Does NOT modify lab/up.sh — OvS baseline remains intact.
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "${SCRIPT_DIR}/scripts/common.sh"
need_root "$@"
need_cmd python3
need_cmd ip

TOPO_PY="${ROOT}/lab/scripts/topo.py"
FWD="${ROOT}/datapath/vxlanfwd/vxlanfwd"
RUNTIME="/run/overlay-lab"
UL_MTU="$(python3 "${TOPO_PY}" "${TOPOLOGY}" underlay-mtu)"
OL_MTU="$(python3 "${TOPO_PY}" "${TOPOLOGY}" overlay-mtu)"

if [[ ! -x "${FWD}" ]]; then
  if pkg-config --exists libdpdk; then
    make -C "${ROOT}/datapath/vxlanfwd"
  else
    die "vxlanfwd binary missing and libdpdk not installed (apt install libdpdk-dev)"
  fi
fi
[[ -x "${FWD}" ]] || die "failed to build vxlanfwd"

# Tear previous fwd lab and also OvS lab to avoid clashes.
bash "${ROOT}/lab/down.sh" || true
# Extra fwd cleanup
ip link del br-underlay 2>/dev/null || true
ip link del br-t-h1 2>/dev/null || true
ip link del br-t-h2 2>/dev/null || true
pkill -f 'datapath/vxlanfwd/vxlanfwd' 2>/dev/null || true
sleep 0.5

mkdir -p "${RUNTIME}"
sysctl -w net.ipv4.conf.all.rp_filter=0 >/dev/null
sysctl -w net.ipv4.conf.all.accept_local=1 >/dev/null

echo "==> underlay linux bridge br-underlay"
ip link add name br-underlay type bridge
ip link set br-underlay mtu "${UL_MTU}" up

start_host() {
  local host="$1"
  local ip mac peer_mac
  read -r _name ip _br _vtep _vx < <(python3 "${TOPO_PY}" "${TOPOLOGY}" host "${host}")
  if [[ "${host}" == "h1" ]]; then
    mac="02:00:64:00:00:01"
  else
    mac="02:00:64:00:00:02"
  fi

  local brt="br-t-${host}"
  local tap_t="vfwd-t-${host}"
  local tap_u="vfwd-u-${host}"
  local conf="${RUNTIME}/vxlanfwd-${host}.conf"
  local stats="${RUNTIME}/vxlanfwd-${host}-stats.json"

  ip link add name "${brt}" type bridge
  ip link set "${brt}" mtu "${OL_MTU}" up

  python3 "${TOPO_PY}" "${TOPOLOGY}" vxlanfwd-conf "${host}" > "${conf}"

  # Hugepages best-effort
  sysctl -w vm.nr_hugepages=512 >/dev/null 2>&1 || true
  mkdir -p /dev/hugepages
  mount -t hugetlbfs nodev /dev/hugepages 2>/dev/null || true

  echo "==> starting vxlanfwd for ${host}"
  # Create taps via DPDK vdev; iface names become kernel taps.
  "${FWD}" -l 0 --file-prefix="vfwd${host}" \
    --vdev="net_tap0,iface=${tap_t}" \
    --vdev="net_tap1,iface=${tap_u}" \
    -- --config "${conf}" --prefetch 1 \
    > "${RUNTIME}/vxlanfwd-${host}.log" 2>&1 &
  echo $! > "${RUNTIME}/vxlanfwd-${host}.pid"
  sleep 1

  # Wait for taps
  for i in $(seq 1 20); do
    ip link show "${tap_t}" >/dev/null 2>&1 && ip link show "${tap_u}" >/dev/null 2>&1 && break
    sleep 0.25
  done
  ip link show "${tap_t}" >/dev/null || die "tap ${tap_t} not created — see ${RUNTIME}/vxlanfwd-${host}.log"
  ip link show "${tap_u}" >/dev/null || die "tap ${tap_u} not created"

  ip link set "${tap_t}" mtu "${OL_MTU}" up
  ip link set "${tap_t}" master "${brt}"
  ip link set "${tap_u}" address "${mac}"
  ip link set "${tap_u}" mtu "${UL_MTU}" up
  ip addr add "${ip}/24" dev "${tap_u}"
  ip link set "${tap_u}" master br-underlay

  # Attach workloads for this host
  while read -r name whost wip wmac vni tenant; do
    [[ "${whost}" == "${host}" ]] || continue
    local ns="ns-${name}"
    local vin="${name}-in"
    local vbr="${name}-br"
    ip netns add "${ns}"
    ip link add "${vin}" type veth peer name "${vbr}"
    ip link set "${vin}" netns "${ns}"
    ip link set "${vbr}" mtu "${OL_MTU}" up
    ip link set "${vbr}" master "${brt}"
    ip netns exec "${ns}" ip link set lo up
    ip netns exec "${ns}" ip link set "${vin}" address "${wmac}"
    ip netns exec "${ns}" ip addr add "${wip}" dev "${vin}"
    ip netns exec "${ns}" ip link set "${vin}" mtu "${OL_MTU}" up
    echo "    ${ns} ${wip} vni=${vni} on ${brt}"
  done < <(python3 "${TOPO_PY}" "${TOPOLOGY}" workloads)
}

start_host h1
start_host h2

# Force underlay path between VTEP IPs via bridge
ip route replace 192.168.100.2/32 dev br-underlay 2>/dev/null || true
ip route replace 192.168.100.1/32 dev br-underlay 2>/dev/null || true

python3 "${TOPO_PY}" "${TOPOLOGY}" json > "${RUNTIME}/topology.json"
echo "up-fwd: OK (vxlanfwd datapath)"
