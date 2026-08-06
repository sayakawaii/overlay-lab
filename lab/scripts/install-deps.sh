#!/usr/bin/env bash
# Install Open vSwitch and lab dependencies (Ubuntu/Debian).
set -euo pipefail

if [[ "${EUID}" -ne 0 ]]; then
  exec sudo -E bash "$0" "$@"
fi

export DEBIAN_FRONTEND=noninteractive

apt-get update -qq
apt-get install -y -qq \
  openvswitch-switch \
  openvswitch-common \
  tcpdump \
  iperf3 \
  jq \
  python3 \
  python3-yaml \
  iproute2 \
  bridge-utils \
  net-tools \
  procps \
  ethtool \
  tshark \
  sysstat \
  libpcap-dev \
  linux-tools-generic \
  || apt-get install -y -qq openvswitch-switch openvswitch-common tcpdump iperf3 jq python3 python3-yaml iproute2 sysstat libpcap-dev

# Optional latency tools (best-effort)
apt-get install -y -qq netperf 2>/dev/null || true

systemctl enable --now openvswitch-switch 2>/dev/null \
  || service openvswitch-switch start 2>/dev/null \
  || true

echo "==> ovs-vsctl version:"
ovs-vsctl --version
echo "==> ovs-vsctl show:"
ovs-vsctl show
echo "deps: OK"
