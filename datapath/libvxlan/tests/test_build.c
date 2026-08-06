#include "vxlan.h"
#include "golden/golden_frames.h"

#include <stdio.h>
#include <string.h>

static int fails;

static void expect_ok(const char *name, int cond)
{
    if (!cond) {
        fprintf(stderr, "FAIL: %s\n", name);
        fails++;
    } else {
        printf("PASS: %s\n", name);
    }
}

static uint32_t rd32(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | p[3];
}

static uint16_t rd16(const uint8_t *p)
{
    return (uint16_t)((p[0] << 8) | p[1]);
}

/* Rebuild outer from golden params; normalize IP ID then compare 50 bytes. */
static void golden_byte_match(const char *tag, const uint8_t *golden, size_t glen)
{
    vxlan_encap_params_t p;
    uint8_t built[VXLAN_OUTER_LEN];
    uint8_t expect[VXLAN_OUTER_LEN];
    int n;
    size_t inner_len;
    char buf[64];

    memset(&p, 0, sizeof(p));
    memcpy(p.dst_mac, golden + 0, 6);
    memcpy(p.src_mac, golden + 6, 6);
    p.src_ip = rd32(golden + 26);
    p.dst_ip = rd32(golden + 30);
    p.src_port = rd16(golden + 34);
    p.dst_port = rd16(golden + 36);
    p.vni = ((uint32_t)golden[46] << 16) | ((uint32_t)golden[47] << 8) | golden[48];
    p.ttl = golden[22];
    p.tos = golden[15];
    inner_len = glen - VXLAN_OUTER_LEN;

    n = vxlan_build_outer(built, sizeof(built), &p, inner_len);
    snprintf(buf, sizeof(buf), "%s build len", tag);
    expect_ok(buf, n == VXLAN_OUTER_LEN);

    memcpy(expect, golden, VXLAN_OUTER_LEN);
    /* Our builder uses IP ID=0; rewrite golden expect to ID=0 and recompute checksum. */
    expect[18] = 0;
    expect[19] = 0;
    {
        uint16_t c = vxlan_ipv4_checksum(expect + 14, 20);
        expect[24] = (uint8_t)(c >> 8);
        expect[25] = (uint8_t)(c & 0xff);
    }

    snprintf(buf, sizeof(buf), "%s outer 50 bytes match (ID normalized)", tag);
    expect_ok(buf, memcmp(built, expect, VXLAN_OUTER_LEN) == 0);

    /* Also assert VXLAN header bytes identical without normalization. */
    snprintf(buf, sizeof(buf), "%s vxlan hdr bytes", tag);
    expect_ok(buf, memcmp(built + 42, golden + 42, 8) == 0);
}

int main(void)
{
    uint8_t out[64];
    vxlan_encap_params_t p;

    golden_byte_match("vni100", GOLDEN_VNI100, GOLDEN_VNI100_LEN);
    golden_byte_match("vni200", GOLDEN_VNI200, GOLDEN_VNI200_LEN);

    memset(&p, 0, sizeof(p));
    p.vni = 0x1000000u; /* > 24-bit */
    expect_ok("vni range", vxlan_build_outer(out, sizeof(out), &p, 0) == VXLAN_ERR_VNI_RANGE);
    expect_ok("nospace", vxlan_build_outer(out, 10, &p, 0) == VXLAN_ERR_NOSPACE ||
                         vxlan_build_outer(out, 10, &p, 0) == VXLAN_ERR_VNI_RANGE);
    p.vni = 100;
    expect_ok("nospace 10", vxlan_build_outer(out, 10, &p, 64) == VXLAN_ERR_NOSPACE);
    expect_ok("inval null", vxlan_build_outer(NULL, 50, &p, 0) == VXLAN_ERR_INVAL);

    if (fails) {
        fprintf(stderr, "%d failures\n", fails);
        return 1;
    }
    puts("test_build: OK");
    return 0;
}
