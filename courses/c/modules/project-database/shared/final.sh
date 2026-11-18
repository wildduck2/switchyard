write_final() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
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
#include <signal.h>
#include "db.h"
#include "store.h"
#include "sql.h"
#include "vm.h"
#include "sqlite.h"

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


int db_exec(db *d, const char *line, FILE *out) {
    sql_stmt st;
    program prog;
    char err[128];
    if (!sql_parse(line, &st, err, sizeof err)) {
        fprintf(out, "error: %s\n", err);
        return DB_OK;
    }
    prog_init(&prog);
    if (!compile(&st, &prog, err, sizeof err) || vm_run(&prog, d->s, out, err, sizeof err) < 0) {
        fprintf(out, "error: %s\n", err);
    } else if (st.kind == SQL_INSERT) {
        if (store_commit(d->s) < 0) fputs("error: commit failed\n", out);
        else fputs("ok\n", out);
    }
    prog_free(&prog);
    sql_free(&st);
    return DB_OK;
}

int db_meta(db *d, const char *line, FILE *out) {
    if (strcmp(line, ".exit") == 0) return DB_QUIT;
    if (strcmp(line, ".help") == 0) {
        fputs(".exit              leave the REPL\n", out);
        fputs(".btree             print the tree\n", out);
        fputs(".check             verify the tree's invariants\n", out);
        fputs(".parse SQL         show how SQL parses\n", out);
        fputs(".explain SQL       show the program SQL compiles to\n", out);
        fputs(".crash             die without closing, like a power cut\n", out);
        fputs(".sqlite FILE       describe a file written by sqlite3\n", out);
        return DB_OK;
    }
    if (strcmp(line, ".btree") == 0) {
        store_dump(d->s, out);
        return DB_OK;
    }
    if (strcmp(line, ".check") == 0) {
        store_check(d->s, out);
        return DB_OK;
    }
    if (strncmp(line, ".parse ", 7) == 0) {
        sql_stmt st;
        char err[128];
        if (sql_parse(line + 7, &st, err, sizeof err)) {
            sql_print(&st, out);
            sql_free(&st);
        } else {
            fprintf(out, "error: %s\n", err);
        }
        return DB_OK;
    }
    if (strncmp(line, ".explain ", 9) == 0) {
        sql_stmt st;
        program prog;
        char err[128];
        prog_init(&prog);
        if (!sql_parse(line + 9, &st, err, sizeof err)) {
            fprintf(out, "error: %s\n", err);
        } else {
            if (compile(&st, &prog, err, sizeof err)) prog_print(&prog, out);
            else fprintf(out, "error: %s\n", err);
            sql_free(&st);
        }
        prog_free(&prog);
        return DB_OK;
    }
    if (strcmp(line, ".crash") == 0) raise(SIGKILL);
    if (strncmp(line, ".sqlite ", 8) == 0) {
        sqlite_header h;
        char err[128];
        if (!sqlite_read_header(line + 8, &h, err, sizeof err)) {
            fprintf(out, "error: %s\n", err);
            return DB_OK;
        }
        fprintf(out, "page size: %u\n", h.page_size);
        fprintf(out, "pages: %u\n", h.page_count);
        fprintf(out, "encoding: %s\n", h.encoding == 1 ? "UTF-8" : h.encoding == 2 ? "UTF-16le" : "UTF-16be");
        fprintf(out, "schema format: %u\n", h.schema_format);
        if (sqlite_tables(line + 8, &h, out) < 0) fputs("error: cannot read page 1\n", out);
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
void cursor_seek(store *s, uint32_t id, cursor *c); /* the first row with key >= id */
void store_dump(store *s, FILE *out);
int store_check(store *s, FILE *out);

#endif
DB_EOF
  cat > "$D/store.c" <<'DB_EOF'
#include <stdlib.h>
#include <string.h>
#include "store.h"
#include "bytes.h"
#include "pager.h"
#include "tree.h"



/* Page 0 is a header naming the root page of the tree; the tree's pages follow. */
static const uint8_t MAGIC[8] = {'t', 'i', 'n', 'y', 'd', 'b', '0', '1'};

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
        uint32_t hdr = pager_alloc(p);
        uint32_t root = pager_alloc(p);
        uint8_t *h = pager_get_w(p, hdr);
        memcpy(h, MAGIC, 8);
        put_u32(h + 8, PAGE_SIZE);
        put_u32(h + 12, root);
        leaf_init(pager_get_w(p, root), true);
        s->root = root;
        if (store_commit(s) < 0) {
            pager_close(p);
            free(s);
            return nullptr;
        }
    } else {
        uint8_t *h = pager_get(p, 0);
        if (!h || memcmp(h, MAGIC, 8) != 0 || get_u32(h + 8) != PAGE_SIZE) {
            pager_close(p);
            free(s);
            return nullptr;
        }
        s->root = get_u32(h + 12);
    }
    return s;
}

int store_close(store *s) {
    int rc = pager_close(s->p);
    free(s);
    return rc;
}

