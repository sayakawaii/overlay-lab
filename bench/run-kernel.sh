#!/usr/bin/env bash
# Kernel OvS datapath: throughput, latency, CPU — real numbers only.
set -euo pipefail
ROOT="${OVERLAY_LAB_ROOT:-$(cd "$(dirname "$0")/.." && pwd)}"
RAW="${ROOT}/bench/raw"
mkdir -p "${RAW}"
STAMP="$(date -u +%Y%m%dT%H%M%SZ)"
OUT="${RAW}/kernel-${STAMP}"
mkdir -p "${OUT}"

if [[ "${EUID}" -ne 0 ]]; then
  exec sudo -E OVERLAY_LAB_ROOT="${ROOT}" bash "$0" "$@"
fi

# Environment snapshot
{
  echo "timestamp=${STAMP}"
  echo "uname=$(uname -a)"
  echo "ovs=$(ovs-vsctl --version | head -1)"
  echo "cpu=$(grep -m1 'model name' /proc/cpuinfo)"
  echo "cpus=$(nproc)"
  echo "mem_kb=$(awk '/MemTotal/{print $2}' /proc/meminfo)"
  echo "datapath=kernel"
} | tee "${OUT}/env.txt"

# Ensure lab up
if ! ip netns list | grep -q ns-a1; then
  bash "${ROOT}/lab/up.sh"
fi

CSV="${OUT}/metrics.csv"
echo "metric,value,unit,notes" > "${CSV}"

echo "==> iperf3 TCP throughput (ns-a1 → ns-a2 via VXLAN)"
ip netns exec ns-a2 iperf3 -s -D -p 5201
sleep 0.5
ip netns exec ns-a1 iperf3 -c 10.0.0.2 -p 5201 -t 10 -J > "${OUT}/iperf3.json" || true
pkill iperf3 2>/dev/null || true
python3 - <<'PY' "${OUT}/iperf3.json" "${CSV}"
import json,sys
path,csv=sys.argv[1],sys.argv[2]
try:
    d=json.load(open(path))
    bps=d["end"]["sum_received"]["bits_per_second"]
    open(csv,"a").write(f"throughput_tcp,{bps/1e6:.3f},Mbps,iperf3 10s ns-a1->ns-a2 VXLAN VNI100\n")
    print(f"throughput_tcp_Mbps={bps/1e6:.3f}")
except Exception as e:
    open(csv,"a").write(f"throughput_tcp,,Mbps,FAILED {e}\n")
    print("iperf3 parse failed", e)
PY

echo "==> netperf TCP_RR latency (p50 approx via mean; netperf reports mean/trans)"
if command -v netperf >/dev/null; then
  ip netns exec ns-a2 netserver -p 12865 2>/dev/null || true
  sleep 0.3
  # Transaction rate → approximate mean RTT
  RR_OUT="$(ip netns exec ns-a1 netperf -H 10.0.0.2 -p 12865 -t TCP_RR -l 10 -- -r 1,1 2>/dev/null || true)"
  echo "${RR_OUT}" | tee "${OUT}/netperf-tcp-rr.txt"
  # netperf TCP_RR summary line: last numeric field is Trans/s (e.g. 9359.19)
  TPS="$(echo "${RR_OUT}" | awk '/[0-9]\.[0-9]+[[:space:]]*$/ {print $NF}' | tail -1)"
  if [[ -n "${TPS}" ]]; then
    python3 - <<PY
tps=float("${TPS}")
ms=(1.0/tps)*1000 if tps>0 else 0
open("${CSV}","a").write(f"latency_tcp_rr_mean,{ms:.4f},ms,netperf TCP_RR mean≈1/trans_rate ({tps} trans/s)\n")
print(f"latency_mean_ms={ms:.4f} from {tps} tps")
PY
  fi
  pkill netserver 2>/dev/null || true
else
  echo "netperf missing" | tee "${OUT}/netperf-tcp-rr.txt"
fi

