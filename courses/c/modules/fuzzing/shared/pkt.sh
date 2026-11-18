# the checksummed frame parser the structure-aware lesson fuzzes
# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# mk_pkt DIR: the parser and encoder, a file-reading main and a naive harness, with the bug in
mk_pkt() {
  put "$1/pkt.h" <<'H'
#ifndef PKT_H
#define PKT_H

#include <stddef.h>
#include <stdint.h>

/* A frame is: type (1 byte), length (1 byte), payload, then a 4-byte check
   (big endian) over everything before it. */
#define PKT_OVERHEAD 6
#define PKT_MAX (255 + PKT_OVERHEAD)

/* Write a valid frame for `payload` into `out` (PKT_MAX bytes). Returns its size. */
size_t pkt_encode(uint8_t type, const uint8_t *payload, size_t n, uint8_t *out);

/* Handle one frame. Returns the type handled, or -1 for a malformed frame. */
int pkt_parse(const uint8_t *data, size_t size);

#endif
H
  put "$1/pkt.c" <<'C'
#include "pkt.h"

#include <string.h>

static uint32_t check(const uint8_t *p, size_t n) {
    uint32_t h = 2166136261u;
    for (size_t i = 0; i < n; i++) h = (h ^ p[i]) * 16777619u;
    return h;
}

size_t pkt_encode(uint8_t type, const uint8_t *payload, size_t n, uint8_t *out) {
    if (n > 255) n = 255;
    out[0] = type;
    out[1] = (uint8_t)n;
    memcpy(out + 2, payload, n);
    uint32_t c = check(out, n + 2);
    for (int i = 0; i < 4; i++) out[n + 2 + i] = (uint8_t)(c >> (24 - 8 * i));
    return n + PKT_OVERHEAD;
}

int pkt_parse(const uint8_t *data, size_t size) {
    if (size < PKT_OVERHEAD) return -1;
    size_t n = data[1];
    if (size != n + PKT_OVERHEAD) return -1;
    uint32_t want = 0;
    for (int i = 0; i < 4; i++) want = (want << 8) | data[n + 2 + i];
    if (check(data, n + 2) != want) return -1;
    switch (data[0]) {
    case 1:
        return 1;
    case 2: {
        int sum = 0;
        for (size_t i = 0; i < n; i++) sum += data[2 + i];
        return sum >= 0 ? 2 : -1;
    }
    case 3: {
        char name[8];
        memcpy(name, data + 2, n);
        return name[0] ? 3 : -1;
    }
    default:
        return -1;
    }
}
C
  put "$1/main.c" <<'C'
#include <stdio.h>

#include "pkt.h"

int main(int argc, char **argv) {
    if (argc < 2) return 2;
    FILE *f = fopen(argv[1], "rb");
    if (f == nullptr) return 2;
    uint8_t buf[PKT_MAX + 1];
    size_t n = fread(buf, 1, sizeof buf, f);
    fclose(f);
    printf("type %d\n", pkt_parse(buf, n));
    return 0;
}
C
  put "$1/fuzz/fuzz.c" <<'C'
#include <stddef.h>
#include <stdint.h>

#include "../pkt.h"

/* The naive harness: raw bytes go straight to the parser. */
int LLVMFuzzerTestOneInput(const uint8_t *data, size_t size) {
    pkt_parse(data, size);
    return 0;
}
C
}
