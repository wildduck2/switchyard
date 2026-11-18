---
id: arenas-and-regions
title: "Arenas and regions"
summary: "Stop tracking individual allocations: tie memory to the phase of work that needs it, free it all at the end of that phase, and use a saved mark for scratch space inside it."
minutes: 18
objectives:
  - "Group allocations by lifetime (program, connection, request, scratch) and give each group an arena"
  - "Use a saved mark to give back temporary allocations without freeing the whole region"
  - "Catch a pointer that outlives its region, using AddressSanitizer poisoning"
sources:
  - title: "Modern C, 3rd edition: Allocation strategies"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "AddressSanitizer manual poisoning"
    url: https://github.com/google/sanitizers/wiki/AddressSanitizerManualPoisoning
  - title: "cppreference: alignof"
    url: https://en.cppreference.com/w/c/language/_Alignof
resources:
  - title: "Untangling lifetimes: the arena allocator (Ryan Fleury)"
    url: https://www.rfleury.com/p/untangling-lifetimes-the-arena-allocator
    kind: article
    note: The argument for sizing your allocator to the lifetime of the work, and the scratch-arena pattern.
  - title: "Memory allocation strategies: arenas"
    url: https://www.gingerbill.org/article/2019/02/08/memory-allocation-strategies-001/
    kind: article
    note: A longer tour of linear, stack and pool allocators.
---

Earlier you built an arena as a data structure. This lesson is about using one as a
*design tool*. Ask what a typical C server does per request: it allocates a dozen small
objects to parse a URL, a header list, a response buffer, and then, at the end, has to
free every one of them on every path, including the error ones from the last lesson. The
bookkeeping is where leaks and double frees come from. The arena removes the bookkeeping
by changing the question. Instead of asking "when does this object die?" for each
object, ask "which phase of work does this object belong to?" and free the phase.

## Lifetimes come in tiers

Most programs have only a few distinct lifetimes, and they nest:

```text
program arena    lives until exit      config, tables built at startup
  connection arena  lives per client      session state, read buffer
    request arena      lives per request     parsed headers, query params
      scratch (mark)      lives per call        temporary formatting
```

Each tier gets an **arena** (also called a **region**): a block of memory handed out by
bumping an offset, which can only be released all at once. Allocating from it costs a
pointer addition. Releasing it costs one `free`, or, if you want to reuse the block,
setting the offset back to zero. A function that receives an arena and allocates from
it needs no matching "free" call at all, because the caller already decided when the whole
region dies.

Pointer stability is a bonus. An arena never `realloc`s the block it hands out from, so
a pointer into it stays valid until the region is released. That is what makes linked
structures cheap to build: every node points at memory that will not move.

## A request arena in practice

This program parses the query strings of three requests, builds a linked list of
parameters for each one, and never calls `free` on any of it:

```c
typedef struct param {
    const char   *key, *val;
    struct param *next;
} param;

/* split "k=v&k=v" into a list that lives in the arena */
static param *parse_query(arena *a, const char *q) {
    param *head = nullptr, **tail = &head;
    while (*q) {
        size_t len = strcspn(q, "&");
        const char *eq = memchr(q, '=', len);
        param *p = arena_new(a, param);
        p->key = arena_strndup(a, q, eq ? (size_t)(eq - q) : len);
        p->val = eq ? arena_strndup(a, eq + 1, len - (size_t)(eq - q) - 1) : "";
        p->next = nullptr;
        *tail = p;
        tail = &p->next;
        q += len + (q[len] == '&');
    }
    return head;
}
```

`arena_new(a, T)` is a macro that allocates one `T` with the right size and alignment, so
the call site cannot get either wrong. The loop in `main` saves a **mark** (the arena's
current offset), parses a request, prints, and restores the mark:

```c
arena req = arena_make(1024);
arena_mark empty = arena_save(&req);

for (int i = 0; i < 3; i++) {
    param *p = parse_query(&req, requests[i]);
    /* ... print ... */
    arena_restore(&req, empty);        /* every param and string is gone, no frees */
}
arena_destroy(&req);
```

```console
$ gcc -std=c23 -Wall -Wextra main.c arena.c -o prog && ./prog
request 0: 2 params, 71 bytes used, first user=ada
request 1: 3 params, 102 bytes used, first size=10
request 2: 0 params, 0 bytes used
```

Each request used the same 1 KiB block, and the third, with no parameters, used none.
Valgrind confirms that the whole run is two allocations, one of them the arena and the other
`stdout`'s buffer:

```console
$ valgrind ./prog 2>&1 | grep -E "total heap|ERROR SUMMARY|All heap"
==104374==   total heap usage: 2 allocs, 2 frees, 5,120 bytes allocated
==104374== All heap blocks were freed -- no leaks are possible
==104374== ERROR SUMMARY: 0 errors from 0 contexts (suppressed: 0 from 0)
```

