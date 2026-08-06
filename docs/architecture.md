# Architecture

## Goal

Prove multi-tenant isolation with **overlapping IPv4 addresses** on a real Open vSwitch datapath: two tenants both use `10.0.0.0/24`, separated only by VXLAN VNI, sharing one underlay.

## Datapath layout (same-host dual VTEP)

```
ns-a1 (10.0.0.1) ─┐                      ┌─ ns-a2 (10.0.0.2)
ns-b1 (10.0.0.1) ─┼─ br-h1 ─ vxlan-h1 ═══ vxlan-h2 ─ br-h2 ─┼─ ns-b2 (10.0.0.2)
                  │   VNI via key=flow         │
                  └─ vtep-h1 192.168.100.1     └─ vtep-h2 192.168.100.2
                              \                 /
                               \  br-underlay  /
```

- VXLAN ports use `options:key=flow` plus `local_ip` / `remote_ip` (not one tunnel port per VNI).
- Bridges run `fail-mode=secure` + OpenFlow 1.3; static FDB-style flows set/match `tun_id`.
- Workloads are network namespaces + veth pairs into each bridge.

## Control / observation (Phase 2+)

Go server reads OVSDB + `ovs-ofctl` / `ovs-appctl`, captures VXLAN with gopacket, serves React UI. **No mock data.**

## Orchestration

`lab/topology.yaml` is the source of truth. `make up` / `make down` / `make verify` are the operator interface.
