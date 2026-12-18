#ifndef VXLANFWD_FDB_H
#define VXLANFWD_FDB_H

#include "config.h"
#include <stdbool.h>

typedef struct fdb_table fdb_table_t;

fdb_table_t *fdb_create(const fwd_config_t *cfg);
void fdb_free(fdb_table_t *t);

/* Lookup by destination MAC. Returns NULL if miss. */
const fdb_entry_t *fdb_lookup(const fdb_table_t *t, const uint8_t mac[6]);

/* Local member MAC → VNI for BUM classification. */
int fdb_member_vni(const fdb_table_t *t, const uint8_t mac[6], uint32_t *vni_out);

/* First remote FDB entry for a VNI (head-end replication target). */
const fdb_entry_t *fdb_remote_for_vni(const fdb_table_t *t, uint32_t vni);

/* Lookup tenant delivery by VNI. */
bool fdb_vni_known(const fdb_table_t *t, uint32_t vni);

#endif