int store_commit(store *s) {
    return pager_commit(s->p);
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

/* Make every dirty page durable as one unit (lesson 9). */
int pager_commit(pager *p);

/* Write what is dirty, close the file, free the cache. */
int pager_close(pager *p);

#endif
DB_EOF
  cat > "$D/pager.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "pager.h"
#include "wal.h"

struct pager {
    int fd;
    uint32_t npages; /* pages in the file, plus pages allocated since it was opened */
    uint8_t *cache[MAX_PAGES]; /* nullptr until a page is first used */
    bool dirty[MAX_PAGES];
    bool logged[MAX_PAGES]; /* in the log, not yet in the file */
    wal *log;
};

pager *pager_open(const char *path) {
    char walpath[1024];
    snprintf(walpath, sizeof walpath, "%s.wal", path);
    if (wal_recover(path, walpath) < 0) return nullptr;
    int fd = open(path, O_RDWR | O_CREAT, 0644);
    if (fd < 0) return nullptr;
    off_t size = lseek(fd, 0, SEEK_END);
    if (size < 0 || size % PAGE_SIZE != 0) { /* not a whole number of pages: not ours */
        close(fd);
        return nullptr;
    }
    pager *p = calloc(1, sizeof *p);
    if (!p) {
        close(fd);
        return nullptr;
    }
    p->fd = fd;
    p->npages = (uint32_t)(size / PAGE_SIZE);
    p->log = wal_open(walpath);
    if (!p->log) {
        close(fd);
        free(p);
        return nullptr;
    }
    return p;
}

uint8_t *pager_get(pager *p, uint32_t n) {
    if (n >= p->npages) return nullptr;
    if (!p->cache[n]) {
        uint8_t *buf = malloc(PAGE_SIZE);
        if (!buf) return nullptr;
        if (pread(p->fd, buf, PAGE_SIZE, (off_t)n * PAGE_SIZE) != PAGE_SIZE) {
            free(buf);
            return nullptr;
        }
        p->cache[n] = buf;
    }
    return p->cache[n];
}

uint8_t *pager_get_w(pager *p, uint32_t n) {
    uint8_t *buf = pager_get(p, n);
    if (buf) p->dirty[n] = true;
    return buf;
}

uint32_t pager_alloc(pager *p) {
    if (p->npages >= MAX_PAGES) return PAGE_NONE;
    uint8_t *buf = calloc(1, PAGE_SIZE);
    if (!buf) return PAGE_NONE;
    uint32_t n = p->npages++;
    p->cache[n] = buf;
    p->dirty[n] = true;
    return n;
}

uint32_t pager_count(const pager *p) { return p->npages; }
uint32_t pager_room(const pager *p) { return MAX_PAGES - p->npages; }

/* Copy every logged page into the file, then empty the log. */
static int checkpoint(pager *p) {
    for (uint32_t n = 0; n < p->npages; n++) {
        if (!p->logged[n]) continue;
        if (pwrite(p->fd, p->cache[n], PAGE_SIZE, (off_t)n * PAGE_SIZE) != PAGE_SIZE) return -1;
        p->logged[n] = false;
    }
    if (fsync(p->fd) < 0) return -1;
    return wal_reset(p->log);
}

int pager_commit(pager *p) {
    uint32_t last = PAGE_NONE;
    for (uint32_t n = 0; n < p->npages; n++)
        if (p->dirty[n]) last = n;
    if (last == PAGE_NONE) return 0;

    for (uint32_t n = 0; n < p->npages; n++) {
        if (!p->dirty[n]) continue;
        /* the last frame of the group carries the commit mark: the file size in pages */
        if (wal_append(p->log, n, p->cache[n], n == last ? p->npages : 0) < 0) return -1;
        p->dirty[n] = false;
        p->logged[n] = true;
    }
    if (wal_sync(p->log) < 0) return -1;
    return wal_frames(p->log) >= CHECKPOINT_FRAMES ? checkpoint(p) : 0;
}

int pager_close(pager *p) {
    int rc = pager_commit(p);
    if (rc == 0) rc = checkpoint(p);
    wal_close(p->log);
    for (uint32_t n = 0; n < p->npages; n++) free(p->cache[n]);
    close(p->fd);
    free(p);
    return rc;
}
DB_EOF
  cat > "$D/node.h" <<'DB_EOF'
#ifndef NODE_H
#define NODE_H

#include <stdbool.h>
#include <string.h>
#include "bytes.h"
#include "pager.h"
#include "row.h"

/* Every tree page starts with the same 8 bytes, and 4 more that depend on its type:
 *
 *   offset  size  field
 *        0     1  type: 1 leaf, 2 internal
 *        1     1  is_root
 *        2     2  count: rows in a leaf, keys in an internal node
 *        4     4  parent page number
 *        8     4  leaf: next leaf to the right (0 = none); internal: right-most child
 *       12     -  cells: a leaf's are 40-byte rows; an internal node's are (child u32, key u32)
 */
enum { NODE_LEAF = 1, NODE_INTERNAL = 2 };

#define NODE_HEADER 12
#define LEAF_CELL ROW_SIZE
#define LEAF_MAX ((PAGE_SIZE - NODE_HEADER) / LEAF_CELL) /* 12 rows */
#define INTERNAL_CELL 8
/* 62 cells fit; three keeps the tree growing taller after only a few dozen rows. */
#define INTERNAL_MAX 3

static inline uint8_t node_type(const uint8_t *pg) { return pg[0]; }
static inline bool node_is_root(const uint8_t *pg) { return pg[1] != 0; }
static inline void node_set_root(uint8_t *pg, bool root) { pg[1] = root; }
static inline uint32_t node_count(const uint8_t *pg) { return get_u16(pg + 2); }
static inline void node_set_count(uint8_t *pg, uint32_t n) { put_u16(pg + 2, (uint16_t)n); }
static inline uint32_t node_parent(const uint8_t *pg) { return get_u32(pg + 4); }
static inline void node_set_parent(uint8_t *pg, uint32_t n) { put_u32(pg + 4, n); }

static inline uint32_t leaf_next(const uint8_t *pg) { return get_u32(pg + 8); }
static inline void leaf_set_next(uint8_t *pg, uint32_t n) { put_u32(pg + 8, n); }
static inline uint8_t *leaf_cell(uint8_t *pg, uint32_t i) { return pg + NODE_HEADER + i * LEAF_CELL; }
static inline uint32_t leaf_key(const uint8_t *pg, uint32_t i) {
    return get_u32(pg + NODE_HEADER + i * LEAF_CELL);
}

static inline uint32_t internal_right(const uint8_t *pg) { return get_u32(pg + 8); }
static inline void internal_set_right(uint8_t *pg, uint32_t n) { put_u32(pg + 8, n); }
static inline uint32_t internal_key(const uint8_t *pg, uint32_t i) {
    return get_u32(pg + NODE_HEADER + i * INTERNAL_CELL + 4);
}
/* Child i for i < count, and the right-most child for i == count. */
static inline uint32_t internal_child(const uint8_t *pg, uint32_t i) {
    return i == node_count(pg) ? internal_right(pg) : get_u32(pg + NODE_HEADER + i * INTERNAL_CELL);
}
static inline void internal_set_cell(uint8_t *pg, uint32_t i, uint32_t child, uint32_t key) {
    put_u32(pg + NODE_HEADER + i * INTERNAL_CELL, child);
    put_u32(pg + NODE_HEADER + i * INTERNAL_CELL + 4, key);
}
static inline void internal_init(uint8_t *pg, bool root) {
    memset(pg, 0, PAGE_SIZE);
    pg[0] = NODE_INTERNAL;
    node_set_root(pg, root);
}

/* leaf.c */
void leaf_init(uint8_t *pg, bool root);
uint32_t leaf_lower_bound(const uint8_t *pg, uint32_t key);
void leaf_insert_at(uint8_t *pg, uint32_t i, const row *r);

#endif
DB_EOF
  cat > "$D/leaf.c" <<'DB_EOF'
#include <string.h>
#include "node.h"

void leaf_init(uint8_t *pg, bool root) {
    memset(pg, 0, PAGE_SIZE);
    pg[0] = NODE_LEAF;
    node_set_root(pg, root);
}

/* The index of the first row whose key is >= key; node_count if every key is smaller. */
uint32_t leaf_lower_bound(const uint8_t *pg, uint32_t key) {
    uint32_t lo = 0, hi = node_count(pg);
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        if (leaf_key(pg, mid) < key) lo = mid + 1;
        else hi = mid;
    }
    return lo;
}

/* Insert r at index i, sliding the rows from i on one slot to the right. The caller has
 * checked that the leaf has room and that i is the right place. */
void leaf_insert_at(uint8_t *pg, uint32_t i, const row *r) {
    uint32_t n = node_count(pg);
    memmove(leaf_cell(pg, i + 1), leaf_cell(pg, i), (n - i) * LEAF_CELL);
    row_encode(r, leaf_cell(pg, i));
    node_set_count(pg, n + 1);
}
DB_EOF
  cat > "$D/tree.h" <<'DB_EOF'
#ifndef TREE_H
#define TREE_H

#include "node.h"
#include "store.h"

struct store {
    pager *p;
    uint32_t root; /* page number of the tree's root; also kept in the header page */
};

/* tree.c */
uint32_t tree_find_leaf(store *s, uint32_t key);
uint32_t node_max_key(store *s, uint32_t pageno);
void tree_set_root(store *s, uint32_t pageno);

/* split.c */
st_status leaf_split_insert(store *s, uint32_t leafno, uint32_t i, const row *r);
st_status tree_add_split(store *s, uint32_t left, uint32_t right);
st_status tree_new_root(store *s, uint32_t left, uint32_t right);

/* internal.c */
st_status internal_insert(store *s, uint32_t parent, uint32_t left, uint32_t right);

#endif
DB_EOF
  cat > "$D/tree.c" <<'DB_EOF'
#include <stdlib.h>
#include "tree.h"

void tree_set_root(store *s, uint32_t pageno) {
    s->root = pageno;
    put_u32(pager_get_w(s->p, 0) + 12, pageno);
}

/* The child of an internal page that can hold key: the first cell whose key is >= key,
 * or the right-most child when key is larger than all of them. */
static uint32_t internal_find(const uint8_t *pg, uint32_t key) {
    uint32_t lo = 0, hi = node_count(pg);
    while (lo < hi) {
        uint32_t mid = lo + (hi - lo) / 2;
        if (internal_key(pg, mid) < key) lo = mid + 1;
        else hi = mid;
    }
    return internal_child(pg, lo);
}

uint32_t tree_find_leaf(store *s, uint32_t key) {
    uint32_t no = s->root;
    for (int depth = 0; depth < 32; depth++) {
        uint8_t *pg = pager_get(s->p, no);
        if (!pg) return PAGE_NONE;
        if (node_type(pg) == NODE_LEAF) return no;
        no = internal_find(pg, key);
    }
    return PAGE_NONE; /* deeper than any real tree: the file is damaged */
}

/* The largest key under a page: follow the right-most child down to a leaf. */
uint32_t node_max_key(store *s, uint32_t pageno) {
    for (;;) {
        uint8_t *pg = pager_get(s->p, pageno);
        if (node_type(pg) == NODE_LEAF) return leaf_key(pg, node_count(pg) - 1);
        pageno = internal_right(pg);
    }
}

