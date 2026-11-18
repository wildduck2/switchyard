---
id: ownership-conventions
title: Ownership in an API
summary: Decide for every pointer an API hands across a boundary whether the receiver owns it and must free it or merely borrows it, write that into the contract, and follow it.
minutes: 16
objectives:
  - Tell an owning pointer from a borrowed one at an API boundary
  - State in a function's contract who frees what, and name functions to match
  - Follow the contract so each block is freed exactly once and no borrow is freed
sources:
  - title: "Effective C, 2nd edition: Dynamically Allocated Memory"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "cppreference: free"
    url: https://en.cppreference.com/w/c/memory/free
  - title: "Modern C, 3rd edition: Pointers and ownership"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "SEI CERT C: MEM00-C, free memory at the same level of abstraction"
    url: https://wiki.sei.cmu.edu/confluence/display/c/MEM00-C.+Allocate+and+free+memory+in+the+same+module+at+the+same+level+of+abstraction
    kind: reference
    note: The rule that whoever allocates should define who frees.
---

C has no borrow checker and no garbage collector, so "who frees this?" is not a question the
language answers. It is a question your **API contract** answers, in words, for every
pointer that crosses a function boundary. A pointer the receiver must eventually free is an
**owning** pointer; a pointer the receiver may use but must not free, because someone else
owns it, is a **borrowed** pointer. Mixing the two up is the source of both leaks (nobody
freed an owned block) and double frees (two owners freed the same one). This lesson is the
discipline that keeps every block with exactly one owner.

## Two kinds of returned pointer

Consider a tiny HTTP helper. One function hands back the name of a method; another builds a
request line. They return pointers that look identical and must be treated oppositely.

```c
/* method_name: returns a BORROWED pointer into a static table. Do NOT free it. */
const char *method_name(int m);
/* request_line: returns an OWNED heap string. The caller MUST free it. */
char *request_line(int m, const char *path);
```

```c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include "http.h"

const char *method_name(int m) {
    static const char *names[] = { "GET", "POST", "PUT" };
    if (m < 0 || m > 2) return "?";
    return names[m];            // points into static storage: not the caller's to free
}

char *request_line(int m, const char *path) {
    const char *name = method_name(m);
    size_t n = strlen(name) + 1 + strlen(path) + 1;
    char *out = malloc(n);      // fresh heap block: the caller owns it
    if (out == nullptr) return nullptr;
    snprintf(out, n, "%s %s", name, path);
    return out;
}
```

`method_name` returns a pointer into a `static` array that lives for the whole run. The
caller borrows it: reading is fine, `free` is catastrophic, because that memory never came
from `malloc`. `request_line` returns a block it allocated with `malloc` and hands the
ownership along: the caller must free it, once, or it leaks. The two comments in the header
are not decoration; they are the contract, and the only place the rule is written down.

```c
#include <stdio.h>
#include <stdlib.h>
#include "http.h"

int main(void) {
    const char *name = method_name(0);            // borrowed
    char *line = request_line(0, "/index.html");  // owned
    if (line == nullptr) return 1;
    printf("method %s\n", name);
    printf("line %s\n", line);
    free(line);            // owned: free exactly once
    // name is borrowed: we do NOT free it
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
method GET
line GET /index.html
```

The caller frees `line` and leaves `name` alone. Swap those and the program is wrong in two
ways at once: freeing `name` corrupts the allocator with a block it never gave out, and
leaving `line` unfreed leaks it.

## Writing the contract down

Since the compiler will not track ownership, you make it legible three ways, and good C
code uses all three.

- **Say it in the header.** One line per function: "caller must free the result", or
  "returned pointer is borrowed; valid until the next call". The example's two comments are
  the model.
- **Name functions to match.** A function that allocates and transfers ownership is
  conventionally `x_new`, `x_create` or `x_dup`; its partner that frees is `x_free` or
  `x_destroy`. Whoever calls `_new` is on the hook for the matching `_free`. Keeping the
  allocation and the free in the same module, paired this way, is the practice the CERT rule
  in the resources describes.
- **Be consistent about parameters too.** A function that takes ownership of a pointer
  argument (it will free it, or store it and free it later) must say so, because the caller
  must then *not* free it. The default, and the safer one, is that a function borrows its
  pointer arguments for the duration of the call and the caller keeps ownership.

A last habit closes the loop: after you free an owned pointer you still hold, set it to
`nullptr`. A second accidental `free(nullptr)` then does nothing, and a stray dereference
is a clean null crash rather than a use-after-free reading freed memory.

## Check yourself

```quiz
id: own-vs-borrow
question: A function is documented as "returns a pointer into an internal buffer, valid until the next call". What must the caller do with it?
options:
  - text: Use it before the next call and never free it; it is borrowed.
    correct: true
    why: The pointer is into storage the callee owns, so freeing it is wrong and it may be invalidated by a later call.
  - text: Free it when done, like any returned pointer.
    why: Only owning pointers are freed; this one is borrowed from the callee's buffer.
  - text: Copy it with `free` and reallocate.
    why: There is nothing to free; the caller borrows and, if it needs to keep the data, copies it.
  - text: Store it forever; it is always valid.
    why: It is valid only until the next call, as the contract states.
explain: A borrowed pointer is read, not freed, and only for as long as the contract promises it stays valid.
```

