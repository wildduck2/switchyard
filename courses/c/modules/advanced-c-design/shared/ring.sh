# put FILE: writes standard input to FILE unless it already exists (the learner's work is kept)
put() {
  mkdir -p "${1%/*}"
  if [ -e "$1" ]; then cat >/dev/null; else cat > "$1"; fi
}

# prepare_ring: a macro-generated ring buffer whose pop and peek are stubs
prepare_ring() {
  d=/home/learner/lab/advanced-c-design/ring
  put "$d/ring.h" <<'H'
#ifndef RING_H
#define RING_H

#include <stdbool.h>
#include <stddef.h>

/* DEFINE_RING(T, NAME, CAP) defines a fixed-capacity FIFO ring of T called NAME, plus its functions */
#define DEFINE_RING(T, NAME, CAP)                                          \
    typedef struct { T items[CAP]; size_t head, len; } NAME;               \
                                                                           \
    static inline bool NAME##_push(NAME *r, T item) {                      \
        if (r->len == (CAP)) return false;                                 \
        r->items[(r->head + r->len) % (CAP)] = item;                       \
        r->len++;                                                          \
        return true;                                                       \
    }                                                                      \
                                                                           \
    /* TODO: remove the oldest item into *out; false when the ring is empty */ \
    static inline bool NAME##_pop(NAME *r, T *out) {                       \
        (void)r;                                                           \
        (void)out;                                                         \
        return false;                                                      \
    }                                                                      \
                                                                           \
    /* TODO: a pointer to the oldest item without removing it, or nullptr */ \
    static inline const T *NAME##_peek(const NAME *r) {                    \
        (void)r;                                                           \
        return nullptr;                                                    \
    }

#endif
H
  put "$d/main.c" <<'C'
#include <stdio.h>
#include "ring.h"

DEFINE_RING(int, id_ring, 4)

int main(void) {
    id_ring r = {};
    for (int id = 10; id < 13; id++) id_ring_push(&r, id);
    int first = -1;
    id_ring_pop(&r, &first);
    const int *next = id_ring_peek(&r);
    printf("popped %d, next %d, %zu left\n", first, next ? *next : -1, r.len);
    return 0;
}
C
}