st_status store_insert(store *s, const row *r) {
    if (pager_room(s->p) < 16) return ST_FULL; /* a split may allocate several pages */
    uint32_t leafno = tree_find_leaf(s, r->id);
    if (leafno == PAGE_NONE) return ST_IO;

    uint8_t *pg = pager_get(s->p, leafno);
    uint32_t n = node_count(pg);
    uint32_t i = leaf_lower_bound(pg, r->id);
    if (i < n && leaf_key(pg, i) == r->id) return ST_DUP;

    if (n >= LEAF_MAX) {
        return leaf_split_insert(s, leafno, i, r);
    }
    leaf_insert_at(pager_get_w(s->p, leafno), i, r);
    return ST_OK;
}

/* Settle the cursor on a real cell: step to the next leaf while this one is used up. */
static void settle(cursor *c) {
    while (!c->end) {
        uint8_t *pg = pager_get(c->s->p, c->page);
        if (!pg) {
            c->end = true;
            return;
        }
        if (c->cell < node_count(pg)) return;
        uint32_t next = leaf_next(pg);
        if (next == 0) {
            c->end = true;
            return;
        }
        c->page = next;
        c->cell = 0;
    }
}

void cursor_first(store *s, cursor *c) {
    uint32_t no = s->root;
    for (;;) {
        uint8_t *pg = pager_get(s->p, no);
        if (!pg || node_type(pg) == NODE_LEAF) break;
        no = internal_child(pg, 0);
    }
    c->s = s;
    c->page = no;
    c->cell = 0;
    c->end = false;
    settle(c);
}

void cursor_seek(store *s, uint32_t id, cursor *c) {
    c->s = s;
    c->page = tree_find_leaf(s, id);
    c->cell = 0;
    c->end = c->page == PAGE_NONE;
    if (c->end) return;
    c->cell = leaf_lower_bound(pager_get(s->p, c->page), id);
    settle(c);
}

bool cursor_row(const cursor *c, row *out) {
    if (c->end) return false;
    row_decode(leaf_cell(pager_get(c->s->p, c->page), c->cell), out);
    return true;
}

void cursor_next(cursor *c) {
    if (c->end) return;
    c->cell++;
    settle(c);
}
DB_EOF
  cat > "$D/split.c" <<'DB_EOF'
#include <string.h>
#include "tree.h"

/* The old root becomes the left child of a new root page, and the root pointer moves. */
st_status tree_new_root(store *s, uint32_t left, uint32_t right) {
    uint32_t no = pager_alloc(s->p);
    if (no == PAGE_NONE) return ST_FULL;
    uint8_t *root = pager_get_w(s->p, no);
    uint8_t *l = pager_get_w(s->p, left);
    uint8_t *r = pager_get_w(s->p, right);

    internal_init(root, true);
    internal_set_cell(root, 0, left, node_max_key(s, left));
    node_set_count(root, 1);
    internal_set_right(root, right);

    node_set_root(l, false);
    node_set_parent(l, no);
    node_set_parent(r, no);
    tree_set_root(s, no);
    return ST_OK;
}

/* Page left has just split in two, and right is the new half. Tell the tree about it. */
st_status tree_add_split(store *s, uint32_t left, uint32_t right) {
    if (node_is_root(pager_get(s->p, left))) return tree_new_root(s, left, right);
    return internal_insert(s, node_parent(pager_get(s->p, left)), left, right);
}

/* Insert r at index i of a full leaf by splitting it: the lower half stays, the upper half
 * moves to a new leaf on its right. */
st_status leaf_split_insert(store *s, uint32_t leafno, uint32_t i, const row *r) {
    /* lay out the 13 rows the two leaves must hold, in order, in a scratch buffer */
    uint8_t all[(LEAF_MAX + 1) * LEAF_CELL];
    uint8_t *old = pager_get_w(s->p, leafno);
    memcpy(all, leaf_cell(old, 0), i * LEAF_CELL);
    row_encode(r, all + i * LEAF_CELL);
    memcpy(all + (i + 1) * LEAF_CELL, leaf_cell(old, i), (LEAF_MAX - i) * LEAF_CELL);

    uint32_t newno = pager_alloc(s->p);
    if (newno == PAGE_NONE) return ST_FULL;
    uint8_t *right = pager_get_w(s->p, newno);
    leaf_init(right, false);

    uint32_t keep = (LEAF_MAX + 1) / 2;
    memcpy(leaf_cell(old, 0), all, keep * LEAF_CELL);
    node_set_count(old, keep);
    memcpy(leaf_cell(right, 0), all + keep * LEAF_CELL, (LEAF_MAX + 1 - keep) * LEAF_CELL);
    node_set_count(right, LEAF_MAX + 1 - keep);

    leaf_set_next(right, leaf_next(old)); /* splice into the chain of leaves */
    leaf_set_next(old, newno);
    return tree_add_split(s, leafno, newno);
}
DB_EOF
  cat > "$D/internal.c" <<'DB_EOF'
#include <assert.h>
#include "tree.h"

/* Write m children and their max keys into an internal page: the last child has no key
 * of its own, it becomes the right-most pointer. */
static void fill(uint8_t *pg, const uint32_t *ch, const uint32_t *mx, uint32_t m) {
    for (uint32_t i = 0; i + 1 < m; i++) internal_set_cell(pg, i, ch[i], mx[i]);
    node_set_count(pg, m - 1);
    internal_set_right(pg, ch[m - 1]);
}

/* Page `left` split in two; `right` is the new half. Put `right` into `parent` just after left. */
st_status internal_insert(store *s, uint32_t parent, uint32_t left, uint32_t right) {
    uint8_t *p = pager_get_w(s->p, parent);
    uint32_t n = node_count(p);

    /* the parent's children with the new one after left, and the largest key under each */
    uint32_t ch[INTERNAL_MAX + 2], mx[INTERNAL_MAX + 2];
    uint32_t m = 0;
    for (uint32_t i = 0; i <= n; i++) {
        uint32_t c = internal_child(p, i);
        if (c == left) {
            ch[m] = left;
            mx[m++] = node_max_key(s, left);
            ch[m] = right;
            mx[m++] = node_max_key(s, right);
        } else {
            ch[m] = c;
            mx[m++] = i < n ? internal_key(p, i) : node_max_key(s, c);
        }
    }

    if (m <= INTERNAL_MAX + 1) { /* room: rewrite the parent with its new child */
        fill(p, ch, mx, m);
        node_set_parent(pager_get_w(s->p, right), parent);
        return ST_OK;
    }

    /* no room: the first half of the children stay, the rest move to a new internal page */
    uint32_t keep = (m + 1) / 2;
    uint32_t qno = pager_alloc(s->p);
    if (qno == PAGE_NONE) return ST_FULL;
    uint8_t *q = pager_get_w(s->p, qno);
    internal_init(q, false);
    node_set_parent(q, node_parent(p));
    fill(p, ch, mx, keep);
    fill(q, ch + keep, mx + keep, m - keep);
    for (uint32_t i = 0; i < m; i++) /* every child must point at the page that now holds it */
        node_set_parent(pager_get_w(s->p, ch[i]), i < keep ? parent : qno);
    return tree_add_split(s, parent, qno);
}
DB_EOF
  cat > "$D/dump.c" <<'DB_EOF'
#include <stdio.h>
#include "tree.h"

static void dump(store *s, uint32_t no, int depth, FILE *out) {
    uint8_t *pg = pager_get(s->p, no);
    uint32_t n = node_count(pg);
    fprintf(out, "%*s", depth * 2, "");
    if (node_type(pg) == NODE_LEAF) {
        fprintf(out, "leaf page %u (%u rows:", no, n);
        for (uint32_t i = 0; i < n; i++) fprintf(out, " %u", leaf_key(pg, i));
        fputs(")\n", out);
        return;
    }
    fprintf(out, "internal page %u (%u %s:", no, n, n == 1 ? "key" : "keys");
    for (uint32_t i = 0; i < n; i++) fprintf(out, " %u", internal_key(pg, i));
    fputs(")\n", out);
    for (uint32_t i = 0; i <= n; i++) dump(s, internal_child(pg, i), depth + 1, out);
}

void store_dump(store *s, FILE *out) { dump(s, s->root, 0, out); }

