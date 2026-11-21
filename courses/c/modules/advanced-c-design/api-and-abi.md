---
id: api-and-abi
title: "API and ABI stability"
summary: "Tell the source contract from the binary one, see how a harmless-looking header change breaks a compiled caller without a single error, and design a struct that can grow."
minutes: 18
objectives:
  - "Tell an API change from an ABI change, and name the edits that break each"
  - "Treat struct layout as part of the contract, and see a reordered field corrupt a caller silently"
  - "Design an options struct with a size field so a library can add fields without breaking old binaries"
sources:
  - title: "Modern C, 3rd edition: Pointers and structures"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: offsetof"
    url: https://en.cppreference.com/w/c/types/offsetof
  - title: "ld.so(8)"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
resources:
  - title: "How To Write Shared Libraries (Ulrich Drepper)"
    url: https://www.akkadia.org/drepper/dsohowto.pdf
    kind: article
    note: The classic on what a shared library promises its callers, including versioning and the cost of changing layout.
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: Covers struct layout and padding, which is the raw material of an ABI.
---

A library is a promise to people you will never meet. You ship `libconn.so` and a header,
a hundred programs link against it, and next year you want to add a field. If you do it
wrong, nothing fails to compile and nothing fails to link: the old programs just start
computing wrong numbers. C has no module system to catch this, so the discipline of
keeping a promise lives in how you write the header. This lesson is that discipline.

## Two contracts, not one

The *API*, the application programming interface, is the contract at the source level,
the names, types and meanings a programmer writes against. Break it and callers get a
compile error, which is loud and fixable. The *ABI*, the application binary interface, is
the contract at the machine level, the sizes, field offsets, argument registers, symbol
names and calling convention that an already compiled program has baked in. Break it and
nothing tells anyone. The old binary keeps running against the new library, reading bytes
where it expects different data.

Because C compiles a struct to fixed byte offsets, *a struct's layout is part of the
ABI*. A caller that does `rs[i].width` has compiled in "the width is 4 bytes after the
start of the element, and elements are 8 bytes apart". The library must agree, forever,
or until you bump a major version and make everyone rebuild.

## An edit that breaks nothing at compile time

Here is a library that sums rectangle areas, version 1:

```c
typedef struct {
    int width;
    int height;
} rect;

long rect_total_area(const rect *rs, int n);
```

Version 2 wants a `flags` field and puts it first, "to keep the related fields together".
The function's body does not change at all. A program built against version 1 is run
against each library in turn, without being recompiled:

```console
$ gcc -std=c23 -Iv1 app.c -Lv1 -lrect -o app
$ LD_LIBRARY_PATH=v1 ./app
total area: 42
$ LD_LIBRARY_PATH=v2 ./app
total area: 76
```

The program asked for the area of `{3,4}` and `{5,6}`, which is 12 + 30 = 42. Against
version 2 it printed 76, with no warning from the compiler, the linker or the loader. The
v2 library believes each element is 12 bytes (three ints), so it read the caller's array
at the wrong stride: `{3,4,5}` then `{6,7,8}`. The loader only checks that the symbol
`rect_total_area` exists, and it still does.

```text
v1 layout (8 bytes each)       v2 layout (12 bytes each)
[ width ][ height ]            [ flags ][ width ][ height ]
  3        4   | 5   6            3        4        5     | 6   7   8
```

The caller's bytes did not change. The library just slices them differently.

## What is safe, and what breaks

For a type that callers allocate themselves (a struct passed by pointer, or by value),
these edits change the ABI:

- Adding, removing or reordering a field, or changing a field's type. Any of these moves
  offsets or the total size.
- Changing a function's parameter or return type, or the order of its parameters.
- Changing the meaning of a constant or enum value a caller has compiled in.
- Removing or renaming an exported function.

These are safe: adding a *new function*, adding a new enum value at the end, which callers
never saw, and changing anything the header does not expose. That last point is the whole
strategy, since the less a header exposes, the less is frozen. The next lesson takes it to
its end, with types the caller cannot see into at all.

## A struct that is allowed to grow

Sometimes the caller must fill in a struct, an options block for opening a connection,
say. You can still evolve it if the struct says how big it is. The caller stores
`sizeof` the struct *as it compiled it* in the first field. The library looks at that
size to decide which fields the caller actually has. New fields only ever go at the end.

```c
typedef struct {
    uint32_t size;      /* the caller sets this to sizeof(conn_opts) */
    int      timeout_ms;
    int      retries;   /* added in 2.0, at the end; 0 means "use the default" */
} conn_opts;
```

