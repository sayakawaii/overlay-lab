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

static void roundtrip(const char *tag, const uint8_t *golden, size_t glen)
{
    vxlan_encap_params_t p;
    vxlan_decap_t d;
    uint8_t frame[2048];
    size_t inner_len = glen - VXLAN_OUTER_LEN;
    int n;
    char buf[64];

    memset(&p, 0, sizeof(p));
    memcpy(p.dst_mac, golden + 0, 6);
    memcpy(p.src_mac, golden + 6, 6);
    p.src_ip = rd32(golden + 26);
    p.dst_ip = rd32(golden + 30);
    p.src_port = rd16(golden + 34);
    p.dst_port = 4789;
    p.vni = ((uint32_t)golden[46] << 16) | ((uint32_t)golden[47] << 8) | golden[48];
    p.ttl = golden[22];
    p.tos = golden[15];

    n = vxlan_build_outer(frame, sizeof(frame), &p, inner_len);
    expect_ok("build", n == VXLAN_OUTER_LEN);
    memcpy(frame + VXLAN_OUTER_LEN, golden + VXLAN_OUTER_LEN, inner_len);

    expect_ok("parse", vxlan_parse(frame, VXLAN_OUTER_LEN + inner_len, 0, &d) == VXLAN_OK);
    snprintf(buf, sizeof(buf), "%s vni", tag);
    expect_ok(buf, d.vni == p.vni);
    snprintf(buf, sizeof(buf), "%s ips", tag);
    expect_ok(buf, d.outer_src_ip == p.src_ip && d.outer_dst_ip == p.dst_ip);
    snprintf(buf, sizeof(buf), "%s ports", tag);
    expect_ok(buf, d.outer_src_port == p.src_port && d.outer_dst_port == 4789);
}

int main(void)
{
    roundtrip("vni100", GOLDEN_VNI100, GOLDEN_VNI100_LEN);
    roundtrip("vni200", GOLDEN_VNI200, GOLDEN_VNI200_LEN);

    /* entropy sport in ephemeral range */
    {
        uint16_t s = vxlan_entropy_sport(GOLDEN_VNI100 + 50, GOLDEN_VNI100_LEN - 50);
        expect_ok("entropy range", s >= 49152);
    }

    if (fails) {
        fprintf(stderr, "%d failures\n", fails);
        return 1;
    }
    puts("test_roundtrip: OK");
    return 0;
}
