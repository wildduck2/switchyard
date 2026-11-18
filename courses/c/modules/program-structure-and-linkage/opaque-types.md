---
id: opaque-types
title: Opaque types
summary: "Expose a type by name and a set of functions, but keep its fields out of the header. Callers hold a pointer they cannot look inside, so you own the layout and can change it without touching them."
minutes: 16
objectives:
  - Declare an opaque type with an incomplete struct and a set of functions
  - Explain why callers can hold a pointer to an incomplete type but not its fields
  - Build and tear down an opaque object with constructor and destructor functions
sources:
  - title: "cppreference: Incomplete types"
    url: https://en.cppreference.com/w/c/language/type#Incomplete_types
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: struct forward declaration"
    url: https://en.cppreference.com/w/c/language/struct
resources:
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: Uses opaque types to build data structures whose internals stay hidden from callers.
---

The last lesson hid a *helper* with `static`. This lesson hides a whole *type*. When a
header declares a `struct` with all its fields, every caller can see and depend on those
fields, so changing the layout means recompiling and sometimes rewriting them. C offers a
stronger boundary: an **opaque type**, where the header names the type but never says what
is inside it. Callers get a pointer they can pass around but cannot look into, and the
fields live entirely in your `.c`. This is how the standard library's `FILE` works, and
how you give a data structure a stable interface.

## A type the header names but does not define

The trick is an **incomplete type**: a struct whose tag is declared but whose contents are
not, so the compiler knows the type exists without knowing its size or members. A ring
buffer's header declares the type and the operations, and stops there:

```c
#ifndef RING_H
#define RING_H

typedef struct ring ring;   /* incomplete type: fields hidden */

ring *ring_new(int capacity);
void  ring_push(ring *r, int value);
int   ring_pop(ring *r);
int   ring_size(const ring *r);
void  ring_free(ring *r);

#endif
```

`typedef struct ring ring;` names a struct tag `ring` without a `{ ... }` body, so at this
point `struct ring` is **incomplete**. Every function takes or returns a `ring *`: a
pointer to that incomplete type. A pointer is the key. The compiler can always represent a
pointer, because every pointer is the same size whatever it points at, even when the thing
pointed at has unknown contents. So a caller can hold a `ring *`, pass it, and store it,
all without the layout.

## The fields live in the source

The full `struct ring` appears only in `ring.c`, where the implementation needs it:

```c
#include <stdlib.h>
#include "ring.h"

struct ring {
    int *slots;
    int capacity;
    int head;
    int count;
};

ring *ring_new(int capacity) {
    ring *r = malloc(sizeof *r);
    if (!r) return nullptr;
    r->slots = malloc((size_t)capacity * sizeof *r->slots);
    r->capacity = capacity;
    r->head = 0;
    r->count = 0;
    return r;
}

void ring_push(ring *r, int value) {
    int tail = (r->head + r->count) % r->capacity;
    r->slots[tail] = value;
    if (r->count < r->capacity) r->count++;
    else r->head = (r->head + 1) % r->capacity;
}

int ring_pop(ring *r) {
    int v = r->slots[r->head];
    r->head = (r->head + 1) % r->capacity;
    r->count--;
    return v;
}

int ring_size(const ring *r) { return r->count; }

void ring_free(ring *r) {
    if (r) free(r->slots);
    free(r);
}
```

Inside `ring.c`, `struct ring` is complete: the definition is right there, so the code may
read `r->head` and call `sizeof *r`. A caller includes only `ring.h` and works through the
functions:

```c
#include <stdio.h>
#include "ring.h"

int main(void) {
    ring *r = ring_new(4);
    ring_push(r, 10);
    ring_push(r, 20);
    ring_push(r, 30);
    printf("size %d\n", ring_size(r));
    printf("pop %d\n", ring_pop(r));
    printf("pop %d\n", ring_pop(r));
    ring_free(r);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c ring.c -o ring
$ ./ring
size 3
pop 10
pop 20
```

The constructor `ring_new` allocates and returns a `ring *`; the destructor `ring_free`
gives it back. Between them the caller never touches a field. You could switch the ring
from an array to a linked list, or add a field, and `main.c` would not even recompile,
because it never depended on the layout. That is the payoff: the header is the whole
contract, and the contract says nothing you might want to change.

## What the caller cannot do

The hiding is enforced by the compiler, not by convention. Because `struct ring` is
incomplete outside `ring.c`, any attempt to reach inside it there is a hard error. Try to
read a field through the pointer:

