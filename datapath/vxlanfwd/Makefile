# vxlanfwd — DPDK VXLAN forwarder (optional; requires libdpdk)
CC       ?= gcc
CFLAGS   := -std=c11 -Wall -Wextra -Werror -O2 -fno-omit-frame-pointer -D_GNU_SOURCE
CPPFLAGS := -I. -I../libvxlan/include -D_GNU_SOURCE

DPDK_CFLAGS := $(shell pkg-config --cflags libdpdk 2>/dev/null)
DPDK_LIBS   := $(shell pkg-config --libs libdpdk 2>/dev/null)

SRC = main.c config.c port.c fdb.c fwd.c stats.c
OBJ = $(SRC:.c=.o)
LIBVXLAN = ../libvxlan/libvxlan.a

.PHONY: all clean check-dpdk

all: check-dpdk vxlanfwd

check-dpdk:
	@pkg-config --exists libdpdk || { \
	  echo "libdpdk not found (pkg-config). Install libdpdk-dev to build vxlanfwd."; \
	  echo "OvS baseline (make up/verify) does not require DPDK."; \
	  exit 1; \
	}

vxlanfwd: $(OBJ) $(LIBVXLAN)
	$(CC) -o $@ $(OBJ) $(LIBVXLAN) $(DPDK_LIBS)

$(LIBVXLAN):
	$(MAKE) -C ../libvxlan libvxlan.a

%.o: %.c
	$(CC) $(CPPFLAGS) $(CFLAGS) $(DPDK_CFLAGS) -DHAVE_RTE_HASH -c -o $@ $<

clean:
	rm -f $(OBJ) vxlanfwd
