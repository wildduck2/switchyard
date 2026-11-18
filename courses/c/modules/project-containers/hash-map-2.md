---
id: hash-map-2
title: "A hash map: growth and deletion"
summary: "Grow the table before it fills so probes stay short, rehash every live entry into the larger one, and delete with tombstones that keep probe chains intact."
minutes: 20
objectives:
  - Grow and rehash the table when the load factor crosses a threshold
  - Delete by marking a tombstone, not by emptying the slot, so lookups still find later keys
  - Count tombstones toward the load so a churned table still grows when it should
sources:
  - title: "cppreference: calloc"
    url: https://en.cppreference.com/w/c/memory/calloc
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: free"
    url: https://en.cppreference.com/w/c/memory/free
resources:
  - title: "Load factor and rehashing"
    url: https://en.wikipedia.org/wiki/Hash_table#Dynamic_resizing
    kind: article
    note: Why open-addressing tables must grow well before they are full, and how rehashing works.
---

The fixed table from last lesson has two problems that this one fixes. It is bounded: once all
sixteen slots are taken, `map_put` fails. And it cannot forget: there is no way to delete a key
without breaking lookups for the keys that probed past it. Both fixes are about keeping the
probe chains that open addressing depends on short and unbroken. The table must **grow** before
it gets crowded, and deletion must leave a marker rather than a hole.

## Grow before it fills

An open-addressing table slows down as it fills: the fuller it is, the longer the average probe,
and a table with one free slot can take a walk across the whole array to find it. So the map
watches its **load factor**, the fraction of slots in use, and grows when it crosses a
threshold, here three quarters. Growing means allocating a larger table and **rehashing**:
every live entry is hashed again into the new table, because its slot depends on `cap`, which
just changed.

```c
static bool map_resize(map *m, size_t ncap) {
    map_bucket *nb = calloc(ncap, sizeof *nb);
    if (!nb) return false;
    map_bucket *old = m->buckets;
    for (size_t i = 0; i < m->cap; i++) {
        char *k = old[i].key;
        if (k == nullptr || k == TOMB) continue;   /* skip empties and tombstones */
        size_t j = fnv1a(k) & (ncap - 1);
        while (nb[j].key) j = (j + 1) & (ncap - 1);
        nb[j] = old[i];                              /* move the entry, keep its key copy */
    }
    free(old);                                       /* the old table, not its keys */
    m->buckets = nb;
    m->cap = ncap;
    m->tombs = 0;
    return true;
}
```

Rehashing moves each bucket's `key` pointer into the new table rather than duplicating the
string again, so the one `strdup` from insertion is still the only copy, and `free(old)`
releases the old array of buckets without touching those keys. Watch the table double as twenty
entries go in, each growth happening while there is still room to spare:

```console
$ cy-run /home/learner/lab/project-containers/containers
after  1 puts: cap=8 len=1
after  7 puts: cap=16 len=7
after 13 puts: cap=32 len=13
item5 present? no
reinserted item5=500 len=20 tombs=0
```

The table starts at 8, grows to 16 as the seventh entry would pass three quarters of 8, and to
32 at the thirteenth. It is never close to full, so probes stay short. The last two lines are
the deletion: `item5` goes absent, and reinserting it reuses the tombstone, so the tombstone
count drops back to zero.

## Delete with a tombstone

The dangerous way to delete is to set the slot's key back to `nullptr`. That reintroduces an
empty slot in the middle of a probe chain, and `map_get` stops at the first empty slot it meets,
so every key that probed *past* the deleted one becomes unreachable. The fix is a **tombstone**:
a special marker that means "deleted, but keep walking." A lookup treats a tombstone like an
occupied slot it does not match, and steps over it.

```c
static char map_tomb_marker;
#define TOMB (&map_tomb_marker)

bool map_del(map *m, const char *key) {
    if (m->cap == 0) return false;
    map_bucket *b = m->buckets;
    size_t mask = m->cap - 1;
    size_t i = fnv1a(key) & mask;
    for (;;) {
        char *k = b[i].key;
        if (k == nullptr) return false;                 /* empty: key absent */
        if (k != TOMB && strcmp(k, key) == 0) {
            free(b[i].key);                             /* the key copy is gone */
            b[i].key = TOMB;                            /* but the slot stays "used" for probing */
            m->len--;
            m->tombs++;
            return true;
        }
        i = (i + 1) & mask;
    }
}
```

The marker is just the address of a `static` byte: a value no real key pointer can equal, so a
slot's `key` is now one of three things, an empty `nullptr`, a live `strdup`'d string, or
`TOMB`. A lookup walks straight over a tombstone, so deleting one key leaves the keys that
probed past it findable, and a later insert can reuse the tombstoned slot.

Tombstones have a cost: they take up probe-chain space without holding a key, so they count
toward the load factor. If `map_put` grew only on live entries, a table that saw heavy churn,
many inserts and deletes, would fill with tombstones and never grow, and probes would lengthen
until lookups crawled. So the growth test counts `len + tombs`, and a rehash (which drops every
tombstone) is what finally clears them.

