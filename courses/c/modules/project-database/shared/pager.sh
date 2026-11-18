prepare_pager() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  mkdir -p "$D/later"
  for f in node.h leaf.c tree.h tree.c split.c internal.c dump.c sql.h sql.c ast.c vm.h program.c compile.c vm.c sorter.c wal.h wal.c recover.c sqlite.h sqlite.c; do
    [ -f "$D/$f" ] && mv -f "$D/$f" "$D/later/$f"
  done
  cat > "$D/row.h" <<'DB_EOF'
#ifndef ROW_H
#define ROW_H

#include <stdint.h>

#define NAME_MAX_LEN 31
#define ROW_SIZE 40

/* One row of the only table: users(id, name, age). */
typedef struct {
    uint32_t id;
    uint32_t age;
    char name[NAME_MAX_LEN + 1];
} row;

/* On disk a row is 40 bytes: id and age little-endian, then the name padded with zeros. */
void row_encode(const row *r, uint8_t out[ROW_SIZE]);
void row_decode(const uint8_t in[ROW_SIZE], row *r);

#endif
DB_EOF
  cat > "$D/row.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <string.h>
#include "bytes.h"
#include "row.h"

void row_encode(const row *r, uint8_t out[ROW_SIZE]) {
    put_u32(out, r->id);
    put_u32(out + 4, r->age);
    memset(out + 8, 0, NAME_MAX_LEN + 1);
    memcpy(out + 8, r->name, strnlen(r->name, NAME_MAX_LEN));
}

void row_decode(const uint8_t in[ROW_SIZE], row *r) {
    r->id = get_u32(in);
    r->age = get_u32(in + 4);
    memcpy(r->name, in + 8, NAME_MAX_LEN);
    r->name[NAME_MAX_LEN] = '\0';
}
DB_EOF
  cat > "$D/bytes.h" <<'DB_EOF'
#ifndef BYTES_H
#define BYTES_H

#include <stdint.h>

/* Little-endian integers read and written one byte at a time, so a file means the same
 * thing on any host and no access needs an aligned address. */
static inline uint16_t get_u16(const uint8_t *p) {
    return (uint16_t)(p[0] | p[1] << 8);
}

static inline void put_u16(uint8_t *p, uint16_t v) {
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
}

static inline uint32_t get_u32(const uint8_t *p) {
    return (uint32_t)p[0] | (uint32_t)p[1] << 8 | (uint32_t)p[2] << 16 | (uint32_t)p[3] << 24;
}

static inline void put_u32(uint8_t *p, uint32_t v) {
    p[0] = (uint8_t)v;
    p[1] = (uint8_t)(v >> 8);
    p[2] = (uint8_t)(v >> 16);
    p[3] = (uint8_t)(v >> 24);
}

#endif
DB_EOF
  cat > "$D/repl.h" <<'DB_EOF'
#ifndef REPL_H
#define REPL_H

#include "row.h"

typedef enum { STMT_INSERT, STMT_SELECT } stmt_kind;

typedef struct {
    stmt_kind kind;
    row r; /* the row to insert */
} statement;

typedef enum { PREP_OK, PREP_SYNTAX, PREP_NEGATIVE, PREP_TOO_LONG, PREP_UNKNOWN } prep_result;

/* Turn one input line ("insert 1 ada 36", "select") into a statement. */
prep_result prepare(const char *line, statement *st);

#endif
DB_EOF
  cat > "$D/repl.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <stdlib.h>
#include <string.h>
#include "repl.h"

/* strtol on a whole token: digits only, nothing left over. */
static bool parse_number(const char *tok, long *out) {
    char *end;
    *out = strtol(tok, &end, 10);
    return end != tok && *end == '\0';
}

prep_result prepare(const char *line, statement *st) {
    if (strcmp(line, "select") == 0) {
        st->kind = STMT_SELECT;
        return PREP_OK;
    }
    if (strncmp(line, "insert", 6) != 0 || (line[6] != ' ' && line[6] != '\0'))
        return PREP_UNKNOWN;

    char buf[256];
    if (strlen(line) >= sizeof buf) return PREP_TOO_LONG;
    strcpy(buf, line);

    char *save;
    strtok_r(buf, " ", &save); /* the word "insert" */
    char *id = strtok_r(nullptr, " ", &save);
    char *name = strtok_r(nullptr, " ", &save);
    char *age = strtok_r(nullptr, " ", &save);
    if (!id || !name || !age || strtok_r(nullptr, " ", &save)) return PREP_SYNTAX;

    long idv, agev;
    if (!parse_number(id, &idv) || !parse_number(age, &agev)) return PREP_SYNTAX;
    if (idv < 0 || agev < 0) return PREP_NEGATIVE;
    if (strlen(name) > NAME_MAX_LEN) return PREP_TOO_LONG;

    st->kind = STMT_INSERT;
    st->r.id = (uint32_t)idv;
    st->r.age = (uint32_t)agev;
    memset(st->r.name, 0, sizeof st->r.name);
    strcpy(st->r.name, name);
    return PREP_OK;
}
DB_EOF
  cat > "$D/db.h" <<'DB_EOF'