typedef struct {
    store *s;
    uint32_t rows, leaves;
    int leaf_depth;
    uint32_t prev_leaf; /* the leaf visited just before, to check the chain */
    char msg[96];
} check;

static bool bad(check *c, uint32_t no, const char *what) {
    snprintf(c->msg, sizeof c->msg, "page %u: %s", no, what);
    return false;
}

/* Every key under page no must lie in (lo, hi]; has_lo is false for the left-most subtree. */
static bool walk(check *c, uint32_t no, uint32_t parent, int depth, bool has_lo, uint32_t lo, uint32_t hi) {
    uint8_t *pg = pager_get(c->s->p, no);
    if (!pg) return bad(c, no, "cannot be read");
    uint32_t n = node_count(pg);
    if (depth > 0 && node_parent(pg) != parent) return bad(c, no, "parent pointer is wrong");
    if (depth > 0 && node_is_root(pg)) return bad(c, no, "is marked root but has a parent");

    if (node_type(pg) == NODE_LEAF) {
        if (c->leaf_depth < 0) c->leaf_depth = depth;
        if (depth != c->leaf_depth) return bad(c, no, "leaf is at a different depth");
        if (c->prev_leaf && leaf_next(pager_get(c->s->p, c->prev_leaf)) != no)
            return bad(c, no, "is not where the previous leaf's next pointer goes");
        c->prev_leaf = no;
        c->leaves++;
        for (uint32_t i = 0; i < n; i++) {
            uint32_t k = leaf_key(pg, i);
            if (i > 0 && k <= leaf_key(pg, i - 1)) return bad(c, no, "keys are not ascending");
            if ((has_lo && k <= lo) || k > hi) return bad(c, no, "key outside its parent's range");
        }
        c->rows += n;
        return true;
    }
    if (node_type(pg) != NODE_INTERNAL) return bad(c, no, "is neither leaf nor internal");
    for (uint32_t i = 0; i <= n; i++) {
        uint32_t child_hi = i < n ? internal_key(pg, i) : hi;
        if (i > 0 && i < n && child_hi <= internal_key(pg, i - 1)) return bad(c, no, "keys are not ascending");
        if (child_hi > hi) return bad(c, no, "key above its parent's range");
        if (!walk(c, internal_child(pg, i), no, depth + 1, i > 0 || has_lo, i > 0 ? internal_key(pg, i - 1) : lo, child_hi))
            return false;
    }
    return true;
}

int store_check(store *s, FILE *out) {
    check c = {.s = s, .leaf_depth = -1};
    if (!walk(&c, s->root, 0, 0, false, 0, UINT32_MAX)) {
        fprintf(out, "tree broken: %s\n", c.msg);
        return 1;
    }
    fprintf(out, "tree ok: %u rows in %u leaves, %d levels\n", c.rows, c.leaves, c.leaf_depth + 1);
    return 0;
}
DB_EOF
  cat > "$D/sql.h" <<'DB_EOF'
#ifndef SQL_H
#define SQL_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>
#include "row.h"

typedef enum { COL_ID, COL_NAME, COL_AGE } column;
typedef enum { CMP_EQ, CMP_NE, CMP_LT, CMP_LE, CMP_GT, CMP_GE } cmp_op;

/* A literal or a column's value: a number or a short string. */
typedef struct {
    bool is_text;
    int64_t num;
    char text[NAME_MAX_LEN + 1];
} value;

/* WHERE is a tree: AND and OR nodes over comparisons of a column with a literal. */
typedef enum { EX_CMP, EX_AND, EX_OR } ex_kind;

typedef struct expr {
    ex_kind kind;
    column col; /* EX_CMP */
    cmp_op op;
    value lit;
    struct expr *l, *r; /* EX_AND, EX_OR */
} expr;

typedef enum { SQL_INSERT, SQL_SELECT } sql_kind;

typedef struct {
    sql_kind kind;
    row r;              /* INSERT: the row to add */
    int ncols;          /* SELECT: the columns to show, in order ("*" is all three) */
    column cols[3];
    expr *where;        /* nullptr when there is no WHERE */
    bool has_order;
    column order_col;
    bool desc;
} sql_stmt;

/* Parse one statement. On failure returns false and writes a message into err. */
bool sql_parse(const char *sql, sql_stmt *out, char *err, size_t errsz);
void sql_free(sql_stmt *s);

/* ast.c */
const char *column_name(column c);
void sql_print(const sql_stmt *s, FILE *out);

#endif
DB_EOF
  cat > "$D/sql.c" <<'DB_EOF'
#include <ctype.h>
#include <stdlib.h>
#include <string.h>
#include <strings.h>
#include "sql.h"

typedef enum {
    T_EOF, T_IDENT, T_INT, T_STRING, T_STAR, T_COMMA, T_LPAREN, T_RPAREN, T_SEMI, T_MINUS,
    T_EQ, T_NE, T_LT, T_LE, T_GT, T_GE, T_BAD
} tok_kind;

/* A token is a view into the SQL text: a kind, a start and a length. Nothing is copied. */
typedef struct {
    tok_kind kind;
    const char *start;
    size_t len;
} token;

typedef struct {
    const char *cur;
    token tok; /* the token under the parser's finger */
    char *err;
    size_t errsz;
    bool failed;
} parser;

static void advance(parser *p) {
    while (isspace((unsigned char)*p->cur)) p->cur++;
    token t = {.kind = T_EOF, .start = p->cur, .len = 0};
    char c = *p->cur;
    if (c == '\0') {
        p->tok = t;
        return;
    }
    if (isalpha((unsigned char)c) || c == '_') {
        while (isalnum((unsigned char)*p->cur) || *p->cur == '_') p->cur++;
        t.kind = T_IDENT;
    } else if (isdigit((unsigned char)c)) {
        while (isdigit((unsigned char)*p->cur)) p->cur++;
        t.kind = T_INT;
    } else if (c == '\'') {
        p->cur++;
        for (;;) { /* '' inside a string is one quote */
            if (*p->cur == '\0') { t.kind = T_BAD; break; }
            if (*p->cur == '\'' && p->cur[1] == '\'') { p->cur += 2; continue; }
            if (*p->cur == '\'') { p->cur++; t.kind = T_STRING; break; }
            p->cur++;
        }
    } else {
        p->cur++;
        switch (c) {
        case '*': t.kind = T_STAR; break;
        case ',': t.kind = T_COMMA; break;
        case '(': t.kind = T_LPAREN; break;
        case ')': t.kind = T_RPAREN; break;
        case ';': t.kind = T_SEMI; break;
        case '-': t.kind = T_MINUS; break;
        case '=': t.kind = T_EQ; break;
        case '<':
            if (*p->cur == '=') { p->cur++; t.kind = T_LE; }
            else if (*p->cur == '>') { p->cur++; t.kind = T_NE; }
            else t.kind = T_LT;
            break;
        case '>':
            if (*p->cur == '=') { p->cur++; t.kind = T_GE; }
            else t.kind = T_GT;
            break;
        case '!':
            if (*p->cur == '=') { p->cur++; t.kind = T_NE; }
            else t.kind = T_BAD;
            break;
        default: t.kind = T_BAD;
        }
    }
    t.len = (size_t)(p->cur - t.start);
    p->tok = t;
}

/* Record the first error only, with the text it happened at. */
static bool fail(parser *p, const char *what) {
    if (p->failed) return false;
    p->failed = true;
    if (p->tok.kind == T_EOF) snprintf(p->err, p->errsz, "%s near the end of the statement", what);
    else snprintf(p->err, p->errsz, "%s near '%.*s'", what, (int)p->tok.len, p->tok.start);
    return false;
}

static bool is_kw(const parser *p, const char *word) {
    return p->tok.kind == T_IDENT && strlen(word) == p->tok.len &&
           strncasecmp(p->tok.start, word, p->tok.len) == 0;
}

static bool accept_kw(parser *p, const char *word) {
    if (!is_kw(p, word)) return false;
    advance(p);
    return true;
}

static bool expect_kw(parser *p, const char *word) {
    if (accept_kw(p, word)) return true;
    char what[48];
    snprintf(what, sizeof what, "expected %s", word);
    return fail(p, what);
}

