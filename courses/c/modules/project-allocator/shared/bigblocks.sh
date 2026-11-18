# shared/bigblocks.sh: the small-block allocator complete, large requests still carved from the small heap instead of mmap
# Writes the full checkpoint fresh every time (no guard), so a setup is a reset to this
# lesson's starting state and the lesson is independently verifiable.
L=/home/learner/lab/project-allocator/alloc

prepare_bigblocks() {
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
#endif
CY_FILE
  cat > "$L/main.c" <<'CY_FILE'
#include <stdio.h>
#include "alloc.h"

int main(void) {
    void *small = my_malloc(64);
    size_t heap_before = my_heap_bytes();
    void *big = my_malloc(1 << 20);           /* 1 MiB: straight from mmap */
    printf("big block allocated: %s\n", big ? "yes" : "no");
    printf("small heap grew for it: %s\n", my_heap_bytes() == heap_before ? "no" : "yes");
    my_free(big); my_free(small);
    return 0;
}
CY_FILE
  cat > "$L/alloc.c" <<'CY_FILE'
#define _DEFAULT_SOURCE
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include "alloc.h"

/* Stage 6: realloc in place and alignment. A grow first tries to swallow the free block right
 * after the current one, so a buffer that keeps growing need not keep moving. Every payload is
 * 16-aligned (alignof(max_align_t)), because the header is 16 bytes and every block is a multiple
 * of 16. */

#define ALIGN 16u
#define HDR   16u
#define FTR   8u
#define INUSE 1u
#define MIN   48u                 /* header + two link pointers + footer, rounded to 16 */
#define CHUNK (64u * 1024u)
#define RESERVE ((size_t)256 * 1024 * 1024)

static unsigned char *heap_base, *heap_end, *heap_cap;
#define CLASSES 12
static unsigned char *bins[CLASSES];   /* one free list per size class */
static size_t heap_managed, free_total;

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
static void list_insert(unsigned char *b) {
    int c = size_class(bsize(b));
    *lprev(b) = NULL;
    *lnext(b) = bins[c];
    if (bins[c]) *lprev(bins[c]) = b;
    bins[c] = b;
}
static void list_remove(unsigned char *b) {
    int c = size_class(bsize(b));
    unsigned char *p = *lprev(b), *n = *lnext(b);
    if (p) *lnext(p) = n; else bins[c] = n;
    if (n) *lprev(n) = p;
}

static int heap_start(void) {
    if (heap_base) return 1;
    void *r = mmap(NULL, RESERVE, PROT_READ | PROT_WRITE,
                   MAP_PRIVATE | MAP_ANONYMOUS | MAP_NORESERVE, -1, 0);
    if (r == MAP_FAILED) return 0;
    heap_base = heap_end = r;
    heap_cap = heap_base + RESERVE;
    return 1;
}
static unsigned char *heap_extend(size_t need) {
    size_t grow = roundup(need < CHUNK ? CHUNK : need, ALIGN);
    if (heap_end + grow > heap_cap) return NULL;
    unsigned char *b = heap_end;
    heap_end += grow;
    heap_managed += grow;
    free_total += grow;
    bset(b, grow, 0);
    return b;                       /* counted in free_total, not yet on the list */
}

/* Merge b (free, off the list) with free neighbours, taking each off the list as it merges. */
static unsigned char *coalesce(unsigned char *b) {
    size_t size = bsize(b);
    unsigned char *after = b + size;
    if (after < heap_end && !inuse(after)) {
        list_remove(after);
        size += bsize(after);
        bset(b, size, 0);
    }
    if (b > heap_base) {
        size_t psize = *(size_t *)(b - FTR) & ~(size_t)(ALIGN - 1);
        unsigned char *prev = b - psize;
        if (!inuse(prev)) {
            list_remove(prev);
            size += psize;
            b = prev;
            bset(b, size, 0);
        }
    }
    return b;
}

static void *take(unsigned char *b, size_t need) {
    size_t size = bsize(b);
    free_total -= size;
    if (size - need >= MIN) {
        unsigned char *rest = b + need;
        bset(rest, size - need, 0);
        list_insert(rest);
        free_total += size - need;
        bset(b, need, 1);
    } else {
        bset(b, size, 1);
    }
    return payload(b);
}

static void *small_malloc(size_t need) {
    for (int c = size_class(need); c < CLASSES; c++)
        for (unsigned char *b = bins[c]; b; b = *lnext(b))
            if (bsize(b) >= need) { list_remove(b); return take(b, need); }
    unsigned char *b = heap_extend(need);
    if (!b) return NULL;
    b = coalesce(b);
    return take(b, need);
}

void *my_malloc(size_t size) {
    if (size == 0) return NULL;
    if (!heap_start()) return NULL;
    size_t need = roundup(size + HDR + FTR, ALIGN);
    if (need < MIN) need = MIN;
    return small_malloc(need);
}

void my_free(void *ptr) {
    if (!ptr) return;
    unsigned char *b = from_payload(ptr);
    size_t size = bsize(b);
    bset(b, size, 0);
    free_total += size;
    b = coalesce(b);
    list_insert(b);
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
    size_t need = roundup(size + HDR + FTR, ALIGN);
    if (need < MIN) need = MIN;
    size_t have = bsize(b);
    if (have >= need) return ptr;
    unsigned char *after = b + have;
    if (after < heap_end && !inuse(after) && have + bsize(after) >= need) {
        list_remove(after);
        free_total -= bsize(after);
        size_t merged = have + bsize(after);
        if (merged - need >= MIN) {
            unsigned char *rest = b + need;
            bset(rest, merged - need, 0);
            list_insert(rest);
            free_total += merged - need;
            bset(b, need, 1);
        } else {
            bset(b, merged, 1);
        }
        return ptr;
    }
    void *np = my_malloc(size);
    if (!np) return NULL;
    memcpy(np, ptr, have - HDR - FTR < size ? have - HDR - FTR : size);
    my_free(ptr);
    return np;
}

size_t my_heap_bytes(void) { return heap_managed; }
size_t my_free_bytes(void) { return free_total; }
CY_FILE
}