#ifndef DB_H
#define DB_H

#include <stdio.h>

typedef struct db db;

enum { DB_OK = 0, DB_QUIT = 1 };

db *db_open(const char *path);
int db_close(db *d);

/* Run one statement and write its results to out. */
int db_exec(db *d, const char *line, FILE *out);

/* Run one dot-command such as .exit; returns DB_QUIT to end the session. */
int db_meta(db *d, const char *line, FILE *out);

#endif
DB_EOF
  cat > "$D/db.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "db.h"
#include "store.h"
#include "repl.h"

struct db {
    store *s;
};

db *db_open(const char *path) {
    db *d = malloc(sizeof *d);
    if (!d) return nullptr;
    d->s = store_open(path);
    if (!d->s) {
        free(d);
        return nullptr;
    }
    return d;
}

int db_close(db *d) {
    int rc = store_close(d->s);
    free(d);
    return rc;
}

static void print_row(const row *r, FILE *out) {
    fprintf(out, "(%u, %s, %u)\n", r->id, r->name, r->age);
}

int db_exec(db *d, const char *line, FILE *out) {
    statement st;
    switch (prepare(line, &st)) {
    case PREP_OK: break;
    case PREP_SYNTAX: fputs("error: expected: insert ID NAME AGE\n", out); return DB_OK;
    case PREP_NEGATIVE: fputs("error: id and age must not be negative\n", out); return DB_OK;
    case PREP_TOO_LONG: fputs("error: name is longer than 31 characters\n", out); return DB_OK;
    case PREP_UNKNOWN: fprintf(out, "error: unknown command '%s'\n", line); return DB_OK;
    }

    if (st.kind == STMT_INSERT) {
        switch (store_insert(d->s, &st.r)) {
        case ST_OK:
            if (store_commit(d->s) < 0) fputs("error: commit failed\n", out);
            else fputs("ok\n", out);
            break;
        case ST_DUP: fprintf(out, "error: duplicate key %u\n", st.r.id); break;
        case ST_FULL: fputs("error: table full\n", out); break;
        case ST_IO: fputs("error: I/O error\n", out); break;
        }
        return DB_OK;
    }

    cursor c;
    row r;
    for (cursor_first(d->s, &c); cursor_row(&c, &r); cursor_next(&c)) print_row(&r, out);
    return DB_OK;
}

int db_meta(db *d, const char *line, FILE *out) {
    (void)d;
    if (strcmp(line, ".exit") == 0) return DB_QUIT;
    if (strcmp(line, ".help") == 0) {
        fputs(".exit              leave the REPL\n", out);
        return DB_OK;
    }
    fprintf(out, "error: unknown command %s\n", line);
    return DB_OK;
}
DB_EOF
  cat > "$D/main.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include "db.h"

int main(int argc, char **argv) {
    const char *path = argc > 1 ? argv[1] : "tiny.db";
    db *d = db_open(path);
    if (!d) {
        fprintf(stderr, "cannot open %s\n", path);
        return 1;
    }

    bool tty = isatty(STDIN_FILENO);
    char *line = nullptr;
    size_t cap = 0;
    for (;;) {
        if (tty) {
            fputs("db> ", stdout);
            fflush(stdout);
        }
        ssize_t n = getline(&line, &cap, stdin);
        if (n < 0) break; /* end of input behaves like .exit */
        while (n > 0 && (line[n - 1] == '\n' || line[n - 1] == '\r')) line[--n] = '\0';
        if (n == 0) continue;

        int r = line[0] == '.' ? db_meta(d, line, stdout) : db_exec(d, line, stdout);
        fflush(stdout); /* a killed session must not lose answers it already gave */
        if (r == DB_QUIT) break;
    }
    free(line);
    return db_close(d) == 0 ? 0 : 1;
}
DB_EOF
  cat > "$D/store.h" <<'DB_EOF'
#ifndef STORE_H
#define STORE_H

#include <stdbool.h>
#include <stdint.h>
#include <stdio.h>
#include "row.h"

/* The storage engine behind the REPL: rows in, rows out, in key order. */
typedef struct store store;

typedef enum { ST_OK, ST_DUP, ST_FULL, ST_IO } st_status;

/* A position in the table: a page and a cell within it. */
typedef struct {
    store *s;
    uint32_t page;
    uint32_t cell;
    bool end;
} cursor;

store *store_open(const char *path);
int store_close(store *s);
int store_commit(store *s);
st_status store_insert(store *s, const row *r);

void cursor_first(store *s, cursor *c);
bool cursor_row(const cursor *c, row *out);
void cursor_next(cursor *c);

#endif
DB_EOF
  cat > "$D/store.c" <<'DB_EOF'
