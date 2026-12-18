#ifndef VXLANFWD_CONFIG_H
#define VXLANFWD_CONFIG_H

#include <stdint.h>
#include <stddef.h>

#define VXLANFWD_MAX_FDB 64
#define VXLANFWD_MAX_PORTS 8
#define VXLANFWD_MAX_MEMBERS 64

typedef struct {
    uint8_t  mac[6];
    uint32_t vni;
    uint32_t underlay_ip;   /* host order */
    uint8_t  underlay_mac[6];
    uint16_t tenant_port;
} fdb_entry_t;

typedef struct {
    uint8_t  mac[6];
    uint32_t vni;
} member_t;

typedef struct {
    uint16_t tenant_port;
    uint16_t underlay_port;
    uint8_t  local_mac[6];
    uint32_t local_ip;
    uint16_t burst;
    char     stats_path[256];
    fdb_entry_t fdb[VXLANFWD_MAX_FDB];
    size_t   fdb_count;
    member_t members[VXLANFWD_MAX_MEMBERS];
    size_t   member_count;
} fwd_config_t;

int config_load(const char *path, fwd_config_t *cfg);

#endif
