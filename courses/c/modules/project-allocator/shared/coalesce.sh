# shared/coalesce.sh: boundary tags in place, the coalescing of free neighbours left to write
# Writes the full checkpoint fresh every time (no guard), so a setup is a reset to this
# lesson's starting state and the lesson is independently verifiable.
L=/home/learner/lab/project-allocator/alloc

prepare_coalesce() {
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
    void *fill = my_malloc(60000);           /* pack the first chunk */
    void *a = my_malloc(2000);
    void *b = my_malloc(2000);
    size_t before = my_heap_bytes();
    my_free(a);
    my_free(b);                              /* two neighbours merge into one 4000+ hole */
    void *big = my_malloc(3800);             /* bigger than either block alone */
    printf("merged hole served %s, heap grew: %s\n",
           big ? "the request" : "nothing",
           my_heap_bytes() == before ? "no" : "yes");
    my_free(big); my_free(fill);
    return 0;
}
CY_FILE
  cat > "$L/alloc.c" <<'CY_FILE'
#define _DEFAULT_SOURCE
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include "alloc.h"

/* Stage 3: free and coalesce with boundary tags. Each block now carries a footer, a copy of its
 * header at its last word. The footer lets a freed block find the block physically before it in
 * O(1), so freeing merges with a free neighbour on either side into one larger block. Allocation
 * is still first fit over the implicit list. */

#define ALIGN 16u
#define HDR   16u
#define FTR   8u
#define INUSE 1u
#define MIN   32u                 /* header + footer, rounded to 16 */
#define CHUNK (64u * 1024u)
#define RESERVE ((size_t)256 * 1024 * 1024)

static unsigned char *heap_base, *heap_end, *heap_cap;
static size_t heap_managed, free_total;

static size_t roundup(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

static size_t bsize(unsigned char *b) { return *(size_t *)b & ~(size_t)(ALIGN - 1); }
static int    inuse(unsigned char *b) { return (int)(*(size_t *)b & INUSE); }
static void   bset(unsigned char *b, size_t size, int used) {
    size_t tag = size | (used ? INUSE : 0);
    *(size_t *)b = tag;                       /* header */
    *(size_t *)(b + size - FTR) = tag;        /* footer: the boundary tag */
}
static unsigned char *payload(unsigned char *b) { return b + HDR; }
static unsigned char *from_payload(void *p) { return (unsigned char *)p - HDR; }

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
    return b;
}

/* Merge b (just freed) with a free block immediately after and immediately before it. */
static unsigned char *coalesce(unsigned char *b) {
    /* TODO: merge b with a free block right after it (reached at b + its size) and with a
     * free block right before it (found through the previous block's footer at b - FTR).
     * Rewrite the merged block's header and footer, and return its new start. */
    return b;
}

static void *take(unsigned char *b, size_t need) {
    size_t size = bsize(b);
    free_total -= size;
    if (size - need >= MIN) {
        unsigned char *rest = b + need;
        bset(rest, size - need, 0);
        free_total += size - need;
        bset(b, need, 1);
    } else {
        bset(b, size, 1);
    }
    return payload(b);
}

static void *small_malloc(size_t need) {
    for (unsigned char *b = heap_base; b < heap_end; b += bsize(b))
        if (!inuse(b) && bsize(b) >= need) return take(b, need);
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
    coalesce(b);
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
