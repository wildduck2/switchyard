# shared/implicit.sh: the allocator with headers and free in place, the first-fit search over the implicit list left to write
# Writes the full checkpoint fresh every time (no guard), so a setup is a reset to this
# lesson's starting state and the lesson is independently verifiable.
L=/home/learner/lab/project-allocator/alloc

prepare_implicit() {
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
#include <stdint.h>
#include <stdio.h>
#include "alloc.h"

int main(void) {
    void *a = my_malloc(100);
    my_free(a);
    void *b = my_malloc(80);                 /* first fit lands back in a's block */
    printf("reused a's block: %s\n", a == b ? "yes" : "no");
    printf("free bytes waiting: %zu of %zu\n", my_free_bytes(), my_heap_bytes());
    my_free(b);
    return 0;
}
CY_FILE
  cat > "$L/alloc.c" <<'CY_FILE'
#define _DEFAULT_SOURCE
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include "alloc.h"

/* Stage 2: an implicit free list. Every block begins with a header holding its total size and a
 * low bit that says whether it is in use. The blocks sit end to end across the heap, so the whole
 * list is walked by stepping from one header to the next. Allocation is first fit; freeing clears
 * the in-use bit so a later request can reuse the block. Freed neighbours do not yet merge. */

#define ALIGN 16u
#define HDR   16u                 /* reserved before the payload, to keep it 16-aligned */
#define INUSE 1u
#define MIN   32u                 /* a header plus at least one 16-byte payload slot */
#define CHUNK (64u * 1024u)
#define RESERVE ((size_t)256 * 1024 * 1024)

static unsigned char *heap_base, *heap_end, *heap_cap;
static size_t heap_managed, free_total;

static size_t roundup(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

static size_t bsize(unsigned char *b) { return *(size_t *)b & ~(size_t)(ALIGN - 1); }
static int    inuse(unsigned char *b) { return (int)(*(size_t *)b & INUSE); }
static void   bset(unsigned char *b, size_t size, int used) {
    *(size_t *)b = size | (used ? INUSE : 0);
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

/* b is a free block; hand out `need` bytes and leave the rest as a smaller free block. */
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

/* Walk the implicit list for the first free block large enough. */
static void *small_malloc(size_t need) {
    /* TODO: walk the implicit list from heap_base, stepping b += bsize(b), and take() the
     * first block with !inuse(b) and bsize(b) >= need. The placeholder walk below reuses
     * nothing, so every request grows the heap; replace its body to reuse freed blocks. */
    for (unsigned char *b = heap_base; b < heap_end; b += bsize(b))
        if (!inuse(b) && bsize(b) >= need) break;   /* found one, but not used yet */
    unsigned char *b = heap_extend(need);
    if (!b) return NULL;
    return take(b, need);
}

void *my_malloc(size_t size) {
    if (size == 0) return NULL;
    if (!heap_start()) return NULL;
    size_t need = roundup(size + HDR, ALIGN);
    if (need < MIN) need = MIN;
    return small_malloc(need);
}

void my_free(void *ptr) {
    if (!ptr) return;
    unsigned char *b = from_payload(ptr);
    size_t size = bsize(b);
    bset(b, size, 0);
    free_total += size;            /* no merging yet: the block is reusable on its own */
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
    size_t old = bsize(b) - HDR;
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