```quiz
id: why-tombstone
question: Why does `map_del` mark the slot with a tombstone instead of setting its key back to `nullptr`?
options:
  - text: An empty slot would stop lookups early, making keys that probed past the deleted one unreachable; a tombstone keeps the probe chain intact.
    correct: true
    why: "`map_get` halts at the first empty slot, so a hole in the middle of a chain hides everything after it; the tombstone says keep walking."
  - text: Setting the key to `nullptr` would crash, because the slot is still referenced.
    why: Writing `nullptr` is safe; the problem is semantic, that an empty slot truncates probe chains.
  - text: Tombstones make the table use less memory than empty slots.
    why: A tombstone uses the same slot; the reason is correctness of lookups, not memory.
  - text: The hash function cannot produce the index of a deleted slot.
    why: It can; the tombstone exists so lookups keep probing past a deleted entry.
explain: "Open addressing lookups stop at an empty slot. Deleting by emptying a slot breaks the chain for keys inserted after it; a tombstone marks the slot deleted while keeping the chain walkable."
```

```quiz
id: churn-load
question: Why does the growth check count `len + tombs` rather than just `len`?
options:
  - text: Tombstones occupy probe-chain slots without holding a key, so a churned table could fill with them and never grow, lengthening every probe.
    correct: true
    why: Counting only live entries ignores the tombstones clogging the chains; counting both forces a rehash that clears them.
  - text: Because `len` is not updated on insertion.
    why: "`len` is updated; the issue is that tombstones also consume slots and must count toward the load."
  - text: To make the table grow exactly twice as often as necessary.
    why: It grows when the combined occupancy crosses the threshold, which is the correct trigger, not an arbitrary doubling of frequency.
  - text: Because deleted keys are still returned by `map_get`.
    why: Deleted keys are not returned; tombstones count toward load because they still take up probing space.
explain: "A tombstone fills a slot without being a live entry. If growth ignored them, a heavily churned table would stay 'small' while its chains clogged. Counting `len + tombs` triggers the rehash that drops them."
```

## Add growth and deletion

```task
id: implement-map-growth
title: Grow, rehash and delete with tombstones
goal: |
  In `~/lab/project-containers/containers`, `map.c` does fixed-size probing from last lesson:
  `map_put` and `map_get` work, but the table never grows and `map_del` is a stub. Rewrite it so
  the map grows and deletes:

  - start empty (`map_new` returns a `nullptr` table of capacity 0);
  - a `TOMB` marker (the address of a `static char`) for deleted slots;
  - a `map_resize` that allocates a larger table and rehashes every live entry, freeing the old
    table;
  - `map_put` grows when `(len + tombs + 1)` would pass three quarters of `cap` (first size 8),
    reuses a tombstone when one lies on the probe path, and is tombstone-aware;
  - `map_del` frees the key, marks the slot `TOMB`, and adjusts `len` and `tombs`;
  - `map_get` skips tombstones and stops only at an empty slot.

  The hidden tests insert far more than the old fixed size, delete and reinsert, and run under
  the sanitizers and valgrind, so growth must free the old table and `map_free` must skip
  tombstones.
hints:
  - "A tombstone is `#define TOMB (&map_tomb_marker)` over a `static char map_tomb_marker;` so no real key equals it."
  - "In `map_put`, remember the first tombstone you pass and insert there if the key turns out to be absent, decrementing `tombs`."
  - "`map_resize` moves each live bucket (`nb[j] = old[i];`) so the key copy is reused, then `free(old)`."
folder: /home/learner/lab/project-containers/containers
setup: |
  @include shared/map2.sh
  prepare_map2
