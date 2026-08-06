#include "vxlan.h"
#include "golden/golden_frames.h"

#include <stdio.h>
#include <string.h>
#include <stdlib.h>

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

static uint32_t be_ip(const uint8_t *p)
{
    return ((uint32_t)p[0] << 24) | ((uint32_t)p[1] << 16) |
           ((uint32_t)p[2] << 8) | p[3];
}

static void check_parse(const char *tag, const uint8_t *frame, size_t len, uint32_t want_vni)
{
    vxlan_decap_t d;
    vxlan_status_t st = vxlan_parse(frame, len, 0, &d);
    char buf[128];
    snprintf(buf, sizeof(buf), "%s parse ok", tag);
    expect_ok(buf, st == VXLAN_OK);
    snprintf(buf, sizeof(buf), "%s vni", tag);
    expect_ok(buf, d.vni == want_vni);
    snprintf(buf, sizeof(buf), "%s outer ip", tag);
    expect_ok(buf, d.outer_src_ip == 0xc0a86401u && d.outer_dst_ip == 0xc0a86402u);
    snprintf(buf, sizeof(buf), "%s dport", tag);
    expect_ok(buf, d.outer_dst_port == 4789);
    snprintf(buf, sizeof(buf), "%s inner_offset", tag);
    expect_ok(buf, d.inner_offset == 50);
}

int main(void)
{
    check_parse("vni100", GOLDEN_VNI100, GOLDEN_VNI100_LEN, 100);
    check_parse("vni200", GOLDEN_VNI200, GOLDEN_VNI200_LEN, 200);

    /* IPv4 checksum of golden outer IP header must match on-wire. */
    {
        uint16_t wire = (uint16_t)((GOLDEN_VNI100[24] << 8) | GOLDEN_VNI100[25]);
        uint8_t ip[20];
        uint16_t calc;
        memcpy(ip, GOLDEN_VNI100 + 14, 20);
        calc = vxlan_ipv4_checksum(ip, 20);
        expect_ok("ipv4 checksum matches golden", calc == wire);
    }

    /* Truncation / error paths — must not crash. */
    {
        vxlan_decap_t d;
        uint8_t tiny[1] = {0};
        expect_ok("trunc 0", vxlan_parse(NULL, 0, 0, &d) == VXLAN_ERR_INVAL);
        expect_ok("trunc 1", vxlan_parse(tiny, 1, 0, &d) == VXLAN_ERR_TRUNCATED);
        expect_ok("trunc 13", vxlan_parse(GOLDEN_VNI100, 13, 0, &d) == VXLAN_ERR_TRUNCATED);
        expect_ok("trunc 49", vxlan_parse(GOLDEN_VNI100, 49, 0, &d) == VXLAN_ERR_TRUNCATED);
        expect_ok("len 50 ok-ish", vxlan_parse(GOLDEN_VNI100, 50, 0, &d) == VXLAN_OK);

        uint8_t bad[64];
        memcpy(bad, GOLDEN_VNI100, 50);
        bad[42] = 0x00; /* clear I flag */
        expect_ok("bad flags", vxlan_parse(bad, 50, 0, &d) == VXLAN_ERR_BAD_FLAGS);

        memcpy(bad, GOLDEN_VNI100, 50);
        bad[36] = 0x12; bad[37] = 0x34; /* wrong dport */
        expect_ok("not vxlan port", vxlan_parse(bad, 50, 0, &d) == VXLAN_ERR_NOT_VXLAN);

        memcpy(bad, GOLDEN_VNI100, 50);
        bad[12] = 0x86; bad[13] = 0xdd; /* IPv6 ethertype */
        expect_ok("bad ethertype", vxlan_parse(bad, 50, 0, &d) == VXLAN_ERR_BAD_PROTO);
    }

    /* describe on golden */
    {
        vxlan_field_t fields[64];
        int n = vxlan_describe(GOLDEN_VNI100, GOLDEN_VNI100_LEN, 0, fields, 64);
        int found_vni = 0, i;
        expect_ok("describe count", n > 10);
        for (i = 0; i < n; i++) {
            if (strcmp(fields[i].name, "VNI") == 0 && strcmp(fields[i].value, "100") == 0)
                found_vni = 1;
        }
        expect_ok("describe VNI 100", found_vni);
    }

    (void)be_ip;
    if (fails) {
        fprintf(stderr, "%d failures\n", fails);
        return 1;
    }
    puts("test_parse: OK");
    return 0;
}
