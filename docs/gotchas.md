# Gotchas

Lived notes from bringing up this lab. Interview material — keep honest.

## Environment

- Primary bring-up target: Ubuntu 22.04 on WSL2 (`microsoft-standard-WSL2`).
- Open vSwitch via distro packages (`openvswitch-switch` 2.17.x observed).

## Same-host VTEP routing short-circuit

Two VTEP addresses (`192.168.100.1` / `.2`) on OVS internal ports of `br-underlay` are both **local** to the host networking stack. `ip route get 192.168.100.2 from 192.168.100.1` returns `dev lo table local`.

**Consequence:** outer VXLAN UDP/4789 frames are still **real** (correct outer IPs, VNI, inner tenant headers) but traverse `lo` instead of `vtep-h1`/`br-underlay`. `tcpdump -i lo udp port 4789` (or `-i any`) sees them; `tcpdump -i vtep-h1` sees nothing.

**Mitigations attempted:** `accept_local=1`, `rp_filter=0`, `/32` routes via each VTEP iface. Connectivity works; L2 underlay visibility does not on this single-host layout.

**Why we keep it:** matches the plan’s guidance — encapsulation remains real and dumpable. A two-machine underlay would put the same UDP on a real link.

## MTU (+50 byte VXLAN tax)

Outer Ethernet+IP+UDP+VXLAN costs ~50 bytes. Lab defaults:

- underlay / VTEP MTU **1550**
- overlay workload MTU **1450**

Classic failure mode if you forget: small ping works, large ping / iperf stalls. We keep underlay ≥1550 and document it here after hitting the trap once in bring-up.

## BUM / ARP across the tunnel

No underlay multicast. OpenFlow uses **head-end replication**: broadcast/multicast from a tenant port sets `tun_id=<VNI>` and outputs to the VXLAN port (plus any local same-VNI ports). Remote side matches `tun_id` and delivers only to that tenant’s ports — overlapping IPs in another VNI never see the frame.

## OpenFlow slow path vs datapath cache

- `ovs-ofctl dump-flows` → OpenFlow pipeline (userspace / slow path programming).
- `ovs-appctl dpctl/dump-flows` → megaflow cache after first packets.

`verify.sh` clears datapath flows before capture so the first ping re-warms the cache (useful for the Phase 2 console demo).

## Cross-tenant isolation probe

Because both tenants use `10.0.0.0/24`, a plain `ping 10.0.0.2` from `ns-a1` reaches **tenant-A’s** `a2`, not `b2`. Isolation is proven by installing a temporary neighbor entry that points the overlapping IP at the **other tenant’s MAC**; OpenFlow has no matching VNI path and the ping fails.
