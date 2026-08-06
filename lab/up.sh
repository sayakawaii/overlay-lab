#!/usr/bin/env bash
# Bring up multi-tenant VXLAN overlay on real Open vSwitch (key=flow).
set -euo pipefail
SCRIPT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
# shellcheck source=scripts/common.sh
source "${SCRIPT_DIR}/scripts/common.sh"
need_root "$@"
ensure_ovs
need_cmd python3
need_cmd ip

TOPO_PY="${ROOT}/lab/scripts/topo.py"
[[ -f "${TOPOLOGY}" ]] || die "missing ${TOPOLOGY}"

# Always start clean.
bash "${ROOT}/lab/down.sh"

UL_MTU="$(python3 "${TOPO_PY}" "${TOPOLOGY}" underlay-mtu)"
OL_MTU="$(python3 "${TOPO_PY}" "${TOPOLOGY}" overlay-mtu)"
UDP_PORT="$(python3 "${TOPO_PY}" "${TOPOLOGY}" udp-port)"
UL_BR="$(python3 "${TOPO_PY}" "${TOPOLOGY}" underlay-bridge)"

# Same-host VTEP short-circuit mitigations (see docs/gotchas.md).
sysctl -w net.ipv4.conf.all.rp_filter=0 >/dev/null
sysctl -w net.ipv4.conf.default.rp_filter=0 >/dev/null
sysctl -w net.ipv4.conf.all.accept_local=1 >/dev/null

echo "==> underlay bridge ${UL_BR} (MTU ${UL_MTU})"
ovs-vsctl add-br "${UL_BR}"
ip link set "${UL_BR}" mtu "${UL_MTU}" up

declare -A HOST_IP HOST_BR HOST_VTEP HOST_VXLAN HOST_PEER

while read -r name; do
  read -r hname hip hbr hvtep hvxlan < <(python3 "${TOPO_PY}" "${TOPOLOGY}" host "${name}")
  peer="$(python3 "${TOPO_PY}" "${TOPOLOGY}" peer-ip "${name}")"
  HOST_IP["${name}"]="${hip}"
  HOST_BR["${name}"]="${hbr}"
  HOST_VTEP["${name}"]="${hvtep}"
  HOST_VXLAN["${name}"]="${hvxlan}"
  HOST_PEER["${name}"]="${peer}"

  echo "==> host ${name}: bridge ${hbr}, vtep ${hvtep}=${hip}, peer ${peer}"
  ovs-vsctl add-br "${hbr}"
  ovs-vsctl set bridge "${hbr}" fail-mode=secure protocols=OpenFlow13
  ip link set "${hbr}" mtu "${OL_MTU}" up

  ovs-vsctl add-port "${UL_BR}" "${hvtep}" -- set interface "${hvtep}" type=internal
  ip addr flush dev "${hvtep}" 2>/dev/null || true
  ip addr add "${hip}/24" dev "${hvtep}"
  ip link set "${hvtep}" mtu "${UL_MTU}" up
  sysctl -w "net.ipv4.conf.${hvtep}.rp_filter=0" >/dev/null

  ovs-vsctl add-port "${hbr}" "${hvxlan}" -- \
    set interface "${hvxlan}" type=vxlan \
    options:key=flow \
    options:remote_ip="${peer}" \
    options:local_ip="${hip}" \
    options:dst_port="${UDP_PORT}"
done < <(python3 "${TOPO_PY}" "${TOPOLOGY}" hosts)

# Force outer packets onto the underlay ports instead of local soft-delivery when possible.
for name in "${!HOST_IP[@]}"; do
  ip route replace "${HOST_PEER[${name}]}/32" dev "${HOST_VTEP[${name}]}" src "${HOST_IP[${name}]}"
done

echo "==> attaching workloads"
declare -A PORT_OF  # name -> ofport
declare -A PORT_BR  # name -> bridge
declare -A PORT_VNI
declare -A PORT_MAC
declare -A PORT_HOST

while read -r name host ip mac vni tenant; do
  [[ -z "${name:-}" ]] && continue
  br="${HOST_BR[${host}]}"
  ns="ns-${name}"
  veth_ns="${name}-in"
  veth_br="${name}-br"

  ip netns add "${ns}"
  ip link add "${veth_ns}" type veth peer name "${veth_br}"
  ip link set "${veth_ns}" netns "${ns}"
  ip link set "${veth_br}" mtu "${OL_MTU}" up
  ovs-vsctl add-port "${br}" "${veth_br}"

  ip netns exec "${ns}" ip link set lo up
  ip netns exec "${ns}" ip link set "${veth_ns}" address "${mac}"
  ip netns exec "${ns}" ip addr add "${ip}" dev "${veth_ns}"
  ip netns exec "${ns}" ip link set "${veth_ns}" mtu "${OL_MTU}" up

  ofport="$(ovs-vsctl get Interface "${veth_br}" ofport)"
  PORT_OF["${name}"]="${ofport}"
  PORT_BR["${name}"]="${br}"
  PORT_VNI["${name}"]="${vni}"
  PORT_MAC["${name}"]="${mac}"
  PORT_HOST["${name}"]="${host}"
  echo "    ${ns} ${ip} mac=${mac} vni=${vni} ofport=${ofport} on ${br}"
