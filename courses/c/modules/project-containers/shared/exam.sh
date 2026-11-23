# shared/exam.sh: the finished library in the exam folder, with three new feature functions declared in the header and left as stubs for the practical tasks
# Writes the checkpoint fresh every time (no guard), so the setup is a reset to this
# lesson's starting state and the lesson is independently verifiable.
L=/home/learner/lab/project-containers/exam/containers

prepare_exam() {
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

/* ---- exam extensions ---- */
bool   vec_extend(vec *v, const void *elems, size_t n);   /* push n elements at once */
bool   map_inc(map *m, const char *key, long by);         /* add `by` to a key, 0 if absent */
size_t list_len(const list *l);                           /* count the nodes */

/* Recover the element that embeds a node: the address of the node, less the offset of the
 * member inside the element's struct. */
#define container_of(ptr, type, member) \
    ((type *)((unsigned char *)(ptr) - offsetof(type, member)))

#endif
CY_FILE
  cat > "$L/main.c" <<'CY_FILE'
#include <stddef.h>
#include <stdio.h>
#include "containers.h"

/* A task embeds a list node, so the list links live inside the element itself. */
typedef struct {
    const char *name;
    list_node   link;
} task;

int main(void) {
    printf("%s\n", containers_version());

    /* vec: a growable array of ints */
    vec v = vec_new(sizeof(int));
    for (int i = 1; i <= 5; i++) vec_push(&v, &i);
    int sum = 0;
    for (size_t i = 0; i < vec_len(&v); i++) sum += *(int *)vec_at(&v, i);
    printf("vec: len=%zu sum=%d\n", vec_len(&v), sum);
    vec_free(&v);

    /* sb: build one string from pieces */
    sb s = sb_new();
    sb_append(&s, "GET ");
    sb_append(&s, "/index.html");
    printf("sb: [%s] len=%zu\n", sb_str(&s), sb_len(&s));
    sb_free(&s);

    /* map: count words by name */
    map m = map_new();
    map_put(&m, "get", 3);
    map_put(&m, "post", 1);
    map_put(&m, "get", 4);   /* update */
    long hits = 0;
    map_get(&m, "get", &hits);
    printf("map: len=%zu get=%ld\n", map_len(&m), hits);
    map_free(&m);

    /* arena: many small allocations, one free */
    arena a = arena_new(64);
    char *greet = arena_alloc(&a, 6, alignof(char));
    greet[0] = 'h'; greet[1] = 'i'; greet[2] = '\0';
    long *n = arena_alloc(&a, sizeof *n, alignof(long));
    *n = 99;
    printf("arena: %s %ld\n", greet, *n);
    arena_free(&a);

    /* list: three tasks, walked oldest first */
    list q;
    list_init(&q);
    task t1 = { .name = "build" };
    task t2 = { .name = "test" };
    task t3 = { .name = "ship" };
    list_push_back(&q, &t1.link);
    list_push_back(&q, &t2.link);
    list_push_back(&q, &t3.link);
    printf("list:");
    for (list_node *node = list_pop_front(&q); node; node = list_pop_front(&q)) {
        task *t = container_of(node, task, link);
        printf(" %s", t->name);
    }
    printf("\n");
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
#include <string.h>
#include "containers.h"

vec vec_new(size_t elem_size) {
    return (vec){ .data = nullptr, .len = 0, .cap = 0, .elem_size = elem_size };
}

static bool vec_grow(vec *v) {
    size_t ncap = v->cap ? v->cap * 2 : 4;
    unsigned char *nd = realloc(v->data, ncap * v->elem_size);
    if (!nd) return false;
    v->data = nd;
    v->cap = ncap;
    return true;
}

bool vec_push(vec *v, const void *elem) {
    if (v->len == v->cap && !vec_grow(v)) return false;
    memcpy(v->data + v->len * v->elem_size, elem, v->elem_size);
    v->len++;
    return true;
}

void *vec_at(const vec *v, size_t i) {
    if (i >= v->len) return nullptr;
    return v->data + i * v->elem_size;
}

bool vec_pop(vec *v, void *out) {
    if (v->len == 0) return false;
    v->len--;
    if (out) memcpy(out, v->data + v->len * v->elem_size, v->elem_size);
    return true;
}

size_t vec_len(const vec *v) { return v->len; }

void vec_free(vec *v) {
    free(v->data);
    v->data = nullptr;
    v->len = v->cap = 0;
}

bool vec_extend(vec *v, const void *elems, size_t n) {
    (void)v; (void)elems; (void)n;
    return false;   /* push n elements from `elems` in order */
}
CY_FILE
  cat > "$L/sb.c" <<'CY_FILE'
#include <stdlib.h>
#include <string.h>
#include "containers.h"

sb sb_new(void) {
    return (sb){ .data = nullptr, .len = 0, .cap = 0 };
}

/* ensure room for `need` more bytes plus the NUL */
static bool sb_reserve(sb *s, size_t need) {
    if (s->data && s->len + need + 1 <= s->cap) return true;
    size_t ncap = s->cap ? s->cap : 8;
    while (s->len + need + 1 > ncap) ncap *= 2;
    char *nd = realloc(s->data, ncap);
    if (!nd) return false;
    s->data = nd;
    s->cap = ncap;
    s->data[s->len] = '\0';
    return true;
}

bool sb_append(sb *s, const char *str) {
    size_t n = strlen(str);
    if (!sb_reserve(s, n)) return false;
    memcpy(s->data + s->len, str, n);
    s->len += n;
    s->data[s->len] = '\0';
    return true;
}

bool sb_append_char(sb *s, char c) {
    if (!sb_reserve(s, 1)) return false;
    s->data[s->len++] = c;
    s->data[s->len] = '\0';
    return true;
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
#include <string.h>
#include "containers.h"

typedef struct {
    char *key;    /* nullptr: empty; TOMB: deleted; otherwise an owned copy of the key */
    long  value;
} map_bucket;

/* a unique address that marks a slot whose key was deleted */
static char map_tomb_marker;
#define TOMB (&map_tomb_marker)

static size_t fnv1a(const char *s) {
    size_t h = 14695981039346656037u;   /* 64-bit FNV offset basis */
    for (; *s; s++) {
        h ^= (unsigned char)*s;
        h *= 1099511628211u;           /* FNV prime */
    }
    return h;
}

map map_new(void) {
    return (map){ .buckets = nullptr, .cap = 0, .len = 0, .tombs = 0 };
}

static bool map_resize(map *m, size_t ncap) {
    map_bucket *nb = calloc(ncap, sizeof *nb);
    if (!nb) return false;
    map_bucket *old = m->buckets;
    for (size_t i = 0; i < m->cap; i++) {
        char *k = old[i].key;
        if (k == nullptr || k == TOMB) continue;
        size_t j = fnv1a(k) & (ncap - 1);
        while (nb[j].key) j = (j + 1) & (ncap - 1);
        nb[j] = old[i];
    }
    free(old);
    m->buckets = nb;
    m->cap = ncap;
    m->tombs = 0;
    return true;
}

bool map_put(map *m, const char *key, long value) {
    /* keep the table under three-quarters full, counting tombstones */
    if (m->cap == 0 || (m->len + m->tombs + 1) * 4 > m->cap * 3) {
        size_t ncap = m->cap ? m->cap * 2 : 8;
        if (!map_resize(m, ncap)) return false;
    }
    map_bucket *b = m->buckets;
    size_t mask = m->cap - 1;
    size_t i = fnv1a(key) & mask;
    long reuse = -1;
    for (;;) {
        char *k = b[i].key;
        if (k == nullptr) {
            size_t slot = reuse >= 0 ? (size_t)reuse : i;
            if (reuse >= 0) m->tombs--;
            b[slot].key = strdup(key);
            if (!b[slot].key) return false;
            b[slot].value = value;
            m->len++;
            return true;
        }
        if (k == TOMB) {
            if (reuse < 0) reuse = (long)i;
        } else if (strcmp(k, key) == 0) {
            b[i].value = value;
            return true;
        }
        i = (i + 1) & mask;
    }
}

bool map_get(const map *m, const char *key, long *out) {
    if (m->cap == 0) return false;
    map_bucket *b = m->buckets;
    size_t mask = m->cap - 1;
    size_t i = fnv1a(key) & mask;
    for (;;) {
        char *k = b[i].key;
        if (k == nullptr) return false;
        if (k != TOMB && strcmp(k, key) == 0) {
            if (out) *out = b[i].value;
            return true;
        }
        i = (i + 1) & mask;
    }
}

bool map_del(map *m, const char *key) {
    if (m->cap == 0) return false;
    map_bucket *b = m->buckets;
    size_t mask = m->cap - 1;
    size_t i = fnv1a(key) & mask;
    for (;;) {
        char *k = b[i].key;
        if (k == nullptr) return false;
        if (k != TOMB && strcmp(k, key) == 0) {
            free(b[i].key);
            b[i].key = TOMB;
            m->len--;
            m->tombs++;
            return true;
        }
        i = (i + 1) & mask;
    }
}

size_t map_len(const map *m) { return m->len; }

void map_free(map *m) {
    map_bucket *b = m->buckets;
    for (size_t i = 0; i < m->cap; i++)
        if (b[i].key && b[i].key != TOMB) free(b[i].key);
    free(b);
    m->buckets = nullptr;
    m->cap = m->len = m->tombs = 0;
}

bool map_inc(map *m, const char *key, long by) {
    (void)m; (void)key; (void)by;
    return false;   /* add `by` to key's value, treating an absent key as 0 */
}
CY_FILE
  cat > "$L/arena.c" <<'CY_FILE'
#include <stdlib.h>
#include <stdint.h>
#include "containers.h"

struct arena_block {
    struct arena_block *next;   /* the block filled before this one */
    size_t         cap;
    size_t         used;
    unsigned char  data[];      /* the bytes handed out, right after the header */
};

arena arena_new(size_t block_size) {
    return (arena){ .head = nullptr, .block_size = block_size ? block_size : 4096 };
}

static arena_block *arena_add_block(arena *a, size_t min) {
    size_t cap = a->block_size < min ? min : a->block_size;
    arena_block *b = malloc(sizeof *b + cap);
    if (!b) return nullptr;
    b->next = a->head;
    b->cap = cap;
    b->used = 0;
    a->head = b;
    return b;
}

void *arena_alloc(arena *a, size_t size, size_t align) {
    for (int tries = 0; tries < 2; tries++) {
        arena_block *b = a->head;
        if (b) {
            uintptr_t addr = (uintptr_t)(b->data + b->used);
            size_t pad = (size_t)((align - (addr % align)) % align);
            if (b->used + pad + size <= b->cap) {
                void *p = b->data + b->used + pad;
                b->used += pad + size;
                return p;
            }
        }
        if (!arena_add_block(a, size + align)) return nullptr;
    }
    return nullptr;   /* a fresh block always has room for size + align */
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
    l->sentinel.next = &l->sentinel;
    l->sentinel.prev = &l->sentinel;
}

void list_push_back(list *l, list_node *n) {
    list_node *tail = l->sentinel.prev;
    n->prev = tail;
    n->next = &l->sentinel;
    tail->next = n;
    l->sentinel.prev = n;
}

void list_push_front(list *l, list_node *n) {
    list_node *head = l->sentinel.next;
    n->prev = &l->sentinel;
    n->next = head;
    head->prev = n;
    l->sentinel.next = n;
}

void list_remove(list_node *n) {
    n->prev->next = n->next;
    n->next->prev = n->prev;
    n->prev = n->next = nullptr;
}

list_node *list_pop_front(list *l) {
    if (list_empty(l)) return nullptr;
    list_node *n = l->sentinel.next;
    list_remove(n);
    return n;
}

bool list_empty(const list *l) {
    return l->sentinel.next == &l->sentinel;
}

size_t list_len(const list *l) {
    (void)l;
    return 0;   /* count the nodes between the sentinel and itself */
}
CY_FILE
}
