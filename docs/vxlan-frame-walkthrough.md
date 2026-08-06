# VXLAN frame walkthrough (RFC 7348)

This walkthrough uses a **real** frame from `captures/verify-vxlan.pcap` produced by `make verify` (tenant-A ICMP over VXLAN VNI 100).

## Outer headers

| Layer | Meaning |
|---|---|
| Ethernet | On same-host short-circuit path MACs may be zeroed (`lo` delivery) — see `docs/gotchas.md` |
| IPv4 | Src `192.168.100.1` → Dst `192.168.100.2` (VTEP underlay) |
| UDP | Dst port **4789**; src port provides ECMP entropy |

## VXLAN header (8 bytes) — RFC 7348 §5

```
 0                   1                   2                   3
 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1 2 3 4 5 6 7 8 9 0 1
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|R|R|R|R|I|R|R|R|            Reserved                           |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
|                VXLAN Network Identifier (VNI) |   Reserved    |
+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+-+
```

Observed on the sample frame (offsets into the full packet hex):

| Field | Offset | Len | Value | Notes |
|---|---|---|---|---|
| Flags | 42 | 1 | `0x08` | **I** bit set → VNI valid |
| Reserved | 43 | 3 | `0` | Must be zero |
| VNI | 46 | 3 | `100` | Tenant A |
| Reserved2 | 49 | 1 | `0` | Must be zero |

## Inner headers

After the VXLAN header: inner Ethernet (tenant MACs `02:00:0a:00:01:02` ← `02:00:0a:00:01:01`) → inner IPv4 `10.0.0.1` → `10.0.0.2` → ICMP echo.

Open the observation console (`make web`) → **Byte inspector** → load `verify-vxlan.pcap` and click the VNI field to highlight the three VNI bytes in the hex grid.
