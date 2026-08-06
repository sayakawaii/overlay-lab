#include "vxlan.h"
#include <stdio.h>
#include <string.h>

uint16_t vxlan_rd16(const uint8_t *p);
uint32_t vxlan_rd32(const uint8_t *p);

static int push_field(vxlan_field_t *fields, size_t cap, size_t *n,
                      const char *layer, const char *name, const char *value,
                      const char *desc, uint16_t off, uint16_t length)
{
    vxlan_field_t *f;
    if (*n >= cap)
        return VXLAN_ERR_NOSPACE;
    f = &fields[*n];
    memset(f, 0, sizeof(*f));
    snprintf(f->layer, sizeof(f->layer), "%s", layer);
    snprintf(f->name, sizeof(f->name), "%s", name);
    snprintf(f->value, sizeof(f->value), "%s", value);
    if (desc)
        snprintf(f->desc, sizeof(f->desc), "%s", desc);
    f->offset = off;
    f->length = length;
    (*n)++;
    return 0;
}

static void mac_str(char *buf, size_t n, const uint8_t *m)
{
    snprintf(buf, n, "%02x:%02x:%02x:%02x:%02x:%02x",
             m[0], m[1], m[2], m[3], m[4], m[5]);
}

static void ip_str(char *buf, size_t n, uint32_t ip)
{
    snprintf(buf, n, "%u.%u.%u.%u",
             (ip >> 24) & 0xff, (ip >> 16) & 0xff,
             (ip >> 8) & 0xff, ip & 0xff);
}

