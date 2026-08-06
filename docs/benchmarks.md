# Benchmarks

## Environment (this run)

```
Linux N-20W1PF39P9JE 6.6.87.2-microsoft-standard-WSL2 #1 SMP PREEMPT_DYNAMIC Thu Jun  5 18:30:46 UTC 2025 x86_64 x86_64 x86_64 GNU/Linux
model name	: 11th Gen Intel(R) Core(TM) i5-1145G7 @ 2.60GHz
nproc=8
MemTotal=7981272 kB
ovs-vsctl (Open vSwitch) 2.17.9
HugePages_Total=512
```

**Label:** WSL2 software path. Numbers are **not** hardware-accelerated NIC/DPU offload.

## Results


### Kernel OvS datapath

```
metric,value,unit,notes
throughput_tcp,3288.383,Mbps,iperf3 10s ns-a1->ns-a2 VXLAN VNI100
latency_tcp_rr_mean,0.0835,ms,netperf TCP_RR mean≈1/trans_rate (11973.37 trans/s)
cpu_busy_avg,18.38,percent,mpstat during iperf3
```

### OVS-DPDK software-PMD probe

```
metric,value,unit,notes
dpdk_init,0,bool,dpdk_initialized!=true under WSL2; keeping kernel datapath numbers as primary
```



### Flame / stack sample (kernel path)

```
perf script empty on this host (common under WSL2 without full PMU).
CPU mpstat + iperf3/netperf numbers above remain the primary evidence.
```


## Method

1. `make up` brings the multi-tenant VXLAN lab.
2. `bench/run-kernel.sh` measures TCP throughput (`iperf3`), TCP_RR latency (`netperf`), CPU (`mpstat`), and `perf` stacks while traffic crosses VXLAN.
3. `bench/run-dpdk-softpmd.sh` attempts `openvswitch-switch-dpdk` + hugepages + `dpdk-init=try`. On WSL2 this often stops at init or af_packet — failure is recorded, not disguised.

## Hardware target (Phase 3b — cloud/bare metal later)

| Use | Spec |
|---|---|
| Minimum credible compare | 4 vCPU, 8 GB RAM, 30 GB disk, Ubuntu 22.04/24.04 |
| Recommended | 8 vCPU, 16 GB RAM, pinned CPUs |
| Better | Two identical hosts + underlay NIC path |
| Hugepages | ≥ 1024 × 2 MB |
| NIC | virtio or SR-IOV/vfio when available; always label the datapath |

When a cloud host is available, re-run the same scripts and add a **cloud** column. Never relabel software-PMD numbers as hardware acceleration.

## Analysis (WSL2)

- **Kernel path** carries multi-Gbps TCP over the same-host VXLAN lab (~3.3 Gbps here) with modest average CPU busy (~18% across 8 logical CPUs during iperf3). Same-host `lo` short-circuit means this is **not** a wire-rate NIC measurement.
- **Latency** from netperf TCP_RR (~0.08 ms mean) is local-stack latency; treat it as a lower bound, not DC RTT.
- **OVS-DPDK**: `openvswitch-switch-dpdk` installs, hugepages allocate, but `dpdk_initialized` stays false under this WSL2 kernel — no fair DPDK vs kernel Mpps compare yet. That compare belongs on the Phase 3b cloud/bare-metal host with vfio/virtio and working `dpdk-init`.
- **perf/flamegraph**: PMU sampling produced an empty `perf script` on WSL2; recorded honestly. Re-run `bench/run-kernel.sh` on a real Linux host for stacks showing `vxlan_*` / `ovs_*` / softirq cost.

## Reproduce

```bash
make up
make bench
```
