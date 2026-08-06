# overlay-lab

A hands-on lab for data-center network virtualization: multi-tenant VXLAN overlays with overlapping address spaces, running on a real Open vSwitch datapath over a single physical link — plus a web console that visualizes the live topology, flow tables, and byte-level packet encapsulation captured from the wire. Includes kernel-datapath vs. DPDK throughput and latency benchmarks.

## Quick start

```bash
make deps          # install OvS and lab tools (sudo)
make up && make verify
make web           # observation console on :8080 (sudo; serves API + UI)
```

Open http://127.0.0.1:8080 — topology, OpenFlow vs datapath flows, and the byte-level VXLAN inspector all read **live** state (or real pcaps under `captures/`).

## What this is / is not

**Is:** a reproducible multi-tenant VXLAN lab on real Open vSwitch, with live observability and honest benchmarks.

**Is not:** a production SDN controller, an OvS replacement, or a Kubernetes CNI plugin.

## Phases

| Tag | Contents |
|---|---|
| `v0.1-datapath` | Declarative topology, VXLAN `key=flow`, verify script |
| `v0.2-console` | Live topology, OpenFlow vs datapath flows, byte inspector |
| `v0.3-bench` | Kernel datapath vs OVS-DPDK (software PMD on WSL2) |

## Docs

- [Architecture](docs/architecture.md)
- [VXLAN frame walkthrough](docs/vxlan-frame-walkthrough.md)
- [Gotchas](docs/gotchas.md)
- [Benchmarks](docs/benchmarks.md) — WSL2 kernel numbers + honest DPDK probe; cloud hardware target listed for Phase 3b

## Benchmarks (quick)

```bash
make up && make bench
```

Results land in `bench/raw/` and are summarized in `docs/benchmarks.md`. Software-PMD / WSL2 numbers are labeled as such — never as hardware offload.

## License

MIT (or as otherwise noted once published).
