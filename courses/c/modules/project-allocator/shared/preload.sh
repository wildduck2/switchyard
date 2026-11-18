# shared/preload.sh: the finished allocator, the malloc/free/calloc/realloc wrappers for LD_PRELOAD left to write
# Writes the full checkpoint fresh every time (no guard), so a setup is a reset to this
# lesson's starting state and the lesson is independently verifiable.
L=/home/learner/lab/project-allocator/alloc

prepare_preload() {
  mkdir -p "$L"
  cat > "$L/alloc.h" <<'CY_FILE'
#ifndef ALLOC_H
#define ALLOC_H
#include <stddef.h>
void  *my_malloc(size_t size);
void   my_free(void *ptr);
void  *my_calloc(size_t n, size_t size);
void  *my_realloc(void *ptr, size_t size);
size_t my_heap_bytes(void);
size_t my_free_bytes(void);
int    my_arenas_used(void);
#endif
CY_FILE
  cat > "$L/main.c" <<'CY_FILE'
#include <stdio.h>
#include "alloc.h"

int main(void) {
    char *p = my_malloc(32);
    for (int i = 0; i < 3; i++) p[i] = "abc"[i];
    p[3] = '\0';
    printf("the allocator itself works: %s\n", p);
    my_free(p);
    return 0;
}
CY_FILE
  cat > "$L/alloc.c" <<'CY_FILE'
#define _DEFAULT_SOURCE
#include <pthread.h>
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include "alloc.h"

/* Stage 8: per-thread arenas. A single global lock would serialise every thread through one
 * allocator. Instead there are several arenas, each a complete heap with its own free lists and
 * its own lock, and each thread is assigned one. Two threads on different arenas never wait on
 * each other. A block is freed back to the arena whose region contains its address. */

#define ALIGN 16u
#define HDR   16u
#define FTR   8u
#define INUSE 1u
#define MIN   48u
#define CHUNK (64u * 1024u)
#define RESERVE ((size_t)64 * 1024 * 1024)   /* per arena */
#define BIG   (128u * 1024u)
#define CLASSES 12
#define NARENAS 4

typedef struct {
    unsigned char  *base, *end, *cap;
    unsigned char  *bins[CLASSES];
    size_t          managed, freeb;
    pthread_mutex_t lock;
} arena_t;

static arena_t arenas[NARENAS] = {
    { .lock = PTHREAD_MUTEX_INITIALIZER }, { .lock = PTHREAD_MUTEX_INITIALIZER },
    { .lock = PTHREAD_MUTEX_INITIALIZER }, { .lock = PTHREAD_MUTEX_INITIALIZER },
};
static pthread_mutex_t assign_lock = PTHREAD_MUTEX_INITIALIZER;
static pthread_mutex_t big_lock = PTHREAD_MUTEX_INITIALIZER;
static unsigned assign_next;
static size_t mmap_total;
static thread_local arena_t *cur;

static size_t roundup(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

static size_t bsize(unsigned char *b) { return *(size_t *)b & ~(size_t)(ALIGN - 1); }
static int    inuse(unsigned char *b) { return (int)(*(size_t *)b & INUSE); }
static void   bset(unsigned char *b, size_t size, int used) {
    size_t tag = size | (used ? INUSE : 0);
    *(size_t *)b = tag;
    *(size_t *)(b + size - FTR) = tag;
}
static unsigned char *payload(unsigned char *b) { return b + HDR; }
static unsigned char *from_payload(void *p) { return (unsigned char *)p - HDR; }
static unsigned char **lnext(unsigned char *b) { return (unsigned char **)(b + HDR); }
static unsigned char **lprev(unsigned char *b) { return (unsigned char **)(b + HDR + sizeof(void *)); }

static int size_class(size_t size) {
    int c = 0; size_t limit = MIN;
    while (c < CLASSES - 1 && size > limit) { limit <<= 1; c++; }
    return c;
}
static void bin_insert(arena_t *a, unsigned char *b) {
    int c = size_class(bsize(b));
    *lprev(b) = NULL;
    *lnext(b) = a->bins[c];
    if (a->bins[c]) *lprev(a->bins[c]) = b;
    a->bins[c] = b;
}
static void bin_remove(arena_t *a, unsigned char *b) {
    int c = size_class(bsize(b));
    unsigned char *p = *lprev(b), *n = *lnext(b);
    if (p) *lnext(p) = n; else a->bins[c] = n;
    if (n) *lprev(n) = p;
}

static int arena_start(arena_t *a) {
    if (a->base) return 1;
    void *r = mmap(NULL, RESERVE, PROT_READ | PROT_WRITE,
                   MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
    if (r == MAP_FAILED) return 0;
    a->base = a->end = r;
    a->cap = a->base + RESERVE;
    return 1;
}
static unsigned char *heap_extend(arena_t *a, size_t need) {
    size_t grow = roundup(need < CHUNK ? CHUNK : need, ALIGN);
    if (a->end + grow > a->cap) return NULL;
    unsigned char *b = a->end;
    a->end += grow;
    a->managed += grow;
    a->freeb += grow;
    bset(b, grow, 0);
    return b;
}
static unsigned char *coalesce(arena_t *a, unsigned char *b) {
    size_t size = bsize(b);
    unsigned char *after = b + size;
    if (after < a->end && !inuse(after)) {
        bin_remove(a, after);
        size += bsize(after);
        bset(b, size, 0);
    }
    if (b > a->base) {
        size_t psize = *(size_t *)(b - FTR) & ~(size_t)(ALIGN - 1);
        unsigned char *prev = b - psize;
        if (!inuse(prev)) {
            bin_remove(a, prev);
            size += psize;
            b = prev;
            bset(b, size, 0);
        }
    }
    return b;
}
static void *take(arena_t *a, unsigned char *b, size_t need) {
    size_t size = bsize(b);
    a->freeb -= size;
    if (size - need >= MIN) {
        unsigned char *rest = b + need;
        bset(rest, size - need, 0);
        bin_insert(a, rest);
        a->freeb += size - need;
        bset(b, need, 1);
    } else {
        bset(b, size, 1);
    }
    return payload(b);
}
static void *small_malloc(arena_t *a, size_t need) {
    for (int c = size_class(need); c < CLASSES; c++)
        for (unsigned char *b = a->bins[c]; b; b = *lnext(b))
            if (bsize(b) >= need) { bin_remove(a, b); return take(a, b, need); }
    unsigned char *b = heap_extend(a, need);
    if (!b) return NULL;
    b = coalesce(a, b);
    return take(a, b, need);
}

static arena_t *current_arena(void) {
    if (!cur) {
        pthread_mutex_lock(&assign_lock);
        cur = &arenas[assign_next++ % NARENAS];
        pthread_mutex_unlock(&assign_lock);
    }
    return cur;
}
static arena_t *owner(unsigned char *b) {
    for (int i = 0; i < NARENAS; i++)
        if (arenas[i].base && b >= arenas[i].base && b < arenas[i].cap) return &arenas[i];
    return NULL;
}

static void *big_malloc(size_t size) {
    size_t total = roundup(size + HDR, 4096);
    void *r = mmap(NULL, total, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if (r == MAP_FAILED) return NULL;
    *(size_t *)r = total | INUSE;
    pthread_mutex_lock(&big_lock);
    mmap_total += total;
    pthread_mutex_unlock(&big_lock);
    return (unsigned char *)r + HDR;
}

void *my_malloc(size_t size) {
    if (size == 0) return NULL;
    if (size >= BIG) return big_malloc(size);
    size_t need = roundup(size + HDR + FTR, ALIGN);
    if (need < MIN) need = MIN;
    arena_t *a = current_arena();
    pthread_mutex_lock(&a->lock);
    if (!arena_start(a)) { pthread_mutex_unlock(&a->lock); return NULL; }
    void *p = small_malloc(a, need);
    pthread_mutex_unlock(&a->lock);
    return p;
}

void my_free(void *ptr) {
    if (!ptr) return;
    unsigned char *b = from_payload(ptr);
    arena_t *a = owner(b);
    if (!a) {
        size_t total = *(size_t *)b & ~(size_t)(ALIGN - 1);
        pthread_mutex_lock(&big_lock);
        mmap_total -= total;
        pthread_mutex_unlock(&big_lock);
        munmap(b, total);
        return;
    }
    pthread_mutex_lock(&a->lock);
    size_t size = bsize(b);
    bset(b, size, 0);
    a->freeb += size;
    b = coalesce(a, b);
    bin_insert(a, b);
    pthread_mutex_unlock(&a->lock);
}

void *my_calloc(size_t n, size_t size) {
    if (n && size > (size_t)-1 / n) return NULL;
    size_t total = n * size;
    void *p = my_malloc(total);
    if (p) memset(p, 0, total);
    return p;
}

void *my_realloc(void *ptr, size_t size) {
    if (!ptr) return my_malloc(size);
    if (size == 0) { my_free(ptr); return NULL; }
    unsigned char *b = from_payload(ptr);
    arena_t *a = owner(b);
    if (!a) {   /* big block: copy to a fresh allocation */
        void *np = my_malloc(size);
        if (!np) return NULL;
        size_t old = (*(size_t *)b & ~(size_t)(ALIGN - 1)) - HDR;
        memcpy(np, ptr, old < size ? old : size);
        my_free(ptr);
        return np;
    }
    size_t need = roundup(size + HDR + FTR, ALIGN);
    if (need < MIN) need = MIN;
    pthread_mutex_lock(&a->lock);
    size_t have = bsize(b);
    if (have >= need) { pthread_mutex_unlock(&a->lock); return ptr; }
    unsigned char *after = b + have;
    if (after < a->end && !inuse(after) && have + bsize(after) >= need) {
        bin_remove(a, after);
        a->freeb -= bsize(after);
        size_t merged = have + bsize(after);
        if (merged - need >= MIN) {
            unsigned char *rest = b + need;
            bset(rest, merged - need, 0);
            bin_insert(a, rest);
            a->freeb += merged - need;
            bset(b, need, 1);
        } else {
            bset(b, merged, 1);
        }
        pthread_mutex_unlock(&a->lock);
        return ptr;
    }
    pthread_mutex_unlock(&a->lock);
    void *np = my_malloc(size);
    if (!np) return NULL;
    size_t old = have - HDR - FTR;
    memcpy(np, ptr, old < size ? old : size);
    my_free(ptr);
    return np;
}

size_t my_heap_bytes(void) {
    size_t t = 0;
    for (int i = 0; i < NARENAS; i++) t += arenas[i].managed;
    return t;
}
size_t my_free_bytes(void) {
    size_t t = 0;
    for (int i = 0; i < NARENAS; i++) t += arenas[i].freeb;
    return t;
}

int my_arenas_used(void) {
    int n = 0;
    for (int i = 0; i < NARENAS; i++) if (arenas[i].managed > 0) n++;
    return n;
}
CY_FILE
  cat > "$L/preload.c" <<'CY_FILE'
/* preload.c: the standard allocator names C programs call, each a thin wrapper over the allocator
 * we built. Compiled into a shared object and placed on LD_PRELOAD, these interpose on a real
 * program's malloc, free, calloc and realloc. */
#include "alloc.h"

void *malloc(size_t size) {
    (void)size;
    return NULL;   /* TODO: return my_malloc(size); */
}
void free(void *ptr) {
    (void)ptr;     /* TODO: my_free(ptr); */
}
void *calloc(size_t n, size_t size) {
    (void)n; (void)size;
    return NULL;   /* TODO: return my_calloc(n, size); */
}
void *realloc(void *ptr, size_t size) {
    (void)ptr; (void)size;
    return NULL;   /* TODO: return my_realloc(ptr, size); */
}
CY_FILE
  printf -- '-pthread' > "$L/cflags"
}
