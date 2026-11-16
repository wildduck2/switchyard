# shared/heap.sh: the heap as the-heap leaves it: the mmap reserve and the bump allocator left to write
# Writes the full checkpoint fresh every time (no guard), so a setup is a reset to this
# lesson's starting state and the lesson is independently verifiable.
L=/home/learner/lab/project-allocator/alloc

prepare_heap() {
  mkdir -p "$L"
  cat > "$L/alloc.h" <<'CY_FILE'
#ifndef ALLOC_H
#define ALLOC_H
#include <stddef.h>
void  *my_malloc(size_t size);
void   my_free(void *ptr);
void  *my_calloc(size_t n, size_t size);
size_t my_heap_bytes(void);
#endif
CY_FILE
  cat > "$L/main.c" <<'CY_FILE'
#include <stdint.h>
#include <stdio.h>
#include "alloc.h"

int main(void) {
    char *greeting = my_malloc(16);
    for (int i = 0; i < 5; i++) greeting[i] = "hello"[i];
    greeting[5] = '\0';
    int *counts = my_malloc(4 * sizeof *counts);
    for (int i = 0; i < 4; i++) counts[i] = i * i;
    printf("%s, squares %d %d %d %d\n", greeting, counts[0], counts[1], counts[2], counts[3]);
    printf("greeting 16-aligned: %s\n", (uintptr_t)greeting % 16 == 0 ? "yes" : "no");
    printf("heap now %zu bytes\n", my_heap_bytes());
    return 0;
}
CY_FILE
  cat > "$L/alloc.c" <<'CY_FILE'
#define _DEFAULT_SOURCE
#include <stdint.h>
#include <string.h>
#include <sys/mman.h>
#include "alloc.h"

/* Stage 1: a bump allocator. One big region is reserved from the kernel with mmap, and each
 * request hands back the next slice of it. There is no per-block bookkeeping yet, so a single
 * block cannot be freed on its own; that is what the next lessons add. */

#define ALIGN 16u
#define RESERVE ((size_t)256 * 1024 * 1024)   /* virtual bytes reserved once, paged in on use */

static unsigned char *heap_base;   /* start of the region */
static unsigned char *heap_end;    /* the bump pointer: next byte to hand out */
static unsigned char *heap_cap;    /* end of the region */

static size_t roundup(size_t n, size_t a) { return (n + a - 1) & ~(a - 1); }

/* Reserve the region the first time anyone allocates. */
static int heap_start(void) {
    if (heap_base) return 1;
    /* TODO: reserve RESERVE bytes with mmap (PROT_READ | PROT_WRITE, MAP_PRIVATE |
     * MAP_ANONYMOUS | MAP_NORESERVE). On failure return 0. On success set heap_base, heap_end
     * and heap_cap, and return 1. */
    return 0;
}

void *my_malloc(size_t size) {
    if (size == 0) return NULL;
    if (!heap_start()) return NULL;
    size_t need = roundup(size, ALIGN);        /* keep every payload 16-aligned */
    if (heap_end + need > heap_cap) return NULL;
    /* TODO: hand back the current bump pointer, then move it forward by `need`. */
    return NULL;
}

void my_free(void *ptr) {
    (void)ptr;   /* a bump allocator has no way to reclaim one block */
}

void *my_calloc(size_t n, size_t size) {
    if (n && size > (size_t)-1 / n) return NULL;
    size_t total = n * size;
    void *p = my_malloc(total);
    if (p) memset(p, 0, total);
    return p;
}

size_t my_heap_bytes(void) { return (size_t)(heap_end - heap_base); }
CY_FILE
}
