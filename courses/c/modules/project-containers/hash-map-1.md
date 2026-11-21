---
id: hash-map-1
title: "A hash map: probing"
summary: "Map string keys to values with open addressing: hash a key to a slot, resolve collisions by walking to the next free one, and find a key again by retracing that walk."
minutes: 20
objectives:
  - Hash a C string to a slot with a well-mixed function like FNV-1a
  - Resolve collisions by linear probing within one flat array
  - Find and update keys by retracing the probe sequence, stopping at an empty slot
sources:
  - title: "cppreference: strcmp"
    url: https://en.cppreference.com/w/c/string/byte/strcmp
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: strcpy and string duplication"
    url: https://en.cppreference.com/w/c/string/byte/strcpy
resources:
  - title: "Open addressing and linear probing"
    url: https://en.wikipedia.org/wiki/Open_addressing
    kind: article
    note: The collision strategy this map uses, with the reasoning behind probing in one array.
---

A *hash map* turns a key into a place to look, so a lookup takes about the same time whether
the map holds ten entries or ten thousand. The key is run through a *hash function* that
produces a number, that number picks a slot in an array, and the value lives there. The
trouble is that different keys can pick the same slot, a *collision*, and most of the design of
a map is the design of how it handles them. This map uses *open addressing*. Everything lives
in one flat array, and a collision is resolved by walking to a nearby free slot. This lesson
builds insertion and lookup over a fixed-size table, and the next adds growth and deletion.

## Hashing a string, then probing

The hash function here is *FNV-1a*, a short, well-mixed hash. Start from a fixed basis, and for
each byte, XOR it in and multiply by a fixed prime. The 64-bit basis is
`14695981039346656037`, which is `0xcbf29ce484222325`, and the prime is `1099511628211`. Masking
the result with `cap - 1` turns the hash into a slot index, which works because the capacity is
a power of two.

```c
static size_t fnv1a(const char *s) {
    size_t h = 14695981039346656037u;   /* 64-bit FNV offset basis */
    for (; *s; s++) {
        h ^= (unsigned char)*s;
        h *= 1099511628211u;           /* FNV prime */
    }
    return h;
}
```

Most keys land in distinct slots of a 16-slot table, but some collide. `probe.c` puts three
that collide into a bare table of 16 slots:

```c
#include <stdio.h>
#include <stddef.h>

static size_t fnv1a(const char *s) {
    size_t h = 14695981039346656037u;   /* 64-bit FNV offset basis */
    for (; *s; s++) {
        h ^= (unsigned char)*s;
        h *= 1099511628211u;           /* FNV prime */
    }
    return h;
}

int main(void) {
    const char *keys[] = { "charlie", "delta", "romeo" };
    const char *table[16] = { nullptr };
    size_t mask = 16 - 1;
    for (int k = 0; k < 3; k++) {
        size_t h = fnv1a(keys[k]) & mask;
        size_t i = h;
        while (table[i]) i = (i + 1) & mask;   /* linear probing: step to the next slot */
        table[i] = keys[k];
        printf("%-8s hashes to %zu, lands in slot %zu\n", keys[k], h, i);
    }
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra probe.c -o probe
$ ./probe
charlie  hashes to 1, lands in slot 1
delta    hashes to 1, lands in slot 2
romeo    hashes to 1, lands in slot 3
```

`charlie` takes slot 1. `delta` hashes to 1 too, finds it taken, and *linear probing* steps to
the next slot, 2. `romeo` hashes to 1, finds 1 and 2 taken, and lands in 3. Insertion in the
map walks forward from the hash slot the same way, until it finds an empty slot or the key
already there:

```c
bool map_put(map *m, const char *key, long value) {
    map_bucket *b = m->buckets;
    size_t mask = m->cap - 1;
    size_t i = fnv1a(key) & mask;
    for (size_t probes = 0; probes < m->cap; probes++) {
        if (b[i].key == nullptr) {               /* empty: insert here */
            b[i].key = strdup(key);
            if (!b[i].key) return false;
            b[i].value = value;
            m->len++;
            return true;
        }
        if (strcmp(b[i].key, key) == 0) {        /* same key: update */
            b[i].value = value;
            return true;
        }
        i = (i + 1) & mask;                      /* taken by another key: step on */
    }
    return false;   /* the fixed table is full; growth is the next lesson */
}
```

Two C details carry the correctness. The map owns its keys, because `strdup` makes a private
copy, so the caller's `key` string can change or be freed and the map still holds its own. And
`& mask` wraps the index around the end of the array, so a probe that reaches the last slot
continues at slot 0 instead of running off the block.

## Finding a key means retracing the walk

A lookup repeats the same walk, and the stopping rule is the subtle part. It compares keys with
`strcmp` at each slot, steps on when they differ, and gives up only at an empty slot:

```c
bool map_get(const map *m, const char *key, long *out) {
    map_bucket *b = m->buckets;
    size_t mask = m->cap - 1;
    size_t i = fnv1a(key) & mask;
    for (size_t probes = 0; probes < m->cap; probes++) {
        if (b[i].key == nullptr) return false;   /* empty: the key was never inserted */
        if (strcmp(b[i].key, key) == 0) {
            if (out) *out = b[i].value;
            return true;
        }
        i = (i + 1) & mask;
    }
    return false;
}
```

An empty slot ends the search because insertion would have stopped at the first empty slot it
met. So if the walk reaches an empty slot without finding the key, the key is not in the map.
That is why `map_put` and `map_get` must probe in the same direction with the same step. The
lookup is only valid because it retraces exactly what insertion did. This lesson's demo
`main.c` puts `GET` twice, which keeps one entry, and asks for a key it never inserted:

```c
#include <stdio.h>
#include "containers.h"

int main(void) {
    map m = map_new();
    map_put(&m, "GET", 1);
    map_put(&m, "POST", 1);
    map_put(&m, "GET", 3);   /* update, not a new entry */
    long n = 0;
    map_get(&m, "GET", &n);
    printf("GET=%ld len=%zu\n", n, map_len(&m));
    long miss;
    printf("PUT present? %s\n", map_get(&m, "PUT", &miss) ? "yes" : "no");
    map_free(&m);
    return 0;
}
```

With your `map.c` in place, it prints:

```console
$ cy-run /home/learner/lab/project-containers/containers
GET=3 len=2
PUT present? no
```

```quiz
id: why-empty-stops
question: In `map_get`, why does reaching an empty slot mean the key is not present?
options:
  - text: Because insertion stops at the first empty slot it finds, so a key would have been placed before any empty slot on its probe path.
    correct: true
    why: An empty slot on the path proves insertion never had to go further, so the key cannot be beyond it.
  - text: Because keys are stored in sorted order, so an empty slot means the end of the data.
    why: Open addressing does not sort. The empty slot matters because of how insertion places keys.
  - text: Because the hash function never produces an empty slot's index.
    why: It can. The empty slot matters as a stopping point for the probe.
  - text: Because an empty slot resets the probe count to zero.
    why: The probe ends there, and nothing is reset.
explain: "Insertion fills the first empty slot on a key's probe path. So if a lookup walking the same path hits an empty slot, the key was never inserted, and the search can stop."
```

```quiz
id: probe-wrap-trace
question: "In a 16-slot table, a key hashes to slot 15, which is taken by another key. Where does linear probing look next?"
options:
  - text: "Slot 0, because `(15 + 1) & 15` wraps to the start of the array."
    correct: true
    why: "Masking with `cap - 1` makes the index wrap, so the probe continues at 0 rather than at index 16."
  - text: "Slot 16, the next index past the end."
    why: "Index 16 is outside a 16-slot array, and the `& mask` exists precisely to wrap it to 0."
  - text: It gives up, because slot 15 is the last slot.
    why: Probing wraps around the whole table before giving up, so reaching the last slot is not the end.
  - text: It rehashes the key to pick a different slot.
    why: Linear probing steps to the adjacent slot and does not rehash.
explain: "`i = (i + 1) & mask` wraps the probe around the end of the power-of-two table, so a probe from the last slot continues at slot 0."
```

