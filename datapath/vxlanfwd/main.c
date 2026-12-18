#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <signal.h>
#include <unistd.h>
#include <getopt.h>

#include <rte_eal.h>
#include <rte_ethdev.h>
#include <rte_mempool.h>
#include <rte_lcore.h>

#include "config.h"
#include "port.h"
#include "fdb.h"
#include "fwd.h"
#include "stats.h"

static volatile int force_quit;

static void on_signal(int sig)
{
    (void)sig;
    force_quit = 1;
}

static void usage(const char *prog)
{
    fprintf(stderr,
            "Usage: %s EAL_ARGS -- --config PATH [--prefetch 0|1] [--burst N]\n",
            prog);
}

int main(int argc, char **argv)
{
    int ret;
    char *config_path = NULL;
    int prefetch = 1;
    int burst_override = -1;
    fwd_ctx_t ctx;
    struct rte_mempool *mp;
    uint16_t nb_ports;

    ret = rte_eal_init(argc, argv);
    if (ret < 0)
        rte_exit(EXIT_FAILURE, "EAL init failed\n");
    argc -= ret;
    argv += ret;

    while (1) {
        static struct option opts[] = {
            {"config", required_argument, 0, 'c'},
            {"prefetch", required_argument, 0, 'p'},
            {"burst", required_argument, 0, 'b'},
            {"help", no_argument, 0, 'h'},
            {0, 0, 0, 0},
        };
        int c = getopt_long(argc, argv, "c:p:b:h", opts, NULL);
        if (c == -1)
            break;
        switch (c) {
        case 'c': config_path = optarg; break;
        case 'p': prefetch = atoi(optarg); break;
        case 'b': burst_override = atoi(optarg); break;
        case 'h': usage(argv[0]); return 0;
        default: usage(argv[0]); return 1;
        }
    }
    if (!config_path) {
        usage(argv[0]);
        return 1;
    }

    memset(&ctx, 0, sizeof(ctx));
    if (config_load(config_path, &ctx.cfg) != 0)
        rte_exit(EXIT_FAILURE, "failed to load config %s\n", config_path);
    if (burst_override > 0)
        ctx.cfg.burst = (uint16_t)burst_override;
    ctx.use_prefetch = prefetch;
    ctx.force_quit = &force_quit;
    stats_init(&ctx.stats);

    nb_ports = rte_eth_dev_count_avail();
    if (nb_ports < 2)
        rte_exit(EXIT_FAILURE, "need >=2 ports, got %u\n", nb_ports);

    mp = rte_pktmbuf_pool_create("mbuf_pool", 8192, 256, 0,
                                 RTE_MBUF_DEFAULT_BUF_SIZE, rte_socket_id());
    if (!mp)
        rte_exit(EXIT_FAILURE, "mbuf pool failed\n");

    if (port_init(ctx.cfg.tenant_port, mp, 1, 1) < 0 ||
        port_init(ctx.cfg.underlay_port, mp, 1, 1) < 0)
        rte_exit(EXIT_FAILURE, "port init failed\n");

    ctx.fdb = fdb_create(&ctx.cfg);
    if (!ctx.fdb)
        rte_exit(EXIT_FAILURE, "fdb create failed\n");

    signal(SIGINT, on_signal);
    signal(SIGTERM, on_signal);

    printf("vxlanfwd starting: local_ip=0x%08x fdb=%zu stats=%s\n",
           ctx.cfg.local_ip, ctx.cfg.fdb_count, ctx.cfg.stats_path);

    fwd_loop(&ctx);

    printf("vxlanfwd shutting down\n");
    stats_write_json(&ctx.stats, ctx.cfg.stats_path);
    fdb_free(ctx.fdb);
    rte_eal_cleanup();
    return 0;
}