```quiz
id: trace-ownership-bug
question: "`const char *m = method_name(0);` returns a pointer into a static table, and the caller then runs `free((void*)m);`. What is the result?"
options:
  - text: "Undefined behaviour: `free` is given a pointer that did not come from malloc."
    correct: true
    why: "`method_name` returns a borrowed pointer into static storage; freeing it corrupts the allocator."
  - text: It frees the static table safely.
    why: Static storage is not heap; `free` must only receive blocks from malloc, calloc or realloc.
  - text: Nothing, because `free` ignores non-heap pointers.
    why: "`free` does not check; passing it a non-heap pointer is undefined, often an abort."
  - text: A compile error.
    why: 'It compiles; the fault is at run time, commonly "free(): invalid pointer".'
explain: Only owned heap pointers go to `free`. Freeing a borrowed pointer into static storage is undefined and usually aborts.
```

```quiz
id: new-free-pairing
question: An API has `conn_open()` returning a `Conn *` and `conn_close(Conn *)`. By the naming convention, who calls `conn_close`?
options:
  - text: Whoever called `conn_open`; the opener owns the handle and frees it with the paired close.
    correct: true
    why: "The `_open`/`_close` pair marks transferred ownership: the caller of open owns the result and must close it."
  - text: Nobody; `conn_open` schedules its own cleanup.
    why: C has no automatic cleanup; the paired close must be called explicitly by the owner.
  - text: The `Conn` frees itself when it goes out of scope.
    why: There is no scope-based destruction in C; ownership is manual.
  - text: Either side, as long as one of them does.
    why: Ownership is single; the documented owner (the opener) is responsible, not whichever happens to remember.
explain: A `_open`/`_close` (or `_new`/`_free`) pair hands ownership to the caller of the first, who must call the second exactly once.
```

## Build it yourself

```task
id: own-the-line
title: Free what you own, leave what you borrow
goal: |
  In `~/lab/memory-and-lifetimes/ownership`, `http.h` documents that `method_name()`
  returns a borrowed pointer (do not free) and `request_line()` returns an owned heap
  string (the caller must free). The `main.c` gets it exactly backwards: it frees the
  borrowed `name` and never frees the owned `line`. Running it under valgrind reports an
  invalid free and a leak. Fix `main` to follow the contract, so it prints both lines and
  `cy-mem` reports `ok`:

  ```
  method GET
  line GET /index.html
  ```
hints:
  - "`name` comes from `method_name`, documented as borrowed: do not call `free` on it."
  - "`line` comes from `request_line`, documented as owned: free it exactly once."
folder: /home/learner/lab/memory-and-lifetimes/ownership
setup: |
  mkdir -p /home/learner/lab/memory-and-lifetimes/ownership
  cd /home/learner/lab/memory-and-lifetimes/ownership
  [ -f http.h ] || cat > http.h <<'H'
  /* method_name: returns a BORROWED pointer into a static table. Do NOT free it. */
  const char *method_name(int m);
  /* request_line: returns an OWNED heap string. The caller MUST free it. */
  char *request_line(int m, const char *path);
  H
  [ -f http.c ] || cat > http.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>
  #include "http.h"

  const char *method_name(int m) {
      static const char *names[] = { "GET", "POST", "PUT" };
      if (m < 0 || m > 2) return "?";
      return names[m];
  }

  char *request_line(int m, const char *path) {
      const char *name = method_name(m);
      size_t n = strlen(name) + 1 + strlen(path) + 1;
      char *out = malloc(n);
      if (out == nullptr) return nullptr;
      snprintf(out, n, "%s %s", name, path);
      return out;
  }
  C
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include <stdlib.h>
  #include "http.h"

  int main(void) {
      const char *name = method_name(0);
      char *line = request_line(0, "/index.html");
      if (line == nullptr) return 1;
      printf("method %s\n", name);
      free((void *)name);   /* TODO: wrong, and the owned line is never freed */
      return 0;
  }
  M
checks:
  - name: the program prints both lines
    run: cy-run /home/learner/lab/memory-and-lifetimes/ownership
    expect: |-
      method GET
      line GET /index.html
  - name: valgrind is clean, no invalid free and no leak
    run: cy-mem /home/learner/lab/memory-and-lifetimes/ownership
    expect: ok
solution: |
  cd /home/learner/lab/memory-and-lifetimes/ownership
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>
  #include "http.h"

  int main(void) {
      const char *name = method_name(0);
      char *line = request_line(0, "/index.html");
      if (line == nullptr) return 1;
      printf("method %s\n", name);
      printf("line %s\n", line);
      free(line);
      return 0;
  }
  C
  cy-build .
  ./prog
```

````mistakes
Freeing a borrowed pointer is the ownership bug valgrind catches first. The buggy `main`
above, under `cy-mem`, names both faults at once:

```console
$ cy-mem .
Invalid free
definitely lost
```

The `Invalid free` is `free((void*)name)` on the static table entry; the `definitely lost`
is the `line` block nobody freed. The fix is not to add another `free`, it is to free the
*right* pointer: release what the contract says you own (`line`), and leave what you
borrowed (`name`) alone.
````
