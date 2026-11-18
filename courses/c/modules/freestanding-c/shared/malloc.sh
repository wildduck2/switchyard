# malloc_ref writes the finished allocator of the mini-malloc lesson
malloc_ref() {
force mini_malloc.h <<'X'
#ifndef MINI_MALLOC_H
#define MINI_MALLOC_H
#include <stddef.h>

void *mini_malloc(size_t n);
void mini_free(void *p);
#endif
X
force mini_malloc.c <<'X'
#include <sys/mman.h>
#include "mini_malloc.h"
#include "sys.h"

#define ARENA_SIZE (1UL << 20)
#define ALIGN 16UL

struct block {
    size_t size;
    struct block *next;
};

static unsigned char *arena;
static size_t used;
static struct block *free_list;

static bool arena_init(void) {
    long r = sys_mmap(nullptr, ARENA_SIZE, PROT_READ | PROT_WRITE,
                      MAP_PRIVATE | MAP_ANONYMOUS, -1, 0);
    if ((unsigned long)r > -4096UL)
        return false;
    arena = (unsigned char *)r;
    return true;
}

void *mini_malloc(size_t n) {
    if (n == 0 || n > ARENA_SIZE)
        return nullptr;
    n = (n + ALIGN - 1) & ~(ALIGN - 1);

    for (struct block **link = &free_list; *link != nullptr; link = &(*link)->next) {
        struct block *b = *link;
        if (b->size >= n) {
            *link = b->next;
            return b + 1;
        }
    }

    if (arena == nullptr && !arena_init())
        return nullptr;
    if (used + sizeof(struct block) + n > ARENA_SIZE)
        return nullptr;
    struct block *b = (struct block *)(arena + used);
    used += sizeof(struct block) + n;
    b->size = n;
    return b + 1;
}

void mini_free(void *p) {
    if (p == nullptr)
        return;
    struct block *b = (struct block *)p - 1;
    b->next = free_list;
    free_list = b;
}
X
}