## Scratch space with a mark

`arena_save` and `arena_restore` are the whole mechanism for temporary allocations. A
function that needs a few throwaway buffers saves the mark on entry, allocates freely,
and restores on exit; the caller's data, allocated before the mark, is untouched.

```c
arena_mark arena_save(const arena *a) { return a->used; }

void arena_restore(arena *a, arena_mark m) {
    POISON(a->base + m, a->used - m);    /* a dangling pointer now trips ASan */
    a->used = m;
}
```

It is a stack discipline: restores must nest like function calls, newest mark first.
Restoring to an older mark discards everything after it, which is the point, and also
why a result you want to *keep* has to be allocated before the mark, or in the caller's
arena. A common shape is a function that takes two arenas: one for results that outlive
it, one for scratch.

## What an arena cannot do

- **Free one object early.** A long-lived object in a short-lived arena wastes its space
  until the reset; a short-lived object in a long-lived arena leaks until the program
  ends. Put each object in the arena that matches its lifetime.
- **Run destructors.** An arena releases bytes, not resources. A `FILE *` or a socket
  descriptor stored in it still needs its `fclose` or `close`. Keep those out of arena
  structs, or register them in a cleanup list.
- **Bound its own size.** A request that allocates without limit fills the block; the
  function returns `nullptr` on exhaustion, as `arena_alloc` does here, and callers must
  check, exactly as with `malloc`.
- **Protect a stale pointer.** After `arena_restore`, memory is reused. A pointer you
  kept now points at whatever the next request writes there, and nothing at run time says so.

That last one is the arena's equivalent of a use-after-free, and it is worse, because the
memory is still validly mapped. The `POISON` call above is the defence: under
AddressSanitizer, `ASAN_POISON_MEMORY_REGION` marks the released bytes as off limits, so
reading them is reported even though the block is still allocated.

```c
char *name = arena_strndup(&a, "ada", 3);
arena_restore(&a, 0);            /* the request is over */
printf("%s\n", name);            /* ...but the pointer was kept */
```

```console
$ gcc -std=c23 -g -fsanitize=address bad.c arena.c -o bad && ./bad
=================================================================
==104383==ERROR: AddressSanitizer: use-after-poison on address 0x7cc4121e0040 at pc 0x7fb413237b32 bp 0x7ffc4c3b5100 sp 0x7ffc4c3b48b8
READ of size 4 at 0x7cc4121e0040 thread T0
    #0 0x7fb413237b31 in puts ../../../../src/libsanitizer/sanitizer_common/sanitizer_common_interceptors.inc:1278
    #1 0x5588afc813f7 in main /home/learner/cap/reg/bad.c:8
```

The message is `use-after-poison`, not `heap-use-after-free`, because the block is still
live; only the arena has declared the bytes released. The poisoning is guarded by
`__SANITIZE_ADDRESS__` (GCC defines it under `-fsanitize=address`; Clang spells the same
test `__has_feature(address_sanitizer)`), so a normal build pays nothing for it.

```quiz
id: arena-trace
question: "An arena's block is 16-byte aligned. `a = alloc(10, 1)` then `b = alloc(8, 8)`. What is `used` afterwards, and what does `arena_restore` to the mark taken between them leave?"
options:
  - text: "used is 24 (10 bytes, 6 of padding, 8 bytes); restoring to the mark leaves 10"
    correct: true
    why: "`b` must start on an 8-byte boundary, so offset 10 is padded to 16, and 16 + 8 is 24. The mark taken after `a` was 10."
  - text: "used is 18; restoring leaves 10"
    why: "That ignores the 6 bytes of padding that alignment requires before `b`."
  - text: "used is 24; restoring leaves 24, because restore only affects frees"
    why: "Restore sets `used` back to the mark, so everything after it is released."
  - text: "used is 16; restoring leaves 0"
    why: "A is 10 bytes and B follows it with padding, so the total is 24, and the restore goes to the saved mark, not to zero."
explain: "Alignment pads before an object, never after. Restore resets the offset to the mark, nothing more."
```

```quiz
id: arena-dangling
question: "A program restores its request arena to the start, then prints a string whose pointer it kept from before. The block is still allocated. What is guaranteed?"
options:
  - text: "Nothing: it is a use of released arena memory, undefined by your own contract, and may print stale or new data"
    correct: true
    why: "The block is mapped, so nothing faults, but the bytes now belong to the next request. Only a poisoning sanitizer reports it."
  - text: "It prints the old string, because the bytes are not erased"
    why: "Not guaranteed: the next allocation may already have overwritten them."
  - text: "It crashes with a segmentation fault"
    why: "The block is still valid memory, so the read does not fault."
  - text: "The compiler rejects it as a dangling pointer"
    why: "The compiler cannot see through your arena. It is an ordinary pointer to it."
explain: "An arena moves the lifetime rule from malloc/free into your own code, so only your own checks (here, ASan poisoning) can enforce it."
```

