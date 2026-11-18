# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# prepare_pool: a connection pool whose two intrusive lists are provided and whose functions are stubs
prepare_pool() {
  d=/home/learner/lab/advanced-c-design/pool
  put "$d/ilist.h" <<'H'
#ifndef ILIST_H
#define ILIST_H

#include <stdbool.h>
#include <stddef.h>

typedef struct node {
    struct node *next, *prev;
} node;

typedef struct { node head; } list;   /* head is a sentinel, not inside any element */

static inline void list_init(list *l) { l->head.next = l->head.prev = &l->head; }
static inline bool list_empty(const list *l) { return l->head.next == &l->head; }

static inline void list_push_back(list *l, node *n) {
    n->prev = l->head.prev;
    n->next = &l->head;
    l->head.prev->next = n;
    l->head.prev = n;
}

/* needs no list argument: a node knows its own neighbours. A removed node has next == nullptr. */
static inline void list_remove(node *n) {
    n->prev->next = n->next;
    n->next->prev = n->prev;
    n->next = n->prev = nullptr;
}

#define list_for_each(pos, l) \
    for (node *pos = (l)->head.next; pos != &(l)->head; pos = pos->next)

#define container_of(ptr, type, member) \
    ((type *)((char *)(1 ? (ptr) : (typeof(((type *)nullptr)->member) *)nullptr) \
              - offsetof(type, member)))

#endif
H
  put "$d/pool.h" <<'H'
#ifndef POOL_H
#define POOL_H

#include <stddef.h>
#include "ilist.h"

typedef struct {
    int  id;
    node all;     /* on pool.all from pool_add until the program ends */
    node idle;    /* on pool.idle while nobody is using the connection */
} conn;

typedef struct {
    list all;
    list idle;
} pool;

void   pool_init(pool *p);
void   pool_add(pool *p, conn *c);       /* register c; it starts out idle */
conn  *pool_acquire(pool *p);            /* the longest-idle connection, or nullptr */
void   pool_release(pool *p, conn *c);   /* back to the end of the idle list; a no-op if already idle */
size_t pool_count(const pool *p);        /* connections registered */
size_t pool_idle_count(const pool *p);   /* connections idle */

#endif
H
  put "$d/pool.c" <<'C'
#include "pool.h"

/* TODO: implement every function with the two intrusive lists; nothing here may allocate */

void pool_init(pool *p) { (void)p; }

void pool_add(pool *p, conn *c) {
    (void)p;
    (void)c;
}

conn *pool_acquire(pool *p) {
    (void)p;
    return nullptr;
}

void pool_release(pool *p, conn *c) {
    (void)p;
    (void)c;
}

size_t pool_count(const pool *p) {
    (void)p;
    return 0;
}

size_t pool_idle_count(const pool *p) {
    (void)p;
    return 0;
}
C
  put "$d/main.c" <<'C'
#include <stdio.h>
#include "pool.h"

int main(void) {
    conn cs[3] = { { .id = 1 }, { .id = 2 }, { .id = 3 } };
    pool p;
    pool_init(&p);
    for (int i = 0; i < 3; i++) pool_add(&p, &cs[i]);
    conn *a = pool_acquire(&p);
    printf("acquired #%d, %zu of %zu idle\n", a ? a->id : -1, pool_idle_count(&p), pool_count(&p));
    return 0;
}
C
}