#include <stdlib.h>
#include <string.h>
#include "store.h"
#include "bytes.h"
#include "pager.h"


/* Page 0 is a header; the rows follow, 12 to a page, in the order they arrived. */
#define ROWS_PER_PAGE (PAGE_SIZE / ROW_SIZE)

struct store {
    pager *p;
    uint32_t nrows;
};

static const uint8_t MAGIC[8] = {'t', 'i', 'n', 'y', 'd', 'b', '0', '0'};

static uint8_t *row_slot(store *s, uint32_t i) {
    uint8_t *pg = pager_get(s->p, 1 + i / ROWS_PER_PAGE);
    return pg ? pg + (i % ROWS_PER_PAGE) * ROW_SIZE : nullptr;
}

store *store_open(const char *path) {
    pager *p = pager_open(path);
    if (!p) return nullptr;
    store *s = calloc(1, sizeof *s);
    if (!s) {
        pager_close(p);
        return nullptr;
    }
    s->p = p;
    if (pager_count(p) == 0) {
        uint8_t *h = pager_get_w(p, pager_alloc(p));
        memcpy(h, MAGIC, 8);
        put_u32(h + 8, PAGE_SIZE);
    } else {
        uint8_t *h = pager_get(p, 0);
        if (!h || memcmp(h, MAGIC, 8) != 0) {
            pager_close(p);
            free(s);
            return nullptr;
        }
        s->nrows = get_u32(h + 12);
    }
    return s;
}

int store_close(store *s) {
    int rc = pager_close(s->p);
    free(s);
    return rc;
}

st_status store_insert(store *s, const row *r) {
    uint32_t page = 1 + s->nrows / ROWS_PER_PAGE;
    if (page >= MAX_PAGES) return ST_FULL;
    if (page >= pager_count(s->p)) pager_alloc(s->p);
    uint8_t *pg = pager_get_w(s->p, page);
    if (!pg) return ST_IO;
    row_encode(r, pg + (s->nrows % ROWS_PER_PAGE) * ROW_SIZE);
    s->nrows++;
    put_u32(pager_get_w(s->p, 0) + 12, s->nrows);
    return ST_OK;
}

void cursor_first(store *s, cursor *c) {
    c->s = s;
    c->page = 0;
    c->cell = 0;
    c->end = s->nrows == 0;
}

bool cursor_row(const cursor *c, row *out) {
    if (c->end) return false;
    uint8_t *slot = row_slot(c->s, c->cell);
    if (!slot) return false;
    row_decode(slot, out);
    return true;
}

void cursor_next(cursor *c) {
    if (!c->end && ++c->cell >= c->s->nrows) c->end = true;
}


int store_commit(store *s) {
    (void)s; /* nothing is written until the pager closes; lesson 9 changes that */
    return 0;
}
DB_EOF
  cat > "$D/pager.h" <<'DB_EOF'
#ifndef PAGER_H
#define PAGER_H

#include <stdbool.h>
#include <stdint.h>

#define PAGE_SIZE 512
#define MAX_PAGES 4096
#define PAGE_NONE UINT32_MAX

/* A file seen as numbered pages of PAGE_SIZE bytes, with a cache in front of it.
 * A page pointer stays valid until pager_close: pages are never moved or evicted. */
typedef struct pager pager;

pager *pager_open(const char *path);

/* Page n for reading; nullptr if n is past the end or the read fails. */
uint8_t *pager_get(pager *p, uint32_t n);

/* Page n for writing: the same bytes, marked dirty. */
uint8_t *pager_get_w(pager *p, uint32_t n);

/* A new zeroed page at the end of the file, already dirty; PAGE_NONE if the cache is full. */
uint32_t pager_alloc(pager *p);

uint32_t pager_count(const pager *p);
uint32_t pager_room(const pager *p); /* pages that can still be allocated */

/* Write what is dirty, close the file, free the cache. */
int pager_close(pager *p);

#endif
DB_EOF
  if [ ! -f "$D/pager.c" ]; then
    if [ -f "$D/later/pager.c" ]; then mv "$D/later/pager.c" "$D/pager.c"; else
    cat > "$D/pager.c" <<'DB_EOF'
#include "pager.h"

/* Not written yet: every call fails, so nothing can be opened. */
pager *pager_open(const char *path) {
    (void)path;
    return nullptr;
}

uint8_t *pager_get(pager *p, uint32_t n) {
    (void)p;
    (void)n;
    return nullptr;
}

uint8_t *pager_get_w(pager *p, uint32_t n) {
    (void)p;
    (void)n;
    return nullptr;
}

uint32_t pager_alloc(pager *p) {
    (void)p;
    return PAGE_NONE;
}

uint32_t pager_count(const pager *p) {
    (void)p;
    return 0;
}

uint32_t pager_room(const pager *p) {
    (void)p;
    return 0;
}

int pager_close(pager *p) {
    (void)p;
    return -1;
}
DB_EOF
    fi
  fi
}
