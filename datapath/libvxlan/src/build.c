#include "vxlan.h"
#include <string.h>

uint16_t vxlan_rd16(const uint8_t *p);
uint32_t vxlan_rd32(const uint8_t *p);
void vxlan_wr16(uint8_t *p, uint16_t v);
void vxlan_wr32(uint8_t *p, uint32_t v);

int vxlan_build_outer(uint8_t *out, size_t out_cap,
                      const vxlan_encap_params_t *p, size_t inner_len)
{
    uint16_t sport, dport, udp_len, total_len, csum;
    uint8_t ttl;
    uint32_t vni;

    if (!out || !p)
        return VXLAN_ERR_INVAL;
    if (out_cap < VXLAN_OUTER_LEN)
        return VXLAN_ERR_NOSPACE;
    if (p->vni > VXLAN_VNI_MAX)
        return VXLAN_ERR_VNI_RANGE;

    vni = p->vni;
    ttl = p->ttl ? p->ttl : 64;
    dport = p->dst_port ? p->dst_port : VXLAN_DEFAULT_PORT;
    /* Caller should set src_port via vxlan_entropy_sport(inner); 0 → fixed ephemeral. */
    sport = p->src_port ? p->src_port : 49152;

    udp_len = (uint16_t)(8 + VXLAN_HDR_LEN + inner_len);
    total_len = (uint16_t)(20 + udp_len);

    memset(out, 0, VXLAN_OUTER_LEN);

    memcpy(out + 0, p->dst_mac, 6);
    memcpy(out + 6, p->src_mac, 6);
    vxlan_wr16(out + 12, 0x0800);

    /* IPv4: identification fixed to 0 for deterministic builds (testable). */
    out[14] = 0x45;
    out[15] = p->tos;
    vxlan_wr16(out + 16, total_len);
    vxlan_wr16(out + 18, 0);
    vxlan_wr16(out + 20, 0x4000);
    out[22] = ttl;
    out[23] = 17;
    vxlan_wr16(out + 24, 0);
    vxlan_wr32(out + 26, p->src_ip);
    vxlan_wr32(out + 30, p->dst_ip);
    csum = vxlan_ipv4_checksum(out + 14, 20);
    vxlan_wr16(out + 24, csum);

    vxlan_wr16(out + 34, sport);
    vxlan_wr16(out + 36, dport);
    vxlan_wr16(out + 38, udp_len);
    vxlan_wr16(out + 40, 0);
    (void)p->udp_checksum;

    out[42] = 0x08;
    out[43] = 0;
    out[44] = 0;
    out[45] = 0;
    out[46] = (uint8_t)((vni >> 16) & 0xff);
    out[47] = (uint8_t)((vni >> 8) & 0xff);
    out[48] = (uint8_t)(vni & 0xff);
    out[49] = 0;

    return VXLAN_OUTER_LEN;
}