done < <(python3 "${TOPO_PY}" "${TOPOLOGY}" workloads)

echo "==> installing OpenFlow (static FDB + head-end replication, key=flow)"
for name in "${!HOST_BR[@]}"; do
  br="${HOST_BR[${name}]}"
  vx="${HOST_VXLAN[${name}]}"
  vxport="$(ovs-vsctl get Interface "${vx}" ofport)"
  ovs-ofctl -O OpenFlow13 del-flows "${br}"

  # Drop by default (secure mode already does; explicit priority 0 helps readability).
  ovs-ofctl -O OpenFlow13 add-flow "${br}" "table=0,priority=0,actions=drop"

  # Build per-bridge flows from workloads.
  for wname in "${!PORT_OF[@]}"; do
    [[ "${PORT_BR[${wname}]}" == "${br}" ]] || continue
    in_port="${PORT_OF[${wname}]}"
    vni="${PORT_VNI[${wname}]}"
    mac="${PORT_MAC[${wname}]}"

    # From VXLAN with matching VNI to this local port (unicast + BUM).
    ovs-ofctl -O OpenFlow13 add-flow "${br}" \
      "table=0,priority=100,in_port=${vxport},tun_id=${vni},dl_dst=${mac},actions=output:${in_port}"
    ovs-ofctl -O OpenFlow13 add-flow "${br}" \
      "table=0,priority=90,in_port=${vxport},tun_id=${vni},dl_dst=ff:ff:ff:ff:ff:ff,actions=output:${in_port}"
    ovs-ofctl -O OpenFlow13 add-flow "${br}" \
      "table=0,priority=90,in_port=${vxport},tun_id=${vni},dl_dst=01:00:00:00:00:00/01:00:00:00:00:00,actions=output:${in_port}"
  done

  # From local ports: unicast to remote MACs / BUM via tunnel with set tun_id.
  # Also deliver BUM to other local ports of the SAME VNI only (none in default topo).
  for wname in "${!PORT_OF[@]}"; do
    [[ "${PORT_BR[${wname}]}" == "${br}" ]] || continue
    in_port="${PORT_OF[${wname}]}"
    vni="${PORT_VNI[${wname}]}"

    # Unicast to every remote workload MAC with same VNI.
    for rname in "${!PORT_OF[@]}"; do
      [[ "${PORT_VNI[${rname}]}" == "${vni}" ]] || continue
      [[ "${PORT_BR[${rname}]}" != "${br}" ]] || continue
      rmac="${PORT_MAC[${rname}]}"
      ovs-ofctl -O OpenFlow13 add-flow "${br}" \
        "table=0,priority=100,in_port=${in_port},dl_dst=${rmac},actions=set_field:${vni}->tun_id,output:${vxport}"
    done

    # Head-end replication for broadcast/multicast: encapsulate to peer VTEP only.
    # (No other local ports share a VNI on the same bridge in the default topology.)
    local_same=""
    for oname in "${!PORT_OF[@]}"; do
      [[ "${PORT_BR[${oname}]}" == "${br}" ]] || continue
      [[ "${PORT_VNI[${oname}]}" == "${vni}" ]] || continue
      [[ "${oname}" != "${wname}" ]] || continue
      local_same+=",output:${PORT_OF[${oname}]}"
    done
    ovs-ofctl -O OpenFlow13 add-flow "${br}" \
      "table=0,priority=80,in_port=${in_port},dl_dst=ff:ff:ff:ff:ff:ff,actions=set_field:${vni}->tun_id,output:${vxport}${local_same}"
    ovs-ofctl -O OpenFlow13 add-flow "${br}" \
      "table=0,priority=80,in_port=${in_port},dl_dst=01:00:00:00:00:00/01:00:00:00:00:00,actions=set_field:${vni}->tun_id,output:${vxport}${local_same}"
  done

  echo "    flows on ${br}:"
  ovs-ofctl -O OpenFlow13 dump-flows "${br}" | sed 's/^/      /'
done

# Persist a machine-readable snapshot for the console / verify.
python3 "${TOPO_PY}" "${TOPOLOGY}" json > "${RUNTIME_DIR}/topology.json"
cat > "${RUNTIME_DIR}/env" <<EOF
UL_MTU=${UL_MTU}
OL_MTU=${OL_MTU}
UDP_PORT=${UDP_PORT}
UL_BR=${UL_BR}
EOF

echo "up: OK"