```c
/* true when the caller's struct is big enough to contain the field */
#define HAS(o, field) ((o)->size >= offsetof(conn_opts, field) + sizeof (o)->field)

int conn_timeout(const conn_opts *o) {
    return HAS(o, timeout_ms) && o->timeout_ms > 0 ? o->timeout_ms : 5000;
}

int conn_retries(const conn_opts *o) {
    return HAS(o, retries) && o->retries > 0 ? o->retries : 3;
}
```

`offsetof(type, member)` is the byte position of a member, from `<stddef.h>`. `HAS` asks
"does the caller's struct reach past the end of this field?" and the library only reads a
field when the answer is yes. For anything it cannot read, it falls back to a default.
Windows' API uses exactly this idea (`cbSize` in a dozen structs), and so does the Linux
kernel's `perf_event_open`.

Version 1's header has `size` and `timeout_ms`. Version 2 adds `retries`. An old
program, compiled against the version 1 header, runs against the version 2 library:

```console
$ LD_LIBRARY_PATH=v1 ./old
old caller: timeout=250
$ LD_LIBRARY_PATH=v2 ./old
old caller: timeout=250
$ LD_LIBRARY_PATH=v2 ./new
new caller: timeout=250 retries=7
defaults:   timeout=5000 retries=3
```

`old` never heard of `retries`. Its struct is 8 bytes, its `size` field says so, and the
library never reads past it. `new` sets `retries = 7` and
gets 7, and leaving it at 0 gives the default, 3. Check the numbers:

```console
$ gcc -std=c23 -Iv2 l.c -o l2 && ./l2
sizeof 12, timeout_ms at 4, retries at 8
```

An old caller's struct is 8 bytes (`size` 4, `timeout_ms` 4), so `HAS(o, retries)` is
`8 >= 8 + 4`, false, and the default applies. That arithmetic is the entire mechanism.
The size field is a `uint32_t`, not a `size_t`, on purpose: with an 8-byte `size_t` the
struct would be padded to 16 bytes before and after, so adding an `int` at the end would
land in the padding and `sizeof` would not change, which would defeat the check.

## Names and versions

Three more habits keep a library honest:

- *Prefix everything.* Every exported name starts with the library's prefix, `conn_`,
  because C has one global namespace and a collision between two libraries is a link
  error, or worse, a silent override.
- *Export on purpose.* Compile with `-fvisibility=hidden` and mark the public functions
  with an attribute, so nothing becomes ABI by accident. Check what a library exports
  with `nm -D --defined-only`, which reads the shared object on any host:

```console
$ nm -D --defined-only v2/libconn.so | grep conn_
00000000000005c8 T conn_retries
0000000000000588 T conn_timeout
```

- *Version it.* Put a major version in the library's *soname*, `libconn.so.2`, so the
  loader refuses to bind a program to an incompatible major, and expose
  `conn_version()` and a `CONN_VERSION` macro so a program can notice a header and
  library that have drifted apart.

```quiz
id: abi-vs-api
question: "Which edit to a public header is an ABI break that still compiles cleanly for every existing caller?"
options:
  - text: "Inserting a new `int flags;` field at the start of a struct callers allocate"
    correct: true
    why: "Callers recompile fine against the new header, but a binary built before the change has the old offsets baked in."
  - text: "Adding a new function `conn_close_all`"
    why: "A new symbol changes nothing a compiled caller depends on. It is safe."
  - text: "Renaming a parameter in a prototype"
    why: "Parameter names are invisible to the compiler and to the binary. Safe for API and ABI."
  - text: "Removing a function that no header documents"
    why: "A caller that used it fails at link time or load time, which is loud, not silent."
explain: "A layout change is the silent kind: nothing fails to build or link, and old binaries read the wrong bytes. That is why struct layout is part of the contract."
```

```quiz
id: abi-trace
question: "The v1 program from this lesson (`rs[3]` holding `{3,4},{5,6},{7,8}`, asking for the first 2 areas) runs unrecompiled against the v2 library with the `flags` field first. What happens?"
options:
  - text: "It prints a wrong total (here 76) and nothing warns about it"
    correct: true
    why: "The library strides by 12 bytes where the caller laid out 8, so it multiplies the wrong ints."
  - text: "It prints 42, because the function body did not change"
    why: "The body is the same, but the struct size it was compiled with is not."
  - text: "The loader refuses to start it, since the header changed"
    why: "A header is not part of the binary. The loader only checks that the symbol exists."
  - text: "It crashes with a segmentation fault"
    why: "The reads stay inside the caller's array here, so there is not even a crash to notice."
explain: "Both the old caller and the new library are individually correct. The disagreement about layout is invisible to every tool in the chain, so it prints 76."
```