static bool accept(parser *p, tok_kind k) {
    if (p->tok.kind != k) return false;
    advance(p);
    return true;
}

static bool expect(parser *p, tok_kind k, const char *what) {
    return accept(p, k) || fail(p, what);
}

/* An integer literal, with an optional minus sign. */
static bool parse_int(parser *p, int64_t *out) {
    bool neg = accept(p, T_MINUS);
    if (p->tok.kind != T_INT || p->tok.len > 10) return fail(p, "expected a number");
    *out = strtoll(p->tok.start, nullptr, 10);
    if (neg) *out = -*out;
    advance(p);
    return true;
}

/* A string literal: strip the quotes, turn '' into '. */
static bool parse_string(parser *p, char *out) {
    if (p->tok.kind != T_STRING) return fail(p, "expected a quoted string");
    size_t n = 0;
    for (size_t i = 1; i + 1 < p->tok.len; i++) {
        if (n == NAME_MAX_LEN) return fail(p, "string is longer than 31 characters");
        out[n++] = p->tok.start[i];
        if (p->tok.start[i] == '\'') i++;
    }
    out[n] = '\0';
    advance(p);
    return true;
}

static bool parse_column(parser *p, column *out) {
    static const char *names[] = {"id", "name", "age"};
    if (p->tok.kind == T_IDENT)
        for (int i = 0; i < 3; i++)
            if (is_kw(p, names[i])) {
                *out = (column)i;
                advance(p);
                return true;
            }
    return fail(p, "expected a column (id, name or age)");
}

static bool parse_table(parser *p) {
    if (!is_kw(p, "users")) return fail(p, "no such table");
    advance(p);
    return true;
}

static bool parse_insert(parser *p, sql_stmt *s) {
    int64_t id, age;
    s->kind = SQL_INSERT;
    advance(p); /* INSERT */
    if (!expect_kw(p, "into") || !parse_table(p) || !expect_kw(p, "values")) return false;
    if (!expect(p, T_LPAREN, "expected (") || !parse_int(p, &id)) return false;
    if (!expect(p, T_COMMA, "expected ,") || !parse_string(p, s->r.name)) return false;
    if (!expect(p, T_COMMA, "expected ,") || !parse_int(p, &age)) return false;
    if (!expect(p, T_RPAREN, "expected )")) return false;
    if (id < 0 || age < 0 || id > UINT32_MAX || age > UINT32_MAX)
        return fail(p, "id and age must fit in an unsigned 32-bit number") ;
    s->r.id = (uint32_t)id;
    s->r.age = (uint32_t)age;
    return true;
}

static expr *new_expr(ex_kind kind, expr *l, expr *r) {
    expr *e = calloc(1, sizeof *e);
    if (!e) return nullptr;
    e->kind = kind;
    e->l = l;
    e->r = r;
    return e;
}

static void free_expr(expr *e) {
    if (!e) return;
    free_expr(e->l);
    free_expr(e->r);
    free(e);
}

static expr *parse_or(parser *p);

/* column op literal, or a parenthesised expression */
static expr *parse_cmp(parser *p) {
    if (accept(p, T_LPAREN)) {
        expr *e = parse_or(p);
        if (e && !expect(p, T_RPAREN, "expected )")) {
            free_expr(e);
            return nullptr;
        }
        return e;
    }
    column col;
    if (!parse_column(p, &col)) return nullptr;
    static const tok_kind kinds[] = {T_EQ, T_NE, T_LT, T_LE, T_GT, T_GE};
    int op = -1;
    for (int i = 0; i < 6; i++)
        if (p->tok.kind == kinds[i]) op = i;
    if (op < 0) {
        fail(p, "expected a comparison (=, !=, <, <=, >, >=)");
        return nullptr;
    }
    advance(p);

    expr *e = new_expr(EX_CMP, nullptr, nullptr);
    if (!e) return nullptr;
    e->col = col;
    e->op = (cmp_op)op;
    bool ok;
    if (col == COL_NAME) {
        e->lit.is_text = true;
        ok = p->tok.kind == T_STRING ? parse_string(p, e->lit.text) : fail(p, "name is text: compare it with a quoted string");
    } else {
        ok = p->tok.kind == T_STRING ? fail(p, "id and age are numbers: compare them with a number") : parse_int(p, &e->lit.num);
    }
    if (!ok) {
        free(e);
        return nullptr;
    }
    return e;
}

static expr *parse_and(parser *p) {
    expr *l = parse_cmp(p);
    while (l && accept_kw(p, "and")) {
        expr *r = parse_cmp(p);
        if (!r) {
            free_expr(l);
            return nullptr;
        }
        l = new_expr(EX_AND, l, r);
    }
    return l;
}

static expr *parse_or(parser *p) {
    expr *l = parse_and(p);
    while (l && accept_kw(p, "or")) {
        expr *r = parse_and(p);
        if (!r) {
            free_expr(l);
            return nullptr;
        }
        l = new_expr(EX_OR, l, r);
    }
    return l;
}

static bool parse_select(parser *p, sql_stmt *s) {
    s->kind = SQL_SELECT;
    advance(p); /* SELECT */
    if (accept(p, T_STAR)) {
        s->ncols = 3;
        for (int i = 0; i < 3; i++) s->cols[i] = (column)i;
    } else {
        do {
            if (s->ncols == 3) return fail(p, "at most three columns");
            if (!parse_column(p, &s->cols[s->ncols++])) return false;
        } while (accept(p, T_COMMA));
    }
    if (!expect_kw(p, "from") || !parse_table(p)) return false;

    if (accept_kw(p, "where")) {
        s->where = parse_or(p);
        if (!s->where) return false;
    }
    if (accept_kw(p, "order")) {
        if (!expect_kw(p, "by") || !parse_column(p, &s->order_col)) return false;
        s->has_order = true;
        if (accept_kw(p, "desc")) s->desc = true;
        else accept_kw(p, "asc");
    }
    return true;
}

bool sql_parse(const char *sql, sql_stmt *out, char *err, size_t errsz) {
    parser p = {.cur = sql, .err = err, .errsz = errsz};
    memset(out, 0, sizeof *out);
    advance(&p);

    bool ok;
    if (is_kw(&p, "insert")) ok = parse_insert(&p, out);
    else if (is_kw(&p, "select")) ok = parse_select(&p, out);
    else ok = fail(&p, "expected INSERT or SELECT");

    if (ok) {
        accept(&p, T_SEMI);
        if (p.tok.kind != T_EOF) ok = fail(&p, "unexpected text after the statement");
    }
    if (!ok) sql_free(out);
    return ok;
}

void sql_free(sql_stmt *s) {
    free_expr(s->where);
    s->where = nullptr;
}
DB_EOF
  cat > "$D/ast.c" <<'DB_EOF'
#include "sql.h"

const char *column_name(column c) {
    static const char *names[] = {"id", "name", "age"};
    return names[c];
}

static const char *op_text(cmp_op op) {
    static const char *t[] = {"=", "!=", "<", "<=", ">", ">="};
    return t[op];
}

static void print_expr(const expr *e, int depth, FILE *out) {
    fprintf(out, "%*s", depth * 2, "");
    if (e->kind == EX_CMP) {
        fprintf(out, "%s %s ", column_name(e->col), op_text(e->op));
        if (e->lit.is_text) fprintf(out, "'%s'\n", e->lit.text);
        else fprintf(out, "%lld\n", (long long)e->lit.num);
        return;
    }
    fputs(e->kind == EX_AND ? "and\n" : "or\n", out);
    print_expr(e->l, depth + 1, out);
    print_expr(e->r, depth + 1, out);
}

void sql_print(const sql_stmt *s, FILE *out) {
    if (s->kind == SQL_INSERT) {
        fprintf(out, "insert users (%u, '%s', %u)\n", s->r.id, s->r.name, s->r.age);
        return;
    }
    fputs("select", out);
    for (int i = 0; i < s->ncols; i++) fprintf(out, "%s %s", i ? "," : "", column_name(s->cols[i]));
    fputc('\n', out);
    if (s->where) {
        fputs("  where\n", out);
        print_expr(s->where, 2, out);
    }
    if (s->has_order)
        fprintf(out, "  order by %s %s\n", column_name(s->order_col), s->desc ? "desc" : "asc");
}
DB_EOF
  cat > "$D/vm.h" <<'DB_EOF'
