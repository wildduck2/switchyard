prepare_sql_frontend() {
  D=${PD_DIR:-/home/learner/lab/project-database/db}
  mkdir -p "$D"
  mkdir -p "$D/later"
  for f in repl.h repl.c vm.h program.c compile.c vm.c sorter.c wal.h wal.c recover.c sqlite.h sqlite.c; do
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
#include "sql.h"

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


/* Lesson 6: run what the parser produced by walking the table directly. Lesson 7 replaces
 * this with a compiler and a VM. */
int db_exec(db *d, const char *line, FILE *out) {
    sql_stmt st;
    char err[128];
    if (!sql_parse(line, &st, err, sizeof err)) {
        fprintf(out, "error: %s\n", err);
        return DB_OK;
    }
    if (st.kind == SQL_INSERT) {
        switch (store_insert(d->s, &st.r)) {
        case ST_OK:
            if (store_commit(d->s) < 0) fputs("error: commit failed\n", out);
            else fputs("ok\n", out);
            break;
        case ST_DUP: fprintf(out, "error: duplicate key %u\n", st.r.id); break;
        case ST_FULL: fputs("error: table full\n", out); break;
        case ST_IO: fputs("error: I/O error\n", out); break;
        }
    } else if (st.where || st.has_order) {
        fputs("error: WHERE and ORDER BY are parsed but not run yet\n", out);
    } else {
        cursor c;
        row r;
        for (cursor_first(d->s, &c); cursor_row(&c, &r); cursor_next(&c)) {
            fputc('(', out);
            for (int i = 0; i < st.ncols; i++) {
                if (i) fputs(", ", out);
                if (st.cols[i] == COL_ID) fprintf(out, "%u", r.id);
                else if (st.cols[i] == COL_NAME) fputs(r.name, out);
                else fprintf(out, "%u", r.age);
            }
            fputs(")\n", out);
        }
    }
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
  cat > "$D/pager.c" <<'DB_EOF'
#define _POSIX_C_SOURCE 200809L
#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <unistd.h>
#include "pager.h"

struct pager {
    int fd;
    uint32_t npages; /* pages in the file, plus pages allocated since it was opened */
    uint8_t *cache[MAX_PAGES]; /* nullptr until a page is first used */
    bool dirty[MAX_PAGES];
};

pager *pager_open(const char *path) {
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

int pager_close(pager *p) {
    int rc = 0;
    for (uint32_t n = 0; n < p->npages; n++) {
        if (p->dirty[n] && pwrite(p->fd, p->cache[n], PAGE_SIZE, (off_t)n * PAGE_SIZE) != PAGE_SIZE)
            rc = -1;
        free(p->cache[n]);
    }
    if (fsync(p->fd) < 0) rc = -1;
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
  if [ ! -f "$D/sql.c" ]; then
    if [ -f "$D/later/sql.c" ]; then mv "$D/later/sql.c" "$D/sql.c"; else
    cat > "$D/sql.c" <<'DB_EOF'
#include "sql.h"

/* Not written yet: nothing parses. */
bool sql_parse(const char *sql, sql_stmt *out, char *err, size_t errsz) {
    (void)sql;
    (void)out;
    snprintf(err, errsz, "the parser is not written yet");
    return false;
}

void sql_free(sql_stmt *s) { (void)s; }
DB_EOF
    fi
  fi
}