## Add a field without breaking callers

```task
id: grow-the-options
title: Add retries to pktio_opts
goal: |
  In `~/lab/advanced-c-design/pktio`, the library's options struct has `size` and
  `timeout_ms`. Version 2 must add `int retries;` at the end of the struct, and
  `pktio_retries` must:

  - return the caller's `retries` when the caller's `size` reaches past that field and the
    value is above 0,
  - return 3 otherwise, including for an old caller whose struct has no `retries` at all.

  The hidden tests pass an old-layout struct allocated at exactly its old size, so reading
  past it is caught by the sanitizer.
hints:
  - "Put the new field after `timeout_ms`, never before it, so `timeout_ms` keeps its offset."
  - "The check is `o->size >= offsetof(pktio_opts, retries) + sizeof o->retries`."
  - "Test the size before you read `o->retries`, not after."
folder: /home/learner/lab/advanced-c-design/pktio
setup: |
  @include shared/pktio.sh
  prepare_pktio
checks:
  - name: the library builds without warnings
    run: cy-build /home/learner/lab/advanced-c-design/pktio
    expect: ok
  - name: old callers get the default, new callers get their value
    run: |
      cy-test /home/learner/lab/advanced-c-design/pktio <<'T'
      #include <cy/assert.h>
      #include <stddef.h>
      #include <stdint.h>
      #include <stdlib.h>
      #include "pktio.h"
      typedef struct { uint32_t size; int timeout_ms; } old_opts;
      CY_TEST(old_caller_gets_the_default) {
          old_opts *o = malloc(sizeof *o);
          o->size = (uint32_t)sizeof *o;
          o->timeout_ms = 100;
          CY_ASSERT_EQ(pktio_timeout((const pktio_opts *)o), 100);
          CY_ASSERT_EQ(pktio_retries((const pktio_opts *)o), 3);
          free(o);
      }
      CY_TEST(new_caller_value_is_used) {
          pktio_opts o = { .size = (uint32_t)sizeof o, .timeout_ms = 100, .retries = 9 };
          CY_ASSERT_EQ(pktio_retries(&o), 9);
      }
      CY_TEST(zero_means_default) {
          pktio_opts o = { .size = (uint32_t)sizeof o };
          CY_ASSERT_EQ(pktio_retries(&o), 3);
      }
      CY_TEST(the_field_is_last) {
          CY_ASSERT(offsetof(pktio_opts, retries) > offsetof(pktio_opts, timeout_ms));
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/advanced-c-design/pktio
  cat > pktio.h <<'C'
  #ifndef PKTIO_H
  #define PKTIO_H

  #include <stddef.h>
  #include <stdint.h>

  typedef struct {
      uint32_t size;      /* the caller sets this to sizeof(pktio_opts) */
      int      timeout_ms;
      int      retries;   /* added in 2.0, at the end; 0 means the default */
  } pktio_opts;

  int pktio_timeout(const pktio_opts *o);
  int pktio_retries(const pktio_opts *o);

  #endif
  C
  cat > pktio.c <<'C'
  #include "pktio.h"

  int pktio_timeout(const pktio_opts *o) {
      if (o->size >= offsetof(pktio_opts, timeout_ms) + sizeof o->timeout_ms && o->timeout_ms > 0)
          return o->timeout_ms;
      return 5000;
  }

  int pktio_retries(const pktio_opts *o) {
      if (o->size >= offsetof(pktio_opts, retries) + sizeof o->retries && o->retries > 0)
          return o->retries;
      return 3;
  }
  C
  cy-run .
```

````mistakes
Using a field the header you compiled against does not have. Here a caller built against
the version 1 header asks for `retries`. GCC:

```console
$ gcc -std=c23 -Iv1 new.c -Lv1 -lconn -o bad
new.c: In function 'main':
new.c:5:69: error: 'conn_opts' has no member named 'retries'
    5 |     conn_opts o = { .size = (uint32_t)sizeof o, .timeout_ms = 250, .retries = 7 };
      |                                                                     ^~~~~~~
```

Clang says the same thing in its own words:

```console
$ clang -std=c23 -Iv1 new.c -Lv1 -lconn -o bad
new.c:5:69: error: field designator 'retries' does not refer to any field in type 'conn_opts'
    5 |     conn_opts o = { .size = (uint32_t)sizeof o, .timeout_ms = 250, .retries = 7 };
      |                                                                    ~^~~~~~~~~~~
```

This one is the *good* failure: an API break, caught at compile time. The dangerous
version of the same mistake is the layout change you cannot see, like the `flags` field
inserted first. If a struct is part of a library's ABI, only ever append to it, and have
the caller declare its size.
````
