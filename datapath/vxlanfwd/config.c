#include "config.h"

#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <ctype.h>

static int parse_mac(const char *s, uint8_t mac[6])
{
    unsigned a[6];
    if (sscanf(s, "%x:%x:%x:%x:%x:%x", &a[0], &a[1], &a[2], &a[3], &a[4], &a[5]) != 6)
        return -1;
    for (int i = 0; i < 6; i++)
        mac[i] = (uint8_t)a[i];
    return 0;
}

static int parse_ip(const char *s, uint32_t *out)
{
    unsigned a, b, c, d;
    if (sscanf(s, "%u.%u.%u.%u", &a, &b, &c, &d) != 4)
        return -1;
    *out = (a << 24) | (b << 16) | (c << 8) | d;
    return 0;
}

int config_load(const char *path, fwd_config_t *cfg)
{
    FILE *f;
    char line[512];

    memset(cfg, 0, sizeof(*cfg));
    cfg->burst = 32;
    snprintf(cfg->stats_path, sizeof(cfg->stats_path),
             "/run/overlay-lab/vxlanfwd-stats.json");
    cfg->tenant_port = 0;
    cfg->underlay_port = 1;

    f = fopen(path, "r");
    if (!f)
        return -1;

    while (fgets(line, sizeof(line), f)) {
        char *p = line;
        while (isspace((unsigned char)*p)) p++;
        if (*p == '#' || *p == '\0' || *p == '\n')
            continue;
        char *nl = strchr(p, '\n');
        if (nl) *nl = '\0';

        if (strncmp(p, "port,", 5) == 0) {
            unsigned id;
            char role[32];
            if (sscanf(p, "port,%u,%31s", &id, role) == 2) {
                if (strcmp(role, "tenant") == 0)
                    cfg->tenant_port = (uint16_t)id;
                else if (strcmp(role, "underlay") == 0)
                    cfg->underlay_port = (uint16_t)id;
            }
        } else if (strncmp(p, "local_ip,", 9) == 0) {
            parse_ip(p + 9, &cfg->local_ip);
        } else if (strncmp(p, "local_mac,", 10) == 0) {
            parse_mac(p + 10, cfg->local_mac);
        } else if (strncmp(p, "burst,", 6) == 0) {
            cfg->burst = (uint16_t)atoi(p + 6);
            if (cfg->burst == 0)
                cfg->burst = 32;
        } else if (strncmp(p, "stats,", 6) == 0) {
            snprintf(cfg->stats_path, sizeof(cfg->stats_path), "%s", p + 6);
        } else if (strncmp(p, "member,", 7) == 0) {
            char macs[32];
            unsigned vni;
            if (cfg->member_count >= VXLANFWD_MAX_MEMBERS)
                continue;
            if (sscanf(p, "member,%31[^,],%u", macs, &vni) == 2) {
                if (parse_mac(macs, cfg->members[cfg->member_count].mac) == 0) {
                    cfg->members[cfg->member_count].vni = vni;
                    cfg->member_count++;
                }
            }
        } else if (strncmp(p, "fdb,", 4) == 0) {
            /* fdb,mac,vni,underlay_ip,underlay_mac */
            char macs[32], umac[32], uip[32];
            unsigned vni;
            if (cfg->fdb_count >= VXLANFWD_MAX_FDB)
                continue;
            if (sscanf(p, "fdb,%31[^,],%u,%31[^,],%31s", macs, &vni, uip, umac) == 4) {
                fdb_entry_t *e = &cfg->fdb[cfg->fdb_count];
                if (parse_mac(macs, e->mac) == 0 &&
                    parse_mac(umac, e->underlay_mac) == 0 &&
                    parse_ip(uip, &e->underlay_ip) == 0) {
                    e->vni = vni;
                    e->tenant_port = cfg->tenant_port;
                    cfg->fdb_count++;
                }
            }
        }
    }
    fclose(f);
    return 0;
}