## Build insertion and lookup

```task
id: implement-map-probing
title: Implement the hash, insertion and lookup
goal: |
  In `~/lab/project-containers/containers`, `map.c` has `map_new`, a fixed 16-slot table, and
  `map_free` written, but `map_put` and `map_get` are stubs and there is no hash function yet.
  Write them.

  - A `static` `fnv1a` hash over the key's bytes.
  - `map_put` finds the slot with `fnv1a(key) & (cap - 1)` and probes forward. It inserts a
    `strdup` copy in the first empty slot, or updates the value if the key is already there.
  - `map_get` probes the same way, returning the value on a match and `false` at an empty slot.

  Leave `map_del` as its stub for now. The hidden tests insert colliding keys, update one, and
  look up a missing key, under the sanitizers and valgrind, so every `strdup`'d key must be
  freed by `map_free`.
hints:
  - "The map owns its keys, so store `strdup(key)`, and compare with `strcmp`, never `==`."
  - "Wrap the probe index with `i = (i + 1) & mask`, where `mask = m->cap - 1`."
  - "`map_get` returns `false` the moment it reaches a slot whose `key` is `nullptr`."
folder: /home/learner/lab/project-containers/containers
setup: |
  @include shared/map1.sh
  prepare_map1
checks:
  - name: the library still builds clean
    run: cy-build /home/learner/lab/project-containers/containers
    expect: ok
  - name: insertion, update, collisions and misses all work
    run: |
      cy-test /home/learner/lab/project-containers/containers <<'T'
      #include <cy/assert.h>
      #include "containers.h"
      CY_TEST(put_get_update) {
          map m = map_new();
          CY_ASSERT(map_put(&m, "GET", 1));
          CY_ASSERT(map_put(&m, "POST", 2));
          CY_ASSERT(map_put(&m, "GET", 9));   /* update, not a new entry */
          long v = 0;
          CY_ASSERT(map_get(&m, "GET", &v));
          CY_ASSERT_EQ(v, 9);
          CY_ASSERT(map_get(&m, "POST", &v));
          CY_ASSERT_EQ(v, 2);
          CY_ASSERT_EQ(map_len(&m), 2);
          CY_ASSERT(!map_get(&m, "PUT", &v));
          map_free(&m);
      }
      CY_TEST(colliding_keys_coexist) {
          map m = map_new();
          CY_ASSERT(map_put(&m, "charlie", 1));
          CY_ASSERT(map_put(&m, "delta", 2));
          CY_ASSERT(map_put(&m, "romeo", 3));   /* all hash to slot 1 */
          long v;
          CY_ASSERT(map_get(&m, "charlie", &v)); CY_ASSERT_EQ(v, 1);
          CY_ASSERT(map_get(&m, "delta", &v));   CY_ASSERT_EQ(v, 2);
          CY_ASSERT(map_get(&m, "romeo", &v));   CY_ASSERT_EQ(v, 3);
          map_free(&m);
      }
      T
    expect: ok
  - name: the keys are owned and freed, no leaks
    run: cy-mem /home/learner/lab/project-containers/containers
    expect: ok
solution: |
  cd /home/learner/lab/project-containers/containers
  cat > map.c <<'C'
  #include <stdlib.h>
  #include <string.h>
  #include "containers.h"

  typedef struct {
      char *key;
      long  value;
  } map_bucket;

  #define MAP_CAP 16

  static size_t fnv1a(const char *s) {
      size_t h = 14695981039346656037u;
      for (; *s; s++) {
          h ^= (unsigned char)*s;
          h *= 1099511628211u;
      }
      return h;
  }

  map map_new(void) {
      return (map){ .buckets = calloc(MAP_CAP, sizeof(map_bucket)),
                    .cap = MAP_CAP, .len = 0, .tombs = 0 };
  }

  bool map_put(map *m, const char *key, long value) {
      map_bucket *b = m->buckets;
      size_t mask = m->cap - 1;
      size_t i = fnv1a(key) & mask;
      for (size_t probes = 0; probes < m->cap; probes++) {
          if (b[i].key == nullptr) {
              b[i].key = strdup(key);
              if (!b[i].key) return false;
              b[i].value = value;
              m->len++;
              return true;
          }
          if (strcmp(b[i].key, key) == 0) {
              b[i].value = value;
              return true;
          }
          i = (i + 1) & mask;
      }
      return false;
  }

  bool map_get(const map *m, const char *key, long *out) {
      map_bucket *b = m->buckets;
      size_t mask = m->cap - 1;
      size_t i = fnv1a(key) & mask;
      for (size_t probes = 0; probes < m->cap; probes++) {
          if (b[i].key == nullptr) return false;
          if (strcmp(b[i].key, key) == 0) {
              if (out) *out = b[i].value;
              return true;
          }
          i = (i + 1) & mask;
      }
      return false;
  }

  bool map_del(map *m, const char *key) { (void)m; (void)key; return false; }

  size_t map_len(const map *m) { return m->len; }

  void map_free(map *m) {
      map_bucket *b = m->buckets;
      for (size_t i = 0; i < m->cap; i++)
          if (b[i].key) free(b[i].key);
      free(b);
      m->buckets = nullptr;
      m->cap = m->len = m->tombs = 0;
  }
  C
  cy-build .
```

