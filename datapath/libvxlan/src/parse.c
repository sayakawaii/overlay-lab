#include "vxlan.h"
#include <string.h>

uint16_t vxlan_rd16(const uint8_t *p);
uint32_t vxlan_rd32(const uint8_t *p);

vxlan_status_t vxlan_parse(const uint8_t *frame, size_t len,
                           uint16_t expect_dport, vxlan_decap_t *out)
{
    uint16_t etype, dport, sport;
    uint8_t ihl, proto, flags;
    uint32_t vni, reserved24;

    if (!frame || !out)
        return VXLAN_ERR_INVAL;
    if (expect_dport == 0)
        expect_dport = VXLAN_DEFAULT_PORT;

    memset(out, 0, sizeof(*out));

    if (len < VXLAN_OUTER_LEN)
        return VXLAN_ERR_TRUNCATED;

    memcpy(out->outer_dst_mac, frame + 0, 6);
    memcpy(out->outer_src_mac, frame + 6, 6);
    etype = vxlan_rd16(frame + 12);
    if (etype != 0x0800)
        return VXLAN_ERR_BAD_PROTO;

    ihl = (uint8_t)((frame[14] & 0x0f) * 4);
    if (ihl < 20)
        return VXLAN_ERR_BAD_PROTO;
    if (len < (size_t)(14 + ihl + 8 + VXLAN_HDR_LEN))
        return VXLAN_ERR_TRUNCATED;

    proto = frame[23];
    if (proto != 17)
        return VXLAN_ERR_BAD_PROTO;

    out->outer_src_ip = vxlan_rd32(frame + 26);
    out->outer_dst_ip = vxlan_rd32(frame + 30);

    sport = vxlan_rd16(frame + 14 + ihl);
    dport = vxlan_rd16(frame + 14 + ihl + 2);
    out->outer_src_port = sport;
    out->outer_dst_port = dport;
    if (dport != expect_dport)
        return VXLAN_ERR_NOT_VXLAN;

    {
        const uint8_t *vx = frame + 14 + ihl + 8;
        flags = vx[0];
        if ((flags & 0x08) == 0)
            return VXLAN_ERR_BAD_FLAGS;
        reserved24 = ((uint32_t)vx[1] << 16) | ((uint32_t)vx[2] << 8) | vx[3];
        if (reserved24 != 0)
            return VXLAN_ERR_RESERVED;
        vni = ((uint32_t)vx[4] << 16) | ((uint32_t)vx[5] << 8) | vx[6];
        if (vx[7] != 0)
            return VXLAN_ERR_RESERVED;
        if (vni > VXLAN_VNI_MAX)
            return VXLAN_ERR_VNI_RANGE;
        out->vni = vni;
        out->inner_offset = (size_t)(14 + ihl + 8 + VXLAN_HDR_LEN);
        out->inner_len = len - out->inner_offset;
    }
    return VXLAN_OK;
}