#ifndef VM_H
#define VM_H

#include <stdio.h>
#include "sql.h"
#include "store.h"

/* One instruction: an opcode, three small operands (registers or column numbers), a jump
 * target, and room for one number or one short string.
 *
 *   HALT                       stop
 *   INT     a=reg  num         regs[a] = num
 *   TEXT    a=reg  text        regs[a] = text
 *   REWIND  jump               cursor to the first row; if there is none, go to jump
 *   COLUMN  a=col  b=reg       regs[b] = column a of the row under the cursor
 *   NEXT    jump               cursor to the next row; if there is one, go to jump
 *   RESULT  a=first b=count    emit regs[a .. a+b-1] as one result row
 *   INSERT  a b c              insert the row (regs[a], regs[b], regs[c]) = (id, name, age)
 *   SEEK    jump b=reg         cursor to the row whose id is regs[b]; if none, go to jump
 *   GOTO    jump
 *   JEQ JNE JLT JLE JGT JGE    a b jump: if regs[a] <op> regs[b], go to jump
 *   SORT_ADD  a=first b=count c=key reg   append regs[a ..] to the sorter, keyed by regs[c]
 *   SORT    a=1 for descending           sort what the sorter holds
 *   SORT_NEXT jump b=first               load the next sorted row into regs[b ..]; if none, go to jump
 */
typedef enum {
    OP_HALT, OP_INT, OP_TEXT, OP_REWIND, OP_COLUMN, OP_NEXT, OP_RESULT, OP_INSERT,
    OP_SEEK, OP_GOTO, OP_JEQ, OP_JNE, OP_JLT, OP_JLE, OP_JGT, OP_JGE,
    OP_SORT_ADD, OP_SORT, OP_SORT_NEXT,
} opcode;

typedef struct {
    opcode op;
    int a, b, c;
    int jump;
    int64_t num;
    char text[NAME_MAX_LEN + 1];
} insn;

typedef struct {
    insn *code;
    int n, cap;
} program;

#define NREGS 8

/* program.c */
void prog_init(program *p);
void prog_free(program *p);
int prog_emit(program *p, opcode op, int a, int b, int c); /* the new instruction's address, or -1 */
const char *op_name(opcode op);
void prog_print(const program *p, FILE *out);

/* compile.c: a statement into a program. False, with a message, if it cannot be compiled. */
bool compile(const sql_stmt *s, program *p, char *err, size_t errsz);

/* vm.c: run a program over the store, writing result rows to out. 0, or -1 with a message. */
int vm_run(const program *p, store *s, FILE *out, char *err, size_t errsz);

/* sorter.c: the rows ORDER BY collects before it hands them out in order. */
#define SORT_WIDTH 3
typedef struct {
    value key;
    value vals[SORT_WIDTH];
} srow;

typedef struct {
    srow *rows;
    size_t n, cap, next;
    int width;
} sorter;

int value_cmp(const value *x, const value *y);
void sorter_init(sorter *s);
void sorter_free(sorter *s);
bool sorter_add(sorter *s, const value *key, const value *vals, int width);
void sorter_sort(sorter *s, bool desc);
const srow *sorter_next(sorter *s); /* nullptr when every row has been handed out */

#endif
DB_EOF
  cat > "$D/program.c" <<'DB_EOF'
#include <stdlib.h>
#include "vm.h"

void prog_init(program *p) { *p = (program){0}; }

void prog_free(program *p) {
    free(p->code);
    prog_init(p);
}

int prog_emit(program *p, opcode op, int a, int b, int c) {
    if (p->n == p->cap) {
        int cap = p->cap ? p->cap * 2 : 16;
        insn *grown = realloc(p->code, (size_t)cap * sizeof *grown);
        if (!grown) return -1;
        p->code = grown;
        p->cap = cap;
    }
    p->code[p->n] = (insn){.op = op, .a = a, .b = b, .c = c};
    return p->n++;
}

const char *op_name(opcode op) {
    static const char *names[] = {
        "Halt", "Int", "Text", "Rewind", "Column", "Next", "Result", "Insert",
        "Seek", "Goto", "Jeq", "Jne", "Jlt", "Jle", "Jgt", "Jge", "SortAdd", "Sort", "SortNext",
    };
    return names[op];
}

void prog_print(const program *p, FILE *out) {
    fprintf(out, "addr  opcode     a  b  c  jump  value\n");
    for (int i = 0; i < p->n; i++) {
        const insn *in = &p->code[i];
        fprintf(out, "%-5d %-9s %2d %2d %2d", i, op_name(in->op), in->a, in->b, in->c);
        bool has_value = in->op == OP_INT || in->op == OP_TEXT;
        if (in->jump) fprintf(out, " %5d", in->jump);
        else if (has_value) fputs("      ", out);
        if (in->op == OP_INT) fprintf(out, "  %lld", (long long)in->num);
        if (in->op == OP_TEXT) fprintf(out, "  '%s'", in->text);
        fputc('\n', out);
    }
}
DB_EOF
  cat > "$D/compile.c" <<'DB_EOF'
#include <stdio.h>
#include <string.h>
#include "vm.h"

/* Jumps that cannot be filled in yet are remembered here and patched when the target is known. */
typedef struct {
    int at[32];
    int n;
} patches;

static bool patch_add(patches *l, int at) {
    if (at < 0 || l->n == 32) return false;
    l->at[l->n++] = at;
    return true;
}

static void patch_all(program *p, const patches *l, int target) {
    for (int i = 0; i < l->n; i++) p->code[l->at[i]].jump = target;
}

/* The jump that fires when `column op literal` is false: the opposite comparison. */
static opcode jump_if_not(cmp_op op) {
    static const opcode inverse[] = {OP_JNE, OP_JEQ, OP_JGE, OP_JGT, OP_JLE, OP_JLT};
    return inverse[op];
}

/* Load a literal into a register. */
static void emit_literal(program *p, const value *v, int reg) {
    int at = prog_emit(p, v->is_text ? OP_TEXT : OP_INT, reg, 0, 0);
    if (v->is_text) strcpy(p->code[at].text, v->text);
    else p->code[at].num = v->num;
}

/* Code that falls through when e is true and jumps (to be patched into f) when it is false. */
static bool emit_cond(program *p, const expr *e, patches *f) {
    switch (e->kind) {
    case EX_AND:
        return emit_cond(p, e->l, f) && emit_cond(p, e->r, f);
    case EX_OR: {
        patches left_false = {0}, left_true = {0};
        if (!emit_cond(p, e->l, &left_false)) return false;
        if (!patch_add(&left_true, prog_emit(p, OP_GOTO, 0, 0, 0))) return false; /* l held: skip r */
        patch_all(p, &left_false, p->n);                                         /* l failed: try r */
        if (!emit_cond(p, e->r, f)) return false;
        patch_all(p, &left_true, p->n);
        return true;
    }
    case EX_CMP:
        prog_emit(p, OP_COLUMN, (int)e->col, 0, 0);
        emit_literal(p, &e->lit, 1);
        return patch_add(f, prog_emit(p, jump_if_not(e->op), 0, 1, 0));
    }
    return false;
}

static void emit_columns(program *p, const sql_stmt *s) {
    for (int k = 0; k < s->ncols; k++) prog_emit(p, OP_COLUMN, (int)s->cols[k], 4 + k, 0);
}

