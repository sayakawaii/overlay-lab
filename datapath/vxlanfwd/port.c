#include "port.h"

#include <rte_ethdev.h>
#include <stdio.h>

int port_init(uint16_t port_id, struct rte_mempool *mp, uint16_t nb_rx, uint16_t nb_tx)
{
    struct rte_eth_conf conf = {0};
    struct rte_eth_dev_info info;
    int rc;
    uint16_t q;

    if (!rte_eth_dev_is_valid_port(port_id))
        return -1;

    rc = rte_eth_dev_info_get(port_id, &info);
    if (rc)
        return rc;

    conf.rxmode.mtu = 1500;
    rc = rte_eth_dev_configure(port_id, nb_rx, nb_tx, &conf);
    if (rc < 0)
        return rc;

    for (q = 0; q < nb_rx; q++) {
        rc = rte_eth_rx_queue_setup(port_id, q, 128, rte_eth_dev_socket_id(port_id), NULL, mp);
        if (rc < 0)
            return rc;
    }
    for (q = 0; q < nb_tx; q++) {
        rc = rte_eth_tx_queue_setup(port_id, q, 128, rte_eth_dev_socket_id(port_id), NULL);
        if (rc < 0)
            return rc;
    }

    rc = rte_eth_dev_start(port_id);
    if (rc < 0)
        return rc;

    rte_eth_promiscuous_enable(port_id);
    printf("port %u started\n", port_id);
    return 0;
}
