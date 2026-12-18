#ifndef VXLANFWD_PORT_H
#define VXLANFWD_PORT_H

#include <stdint.h>
#include <rte_mempool.h>

int port_init(uint16_t port_id, struct rte_mempool *mp, uint16_t nb_rx, uint16_t nb_tx);

#endif
