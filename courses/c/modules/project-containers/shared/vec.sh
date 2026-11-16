# shared/vec.sh: the state growable-vector starts from: the header and containers_version done, every container still a stub
# Writes the checkpoint fresh every time (no guard), so the setup is a reset to this
# lesson's starting state and the lesson is independently verifiable.
L=/home/learner/lab/project-containers/containers

prepare_vec() {
  mkdir -p "$L"
  cat > "$L/containers.h" <<'CY_FILE'
#ifndef CONTAINERS_H
#define CONTAINERS_H

#include <stddef.h>

/* containers: a small, tested, sanitizer-clean container library, built across this
 * project and reused by the ones after it. Every type and function is prefixed by the
 * container it belongs to, so the names never collide with a caller's own. */

const char *containers_version(void);

/* ---- vec: a growable array of fixed-size elements ---- */
typedef struct {
    unsigned char *data;        /* the block: elem_size * cap bytes */
    size_t         len;         /* elements in use */
    size_t         cap;         /* elements the block can hold */
    size_t         elem_size;   /* bytes per element */
} vec;

vec    vec_new(size_t elem_size);
bool   vec_push(vec *v, const void *elem);   /* copy one element in; grows as needed */
void  *vec_at(const vec *v, size_t i);       /* address of element i, or nullptr if out of range */
bool   vec_pop(vec *v, void *out);           /* copy the last element to out and shrink; false if empty */
size_t vec_len(const vec *v);
void   vec_free(vec *v);

/* ---- sb: a growable string that stays NUL-terminated ---- */
typedef struct {
    char  *data;   /* NUL-terminated once anything is appended; nullptr before that */
    size_t len;    /* bytes before the NUL */
    size_t cap;    /* bytes allocated */
} sb;

sb          sb_new(void);
bool        sb_append(sb *s, const char *str);
bool        sb_append_char(sb *s, char c);
const char *sb_str(const sb *s);   /* "" when empty, never nullptr */
size_t      sb_len(const sb *s);
void        sb_free(sb *s);

/* ---- map: a hash map from C-string keys to long values ---- */
typedef struct {
    void  *buckets;   /* internal open-addressing table */
    size_t cap;       /* bucket count, a power of two */
    size_t len;       /* live entries */
    size_t tombs;     /* deleted slots awaiting reuse */
} map;

map    map_new(void);
bool   map_put(map *m, const char *key, long value);   /* insert or update; grows on load */
bool   map_get(const map *m, const char *key, long *out);
bool   map_del(map *m, const char *key);
size_t map_len(const map *m);
void   map_free(map *m);

/* ---- arena: a growable region allocator ---- */
typedef struct arena_block arena_block;   /* defined in arena.c; callers never look inside */
typedef struct {
    arena_block *head;         /* newest block, where the next bump happens */
    size_t       block_size;   /* default bytes per fresh block */
} arena;

arena  arena_new(size_t block_size);
void  *arena_alloc(arena *a, size_t size, size_t align);
void   arena_free(arena *a);

/* ---- list: an intrusive doubly linked list ---- */
typedef struct list_node {
    struct list_node *prev;
    struct list_node *next;
} list_node;

typedef struct {
    list_node sentinel;   /* next is the head, prev is the tail */
} list;

void       list_init(list *l);
void       list_push_back(list *l, list_node *n);
void       list_push_front(list *l, list_node *n);
list_node *list_pop_front(list *l);
void       list_remove(list_node *n);
bool       list_empty(const list *l);

/* Recover the element that embeds a node: the address of the node, less the offset of the
 * member inside the element's struct. */
#define container_of(ptr, type, member) \
    ((type *)((unsigned char *)(ptr) - offsetof(type, member)))

#endif
CY_FILE
  cat > "$L/main.c" <<'CY_FILE'
#include <stdio.h>
#include "containers.h"

int main(void) {
    vec v = vec_new(sizeof(int));
    size_t prev = 0;
    printf("caps:");
    for (int i = 1; i <= 17; i++) {
        vec_push(&v, &i);
        if (v.cap != prev) { printf(" %zu", v.cap); prev = v.cap; }
    }
    printf("\nlen=%zu\n", vec_len(&v));
    int last = 0;
    vec_pop(&v, &last);
    printf("popped %d, len now %zu\n", last, vec_len(&v));
    vec_free(&v);
    return 0;
}
CY_FILE
  cat > "$L/containers.c" <<'CY_FILE'
#include "containers.h"

const char *containers_version(void) {
    return "containers 0.1";
}
CY_FILE
  cat > "$L/vec.c" <<'CY_FILE'
#include <stdlib.h>
#include "containers.h"

vec vec_new(size_t elem_size) {
    return (vec){ .data = nullptr, .len = 0, .cap = 0, .elem_size = elem_size };
}

bool vec_push(vec *v, const void *elem) {
    (void)v; (void)elem;
    return false;   /* grow when full, then copy one element in */
}

void *vec_at(const vec *v, size_t i) {
    (void)v; (void)i;
    return nullptr;   /* the address of element i, or nullptr when out of range */
}

bool vec_pop(vec *v, void *out) {
    (void)v; (void)out;
    return false;   /* copy the last element to out and shrink */
}

size_t vec_len(const vec *v) { return v->len; }

void vec_free(vec *v) {
    free(v->data);
    v->data = nullptr;
    v->len = v->cap = 0;
}
CY_FILE
  cat > "$L/sb.c" <<'CY_FILE'
#include <stdlib.h>
#include "containers.h"

sb sb_new(void) {
    return (sb){ .data = nullptr, .len = 0, .cap = 0 };
}

bool sb_append(sb *s, const char *str) {
    (void)s; (void)str;
    return false;   /* reserve room, copy the bytes, keep the NUL */
}

bool sb_append_char(sb *s, char c) {
    (void)s; (void)c;
    return false;
}

const char *sb_str(const sb *s) {
    return s->data ? s->data : "";
}

size_t sb_len(const sb *s) { return s->len; }

void sb_free(sb *s) {
    free(s->data);
    s->data = nullptr;
    s->len = s->cap = 0;
}
CY_FILE
  cat > "$L/map.c" <<'CY_FILE'
#include <stdlib.h>
#include "containers.h"

typedef struct {
    char *key;
    long  value;
} map_bucket;

#define MAP_CAP 16   /* a fixed table for now; growth comes next lesson */

map map_new(void) {
    return (map){ .buckets = calloc(MAP_CAP, sizeof(map_bucket)),
                  .cap = MAP_CAP, .len = 0, .tombs = 0 };
}

bool map_put(map *m, const char *key, long value) {
    (void)m; (void)key; (void)value;
    return false;   /* hash the key, probe linearly, insert or update */
}

bool map_get(const map *m, const char *key, long *out) {
    (void)m; (void)key; (void)out;
    return false;   /* probe from the hash until the key or an empty slot */
}

bool map_del(map *m, const char *key) {
    (void)m; (void)key;
    return false;   /* left for the next lesson */
}

size_t map_len(const map *m) { return m->len; }

void map_free(map *m) {
    map_bucket *b = m->buckets;
    for (size_t i = 0; i < m->cap; i++)
        if (b[i].key) free(b[i].key);
    free(b);
    m->buckets = nullptr;
    m->cap = m->len = m->tombs = 0;
}
CY_FILE
  cat > "$L/arena.c" <<'CY_FILE'
#include <stdlib.h>
#include "containers.h"

struct arena_block {
    struct arena_block *next;
    size_t         cap;
    size_t         used;
    unsigned char  data[];
};

arena arena_new(size_t block_size) {
    return (arena){ .head = nullptr, .block_size = block_size ? block_size : 4096 };
}

void *arena_alloc(arena *a, size_t size, size_t align) {
    (void)a; (void)size; (void)align;
    return nullptr;   /* bump the newest block, chain a fresh one when it is full */
}

void arena_free(arena *a) {
    arena_block *b = a->head;
    while (b) {
        arena_block *next = b->next;
        free(b);
        b = next;
    }
    a->head = nullptr;
}
CY_FILE
  cat > "$L/list.c" <<'CY_FILE'
#include "containers.h"

void list_init(list *l) {
    (void)l;   /* make the sentinel point at itself */
}

void list_push_back(list *l, list_node *n) { (void)l; (void)n; }
void list_push_front(list *l, list_node *n) { (void)l; (void)n; }

void list_remove(list_node *n) { (void)n; }

list_node *list_pop_front(list *l) {
    (void)l;
    return nullptr;
}

bool list_empty(const list *l) {
    (void)l;
    return true;
}
CY_FILE
}
