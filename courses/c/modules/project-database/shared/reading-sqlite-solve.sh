solve_reading_sqlite() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  cat > "$D/sqlite.c" <<'DB_EOF'
#include <stdlib.h>
#include <string.h>
#include "sqlite.h"

/* SQLite stores its integers big-endian, the opposite of this project's own pages. */
static uint32_t be16(const uint8_t *p) { return (uint32_t)p[0] << 8 | p[1]; }
static uint32_t be32(const uint8_t *p) {
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

bool sqlite_read_header(const char *path, sqlite_header *h, char *err, size_t errsz) {
    FILE *f = fopen(path, "rb");
    if (!f) {
        snprintf(err, errsz, "cannot open %s", path);
        return false;
    }
    uint8_t b[100];
    size_t n = fread(b, 1, sizeof b, f);
    fclose(f);
    if (n < sizeof b || memcmp(b, "SQLite format 3", 16) != 0) {
        snprintf(err, errsz, "%s is not a SQLite database", path);
        return false;
    }
    h->page_size = be16(b + 16);
    if (h->page_size == 1) h->page_size = 65536; /* 65536 does not fit in two bytes */
    h->page_count = be32(b + 28);
    h->schema_format = be32(b + 44);
    h->encoding = be32(b + 56);
    h->user_version = be32(b + 60);
    if (h->page_size < 512 || (h->page_size & (h->page_size - 1)) != 0) {
        snprintf(err, errsz, "page size %u is not a valid SQLite page size", h->page_size);
        return false;
    }
    return true;
}

int sqlite_varint(const uint8_t *p, uint64_t *out) {
    uint64_t v = 0;
    for (int i = 0; i < 8; i++) {
        v = v << 7 | (p[i] & 0x7f);
        if (!(p[i] & 0x80)) {
            *out = v;
            return i + 1;
        }
    }
    *out = v << 8 | p[8]; /* the ninth byte contributes all eight bits */
    return 9;
}

/* How many bytes a column of this serial type takes in the record body. */
static size_t serial_size(uint64_t t) {
    static const size_t fixed[] = {0, 1, 2, 3, 4, 6, 8, 8, 0, 0};
    if (t < 10) return fixed[t];
    return t >= 12 ? (size_t)(t - 12) / 2 : 0;
}

static int64_t serial_int(uint64_t t, const uint8_t *p) {
    if (t == 8) return 0;
    if (t == 9) return 1;
    int64_t v = 0;
    for (size_t i = 0; i < serial_size(t); i++) v = v << 8 | p[i];
    return v;
}

int sqlite_tables(const char *path, const sqlite_header *h, FILE *out) {
    FILE *f = fopen(path, "rb");
    if (!f) return -1;
    uint8_t *pg = malloc(h->page_size);
    size_t got = pg ? fread(pg, 1, h->page_size, f) : 0;
    fclose(f);
    if (got < h->page_size) {
        free(pg);
        return -1;
    }

    /* page 1 holds the 100-byte file header, then the usual page header */
    const uint8_t *hdr = pg + 100;
    uint32_t ncells = be16(hdr + 3);
    const char *kind = hdr[0] == 0x0d ? "table leaf" : hdr[0] == 0x05 ? "table interior"
                     : hdr[0] == 0x0a ? "index leaf" : hdr[0] == 0x02 ? "index interior" : "unknown";
    fprintf(out, "page 1: %s, %u cells\n", kind, ncells);

    if (hdr[0] == 0x0d) { /* the cell pointer array follows the 8-byte leaf header */
        for (uint32_t i = 0; i < ncells; i++) {
            size_t off = be16(hdr + 8 + 2 * i);
            if (off >= h->page_size) continue;
            const uint8_t *c = pg + off;
            uint64_t payload, rowid, hsize;
            c += sqlite_varint(c, &payload);
            c += sqlite_varint(c, &rowid);
            if (payload > h->page_size - 100) continue; /* spills onto overflow pages: skip */

            /* a record: a header of serial types, then the column bodies */
            const uint8_t *rec = c, *types = c;
            types += sqlite_varint(types, &hsize);
            const uint8_t *body = rec + hsize;
            uint64_t t[5] = {0};
            for (int k = 0; k < 5 && types < rec + hsize; k++) types += sqlite_varint(types, &t[k]);

            /* columns: type, name, tbl_name, rootpage, sql */
            size_t o_name = serial_size(t[0]);
            size_t o_root = o_name + serial_size(t[1]) + serial_size(t[2]);
            fprintf(out, "%.*s %.*s: root page %lld\n", (int)serial_size(t[0]), (const char *)body,
                    (int)serial_size(t[1]), (const char *)body + o_name,
                    (long long)serial_int(t[3], body + o_root));
        }
    }
    free(pg);
    return 0;
}
DB_EOF
}
