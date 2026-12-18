#include "fdb.h"

#include <stdlib.h>
#include <string.h>

#ifdef HAVE_RTE_HASH
#include <rte_hash.h>
#include <rte_jhash.h>
#endif

struct fdb_table {
    fdb_entry_t entries[VXLANFWD_MAX_FDB];
    size_t count;
    member_t members[VXLANFWD_MAX_MEMBERS];
    size_t member_count;
#ifdef HAVE_RTE_HASH
    struct rte_hash *hash;
#endif
};

fdb_table_t *fdb_create(const fwd_config_t *cfg)
{
    fdb_table_t *t = calloc(1, sizeof(*t));
    if (!t)
        return NULL;
    t->count = cfg->fdb_count;
    memcpy(t->entries, cfg->fdb, sizeof(fdb_entry_t) * cfg->fdb_count);
    t->member_count = cfg->member_count;
    memcpy(t->members, cfg->members, sizeof(member_t) * cfg->member_count);

#ifdef HAVE_RTE_HASH
    struct rte_hash_parameters hp = {
        .name = "vxlanfwd_fdb",
        .entries = VXLANFWD_MAX_FDB * 2,
        .key_len = 6,
        .hash_func = rte_jhash,
        .hash_func_init_val = 0,
        .socket_id = 0,
    };
    t->hash = rte_hash_create(&hp);
    if (t->hash) {
        for (size_t i = 0; i < t->count; i++)
            rte_hash_add_key_data(t->hash, t->entries[i].mac, &t->entries[i]);
    }
#endif
    return t;
}

void fdb_free(fdb_table_t *t)
{
    if (!t)
        return;
#ifdef HAVE_RTE_HASH
    if (t->hash)
        rte_hash_free(t->hash);
#endif
    free(t);
}

const fdb_entry_t *fdb_lookup(const fdb_table_t *t, const uint8_t mac[6])
{
    if (!t)
        return NULL;
#ifdef HAVE_RTE_HASH
    if (t->hash) {
        fdb_entry_t *e = NULL;
        if (rte_hash_lookup_data(t->hash, mac, (void **)&e) >= 0)
            return e;
        return NULL;
    }
#endif
    for (size_t i = 0; i < t->count; i++) {
        if (memcmp(t->entries[i].mac, mac, 6) == 0)
            return &t->entries[i];
    }
    return NULL;
}

bool fdb_vni_known(const fdb_table_t *t, uint32_t vni)
{
    if (!t)
        return false;
    for (size_t i = 0; i < t->count; i++) {
        if (t->entries[i].vni == vni)
            return true;
    }
    for (size_t i = 0; i < t->member_count; i++) {
        if (t->members[i].vni == vni)
            return true;
    }
    return false;
}

int fdb_member_vni(const fdb_table_t *t, const uint8_t mac[6], uint32_t *vni_out)
{
    if (!t)
        return -1;
    for (size_t i = 0; i < t->member_count; i++) {
        if (memcmp(t->members[i].mac, mac, 6) == 0) {
            *vni_out = t->members[i].vni;
            return 0;
        }
    }
    return -1;
}

const fdb_entry_t *fdb_remote_for_vni(const fdb_table_t *t, uint32_t vni)
{
    if (!t)
        return NULL;
    for (size_t i = 0; i < t->count; i++) {
        if (t->entries[i].vni == vni)
            return &t->entries[i];
    }
    return NULL;
}
