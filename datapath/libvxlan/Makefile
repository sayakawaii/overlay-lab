# libvxlan — dependency-free C11 VXLAN encap/decap
CC       ?= gcc
CFLAGS   ?= -std=c11 -Wall -Wextra -Werror -O2 -fno-omit-frame-pointer
CPPFLAGS += -Iinclude
AR       ?= ar

SRC = src/checksum.c src/build.c src/parse.c src/describe.c
OBJ = $(SRC:.c=.o)

.PHONY: all clean test fuzz lib

all: libvxlan.a

lib: libvxlan.a

libvxlan.a: $(OBJ)
	$(AR) rcs $@ $^

src/%.o: src/%.c include/vxlan.h
	$(CC) $(CPPFLAGS) $(CFLAGS) -c -o $@ $<

TEST_CFLAGS = $(CFLAGS) -fsanitize=address,undefined -fno-omit-frame-pointer
TEST_LIBS   = -fsanitize=address,undefined

tests/test_parse: tests/test_parse.c libvxlan.a
	$(CC) $(CPPFLAGS) -Itests $(TEST_CFLAGS) -o $@ tests/test_parse.c libvxlan.a $(TEST_LIBS)

tests/test_build: tests/test_build.c libvxlan.a
	$(CC) $(CPPFLAGS) -Itests $(TEST_CFLAGS) -o $@ tests/test_build.c libvxlan.a $(TEST_LIBS)

tests/test_roundtrip: tests/test_roundtrip.c libvxlan.a
	$(CC) $(CPPFLAGS) -Itests $(TEST_CFLAGS) -o $@ tests/test_roundtrip.c libvxlan.a $(TEST_LIBS)

test: tests/test_parse tests/test_build tests/test_roundtrip
	./tests/test_parse
	./tests/test_build
	./tests/test_roundtrip

# Fuzz: requires clang with libFuzzer. Seeds from golden bins.
fuzz: libvxlan.a
	@command -v clang >/dev/null || { echo "clang required for fuzz"; exit 1; }
	mkdir -p fuzz/corpus fuzz/artifacts
	cp -f tests/golden/frame_vni100.bin tests/golden/frame_vni200.bin fuzz/corpus/ 2>/dev/null || true
	clang -std=c11 -Wall -Wextra -Werror -O1 -g \
	  -fsanitize=fuzzer,address,undefined -fno-omit-frame-pointer \
	  -Iinclude fuzz/fuzz_parse.c src/checksum.c src/build.c src/parse.c src/describe.c \
	  -o fuzz/fuzz_parse
	./fuzz/fuzz_parse fuzz/corpus -artifact_prefix=fuzz/artifacts/ -max_total_time=600

clean:
	rm -f $(OBJ) libvxlan.a tests/test_parse tests/test_build tests/test_roundtrip fuzz/fuzz_parse
