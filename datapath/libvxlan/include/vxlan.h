/* datapath/libvxlan/include/vxlan.h — public API (do not change field contracts) */
#ifndef LIBVXLAN_H
#define LIBVXLAN_H

#include <stdint.h>
#include <stddef.h>

#define VXLAN_HDR_LEN       8
#define VXLAN_OUTER_LEN     50   /* Eth(14) + IPv4(20) + UDP(8) + VXLAN(8) */
#define VXLAN_DEFAULT_PORT  4789
#define VXLAN_VNI_MAX       0xFFFFFFu

typedef enum {
    VXLAN_OK            =  0,
    VXLAN_ERR_TRUNCATED = -1,
    VXLAN_ERR_NOT_VXLAN = -2,
    VXLAN_ERR_BAD_FLAGS = -3,
    VXLAN_ERR_RESERVED  = -4,
    VXLAN_ERR_VNI_RANGE = -5,
    VXLAN_ERR_BAD_PROTO = -6,
    VXLAN_ERR_NOSPACE   = -7,
    VXLAN_ERR_INVAL     = -8,
} vxlan_status_t;

typedef struct {
    uint8_t  src_mac[6], dst_mac[6];
    uint32_t src_ip, dst_ip;    /* host byte order */
    uint16_t src_port;          /* 0 = entropy from inner 5-tuple */
    uint16_t dst_port;          /* 0 = VXLAN_DEFAULT_PORT */
    uint32_t vni;               /* 24-bit */
    uint8_t  ttl;               /* 0 = 64 */
    uint8_t  tos;
    int      udp_checksum;      /* 0 = zero (RFC 7348 default); 1 = compute */
} vxlan_encap_params_t;

typedef struct {
    uint32_t vni;
    uint32_t outer_src_ip, outer_dst_ip;
    uint8_t  outer_src_mac[6], outer_dst_mac[6];
    uint16_t outer_src_port, outer_dst_port;
    size_t   inner_offset;
    size_t   inner_len;
} vxlan_decap_t;

int vxlan_build_outer(uint8_t *out, size_t out_cap,
                      const vxlan_encap_params_t *p, size_t inner_len);

vxlan_status_t vxlan_parse(const uint8_t *frame, size_t len,
                           uint16_t expect_dport, vxlan_decap_t *out);

uint16_t vxlan_entropy_sport(const uint8_t *inner, size_t inner_len);

uint16_t vxlan_ipv4_checksum(const uint8_t *iphdr, size_t ihl_bytes);

typedef struct {
    char     layer[16];
    char     name[24];
    char     value[64];
    char     desc[96];
    uint16_t offset;
    uint16_t length;
} vxlan_field_t;

int vxlan_describe(const uint8_t *frame, size_t len, uint16_t expect_dport,
                   vxlan_field_t *fields, size_t cap);

const char *vxlan_strerror(vxlan_status_t s);

#endif /* LIBVXLAN_H */
