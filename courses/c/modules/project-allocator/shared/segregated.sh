# shared/segregated.sh: one free list working, the split into size classes left to write
# Writes the full checkpoint fresh every time (no guard), so a setup is a reset to this
# lesson's starting state and the lesson is independently verifiable.
L=/home/learner/lab/project-allocator/alloc

prepare_segregated() {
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
#define BIGN 300
#define SMALLN 1500

/* A workload that punishes one long free list: many small free blocks that large,
 * exact-fit requests would otherwise have to scan past. Segregated fits skips them. */
int main(void) {
    static void *bigf[BIGN], *smallf[SMALLN], *keepB[BIGN], *keepS[SMALLN];
    for (int i = 0; i < BIGN; i++)   { bigf[i]   = my_malloc(2000); keepB[i] = my_malloc(16); }
    for (int i = 0; i < SMALLN; i++) { smallf[i] = my_malloc(16);   keepS[i] = my_malloc(16); }
    for (int i = 0; i < BIGN; i++)   my_free(bigf[i]);
    for (int i = 0; i < SMALLN; i++) my_free(smallf[i]);
    static void *again[BIGN];
    for (int i = 0; i < BIGN; i++) again[i] = my_malloc(2000);   /* reuse the large holes */
    int ok = 1;
    for (int i = 0; i < BIGN; i++) if (!again[i]) ok = 0;
    printf("served %d large requests from the free lists: %s\n", BIGN, ok ? "yes" : "no");
    for (int i = 0; i < BIGN; i++)   { my_free(again[i]); my_free(keepB[i]); }
    for (int i = 0; i < SMALLN; i++) my_free(keepS[i]);
    return 0;
}
CY_FILE
  cat > "$L/alloc.c" <<'CY_FILE'
#define _DEFAULT_SOURCE
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include "alloc.h"

/* Stage 5: segregated fits. Instead of one free list, free blocks are kept on an array of lists,
 * one per size class (a range of block sizes). A request goes straight to the list for its class,
 * so it never steps over free blocks far too small or too large to serve it. */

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
    (void)size;
    return 0;   /* TODO: pick a class from the size so each list holds one size range */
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
    size_t old = bsize(b) - HDR - FTR;
    if (old >= size) return ptr;
    void *np = my_malloc(size);
    if (!np) return NULL;
    memcpy(np, ptr, old);
    my_free(ptr);
    return np;
}

size_t my_heap_bytes(void) { return heap_managed; }
size_t my_free_bytes(void) { return free_total; }
CY_FILE
}