```c
#include <stdio.h>
#include "ring.h"
int main(void) {
    ring *r = ring_new(4);
    printf("%d\n", r->count);   /* the fields are not visible here */
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra peek.c ring.c -o peek
peek.c: In function 'main':
peek.c:5:21: error: invalid use of incomplete typedef 'ring'
    5 |     printf("%d\n", r->count);
      |                     ^~
```

Clang reports the same, and points back at the forward declaration that made the type
incomplete:

```console
$ clang -std=c23 -Wall -Wextra peek.c ring.c -o peek
peek.c:5:21: error: incomplete definition of type 'ring' (aka 'struct ring')
    5 |     printf("%d\n", r->count);
      |                    ~^
./ring.h:4:16: note: forward declaration of 'struct ring'
    4 | typedef struct ring ring;   /* incomplete type: fields hidden */
      |                ^
1 error generated.
```

The same incompleteness blocks `sizeof(ring)` and declaring a `ring` by value (`ring r;`),
because both need the size, which only `ring.c` knows. That is why an opaque object always
lives behind a pointer and is born from a constructor: the caller cannot make one on the
stack, so you keep control of how every one is created and destroyed.

```quiz
id: why-pointer
question: Why can a caller hold a `ring *` even though `struct ring` is incomplete in the header?
options:
  - text: "Every pointer has the same known size regardless of what it points at, so the compiler can represent `ring *` without the layout."
    correct: true
    why: Pointer size does not depend on the pointee, so a pointer to an incomplete type is fine.
  - text: "The header secretly includes the full struct definition."
    why: It does not; the struct body is only in `ring.c`. The pointer works precisely because it needs no layout.
  - text: "The compiler guesses the layout from the function signatures."
    why: It never guesses a layout. It simply does not need one to handle a pointer.
  - text: "`typedef` completes the type automatically."
    why: "`typedef struct ring ring;` only gives the incomplete type a name; it adds no members."
explain: "A pointer is a fixed-size handle whatever it points at. Callers can pass a `ring *` around freely; only code with the full definition can look inside it."
```

```quiz
id: opaque-error-trace
question: "Outside `ring.c`, a caller writes `ring r; ring_push(&r, 1);`. What does the compiler say?"
options:
  - text: "An error: `struct ring` is incomplete here, so a `ring` by value has unknown size and cannot be declared."
    correct: true
    why: Declaring a value needs the size; the type is incomplete outside the implementation, so this fails to compile.
  - text: "It compiles, putting a zero-filled `ring` on the stack."
    why: The compiler cannot lay out an object whose size it does not know; it rejects the declaration.
  - text: "It compiles but crashes at run time."
    why: This never reaches run time; it is a compile error about an incomplete type.
  - text: "A linker error, because `ring` has no definition."
    why: The failure is at compile time, when the size is needed, not at the linker.
explain: "An incomplete type has no known size, so you cannot declare one by value or take its `sizeof`. Opaque objects therefore always live behind a pointer from a constructor."
```

## Build the hidden type