checks:
  - name: the library still builds clean
    run: cy-build /home/learner/lab/project-containers/containers
    expect: ok
  - name: growth, deletion, tombstone reuse and churn all hold
    run: |
      cy-test /home/learner/lab/project-containers/containers <<'T'
      #include <cy/assert.h>
      #include <stdio.h>
      #include "containers.h"
      CY_TEST(grows_past_the_old_fixed_size) {
          map m = map_new();
          char key[16];
          for (int i = 0; i < 200; i++) {
              snprintf(key, sizeof key, "k%d", i);
              CY_ASSERT(map_put(&m, key, i));
          }
          CY_ASSERT_EQ(map_len(&m), 200);
          CY_ASSERT(m.cap > 200);
          for (int i = 0; i < 200; i++) {
              snprintf(key, sizeof key, "k%d", i);
              long v = -1;
              CY_ASSERT(map_get(&m, key, &v));
              CY_ASSERT_EQ(v, i);
          }
          map_free(&m);
      }
      CY_TEST(delete_keeps_the_chain) {
          map m = map_new();
          map_put(&m, "charlie", 1);
          map_put(&m, "delta", 2);
          map_put(&m, "hotel", 3);   /* same probe chain */
          CY_ASSERT(map_del(&m, "delta"));
          long v;
          CY_ASSERT(!map_get(&m, "delta", &v));
          CY_ASSERT(map_get(&m, "hotel", &v));   /* still reachable past the tombstone */
          CY_ASSERT_EQ(v, 3);
          CY_ASSERT(!map_del(&m, "delta"));
          map_put(&m, "delta", 20);              /* reuse the tombstone */
          CY_ASSERT(map_get(&m, "delta", &v));
          CY_ASSERT_EQ(v, 20);
          CY_ASSERT_EQ(map_len(&m), 3);
          map_free(&m);
      }
      T
    expect: ok
  - name: growth frees the old table and keys, no leaks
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

  static char map_tomb_marker;
  #define TOMB (&map_tomb_marker)

  static size_t fnv1a(const char *s) {
      size_t h = 1469598103934665603u;
      for (; *s; s++) {
          h ^= (unsigned char)*s;
          h *= 1099511628211u;
      }
      return h;
  }

  map map_new(void) {
      return (map){ .buckets = nullptr, .cap = 0, .len = 0, .tombs = 0 };
  }

  static bool map_resize(map *m, size_t ncap) {
      map_bucket *nb = calloc(ncap, sizeof *nb);
      if (!nb) return false;
      map_bucket *old = m->buckets;
      for (size_t i = 0; i < m->cap; i++) {
          char *k = old[i].key;
          if (k == nullptr || k == TOMB) continue;
          size_t j = fnv1a(k) & (ncap - 1);
          while (nb[j].key) j = (j + 1) & (ncap - 1);
          nb[j] = old[i];
      }
      free(old);
      m->buckets = nb;
      m->cap = ncap;
      m->tombs = 0;
      return true;
  }

  bool map_put(map *m, const char *key, long value) {
      if (m->cap == 0 || (m->len + m->tombs + 1) * 4 > m->cap * 3) {
          size_t ncap = m->cap ? m->cap * 2 : 8;
          if (!map_resize(m, ncap)) return false;
      }
      map_bucket *b = m->buckets;
      size_t mask = m->cap - 1;
      size_t i = fnv1a(key) & mask;
      long reuse = -1;
      for (;;) {
          char *k = b[i].key;
          if (k == nullptr) {
              size_t slot = reuse >= 0 ? (size_t)reuse : i;
              if (reuse >= 0) m->tombs--;
              b[slot].key = strdup(key);
              if (!b[slot].key) return false;
              b[slot].value = value;
              m->len++;
              return true;
          }
          if (k == TOMB) {
              if (reuse < 0) reuse = (long)i;
          } else if (strcmp(k, key) == 0) {
              b[i].value = value;
              return true;
          }
          i = (i + 1) & mask;
      }
  }

  bool map_get(const map *m, const char *key, long *out) {
      if (m->cap == 0) return false;
      map_bucket *b = m->buckets;
      size_t mask = m->cap - 1;
      size_t i = fnv1a(key) & mask;
      for (;;) {
          char *k = b[i].key;
          if (k == nullptr) return false;
          if (k != TOMB && strcmp(k, key) == 0) {
              if (out) *out = b[i].value;
              return true;
          }
          i = (i + 1) & mask;
      }
  }

  bool map_del(map *m, const char *key) {
      if (m->cap == 0) return false;
      map_bucket *b = m->buckets;
      size_t mask = m->cap - 1;
      size_t i = fnv1a(key) & mask;
      for (;;) {
          char *k = b[i].key;
          if (k == nullptr) return false;
          if (k != TOMB && strcmp(k, key) == 0) {
              free(b[i].key);
              b[i].key = TOMB;
              m->len--;
              m->tombs++;
              return true;
          }
          i = (i + 1) & mask;
      }
  }

  size_t map_len(const map *m) { return m->len; }

  void map_free(map *m) {
      map_bucket *b = m->buckets;
      for (size_t i = 0; i < m->cap; i++)
          if (b[i].key && b[i].key != TOMB) free(b[i].key);
      free(b);
      m->buckets = nullptr;
      m->cap = m->len = m->tombs = 0;
  }
  C
  cy-build .
```

````mistakes
Rehashing allocates a new table and moves the entries into it. Forget to free the old one, and
every growth leaks a whole table. Because the map is clean in every other way, the
LeakSanitizer points straight at the resize:

```console
==24470==ERROR: LeakSanitizer: detected memory leaks

Direct leak of 896 byte(s) in 3 object(s) allocated from:
    #0 ... in calloc
    #1 ... in map_resize /home/learner/lab/.../map.c:7
    #2 ... in map_put /home/learner/lab/.../map.c:10
```

"3 objects" is three growths, each leaking the table it replaced. The rule to hold onto: a
rehash frees the old *array of buckets* but not the keys inside it, because those were moved,
pointer and all, into the new table. One `strdup` per key, one `free` per key, and one `free`
for each table you stop using.
````