int vxlan_describe(const uint8_t *frame, size_t len, uint16_t expect_dport,
                   vxlan_field_t *fields, size_t cap)
{
    vxlan_decap_t d;
    vxlan_status_t st;
    size_t n = 0;
    char v[64];
    uint8_t ihl;
    const uint8_t *vx;
    size_t off_ip, off_udp, off_vx;
    int rc;

    if (!fields || cap == 0)
        return VXLAN_ERR_INVAL;

    st = vxlan_parse(frame, len, expect_dport, &d);
    if (st != VXLAN_OK)
        return (int)st;

    ihl = (uint8_t)((frame[14] & 0x0f) * 4);
    off_ip = 14;
    off_udp = 14 + ihl;
    off_vx = off_udp + 8;
    vx = frame + off_vx;

    mac_str(v, sizeof(v), d.outer_dst_mac);
    if ((rc = push_field(fields, cap, &n, "eth.outer", "DstMAC", v, NULL, 0, 6))) return rc;
    mac_str(v, sizeof(v), d.outer_src_mac);
    if ((rc = push_field(fields, cap, &n, "eth.outer", "SrcMAC", v, NULL, 6, 6))) return rc;
    snprintf(v, sizeof(v), "0x%04x", vxlan_rd16(frame + 12));
    if ((rc = push_field(fields, cap, &n, "eth.outer", "EtherType", v, "IPv4", 12, 2))) return rc;

    snprintf(v, sizeof(v), "%u", (frame[14] >> 4) & 0xf);
    if ((rc = push_field(fields, cap, &n, "ip.outer", "Version", v, "high nibble", (uint16_t)off_ip, 1))) return rc;
    snprintf(v, sizeof(v), "%u", frame[14] & 0xf);
    if ((rc = push_field(fields, cap, &n, "ip.outer", "IHL", v, "low nibble", (uint16_t)off_ip, 1))) return rc;
    snprintf(v, sizeof(v), "%u", vxlan_rd16(frame + 16));
    if ((rc = push_field(fields, cap, &n, "ip.outer", "TotalLength", v, NULL, (uint16_t)(off_ip + 2), 2))) return rc;
    snprintf(v, sizeof(v), "%u", frame[22]);
    if ((rc = push_field(fields, cap, &n, "ip.outer", "TTL", v, NULL, (uint16_t)(off_ip + 8), 1))) return rc;
    snprintf(v, sizeof(v), "%u", frame[23]);
    if ((rc = push_field(fields, cap, &n, "ip.outer", "Protocol", v, "17=UDP", (uint16_t)(off_ip + 9), 1))) return rc;
    ip_str(v, sizeof(v), d.outer_src_ip);
    if ((rc = push_field(fields, cap, &n, "ip.outer", "SrcIP", v, NULL, (uint16_t)(off_ip + 12), 4))) return rc;
    ip_str(v, sizeof(v), d.outer_dst_ip);
    if ((rc = push_field(fields, cap, &n, "ip.outer", "DstIP", v, NULL, (uint16_t)(off_ip + 16), 4))) return rc;

    snprintf(v, sizeof(v), "%u", d.outer_src_port);
    if ((rc = push_field(fields, cap, &n, "udp.outer", "SrcPort", v, "ECMP entropy", (uint16_t)off_udp, 2))) return rc;
    snprintf(v, sizeof(v), "%u", d.outer_dst_port);
    if ((rc = push_field(fields, cap, &n, "udp.outer", "DstPort", v, "4789 = VXLAN", (uint16_t)(off_udp + 2), 2))) return rc;
    snprintf(v, sizeof(v), "%u", vxlan_rd16(frame + off_udp + 4));
    if ((rc = push_field(fields, cap, &n, "udp.outer", "Length", v, NULL, (uint16_t)(off_udp + 4), 2))) return rc;
    snprintf(v, sizeof(v), "0x%04x", vxlan_rd16(frame + off_udp + 6));
    if ((rc = push_field(fields, cap, &n, "udp.outer", "Checksum", v, NULL, (uint16_t)(off_udp + 6), 2))) return rc;

    snprintf(v, sizeof(v), "0x%02x", vx[0]);
    if ((rc = push_field(fields, cap, &n, "vxlan", "Flags", v,
                         "I flag (bit 3) = VNI valid (RFC 7348)", (uint16_t)off_vx, 1))) return rc;
    if ((rc = push_field(fields, cap, &n, "vxlan", "Reserved", "0", "Must be zero",
                         (uint16_t)(off_vx + 1), 3))) return rc;
    snprintf(v, sizeof(v), "%u", d.vni);
    if ((rc = push_field(fields, cap, &n, "vxlan", "VNI", v,
                         "24-bit VXLAN Network Identifier", (uint16_t)(off_vx + 4), 3))) return rc;
    if ((rc = push_field(fields, cap, &n, "vxlan", "Reserved2", "0", "Must be zero",
                         (uint16_t)(off_vx + 7), 1))) return rc;

    if (d.inner_len >= 14) {
        const uint8_t *in = frame + d.inner_offset;
        mac_str(v, sizeof(v), in);
        if ((rc = push_field(fields, cap, &n, "eth.inner", "DstMAC", v, NULL,
                             (uint16_t)d.inner_offset, 6))) return rc;
        mac_str(v, sizeof(v), in + 6);
        if ((rc = push_field(fields, cap, &n, "eth.inner", "SrcMAC", v, NULL,
                             (uint16_t)(d.inner_offset + 6), 6))) return rc;
        snprintf(v, sizeof(v), "0x%04x", vxlan_rd16(in + 12));
        if ((rc = push_field(fields, cap, &n, "eth.inner", "EtherType", v, NULL,
                             (uint16_t)(d.inner_offset + 12), 2))) return rc;
        if (vxlan_rd16(in + 12) == 0x0800 && d.inner_len >= 34) {
            ip_str(v, sizeof(v), vxlan_rd32(in + 26));
            if ((rc = push_field(fields, cap, &n, "ip.inner", "SrcIP", v, NULL,
                                 (uint16_t)(d.inner_offset + 26), 4))) return rc;
            ip_str(v, sizeof(v), vxlan_rd32(in + 30));
            if ((rc = push_field(fields, cap, &n, "ip.inner", "DstIP", v, NULL,
                                 (uint16_t)(d.inner_offset + 30), 4))) return rc;
            if (in[23] == 1 && d.inner_len >= 38) {
                snprintf(v, sizeof(v), "%u", in[34]);
                if ((rc = push_field(fields, cap, &n, "icmp.inner", "Type", v, "ICMP type",
                                     (uint16_t)(d.inner_offset + 34), 1))) return rc;
                snprintf(v, sizeof(v), "%u", in[35]);
                if ((rc = push_field(fields, cap, &n, "icmp.inner", "Code", v, NULL,
                                     (uint16_t)(d.inner_offset + 35), 1))) return rc;
            }
        }
    }

    return (int)n;
}
