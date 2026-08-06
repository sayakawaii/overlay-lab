#!/usr/bin/env bash
# Attempt OVS-DPDK with software PMD on WSL2. Honest failure is OK.
set -euo pipefail
ROOT="${OVERLAY_LAB_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
RAW="${ROOT}/bench/raw"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT="${RAW}/dpdk-softpmd-${STAMP}"
mkdir -p "${OUT}"

if [[ "${EUID}" -ne 0 ]]; then
  exec sudo -E OVERLAY_LAB_ROOT="${ROOT}" bash "$0" "$@"
fi

{
  echo "timestamp=${STAMP}"
  echo "uname=$(uname -a)"
  echo "note=software-PMD attempt on WSL2 — NOT hardware acceleration"
  echo "hugepages_total=$(awk '/HugePages_Total/{print $2}' /proc/meminfo)"
  echo "hugepages_free=$(awk '/HugePages_Free/{print $2}' /proc/meminfo)"
} | tee "${OUT}/env.txt"

CSV="${OUT}/metrics.csv"
echo "metric,value,unit,notes" > "${CSV}"

# Ensure hugepages
sysctl -w vm.nr_hugepages=512 >/dev/null || true
mkdir -p /dev/hugepages
mount -t hugetlbfs nodev /dev/hugepages 2>/dev/null || true

if ! apt-get install -y -qq openvswitch-switch-dpdk dpdk 2>"${OUT}/apt.err"; then
  echo "FAILED to install openvswitch-switch-dpdk" | tee -a "${OUT}/env.txt"
  echo "dpdk_install,0,bool,apt install failed — see apt.err" >> "${CSV}"
  cp "${CSV}" "${RAW}/dpdk-softpmd-latest.csv"
  exit 1
fi

# Probe whether ovs-vswitchd is DPDK-enabled
if ovs-vswitchd --help 2>&1 | grep -qi dpdk || dpkg -l openvswitch-switch-dpdk | grep -q ^ii; then
  echo "dpdk_package_installed=1" | tee -a "${OUT}/env.txt"
else
  echo "dpdk_package_installed=0" | tee -a "${OUT}/env.txt"
fi

# Try init DPDK in OVS — may fail under WSL2 without vfio / suitable PMD.
set +e
ovs-vsctl set Open_vSwitch . other_config:dpdk-init=try
ovs-vsctl set Open_vSwitch . other_config:dpdk-socket-mem=1024
sleep 2
INIT="$(ovs-vsctl get Open_vSwitch . dpdk_initialized 2>/dev/null || echo false)"
echo "dpdk_initialized=${INIT}" | tee -a "${OUT}/env.txt"
set -e

if [[ "${INIT}" != "true" ]]; then
  echo "dpdk_init,0,bool,dpdk_initialized!=true under WSL2; keeping kernel datapath numbers as primary" >> "${CSV}"
  # Restore non-disruptive config
  ovs-vsctl remove Open_vSwitch . other_config dpdk-init 2>/dev/null || true
  ovs-vsctl remove Open_vSwitch . other_config dpdk-socket-mem 2>/dev/null || true
  cp "${CSV}" "${RAW}/dpdk-softpmd-latest.csv"
  echo "DPDK init did not succeed — documented, not forced."
  exit 0
fi

# If we somehow got DPDK init, try a netdev bridge with af_packet (still software).
echo "DPDK initialized — creating experimental netdev bridge (software PMD)"
bash "${ROOT}/lab/down.sh" || true
ovs-vsctl add-br br-dpdk -- set bridge br-dpdk datapath_type=netdev
# af_packet requires an existing iface; use lo as last resort (not meaningful for speed)
ovs-vsctl add-port br-dpdk dpdk0 -- set Interface dpdk0 type=dpdk options:dpdk-devargs=net_af_packet0,iface=lo 2>"${OUT}/port.err" || {
  echo "af_packet port add failed" | tee -a "${OUT}/env.txt"
  cat "${OUT}/port.err" || true
  echo "dpdk_af_packet,0,bool,port create failed" >> "${CSV}"
  ovs-vsctl --if-exists del-br br-dpdk
  ovs-vsctl remove Open_vSwitch . other_config dpdk-init 2>/dev/null || true
  bash "${ROOT}/lab/up.sh"
  cp "${CSV}" "${RAW}/dpdk-softpmd-latest.csv"
  exit 0
}

echo "dpdk_af_packet,1,bool,port created — still software path, not NIC offload" >> "${CSV}"
# Tear experimental bridge and restore lab
ovs-vsctl --if-exists del-br br-dpdk
ovs-vsctl remove Open_vSwitch . other_config dpdk-init 2>/dev/null || true
ovs-vsctl remove Open_vSwitch . other_config dpdk-socket-mem 2>/dev/null || true
bash "${ROOT}/lab/up.sh"
cp "${CSV}" "${RAW}/dpdk-softpmd-latest.csv"
echo "DPDK softpmd probe finished"
