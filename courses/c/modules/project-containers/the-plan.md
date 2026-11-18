---
id: the-plan
title: "The plan and the header"
summary: "Design one container library behind a single public header, prefix every name so it never collides with a caller's, and set up the skeleton the next seven lessons fill in."
minutes: 16
objectives:
  - Lay out a C library as several source files behind one public header
  - "Design a clean interface: prefix every type and function, and hide what callers must not depend on"
  - Set up a project that cy-test grades against the header, with every piece a stub
sources:
  - title: "Modern C, 3rd edition: Organization and documentation"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: Incomplete types"
    url: https://en.cppreference.com/w/c/language/type
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "C Interfaces and Implementations (Hanson)"
    url: https://drh.github.io/cii/
    kind: book
    note: A whole book on designing C libraries as interfaces with hidden implementations.
---

Everything in this part of the course has been one idea at a time: a pointer, a struct, an
allocation, a header. This module spends eight lessons building one real thing out of all of
them, a **container library**: a growable array, a string builder, a hash map, an arena
allocator and an intrusive list, each tested and clean under the sanitizers. The projects
later in the course reuse it, so it is worth building well. This first lesson writes none of
the data structures. It does the part that decides whether the other seven go smoothly: the
**interface**, the public header every caller sees and every implementation must honor.

## One library, one header, many sources

The library is several `.c` files, one per container, plus a single header `containers.h`
that declares everything a caller may use. A thin `main.c` is the one file that is *not*
part of the library: it is a demo program that includes the header and exercises the
containers, the way a real caller would. The course's grader mirrors that split. `cy-test`
links every `.c` in the folder *except* `main.c`, together with a hidden test that includes
`containers.h`, so the test sees exactly what a caller sees: the header, and the compiled
library behind it.

```text
containers.h   <- the interface: types and function declarations, nothing else
  |
  +-- containers.c   version string
  +-- vec.c          vec_*     a growable array
  +-- sb.c           sb_*      a string builder
  +-- map.c          map_*     a hash map
  +-- arena.c        arena_*   a region allocator
  +-- list.c         list_*    an intrusive linked list

main.c   <- a caller: includes containers.h, links the library, not part of it
```

Two rules make this hold together, and both are design choices you make once, here.

**Prefix every public name.** C has one flat namespace for functions with external linkage:
two files that both define `push` will not link. A library avoids that by giving every name a
short prefix naming the container it belongs to, so the array's push is `vec_push`, the
string builder's append is `sb_append`, and nothing a caller wrote can clash with them. You
will see `vec_`, `sb_`, `map_`, `arena_` and `list_` on every function and type in the
header.

**Decide what the header exposes.** A header is a contract: everything in it is something
callers can depend on and you must keep working. So a good header shows the least it can. For
the arena, callers never need to see a memory block's fields, so the header names the type
`arena_block` as an **incomplete type** (a struct declared without its body) and keeps the
real definition in `arena.c`. For the vector, callers benefit from making one on the stack,
so its fields are visible but documented as the library's to change.

## The header

Here is the whole interface. Read it as the plan for the module: each block is one lesson.

```c
#ifndef CONTAINERS_H
#define CONTAINERS_H

#include <stddef.h>

const char *containers_version(void);

/* ---- vec: a growable array of fixed-size elements ---- */
typedef struct {
    unsigned char *data;        /* the block: elem_size * cap bytes */
    size_t         len;         /* elements in use */
    size_t         cap;         /* elements the block can hold */
    size_t         elem_size;   /* bytes per element */
} vec;

vec    vec_new(size_t elem_size);
bool   vec_push(vec *v, const void *elem);
void  *vec_at(const vec *v, size_t i);
bool   vec_pop(vec *v, void *out);
size_t vec_len(const vec *v);
void   vec_free(vec *v);

/* ... sb, map, arena and list declared the same way ... */

#define container_of(ptr, type, member) \
    ((type *)((unsigned char *)(ptr) - offsetof(type, member)))

#endif
```

A few things in that header are C-specific and worth naming now. The **include guard**
(`#ifndef CONTAINERS_H ... #endif`) stops the file's contents being pasted in twice when two
sources include it. The header includes `<stddef.h>` because it mentions `size_t` and
`offsetof`, and a header must pull in whatever its own declarations need rather than relying
on the including file. The functions take `const` pointers (`const vec *`) wherever they only
read, which tells both the caller and the compiler that `vec_len` will not change the vector.
And `bool`, `true`, `false`, `nullptr` and `alignof` are plain keywords here with no header
to include, because the course compiles as C23.

## The skeleton, every function a stub

The project starts with the header written and every function present but empty, a
**stub** that compiles and returns a harmless default:

```c
#include "containers.h"

const char *containers_version(void) {
    return "TODO";   /* return the real name and version */
}
```

A stub exists so the whole thing builds from day one: you can compile the library, link the
demo, and run the tests before a single container works. The grader `cy-build` compiles every
source with `-Wall -Wextra` and prints `ok` only when there is not even a warning, so the
`(void)` casts you will see on unused parameters are there to keep a stub clean:

```console
$ cy-build /home/learner/lab/project-containers/containers
ok
```

From here, each lesson replaces one container's stubs with a real implementation, and a
hidden `cy-test` proves it against the header. Your job this lesson is the smallest one:
make `containers_version` return the library's real name, so the project has a working piece
and a passing test to build on.

```quiz
id: why-prefix
question: Why does every function in the library carry a prefix like `vec_` or `map_`?
options:
  - text: C functions with external linkage share one namespace, so two unprefixed `push` definitions would fail to link; a prefix keeps each name unique.
    correct: true
    why: External names are global; the prefix is how a C library avoids collisions with other code and with the caller's.
  - text: The compiler requires every function name to contain an underscore.
    why: It does not; the prefix is a convention for avoiding name clashes, not a language rule.
  - text: A prefix makes the functions run faster.
    why: Naming has no effect on run time; the prefix is about linkage and clarity.
  - text: Without a prefix the functions would be invisible to `main.c`.
    why: Visibility comes from the header's declarations, not the name's spelling.
explain: C has a single flat namespace for external functions. Prefixing every public name with its container is how a library keeps its names from colliding with anyone else's.
```

```quiz
id: what-cy-test-links
question: When `cy-test` builds a hidden test for this project, which files does it compile together?
options:
  - text: Every `.c` in the folder except `main.c`, plus the test file, which includes `containers.h`.
    correct: true
    why: The library is all the sources but the demo's `main.c`; the test supplies its own `main` and links against the library.
  - text: Only `main.c` and the test file.
    why: "`main.c` is the demo, not the library; it is the one file the test leaves out."
  - text: Every `.c` including `main.c`.
    why: Two `main` functions would then clash; the test harness provides `main`, so `main.c` is excluded.
  - text: Only the one source file for the container being tested.
    why: The whole library is linked, so a test can use any part of it; only `main.c` is dropped.
explain: "`cy-test` compiles the library (every source but `main.c`) with a test that includes the public header, exactly the view a real caller has."
```

## Make the first piece real

```task
id: write-version
title: Set up the project and return the real version
goal: |
  The project skeleton is written in `~/lab/project-containers/containers`: the full
  `containers.h`, a demo `main.c`, and every container as a stub. One stub is
  `containers_version` in `containers.c`, which returns `"TODO"`. Change it to return
  exactly:

  ```
  containers 0.1
  ```

  The build must stay clean and the version test must pass. The rest of the library stays
  stubbed; later lessons fill it in.
hints:
  - "Only `containers.c` needs to change: return the string literal `\"containers 0.1\"`."
  - "`cy-build` prints `ok` only when there is no warning, so leave the other stubs alone."
folder: /home/learner/lab/project-containers/containers
setup: |
  @include shared/plan.sh
  prepare_plan
checks:
  - name: the whole skeleton builds clean
    run: cy-build /home/learner/lab/project-containers/containers
    expect: ok
  - name: the version is reported
    run: |
      cy-test /home/learner/lab/project-containers/containers <<'T'
      #include <cy/assert.h>
      #include "containers.h"
      CY_TEST(version) {
          CY_ASSERT_STR(containers_version(), "containers 0.1");
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/project-containers/containers
  cat > containers.c <<'C'
  #include "containers.h"

  const char *containers_version(void) {
      return "containers 0.1";
  }
  C
  cy-build .
```

````mistakes
The header is the contract, and the compiler enforces it. If the definition in a `.c`
disagrees with the declaration in the header, even in the return type, the two are
**conflicting types** for the same name and the build stops:

```console
$ gcc -std=c23 -Wall -Wextra -c containers.c -o containers.o
containers.c:2:5: error: conflicting types for 'containers_version'; have 'int(void)'
    2 | int containers_version(void) { return 1; }
      |     ^~~~~~~~~~~~~~~~~~
In file included from containers.c:1:
containers.h:10:13: note: previous declaration of 'containers_version' with type 'const char *(void)'
   10 | const char *containers_version(void);
      |             ^~~~~~~~~~~~~~~~~~
```

The fix is never to change the header to match a wrong definition; it is to make the
definition match the header. The header is what every caller already compiled against, so it
is the side that stays put. That is the whole value of writing the interface first: once it
is right, each implementation has one shape it must fit.
````
