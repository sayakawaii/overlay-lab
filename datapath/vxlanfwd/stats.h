#ifndef VXLANFWD_STATS_H
#define VXLANFWD_STATS_H

#include <stdint.h>
#include <stdatomic.h>

typedef struct {
    atomic_ullong rx_tenant;
    atomic_ullong tx_underlay;
    atomic_ullong rx_underlay;
    atomic_ullong tx_tenant;
    atomic_ullong encap;
    atomic_ullong decap;
    atomic_ullong drop_parse;
    atomic_ullong drop_fdb;
    atomic_ullong drop_tx;
} fwd_stats_t;

void stats_init(fwd_stats_t *s);
void stats_write_json(const fwd_stats_t *s, const char *path);

#endif
