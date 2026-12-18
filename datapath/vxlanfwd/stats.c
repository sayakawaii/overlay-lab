#include "stats.h"

#include <stdio.h>
#include <string.h>

void stats_init(fwd_stats_t *s)
{
    memset(s, 0, sizeof(*s));
}

void stats_write_json(const fwd_stats_t *s, const char *path)
{
    FILE *f = fopen(path, "w");
    if (!f)
        return;
    fprintf(f,
            "{\n"
            "  \"rx_tenant\": %llu,\n"
            "  \"tx_underlay\": %llu,\n"
            "  \"rx_underlay\": %llu,\n"
            "  \"tx_tenant\": %llu,\n"
            "  \"encap\": %llu,\n"
            "  \"decap\": %llu,\n"
            "  \"drop_parse\": %llu,\n"
            "  \"drop_fdb\": %llu,\n"
            "  \"drop_tx\": %llu\n"
            "}\n",
            (unsigned long long)atomic_load(&s->rx_tenant),
            (unsigned long long)atomic_load(&s->tx_underlay),
            (unsigned long long)atomic_load(&s->rx_underlay),
            (unsigned long long)atomic_load(&s->tx_tenant),
            (unsigned long long)atomic_load(&s->encap),
            (unsigned long long)atomic_load(&s->decap),
            (unsigned long long)atomic_load(&s->drop_parse),
            (unsigned long long)atomic_load(&s->drop_fdb),
            (unsigned long long)atomic_load(&s->drop_tx));
    fclose(f);
}