````mistakes
The probe must wrap. Step with a plain `i = i + 1` instead of `i = (i + 1) & mask`, and as soon
as a collision happens at the end of the table, the next probe reads off the array. To see it,
copy the project with `cp -r ~/lab/project-containers/containers ~/mapbug`, change the step in
the copy's `map_put` to `i = i + 1;`, and replace the copy's `main.c` with this one. `foxtrot`
and `november` both hash to slot 15, the last one:

```c
#include <stdio.h>
#include "containers.h"

int main(void) {
    map m = map_new();
    map_put(&m, "foxtrot", 1);    /* slot 15, the last one */
    map_put(&m, "november", 2);   /* also hashes to 15, so it steps to the next slot */
    printf("len=%zu\n", map_len(&m));
    map_free(&m);
    return 0;
}
```

```console
$ cd ~/mapbug
$ gcc -std=c23 -g -fsanitize=address *.c -o mapbug
$ ./mapbug
=================================================================
==31099==ERROR: AddressSanitizer: heap-buffer-overflow on address 0xfd0f7ffe0140 at pc 0xaaaab0a61774 bp 0xffffe094be00 sp 0xffffe094bdf0
READ of size 8 at 0xfd0f7ffe0140 thread T0
    #0 0xaaaab0a61770 in map_put /home/learner/mapbug/map.c:31
    #1 0xaaaab0a613d0 in main /home/learner/mapbug/main.c:7
…
0xfd0f7ffe0140 is located 0 bytes after 256-byte region [0xfd0f7ffe0040,0xfd0f7ffe0140)
allocated by thread T0 here:
    #0 0xffff810a7140 in calloc ../../../../src/libsanitizer/asan/asan_malloc_linux.cpp:74
    #1 0xaaaab0a61604 in map_new /home/learner/mapbug/map.c:22
    #2 0xaaaab0a613a0 in main /home/learner/mapbug/main.c:5
…
```

The run is from an Arm64 machine, with the C library frames and the shadow dump cut. The
256-byte region is the table, 16 buckets of a `char *` key and a `long` value, 16 bytes each.
Line 31 of `map.c` is `if (b[i].key == nullptr)`, and the read "of size 8" is that line loading
the `key` pointer of bucket 16, which does not exist. The table is a ring, and `& mask` is what
makes the index come back to 0 at the end. Without it, the very mechanism that resolves
collisions is the one that walks off the block.
````