echo "==> CPU sample during iperf (mpstat)"
ip netns exec ns-a2 iperf3 -s -D -p 5201
mpstat 1 8 > "${OUT}/mpstat.txt" &
MP=$!
ip netns exec ns-a1 iperf3 -c 10.0.0.2 -p 5201 -t 8 >/dev/null 2>&1 || true
wait "${MP}" || true
pkill iperf3 2>/dev/null || true
# Average %idle from mpstat → busy
python3 - <<'PY' "${OUT}/mpstat.txt" "${CSV}"
import re,sys
text=open(sys.argv[1]).read().strip().splitlines()
idles=[]
for line in text:
    if "all" in line and "CPU" not in line:
        parts=line.split()
        try:
            idles.append(float(parts[-1]))
        except: pass
if idles:
    busy=100-sum(idles)/len(idles)
    open(sys.argv[2],"a").write(f"cpu_busy_avg,{busy:.2f},percent,mpstat during iperf3\n")
    print(f"cpu_busy_avg={busy:.2f}")
PY

echo "==> perf record (kernel path) + script dump for flamegraph"
ip netns exec ns-a2 iperf3 -s -D -p 5201
# -a records all CPUs; -F freon may not exist — keep simple
perf record -o "${OUT}/perf.data" -a -g -- sleep 1 >/dev/null 2>&1 &
PERF_PID=$!
sleep 0.3
ip netns exec ns-a1 iperf3 -c 10.0.0.2 -p 5201 -t 5 >/dev/null 2>&1 || true
wait "${PERF_PID}" 2>/dev/null || true
pkill iperf3 2>/dev/null || true
perf script -i "${OUT}/perf.data" > "${OUT}/perf.script" 2>"${OUT}/perf.script.err" || true
# If empty, try without -a during a focused workload
if [[ ! -s "${OUT}/perf.script" ]]; then
  perf record -o "${OUT}/perf.data" -g -- ip netns exec ns-a1 iperf3 -c 10.0.0.2 -p 5201 -t 3 >/dev/null 2>&1 || true
  # restart server briefly
  ip netns exec ns-a2 iperf3 -s -D -p 5201 2>/dev/null || true
  perf script -i "${OUT}/perf.data" > "${OUT}/perf.script" 2>>"${OUT}/perf.script.err" || true
  pkill iperf3 2>/dev/null || true
fi
python3 - <<'PY' "${OUT}/perf.script" "${OUT}/perf.folded" "${OUT}/flame-ascii.txt"
import sys,collections,os
src,folded,ascii_out=sys.argv[1:4]
counts=collections.Counter()
stack=[]
if not os.path.exists(src) or os.path.getsize(src)==0:
    open(folded,'w').write('')
    open(ascii_out,'w').write(
        "perf script empty on this host (common under WSL2 without full PMU).\n"
        "CPU mpstat + iperf3/netperf numbers above remain the primary evidence.\n"
    )
    print("perf script empty")
    raise SystemExit
for line in open(src, errors='ignore'):
    if not line.strip():
        if stack:
            counts[';'.join(reversed(stack))] += 1
            stack=[]
        continue
    if line[:1] in ('\t', ' '):
        fn=line.strip().split()[0]
        if '+' in fn: fn=fn.split('+')[0]
        if fn.startswith('0x'): continue
        stack.append(fn)
    else:
        if stack:
            counts[';'.join(reversed(stack))] += 1
            stack=[]
if stack:
    counts[';'.join(reversed(stack))] += 1
with open(folded,'w') as f:
    for k,v in counts.most_common():
        f.write(f"{k} {v}\n")
with open(ascii_out,'w') as f:
    f.write("Top stacks (collapsed) — sampling during iperf3 over VXLAN\n\n")
    for k,v in counts.most_common(25):
        f.write(f"{v:6d}  {k}\n")
    if not counts:
        f.write("(no stacks parsed)\n")
print("wrote folded stacks", len(counts))
PY

cp "${CSV}" "${RAW}/kernel-latest.csv"
echo "kernel bench artifacts: ${OUT}"
