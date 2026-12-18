#include "fwd.h"

#include <rte_ethdev.h>
#include <rte_mbuf.h>
#include <rte_prefetch.h>
#include <string.h>
#include <stdio.h>

#include "vxlan.h"

static void free_burst(struct rte_mbuf **pkts, uint16_t n)
{
    for (uint16_t i = 0; i < n; i++)
        rte_pktmbuf_free(pkts[i]);
}

static int encap_one(fwd_ctx_t *ctx, struct rte_mbuf *m)
{
    const uint8_t *data = rte_pktmbuf_mtod(m, const uint8_t *);
    uint32_t pkt_len = rte_pktmbuf_pkt_len(m);
    const fdb_entry_t *e;
    vxlan_encap_params_t p;
    uint8_t *outer;
    int n;

    if (pkt_len < 14) {
        atomic_fetch_add(&ctx->stats.drop_fdb, 1);
        return -1;
    }

    e = fdb_lookup(ctx->fdb, data); /* dst MAC */
    if (!e) {
        uint32_t vni = 0;
        if ((data[0] & 0x01) == 0) {
            atomic_fetch_add(&ctx->stats.drop_fdb, 1);
            return -1;
        }
        if (fdb_member_vni(ctx->fdb, data + 6, &vni) != 0) {
            atomic_fetch_add(&ctx->stats.drop_fdb, 1);
            return -1;
        }
        e = fdb_remote_for_vni(ctx->fdb, vni);
        if (!e) {
            atomic_fetch_add(&ctx->stats.drop_fdb, 1);
            return -1;
        }
    }

    if (rte_pktmbuf_headroom(m) < VXLAN_OUTER_LEN) {
        atomic_fetch_add(&ctx->stats.drop_tx, 1);
        return -1;
    }

    memset(&p, 0, sizeof(p));
    memcpy(p.dst_mac, e->underlay_mac, 6);
    memcpy(p.src_mac, ctx->cfg.local_mac, 6);
    p.src_ip = ctx->cfg.local_ip;
    p.dst_ip = e->underlay_ip;
    p.src_port = vxlan_entropy_sport(data, pkt_len);
    p.dst_port = VXLAN_DEFAULT_PORT;
    p.vni = e->vni;
    p.ttl = 64;

    outer = (uint8_t *)rte_pktmbuf_prepend(m, VXLAN_OUTER_LEN);
    if (!outer) {
        atomic_fetch_add(&ctx->stats.drop_tx, 1);
        return -1;
    }
    n = vxlan_build_outer(outer, VXLAN_OUTER_LEN, &p, pkt_len);
    if (n < 0) {
        rte_pktmbuf_adj(m, VXLAN_OUTER_LEN);
        atomic_fetch_add(&ctx->stats.drop_tx, 1);
        return -1;
    }
    atomic_fetch_add(&ctx->stats.encap, 1);
    return 0;
}

static int decap_one(fwd_ctx_t *ctx, struct rte_mbuf *m)
{
    uint8_t *data = rte_pktmbuf_mtod(m, uint8_t *);
    uint32_t pkt_len = rte_pktmbuf_pkt_len(m);
    vxlan_decap_t d;
    vxlan_status_t st;

    st = vxlan_parse(data, pkt_len, 0, &d);
    if (st != VXLAN_OK) {
        atomic_fetch_add(&ctx->stats.drop_parse, 1);
        return -1;
    }
    if (!fdb_vni_known(ctx->fdb, d.vni)) {
        atomic_fetch_add(&ctx->stats.drop_parse, 1);
        return -1;
    }
    if (rte_pktmbuf_adj(m, (uint16_t)d.inner_offset) == NULL) {
        atomic_fetch_add(&ctx->stats.drop_tx, 1);
        return -1;
    }
    atomic_fetch_add(&ctx->stats.decap, 1);
    return 0;
}

static void process_tenant_rx(fwd_ctx_t *ctx)
{
    struct rte_mbuf *pkts[64];
    struct rte_mbuf *tx[64];
    uint16_t nb, i, ntx = 0;
    uint16_t burst = ctx->cfg.burst;
    if (burst > 64)
        burst = 64;

    nb = rte_eth_rx_burst(ctx->cfg.tenant_port, 0, pkts, burst);
    if (nb == 0)
        return;
    atomic_fetch_add(&ctx->stats.rx_tenant, nb);

    for (i = 0; i < nb; i++) {
        if (ctx->use_prefetch && i + 1 < nb)
            rte_prefetch0(rte_pktmbuf_mtod(pkts[i + 1], void *));
        if (encap_one(ctx, pkts[i]) == 0)
            tx[ntx++] = pkts[i];
        else
            rte_pktmbuf_free(pkts[i]);
    }
    if (ntx) {
        uint16_t sent = rte_eth_tx_burst(ctx->cfg.underlay_port, 0, tx, ntx);
        atomic_fetch_add(&ctx->stats.tx_underlay, sent);
        if (sent < ntx) {
            atomic_fetch_add(&ctx->stats.drop_tx, ntx - sent);
            free_burst(&tx[sent], ntx - sent);
        }
    }
}

static void process_underlay_rx(fwd_ctx_t *ctx)
{
    struct rte_mbuf *pkts[64];
    struct rte_mbuf *tx[64];
    uint16_t nb, i, ntx = 0;
    uint16_t burst = ctx->cfg.burst;
    if (burst > 64)
        burst = 64;

    nb = rte_eth_rx_burst(ctx->cfg.underlay_port, 0, pkts, burst);
    if (nb == 0)
        return;
    atomic_fetch_add(&ctx->stats.rx_underlay, nb);

    for (i = 0; i < nb; i++) {
        if (ctx->use_prefetch && i + 1 < nb)
            rte_prefetch0(rte_pktmbuf_mtod(pkts[i + 1], void *));
        if (decap_one(ctx, pkts[i]) == 0)
            tx[ntx++] = pkts[i];
        else
            rte_pktmbuf_free(pkts[i]);
    }
    if (ntx) {
        uint16_t sent = rte_eth_tx_burst(ctx->cfg.tenant_port, 0, tx, ntx);
        atomic_fetch_add(&ctx->stats.tx_tenant, sent);
        if (sent < ntx) {
            atomic_fetch_add(&ctx->stats.drop_tx, ntx - sent);
            free_burst(&tx[sent], ntx - sent);
        }
    }
}

int fwd_loop(fwd_ctx_t *ctx)
{
    uint64_t last_stats = 0;
    printf("fwd_loop: tenant=%u underlay=%u burst=%u prefetch=%d\n",
           ctx->cfg.tenant_port, ctx->cfg.underlay_port, ctx->cfg.burst, ctx->use_prefetch);

    while (!*ctx->force_quit) {
        process_tenant_rx(ctx);
        process_underlay_rx(ctx);

        uint64_t now = rte_rdtsc(); /* coarse periodic flush */
        if (now - last_stats > (uint64_t)rte_get_tsc_hz()) {
            stats_write_json(&ctx->stats, ctx->cfg.stats_path);
            last_stats = now;
        }
    }
    stats_write_json(&ctx->stats, ctx->cfg.stats_path);
    return 0;
}
