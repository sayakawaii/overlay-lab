#ifndef VXLANFWD_FWD_H
#define VXLANFWD_FWD_H

#include "config.h"
#include "fdb.h"
#include "stats.h"

#include <stdbool.h>

typedef struct {
    fwd_config_t cfg;
    fdb_table_t *fdb;
    fwd_stats_t stats;
    volatile int *force_quit;
    int use_prefetch;
} fwd_ctx_t;

int fwd_loop(fwd_ctx_t *ctx);

#endif
