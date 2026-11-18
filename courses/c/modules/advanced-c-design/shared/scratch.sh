# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# prepare_scratch: a bump arena whose save, restore and join are stubs
prepare_scratch() {
  d=/home/learner/lab/advanced-c-design/scratch
  put "$d/arena.h" <<'H'
#ifndef ARENA_H
#define ARENA_H

#include <stdalign.h>
#include <stddef.h>

typedef struct {
    unsigned char *base;
    size_t cap, used;
} arena;

typedef size_t arena_mark;

arena  arena_make(size_t cap);
void   arena_destroy(arena *a);
void  *arena_alloc(arena *a, size_t size, size_t align);

/* Remember how much is used, and give back everything allocated since. */
arena_mark arena_save(const arena *a);
void       arena_restore(arena *a, arena_mark m);

/* Join n strings with sep into one arena string. Returns nullptr, and uses nothing, if it does not fit. */
char *arena_join(arena *a, const char *const *parts, size_t n, char sep);

#endif
H
  put "$d/arena.c" <<'C'
#include "arena.h"

#include <stdint.h>
#include <stdlib.h>
#include <string.h>

arena arena_make(size_t cap) {
    arena a = { malloc(cap), cap, 0 };
    if (!a.base) a.cap = 0;
    return a;
}

void arena_destroy(arena *a) {
    free(a->base);
    *a = (arena){ nullptr, 0, 0 };
}

void *arena_alloc(arena *a, size_t size, size_t align) {
    uintptr_t addr = (uintptr_t)(a->base + a->used);
    size_t pad = (size_t)((align - addr % align) % align);
    if (pad + size > a->cap - a->used) return nullptr;
    void *p = a->base + a->used + pad;
    a->used += pad + size;
    return p;
}

/* TODO */
arena_mark arena_save(const arena *a) {
    (void)a;
    return 0;
}

/* TODO */
void arena_restore(arena *a, arena_mark m) {
    (void)a;
    (void)m;
}

/* TODO: measure first, allocate once, then copy, so a failure leaves the arena untouched */
char *arena_join(arena *a, const char *const *parts, size_t n, char sep) {
    (void)a;
    (void)parts;
    (void)n;
    (void)sep;
    return nullptr;
}
C
  put "$d/main.c" <<'C'
#include <stdio.h>
#include "arena.h"

int main(void) {
    arena a = arena_make(256);
    const char *parts[] = { "usr", "local", "bin" };
    char *path = arena_join(&a, parts, 3, '/');
    printf("%s\n", path ? path : "(does not fit)");
    arena_destroy(&a);
    return 0;
}
C
}