static bool compile_select(const sql_stmt *s, program *p, char *err, size_t errsz) {
    const expr *w = s->where;
    /* Rows come out of the tree in id order, so only another order needs the sorter. */
    bool sort = s->has_order && !(s->order_col == COL_ID && !s->desc);
    /* WHERE id = 7 needs no scan: ask the tree for that one key. */
    bool point = w && !sort && w->kind == EX_CMP && w->col == COL_ID && w->op == CMP_EQ;
    patches skip = {0};
    int start, top = 0;

    if (point) {
        emit_literal(p, &w->lit, 0);
        start = prog_emit(p, OP_SEEK, 0, 0, 0);
    } else {
        start = prog_emit(p, OP_REWIND, 0, 0, 0);
        top = p->n;
        if (w && !emit_cond(p, w, &skip)) {
            snprintf(err, errsz, "WHERE is too complicated");
            return false;
        }
    }

    if (sort) {
        prog_emit(p, OP_COLUMN, (int)s->order_col, 3, 0); /* the sort key, then the shown columns */
        emit_columns(p, s);
        prog_emit(p, OP_SORT_ADD, 4, s->ncols, 3);
    } else {
        emit_columns(p, s);
        prog_emit(p, OP_RESULT, 4, s->ncols, 0);
    }

    if (!point) {
        patch_all(p, &skip, p->n); /* a row that failed WHERE lands on Next */
        int next = prog_emit(p, OP_NEXT, 0, 0, 0);
        p->code[next].jump = top;
    }
    p->code[start].jump = p->n; /* empty table, or no such id: skip to what follows the loop */

    if (sort) {
        prog_emit(p, OP_SORT, s->desc, 0, 0);
        int again = prog_emit(p, OP_SORT_NEXT, 0, 4, 0);
        prog_emit(p, OP_RESULT, 4, s->ncols, 0);
        int back = prog_emit(p, OP_GOTO, 0, 0, 0);
        p->code[back].jump = again;
        p->code[again].jump = p->n;
    }
    prog_emit(p, OP_HALT, 0, 0, 0);
    return true;
}

bool compile(const sql_stmt *s, program *p, char *err, size_t errsz) {
    if (s->kind == SQL_INSERT) {
        int at = prog_emit(p, OP_INT, 0, 0, 0);
        if (at >= 0) p->code[at].num = s->r.id;
        at = prog_emit(p, OP_TEXT, 1, 0, 0);
        if (at >= 0) strcpy(p->code[at].text, s->r.name);
        at = prog_emit(p, OP_INT, 2, 0, 0);
        if (at >= 0) p->code[at].num = s->r.age;
        prog_emit(p, OP_INSERT, 0, 1, 2);
        prog_emit(p, OP_HALT, 0, 0, 0);
    } else if (!compile_select(s, p, err, errsz)) {
        return false;
    }
    if (p->n == 0 || p->code[p->n - 1].op != OP_HALT) {
        snprintf(err, errsz, "out of memory");
        return false;
    }
    return true;
}
DB_EOF
  cat > "$D/vm.c" <<'DB_EOF'
#include <string.h>
#include "vm.h"

static value column_value(const row *r, int col) {
    value v = {0};
    if (col == COL_ID) v.num = r->id;
    else if (col == COL_AGE) v.num = r->age;
    else {
        v.is_text = true;
        strcpy(v.text, r->name);
    }
    return v;
}

static void print_value(const value *v, FILE *out) {
    if (v->is_text) fputs(v->text, out);
    else fprintf(out, "%lld", (long long)v->num);
}

static void emit_result(FILE *out, const value *first, int count) {
    fputc('(', out);
    for (int i = 0; i < count; i++) {
        if (i) fputs(", ", out);
        print_value(&first[i], out);
    }
    fputs(")\n", out);
}

int vm_run(const program *p, store *s, FILE *out, char *err, size_t errsz) {
    value regs[NREGS] = {0};
    cursor cur = {.s = s, .end = true};
    sorter sort;
    sorter_init(&sort);
    int rc = 0, pc = 0;

    while (rc == 0) {
        if (pc < 0 || pc >= p->n) {
            snprintf(err, errsz, "program ran off its end");
            rc = -1;
            break;
        }
        const insn *in = &p->code[pc++];
        switch (in->op) {
        case OP_HALT:
            goto done;
        case OP_INT:
            regs[in->a] = (value){.num = in->num};
            break;
        case OP_TEXT:
            regs[in->a] = (value){.is_text = true};
            strcpy(regs[in->a].text, in->text);
            break;
        case OP_REWIND:
            cursor_first(s, &cur);
            if (cur.end) pc = in->jump;
            break;
        case OP_COLUMN: {
            row r;
            if (!cursor_row(&cur, &r)) {
                snprintf(err, errsz, "Column with no row under the cursor");
                rc = -1;
                break;
            }
            regs[in->b] = column_value(&r, in->a);
            break;
        }
        case OP_NEXT:
            cursor_next(&cur);
            if (!cur.end) pc = in->jump;
            break;
        case OP_RESULT:
            emit_result(out, &regs[in->a], in->b);
            break;
        case OP_INSERT: {
            row r = {.id = (uint32_t)regs[in->a].num, .age = (uint32_t)regs[in->c].num};
            strcpy(r.name, regs[in->b].text);
            switch (store_insert(s, &r)) {
            case ST_OK: break;
            case ST_DUP: snprintf(err, errsz, "duplicate key %u", r.id); rc = -1; break;
            case ST_FULL: snprintf(err, errsz, "table full"); rc = -1; break;
            case ST_IO: snprintf(err, errsz, "I/O error"); rc = -1; break;
            }
            break;
        }
        case OP_SEEK: {
            row found;
            cursor_seek(s, (uint32_t)regs[in->b].num, &cur);
            if (!cursor_row(&cur, &found) || found.id != regs[in->b].num) pc = in->jump;
            break;
        }
        case OP_GOTO:
            pc = in->jump;
            break;
        case OP_JEQ: case OP_JNE: case OP_JLT: case OP_JLE: case OP_JGT: case OP_JGE: {
            int c = value_cmp(&regs[in->a], &regs[in->b]);
            bool take = in->op == OP_JEQ ? c == 0 : in->op == OP_JNE ? c != 0 : in->op == OP_JLT ? c < 0
                      : in->op == OP_JLE ? c <= 0 : in->op == OP_JGT ? c > 0 : c >= 0;
            if (take) pc = in->jump;
            break;
        }
        case OP_SORT_ADD:
            if (!sorter_add(&sort, &regs[in->c], &regs[in->a], in->b)) {
                snprintf(err, errsz, "out of memory");
                rc = -1;
            }
            break;
        case OP_SORT:
            sorter_sort(&sort, in->a != 0);
            break;
        case OP_SORT_NEXT: {
            const srow *r = sorter_next(&sort);
            if (!r) pc = in->jump;
            else memcpy(&regs[in->b], r->vals, (size_t)sort.width * sizeof(value));
            break;
        }
        }
    }
done:
    sorter_free(&sort);
    return rc;
}
DB_EOF
  cat > "$D/sorter.c" <<'DB_EOF'
#include <stdlib.h>
#include <string.h>
#include "vm.h"

/* Numbers compare as numbers, text byte by byte. */
int value_cmp(const value *x, const value *y) {
    if (x->is_text) return strcmp(x->text, y->text);
    return (x->num > y->num) - (x->num < y->num);
}

void sorter_init(sorter *s) { *s = (sorter){0}; }

void sorter_free(sorter *s) {
    free(s->rows);
    sorter_init(s);
}

bool sorter_add(sorter *s, const value *key, const value *vals, int width) {
    if (s->n == s->cap) {
        size_t cap = s->cap ? s->cap * 2 : 64;
        srow *grown = realloc(s->rows, cap * sizeof *grown);
        if (!grown) return false;
        s->rows = grown;
        s->cap = cap;
    }
    srow *r = &s->rows[s->n++];
    r->key = *key;
    memcpy(r->vals, vals, (size_t)width * sizeof(value));
    s->width = width;
    return true;
}

/* A merge sort, so rows with equal keys keep the order they were added in. */
static void msort(srow *a, srow *tmp, size_t n, bool desc) {
    if (n < 2) return;
    size_t mid = n / 2;
    msort(a, tmp, mid, desc);
    msort(a + mid, tmp, n - mid, desc);
    size_t i = 0, j = mid, k = 0;
    while (i < mid && j < n) {
        int c = value_cmp(&a[j].key, &a[i].key);
        bool take_right = desc ? c > 0 : c < 0;
        tmp[k++] = take_right ? a[j++] : a[i++];
    }
    while (i < mid) tmp[k++] = a[i++];
    while (j < n) tmp[k++] = a[j++];
    memcpy(a, tmp, n * sizeof *a);
}

