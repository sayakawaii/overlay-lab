#include "vxlan.h"
#include <string.h>

/* Shared wire helpers — used across translation units. */
uint16_t vxlan_rd16(const uint8_t *p);
uint32_t vxlan_rd32(const uint8_t *p);
void vxlan_wr16(uint8_t *p, uint16_t v);
void vxlan_wr32(uint8_t *p, uint32_t v);

uint16_t vxlan_rd16(const uint8_t *p)
{
    return (uint16_t)((p[0] << 8) | p[1]);
}

uint32_t vxlan_rd32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | (uint32_t)p[3];
}

void vxlan_wr16(uint8_t *p, uint16_t v)
{
    p[0] = (uint8_t)(v >> 8);
    p[1] = (uint8_t)(v & 0xff);
}

void vxlan_wr32(uint8_t *p, uint32_t v)
{
    p[0] = (uint8_t)(v >> 24);
    p[1] = (uint8_t)(v >> 16);
    p[2] = (uint8_t)(v >> 8);
    p[3] = (uint8_t)(v & 0xff);
}

const char *vxlan_strerror(vxlan_status_t s)
{
    switch (s) {
    case VXLAN_OK:            return "ok";
    case VXLAN_ERR_TRUNCATED: return "truncated";
    case VXLAN_ERR_NOT_VXLAN: return "not vxlan";
    case VXLAN_ERR_BAD_FLAGS: return "bad flags";
    case VXLAN_ERR_RESERVED:  return "reserved nonzero";
    case VXLAN_ERR_VNI_RANGE: return "vni out of range";
    case VXLAN_ERR_BAD_PROTO: return "bad protocol";
    case VXLAN_ERR_NOSPACE:   return "no space";
    case VXLAN_ERR_INVAL:     return "invalid argument";
    default:                  return "unknown";
    }
}

uint16_t vxlan_ipv4_checksum(const uint8_t *iphdr, size_t ihl_bytes)
{
    uint32_t sum = 0;
    size_t i;

    if (!iphdr || ihl_bytes < 20 || (ihl_bytes & 1u))
        return 0;

    for (i = 0; i < ihl_bytes; i += 2) {
        if (i == 10)
            continue;
        sum += vxlan_rd16(iphdr + i);
    }
    while (sum >> 16)
        sum = (sum & 0xffffu) + (sum >> 16);
    return (uint16_t)(~sum);
}

uint16_t vxlan_entropy_sport(const uint8_t *inner, size_t inner_len)
{
    uint32_t h = 0x811c9dc5u;
    size_t i;

    if (!inner)
        inner_len = 0;
    for (i = 0; i < inner_len && i < 40; i++) {
        h ^= inner[i];
        h *= 16777619u;
    }
    return (uint16_t)(49152u + (h % 16384u));
}