## Give scratch space back

```task
id: scratch-join
title: Save, restore and join
goal: |
  In `~/lab/advanced-c-design/scratch`, `arena.c` has `arena_alloc` written and three
  stubs. Implement them:

  - `arena_save` returns the current `used` offset.
  - `arena_restore` sets `used` back to a saved mark.
  - `arena_join(a, parts, n, sep)` joins `n` strings with `sep` between them into one
    NUL-terminated string allocated in the arena (`"usr","local","bin"` with `'/'` gives
    `usr/local/bin`). With `n == 0` it returns an empty string. If the result does not
    fit it returns `nullptr` **and leaves the arena exactly as it found it**.

  The tests use a small arena to force the failure path.
hints:
  - "Add up the lengths and the separators first, then call `arena_alloc` once: it either fits or leaves `used` alone."
  - "Allocate `total + 1` bytes with alignment 1 for the NUL."
  - "`arena_restore` can be a single assignment."
folder: /home/learner/lab/advanced-c-design/scratch
setup: |
  @include shared/scratch.sh
  prepare_scratch
checks:
  - name: it builds without warnings
    run: cy-build /home/learner/lab/advanced-c-design/scratch
    expect: ok
  - name: save and restore give memory back
    run: |
      cy-test /home/learner/lab/advanced-c-design/scratch <<'T'
      #include <cy/assert.h>
      #include "arena.h"
      CY_TEST(restore_reuses_the_space) {
          arena a = arena_make(128);
          void *first = arena_alloc(&a, 16, 8);
          arena_mark m = arena_save(&a);
          void *tmp = arena_alloc(&a, 32, 8);
          CY_ASSERT(tmp != NULL && first != NULL);
          CY_ASSERT_EQ(a.used, 48);
          arena_restore(&a, m);
          CY_ASSERT_EQ(a.used, 16);
          CY_ASSERT(arena_alloc(&a, 32, 8) == tmp);
          arena_destroy(&a);
      }
      T
    expect: ok
  - name: join builds the string and fails cleanly
    run: |
      cy-test /home/learner/lab/advanced-c-design/scratch <<'T'
      #include <cy/assert.h>
      #include "arena.h"
      CY_TEST(joins_with_a_separator) {
          arena a = arena_make(128);
          const char *parts[] = { "usr", "local", "bin" };
          CY_ASSERT_STR(arena_join(&a, parts, 3, '/'), "usr/local/bin");
          const char *one[] = { "solo" };
          CY_ASSERT_STR(arena_join(&a, one, 1, ','), "solo");
          CY_ASSERT_STR(arena_join(&a, parts, 0, '/'), "");
          arena_destroy(&a);
      }
      CY_TEST(too_big_leaves_the_arena_alone) {
          arena a = arena_make(8);
          arena_alloc(&a, 3, 1);
          const char *parts[] = { "alpha", "beta" };
          CY_ASSERT(arena_join(&a, parts, 2, '-') == NULL);
          CY_ASSERT_EQ(a.used, 3);
          arena_destroy(&a);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/advanced-c-design/scratch
  cat > arena.c <<'C'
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

  arena_mark arena_save(const arena *a) { return a->used; }

  void arena_restore(arena *a, arena_mark m) { a->used = m; }

  char *arena_join(arena *a, const char *const *parts, size_t n, char sep) {
      size_t total = 0;
      for (size_t i = 0; i < n; i++) total += strlen(parts[i]) + (i ? 1 : 0);
      char *out = arena_alloc(a, total + 1, 1);
      if (!out) return nullptr;
      char *w = out;
      for (size_t i = 0; i < n; i++) {
          if (i) *w++ = sep;
          size_t len = strlen(parts[i]);
          memcpy(w, parts[i], len);
          w += len;
      }
      *w = '\0';
      return out;
  }
  C
  cy-run .
```

````mistakes
The classic mistake is returning a pointer into scratch space. A helper takes a mark,
builds a result in the arena, restores the mark and returns the result, which now points
at released bytes. Under the poisoning build the error is exact:

```console
$ gcc -std=c23 -g -fsanitize=address bad.c arena.c -o bad && ./bad
==104383==ERROR: AddressSanitizer: use-after-poison on address 0x7cc4121e0040 at pc 0x7fb413237b32 bp 0x7ffc4c3b5100 sp 0x7ffc4c3b48b8
READ of size 4 at 0x7cc4121e0040 thread T0
```

Without it, the same program prints the right text today and garbage after the next
refactor. Allocate results *before* taking the mark, or from the caller's arena, and
only use the mark for data that dies in the same function.
````