void sorter_sort(sorter *s, bool desc) {
    s->next = 0;
    srow *tmp = malloc((s->n ? s->n : 1) * sizeof *tmp);
    if (!tmp) return;
    msort(s->rows, tmp, s->n, desc);
    free(tmp);
}

const srow *sorter_next(sorter *s) {
    return s->next < s->n ? &s->rows[s->next++] : nullptr;
}
DB_EOF
  cat > "$D/wal.h" <<'DB_EOF'
#ifndef WAL_H
#define WAL_H

#include <stddef.h>
#include <stdint.h>
#include "pager.h"

/* The log file: a 16-byte header, then frames of 12 bytes of header plus one page each.
 *   header: "DBWAL001", page size (u32), 4 reserved bytes
 *   frame:  page number (u32), commit mark (u32), checksum (u32), PAGE_SIZE bytes of page
 * The commit mark is 0 except on the last frame of a transaction, where it holds the size of
 * the database in pages. The checksum covers the frame and is chained from the frame before. */
#define WAL_MAGIC "DBWAL001"
#define WAL_HEADER 16
#define FRAME_HEADER 12
#define FRAME_SIZE (FRAME_HEADER + PAGE_SIZE)
#define CK_SEED 0x811c9dc5u
#define CHECKPOINT_FRAMES 64

typedef struct wal wal;

/* FNV-1a over n bytes, continuing from seed. */
uint32_t wal_checksum(uint32_t seed, const uint8_t *buf, size_t n);

wal *wal_open(const char *path); /* creates the file, or empties an existing one */
int wal_append(wal *w, uint32_t pageno, const uint8_t *page, uint32_t commit);
int wal_sync(wal *w);
int wal_reset(wal *w); /* back to just the header, after a checkpoint */
uint32_t wal_frames(const wal *w);
void wal_close(wal *w);

/* Replay the committed transactions in walpath into the database file, then empty it. */
int wal_recover(const char *dbpath, const char *walpath);

#endif
DB_EOF
  cat > "$D/wal.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "bytes.h"
#include "wal.h"

struct wal {
    int fd;
    uint32_t nframes;
    uint32_t ck; /* checksum of the last frame written */
};

uint32_t wal_checksum(uint32_t seed, const uint8_t *buf, size_t n) {
    uint32_t h = seed;
    for (size_t i = 0; i < n; i++) {
        h ^= buf[i];
        h *= 16777619u;
    }
    return h;
}

/* Empty the file and write the header. */
static int start_log(int fd) {
    uint8_t h[WAL_HEADER] = {0};
    memcpy(h, WAL_MAGIC, 8);
    put_u32(h + 8, PAGE_SIZE);
    if (ftruncate(fd, 0) < 0) return -1;
    return pwrite(fd, h, WAL_HEADER, 0) == WAL_HEADER ? 0 : -1;
}

wal *wal_open(const char *path) {
    int fd = open(path, O_RDWR | O_CREAT, 0644);
    if (fd < 0) return nullptr;
    wal *w = calloc(1, sizeof *w);
    if (!w || start_log(fd) < 0) {
        close(fd);
        free(w);
        return nullptr;
    }
    w->fd = fd;
    w->ck = CK_SEED;
    return w;
}

int wal_append(wal *w, uint32_t pageno, const uint8_t *page, uint32_t commit) {
    uint8_t f[FRAME_SIZE];
    put_u32(f, pageno);
    put_u32(f + 4, commit);
    memcpy(f + FRAME_HEADER, page, PAGE_SIZE);

    uint32_t ck = wal_checksum(w->ck, f, 8);
    ck = wal_checksum(ck, f + FRAME_HEADER, PAGE_SIZE);
    put_u32(f + 8, ck);

    off_t off = WAL_HEADER + (off_t)w->nframes * FRAME_SIZE;
    if (pwrite(w->fd, f, FRAME_SIZE, off) != FRAME_SIZE) return -1;
    w->ck = ck;
    w->nframes++;
    return 0;
}

int wal_sync(wal *w) { return fsync(w->fd); }

int wal_reset(wal *w) {
    if (start_log(w->fd) < 0 || fsync(w->fd) < 0) return -1;
    w->nframes = 0;
    w->ck = CK_SEED;
    return 0;
}

uint32_t wal_frames(const wal *w) { return w->nframes; }

void wal_close(wal *w) {
    close(w->fd);
    free(w);
}
DB_EOF
  cat > "$D/recover.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <errno.h>
#include <fcntl.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "bytes.h"
#include "wal.h"

/* Apply the frames of one committed transaction to the database file. */
static int apply(int dfd, const uint8_t *frames, uint32_t n) {
    for (uint32_t i = 0; i < n; i++) {
        const uint8_t *f = frames + (size_t)i * FRAME_SIZE;
        off_t at = (off_t)get_u32(f) * PAGE_SIZE;
        if (pwrite(dfd, f + FRAME_HEADER, PAGE_SIZE, at) != PAGE_SIZE) return -1;
    }
    return 0;
}

int wal_recover(const char *dbpath, const char *walpath) {
    int wfd = open(walpath, O_RDWR);
    if (wfd < 0) return errno == ENOENT ? 0 : -1;

    uint8_t h[WAL_HEADER];
    if (pread(wfd, h, WAL_HEADER, 0) != WAL_HEADER || memcmp(h, WAL_MAGIC, 8) != 0 ||
        get_u32(h + 8) != PAGE_SIZE) {
        close(wfd); /* no usable log: nothing to replay */
        return 0;
    }
    int dfd = open(dbpath, O_RDWR | O_CREAT, 0644);
    if (dfd < 0) {
        close(wfd);
        return -1;
    }

    uint8_t *pending = nullptr; /* frames of the transaction being read */
    uint32_t npending = 0, cap = 0;
    uint32_t ck = CK_SEED;
    int committed = 0, rc = 0;
    off_t off = WAL_HEADER;
    uint8_t f[FRAME_SIZE];

    while (pread(wfd, f, FRAME_SIZE, off) == FRAME_SIZE) { /* a short read is a torn tail */
        uint32_t sum = wal_checksum(ck, f, 8);
        sum = wal_checksum(sum, f + FRAME_HEADER, PAGE_SIZE);
        if (sum != get_u32(f + 8)) break; /* damaged or left over from before: stop */
        ck = sum;
        off += FRAME_SIZE;

        if (npending == cap) {
            cap = cap ? cap * 2 : 8;
            uint8_t *grown = realloc(pending, (size_t)cap * FRAME_SIZE);
            if (!grown) {
                rc = -1;
                break;
            }
            pending = grown;
        }
        memcpy(pending + (size_t)npending++ * FRAME_SIZE, f, FRAME_SIZE);

        if (get_u32(f + 4) != 0) { /* the commit frame: the whole group counts now */
            if (apply(dfd, pending, npending) < 0) {
                rc = -1;
                break;
            }
            npending = 0;
            committed++;
        }
    }
    free(pending); /* frames after the last commit belong to a transaction that never finished */

    if (rc == 0 && committed > 0 && fsync(dfd) < 0) rc = -1;
    if (rc == 0 && (ftruncate(wfd, 0) < 0 || fsync(wfd) < 0)) rc = -1;
    close(dfd);
    close(wfd);
    return rc;
}
DB_EOF
  cat > "$D/sqlite.h" <<'DB_EOF'
#ifndef SQLITE_H
#define SQLITE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>
#include <stdio.h>

/* The fields of the 100-byte header at the start of every SQLite file. */
typedef struct {
    uint32_t page_size;
    uint32_t page_count;
    uint32_t schema_format;
    uint32_t encoding; /* 1 UTF-8, 2 UTF-16le, 3 UTF-16be */
    uint32_t user_version;
} sqlite_header;

/* Read and check the header. False, with a message in err, if the file is not a SQLite database. */
bool sqlite_read_header(const char *path, sqlite_header *h, char *err, size_t errsz);

/* Decode a SQLite varint (1 to 9 bytes, big-endian, 7 bits each) into *out; returns its length. */
int sqlite_varint(const uint8_t *p, uint64_t *out);

/* Read page 1 and list the tables and indexes in sqlite_master. 0, or -1 if the page is unreadable. */
int sqlite_tables(const char *path, const sqlite_header *h, FILE *out);

#endif
DB_EOF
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