```task
id: opaque-ring
title: Implement a ring buffer behind an opaque type
goal: |
  In `~/lab/program-structure-and-linkage/ring`, `ring.h` and `main.c` are written, and
  `ring.c` is only a stub: it allocates the struct but every operation is a placeholder, so
  the program prints wrong numbers and leaks memory. Implement `ring.c` properly.

  `ring.h` declares the opaque type `ring` and these functions, which you must define:

  - `ring *ring_new(int capacity)`: allocate the struct and a `capacity`-long `int` array.
  - `void ring_push(ring *r, int value)`: append; once full, overwrite the oldest value.
  - `int ring_pop(ring *r)`: remove and return the oldest value.
  - `int ring_size(const ring *r)`: how many values are stored.
  - `void ring_free(ring *r)`: free the array and the struct.

  With a capacity of 4, pushing 10, 20, 30 then popping twice, `main.c` prints exactly:

  ```
  size 3
  pop 10
  pop 20
  ```

  The `struct ring` definition goes in `ring.c`, not the header. One check runs the program
  with `cy-run`, one exercises the operations with `cy-test`, and one checks for leaks with
  `cy-mem`, so `ring_free` has to release everything.
hints:
  - "Keep `slots`, `capacity`, `head` and `count`. The oldest value is at `head`; the next free slot is `(head + count) % capacity`."
  - "On overflow, advance `head` instead of growing `count`, so the oldest value is overwritten."
  - "`ring_free` must `free(r->slots)` as well as `free(r)`, or `cy-mem` reports a leak."
folder: /home/learner/lab/program-structure-and-linkage/ring
setup: |
  mkdir -p /home/learner/lab/program-structure-and-linkage/ring
  cd /home/learner/lab/program-structure-and-linkage/ring
  [ -f ring.h ] || cat > ring.h <<'C'
  #ifndef RING_H
  #define RING_H

  typedef struct ring ring;

  ring *ring_new(int capacity);
  void  ring_push(ring *r, int value);
  int   ring_pop(ring *r);
  int   ring_size(const ring *r);
  void  ring_free(ring *r);

  #endif
  C
  [ -f ring.c ] || cat > ring.c <<'C'
  #include <stdlib.h>
  #include "ring.h"

  struct ring {
      int *slots;
      int capacity;
      int head;
      int count;
  };

  ring *ring_new(int capacity) {
      ring *r = malloc(sizeof *r);
      if (!r) return nullptr;
      r->slots = malloc((size_t)capacity * sizeof *r->slots);
      r->capacity = capacity;
      r->head = 0;
      r->count = 0;
      return r;   /* TODO: the operations below are stubs */
  }

  void ring_push(ring *r, int value) { (void)r; (void)value; }
  int ring_pop(ring *r) { (void)r; return 0; }
  int ring_size(const ring *r) { (void)r; return 0; }
  void ring_free(ring *r) { (void)r; }   /* TODO: leaks slots and r */
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "ring.h"

  int main(void) {
      ring *r = ring_new(4);
      ring_push(r, 10);
      ring_push(r, 20);
      ring_push(r, 30);
      printf("size %d\n", ring_size(r));
      printf("pop %d\n", ring_pop(r));
      printf("pop %d\n", ring_pop(r));
      ring_free(r);
      return 0;
  }
  C
checks:
  - name: the program reports size and pops in order
    run: cy-run /home/learner/lab/program-structure-and-linkage/ring
    expect: |-
      size 3
      pop 10
      pop 20
  - name: the ring operations are correct, including overflow
    run: |
      cy-test /home/learner/lab/program-structure-and-linkage/ring <<'C'
      #include <cy/assert.h>
      #include "ring.h"

      CY_TEST(order) {
          ring *r = ring_new(4);
          ring_push(r, 1);
          ring_push(r, 2);
          ring_push(r, 3);
          CY_ASSERT_EQ(ring_size(r), 3);
          CY_ASSERT_EQ(ring_pop(r), 1);
          CY_ASSERT_EQ(ring_pop(r), 2);
          CY_ASSERT_EQ(ring_size(r), 1);
          ring_free(r);
      }
      CY_TEST(overflow) {
          ring *r = ring_new(3);
          ring_push(r, 10);
          ring_push(r, 20);
          ring_push(r, 30);
          ring_push(r, 40);   /* overwrites 10 */
          CY_ASSERT_EQ(ring_size(r), 3);
          CY_ASSERT_EQ(ring_pop(r), 20);
          ring_free(r);
      }
      C
    expect: ok
  - name: ring_free releases the array and the struct
    run: cy-mem /home/learner/lab/program-structure-and-linkage/ring
    expect: ok
solution: |
  cd /home/learner/lab/program-structure-and-linkage/ring
  cat > ring.c <<'C'
  #include <stdlib.h>
  #include "ring.h"

  struct ring {
      int *slots;
      int capacity;
      int head;
      int count;
  };

  ring *ring_new(int capacity) {
      ring *r = malloc(sizeof *r);
      if (!r) return nullptr;
      r->slots = malloc((size_t)capacity * sizeof *r->slots);
      r->capacity = capacity;
      r->head = 0;
      r->count = 0;
      return r;
  }

  void ring_push(ring *r, int value) {
      int tail = (r->head + r->count) % r->capacity;
      r->slots[tail] = value;
      if (r->count < r->capacity) r->count++;
      else r->head = (r->head + 1) % r->capacity;
  }

  int ring_pop(ring *r) {
      int v = r->slots[r->head];
      r->head = (r->head + 1) % r->capacity;
      r->count--;
      return v;
  }

  int ring_size(const ring *r) { return r->count; }

  void ring_free(ring *r) {
      if (r) free(r->slots);
      free(r);
  }
  C
  gcc main.c ring.c -o ring
  ./ring
```

````mistakes
Reach for a field from outside the implementation and the compiler stops you cold, because
the type is incomplete there:

```console
$ gcc -std=c23 -Wall -Wextra peek.c ring.c -o peek
peek.c: In function 'main':
peek.c:5:21: error: invalid use of incomplete typedef 'ring'
    5 |     printf("%d\n", r->count);
      |                     ^~
```

This error is not a nuisance; it is the whole feature working. The caller *cannot* grow a
dependency on `count`, so you are free to rename or remove it. If you find yourself wanting
a field outside `ring.c`, add a function to the interface that returns what you need
(`ring_size` is exactly that for `count`), rather than moving the struct into the header
and losing the boundary.
````
