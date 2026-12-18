#!/usr/bin/env python3
"""Emit shell-friendly facts from lab/topology.yaml."""
from __future__ import annotations

import json
import sys
from pathlib import Path

import yaml


def load(path: Path) -> dict:
    with path.open() as f:
        return yaml.safe_load(f)


def main() -> int:
    if len(sys.argv) < 3:
        print(f"usage: {sys.argv[0]} <topology.yaml> <command> [args...]", file=sys.stderr)
        return 2
    topo = load(Path(sys.argv[1]))
    cmd = sys.argv[2]

    if cmd == "json":
        json.dump(topo, sys.stdout)
        return 0

    if cmd == "underlay-mtu":
        print(topo["underlay"]["mtu"])
        return 0

    if cmd == "overlay-mtu":
        print(topo["overlay"]["mtu"])
        return 0

    if cmd == "udp-port":
        print(topo["underlay"]["udp_port"])
        return 0

    if cmd == "underlay-bridge":
        print(topo["underlay"]["bridge"])
        return 0

    if cmd == "hosts":
        for h in topo["underlay"]["hosts"]:
            print(h["name"])
        return 0

    if cmd == "host":
        name = sys.argv[3]
        for h in topo["underlay"]["hosts"]:
            if h["name"] == name:
                print(
                    f'{h["name"]} {h["ip"]} {h["bridge"]} {h["vtep_if"]} {h["vxlan_port"]}'
                )
                return 0
        return 1

    if cmd == "peer-ip":
        name = sys.argv[3]
        hosts = topo["underlay"]["hosts"]
        for h in hosts:
            if h["name"] != name:
                print(h["ip"])
                return 0
        return 1

    if cmd == "workloads":
        for t in topo["tenants"]:
            for w in t["workloads"]:
                print(
                    f'{w["name"]} {w["host"]} {w["ip"]} {w["mac"]} {t["vni"]} {t["name"]}'
                )
        return 0

    if cmd == "tenants":
        for t in topo["tenants"]:
            print(f'{t["name"]} {t["vni"]}')
        return 0

    if cmd == "netns-list":
        for t in topo["tenants"]:
            for w in t["workloads"]:
                print(f'ns-{w["name"]}')
        return 0

    if cmd == "bridges":
        print(topo["underlay"]["bridge"])
        for h in topo["underlay"]["hosts"]:
            print(h["bridge"])
        return 0

    if cmd == "verify-pairs":
        # same-tenant L3 pairs
        by_tenant = {}
        for t in topo["tenants"]:
            by_tenant[t["name"]] = [
                (w["name"], w["ip"].split("/")[0], w["mac"], t["vni"])
                for w in t["workloads"]
            ]
        for name, wls in by_tenant.items():
            if len(wls) >= 2:
                a, b = wls[0], wls[1]
                print(f"pass ns-{a[0]} {b[1]} {b[2]} vni-{a[3]} {name}")
        # Cross-tenant: force ARP/neigh of tenant-A src toward tenant-B remote MAC.
        # Same destination IP as the overlapping subnet, but wrong VNI path → must fail.
        names = list(by_tenant.keys())
        if len(names) >= 2:
            a = by_tenant[names[0]][0]
            b = by_tenant[names[1]][1] if len(by_tenant[names[1]]) > 1 else by_tenant[names[1]][0]
            print(
                f"fail-mac ns-{a[0]} {b[1]} {b[2]} cross {names[0]}->{names[1]}"
            )
        return 0

    if cmd == "workload-iface":
        # Map workload name -> veth name inside its netns
        name = sys.argv[3]
        print(f"{name}-in")
        return 0

    if cmd == "vxlanfwd-conf":
        host = sys.argv[3] if len(sys.argv) > 3 else "h1"
        hosts = {h["name"]: h for h in topo["underlay"]["hosts"]}
        if host not in hosts:
            return 1
        me = hosts[host]
        peer = next(h for n, h in hosts.items() if n != host)
        print("port,0,tenant")
        print("port,1,underlay")
        print(f"local_ip,{me['ip']}")
        local_mac = "02:00:64:00:00:01" if host == "h1" else "02:00:64:00:00:02"
        peer_mac = "02:00:64:00:00:02" if host == "h1" else "02:00:64:00:00:01"
        print(f"local_mac,{local_mac}")
        print("burst,32")
        print(f"stats,/run/overlay-lab/vxlanfwd-{host}-stats.json")
        for t in topo["tenants"]:
            for w in t["workloads"]:
                if w["host"] == host:
                    print(f"member,{w['mac']},{t['vni']}")
                else:
                    print(f"fdb,{w['mac']},{t['vni']},{peer['ip']},{peer_mac}")
        return 0

    print(f"unknown command: {cmd}", file=sys.stderr)
    return 2


if __name__ == "__main__":
    raise SystemExit(main())
