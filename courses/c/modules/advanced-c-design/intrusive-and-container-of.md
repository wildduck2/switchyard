---
id: intrusive-and-container-of
title: "Intrusive structures"
summary: "Put the list links inside the object, so one connection can sit on several lists at once with no allocation, and make container_of reject the wrong pointer type at compile time."
minutes: 18
objectives:
  - "Place an object on two intrusive lists at once and unlink it from one in constant time"
  - "Write a container_of that makes the compiler check the pointer's type"
  - "Name what a type check cannot catch, and the invariants an intrusive design needs"
sources:
  - title: "cppreference: offsetof"
    url: https://en.cppreference.com/w/c/types/offsetof
  - title: "cppreference: typeof"
    url: https://en.cppreference.com/w/c/language/typeof
  - title: "Modern C, 3rd edition: Pointers and structures"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "Linux kernel: basic C library functions, list management"
    url: https://www.kernel.org/doc/html/latest/core-api/kernel-api.html#list-management-functions
    kind: reference
    note: The kernel's list_head and container_of, the design this lesson reproduces in small.
  - title: "Linux kernel source: include/linux/container_of.h"
    url: https://github.com/torvalds/linux/blob/master/include/linux/container_of.h
    kind: reference
    note: The production version of the macro, with its type check.
---

The container module built an intrusive list and showed the trick: the link lives inside
the element, and `container_of` turns a link back into the element that owns it. That
lesson used one list. The reason kernels and servers use the pattern is what happens
with two: the same object can be a member of several collections *at once*, and joining
or leaving any of them costs a few pointer writes and no allocation. This lesson uses
that to build a connection pool, hardens `container_of` so the compiler checks it, and
lists what the design asks of you in return.

## One object, several lists

A pool keeps every connection it has ever opened, and, separately, the ones nobody is
using right now. With an allocating list you would store each `conn *` twice in two
nodes you malloc and must free. Intrusive, the connection carries both links:

```c
typedef struct {
    int         id;
    const char *peer;
    node        all;      /* on the list of every connection */
    node        idle;     /* on the list of idle ones, when it is */
} conn;
```

```text
          all list                           idle list
 head -> [#1.all] -> [#2.all] -> [#3.all]    head -> [#1.idle] -> [#3.idle]
          |            |           |                  |            |
        conn #1      conn #2     conn #3             (same two objects, reached
        (48 bytes, both links inside)                 through their idle links)
```

Each `node` is two pointers, `next` and `prev`, in a circular list with a sentinel `head`
that is not inside any element, so an empty list is a head pointing at itself and
nothing has a special case. Here is a program that registers three connections, marks
two idle, then takes one off the idle list:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog && ./prog
sizeof(conn) = 48, all at 16, idle at 32
all : #1(10.0.0.1) #2(10.0.0.2) #3(10.0.0.3)
idle: #1(10.0.0.1) #3(10.0.0.3)
idle: #3(10.0.0.3)
all : #1(10.0.0.1) #2(10.0.0.2) #3(10.0.0.3)
```

The `conn` is 48 bytes: 8 for `id` (4 plus 4 of padding), 8 for the `peer` pointer, 16 per
node. The `all` link sits 16 bytes in and `idle` 32 bytes in, which is exactly what
`offsetof` returns, and exactly what `container_of` subtracts. Removing connection #1
from the idle list was `list_remove(&pool[0].idle)`, one call with no list argument and no
search: because every node knows its neighbours, a node can unlink itself from whichever
list it is on. It stayed on `all`, untouched. The three connections live in a stack
array, so this program allocates nothing at all.

## A container_of the compiler checks

The classic macro subtracts the member's offset and casts:

```c
#define container_of(ptr, type, member) \
    ((type *)((char *)(ptr) - offsetof(type, member)))
```

The cast to `char *` makes that a byte subtraction, and the cast to `type *` accepts
anything. Pass it a pointer that is not a `node` at all and it builds a nonsense pointer
without a word. The kernel's version adds a type check, and so can yours using `typeof`
(standard from C23):

```c
#define container_of(ptr, type, member) \
    ((type *)((char *)(1 ? (ptr) : (typeof(((type *)nullptr)->member) *)nullptr) \
              - offsetof(type, member)))
```

The odd conditional `1 ? a : b` always picks `a`, since the condition is the constant 1.
Its purpose is the rule for `?:`: both arms must have compatible
pointer types, so naming `typeof(member) *` as the second arm forces the compiler to
compare `ptr`'s type to the member's. The `nullptr` cast is never dereferenced, because
`typeof` and `offsetof` only look at types. Pass an `int *` where a `node *` belongs:

```console
$ gcc -std=c23 -Wall -Wextra wrong.c -o w
In file included from wrong.c:2:
wrong.c: In function 'main':
ilist.h:35:34: error: pointer type mismatch in conditional expression [-Wincompatible-pointer-types]
   35 |     ((type *)((char *)(1 ? (ptr) : (typeof(((type *)nullptr)->member) *)nullptr) \
      |                                  ^
wrong.c:8:15: note: in expansion of macro 'container_of'
    8 |     conn *p = container_of(&unrelated, conn, all);
      |               ^~~~~~~~~~~~
```

GCC 15 makes that an error. Clang reports it as a warning, with the same words in its
own order, and the note chain points at the macro's definition:

```console
$ clang -std=c23 -Wall -Wextra wrong.c -o w
wrong.c:8:15: warning: pointer type mismatch ('int *' and 'typeof (((conn *)nullptr)->all) *' (aka 'struct node *')) [-Wpointer-type-mismatch]
    8 |     conn *p = container_of(&unrelated, conn, all);
      |               ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
./ilist.h:35:26: note: expanded from macro 'container_of'
```

## What the type check cannot see

Both of `conn`'s links are `node`, so the compiler has no way to tell `all` from `idle`.
Name the wrong member and the types agree:

```c
list_for_each(n, &idle) {
    conn *c = container_of(n, conn, all);     /* n is an idle link, not an all link */
    printf("%d\n", c->id);
}
```

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined mix.c -o mix && ./mix
0
```

The program should print 2. It subtracted the offset of `all` from the address of an
`idle` link, landed 16 bytes into the real connection, and read the bytes of that
connection's `all.next` pointer as `id`. Neither warnings nor sanitizers complained,
because the address is still inside a live object. The usual defence is naming: call the
members after the list they belong to, and write a tiny wrapper per list, such as
`conn_of_idle(n)`, so the member name is written once.

## What the design asks of you

An intrusive structure removes allocation and indirection, and moves four rules from the
library into your code:

- **The element owns its lifetime, not the list.** The list never frees anything. Free a
  `conn` while it is still linked and the neighbours point at freed memory. Unlink it from
  every list first.
- **Unlinked nodes are marked.** `list_remove` sets `next` and `prev` to `nullptr`, so
  "is this connection idle?" is `c->idle.next != nullptr`. Without that mark, a double
  unlink corrupts the list silently.
- **A link is on one list at a time.** Putting an already linked node on a second list
  breaks the first. Two lists need two links, which is why `conn` has two.
- **Offsets are fixed at compile time.** The links are plain struct members, so the
  design is exactly as fast as pointer arithmetic: no allocation, no extra cache line
  for a node, and nothing to chase between a list entry and its object.

```quiz
id: intrusive-two-lists
question: "A `conn` has both an `all` link and an `idle` link, and sits on both lists. What does removing it from the idle list cost?"
options:
  - text: "Four pointer writes, no allocation, no search, and it stays on the all list"
    correct: true
    why: "list_remove patches the two idle neighbours using the node's own links. The all links are separate members, untouched."
  - text: "A walk of the idle list to find the node, then a free of the node"
    why: "An intrusive list has no separately allocated nodes to free, and the node knows its neighbours, so no search is needed."
  - text: "Removing it from every list the connection is on"
    why: "Each link is independent. Leaving one list says nothing to the others."
  - text: "It is not allowed: a struct may carry only one link"
    why: "A struct may carry any number of links, one per list it can join."
explain: "The links are separate struct members, so removing the idle one is four pointer assignments on a node that already knows its neighbours."
```

```quiz
id: container-of-wrong
question: "`n` points at the `idle` link of connection #2, and the code says `container_of(n, conn, all)`, where both links are `node`. What happens?"
options:
  - text: "It compiles cleanly and yields a pointer 16 bytes into the real connection; reading `->id` returns whatever bytes are there, not 2"
    correct: true
    why: "The type check passes because both members are nodes. The result is a wrong address inside a live object, so no sanitizer flags it either."
  - text: "The type check rejects it at compile time"
    why: "It checks that the pointer's type matches the member's type, and both are node, so it passes."
  - text: "It returns the right connection, because the compiler resolves the member by address"
    why: "container_of only subtracts the offset you name. It cannot know which link n really is."
  - text: "It is a compile error because `all` is not `idle`"
    why: "Members are only compared by type, never by name."
explain: "A type check protects against the wrong kind of pointer. Choosing the wrong link of the right kind is a logic error the compiler cannot see."
```

## Build the pool

```task
id: conn-pool
title: Two lists, no allocation
goal: |
  In `~/lab/advanced-c-design/pool`, `ilist.h` (with the checked `container_of`) and
  `pool.h` are written, and every function in `pool.c` is a stub. Implement them with
  the two intrusive lists, with no allocation:

  - `pool_init` initializes both lists.
  - `pool_add` puts the connection on `all` and `idle`.
  - `pool_acquire` removes the **first** idle connection from the idle list and returns
    it, or `nullptr` if none is idle. It stays on `all`.
  - `pool_release` puts the connection at the **end** of the idle list. If it is already
    idle (its `idle.next` is not null) it does nothing.
  - `pool_count` is the number on `all`, `pool_idle_count` the number idle.
hints:
  - "`pool_acquire`: take `p->idle.head.next`, check `list_empty` first, then `container_of(n, conn, idle)`."
  - "Count a list with `list_for_each`; there is no stored length."
  - "A fresh `conn` has zeroed links, so `c->idle.next == nullptr` means not idle."
folder: /home/learner/lab/advanced-c-design/pool
setup: |
  @include shared/pool.sh
  prepare_pool
checks:
  - name: it builds without warnings
    run: cy-build /home/learner/lab/advanced-c-design/pool
    expect: ok
  - name: acquire and release follow first-in, first-out order
    run: |
      cy-test /home/learner/lab/advanced-c-design/pool <<'T'
      #include <cy/assert.h>
      #include "pool.h"
      CY_TEST(add_and_acquire) {
          conn cs[3] = { { .id = 1 }, { .id = 2 }, { .id = 3 } };
          pool p;
          pool_init(&p);
          CY_ASSERT(pool_acquire(&p) == NULL);
          for (int i = 0; i < 3; i++) pool_add(&p, &cs[i]);
          CY_ASSERT_EQ(pool_count(&p), 3);
          CY_ASSERT_EQ(pool_idle_count(&p), 3);
          conn *a = pool_acquire(&p);
          CY_ASSERT(a == &cs[0]);
          CY_ASSERT_EQ(pool_idle_count(&p), 2);
          CY_ASSERT_EQ(pool_count(&p), 3);
      }
      CY_TEST(release_goes_to_the_back) {
          conn cs[3] = { { .id = 1 }, { .id = 2 }, { .id = 3 } };
          pool p;
          pool_init(&p);
          for (int i = 0; i < 3; i++) pool_add(&p, &cs[i]);
          conn *a = pool_acquire(&p);
          pool_release(&p, a);
          CY_ASSERT(pool_acquire(&p) == &cs[1]);
          CY_ASSERT(pool_acquire(&p) == &cs[2]);
          CY_ASSERT(pool_acquire(&p) == &cs[0]);
          CY_ASSERT(pool_acquire(&p) == NULL);
      }
      CY_TEST(a_double_release_is_ignored) {
          conn cs[2] = { { .id = 1 }, { .id = 2 } };
          pool p;
          pool_init(&p);
          pool_add(&p, &cs[0]);
          pool_add(&p, &cs[1]);
          conn *a = pool_acquire(&p);
          pool_release(&p, a);
          pool_release(&p, a);
          CY_ASSERT_EQ(pool_idle_count(&p), 2);
          pool_release(&p, &cs[1]);
          CY_ASSERT_EQ(pool_idle_count(&p), 2);
      }
      T
    expect: ok
  - name: the demo program acquires the first connection
    run: cy-run /home/learner/lab/advanced-c-design/pool
    expect: "acquired #1, 2 of 3 idle"
solution: |
  cd /home/learner/lab/advanced-c-design/pool
  cat > pool.c <<'C'
  #include "pool.h"

  void pool_init(pool *p) {
      list_init(&p->all);
      list_init(&p->idle);
  }

  void pool_add(pool *p, conn *c) {
      list_push_back(&p->all, &c->all);
      list_push_back(&p->idle, &c->idle);
  }

  conn *pool_acquire(pool *p) {
      if (list_empty(&p->idle)) return nullptr;
      node *n = p->idle.head.next;
      list_remove(n);
      return container_of(n, conn, idle);
  }

  void pool_release(pool *p, conn *c) {
      if (c->idle.next) return;
      list_push_back(&p->idle, &c->idle);
  }

  size_t pool_count(const pool *p) {
      size_t n = 0;
      list_for_each(it, &p->all) n++;
      return n;
  }

  size_t pool_idle_count(const pool *p) {
      size_t n = 0;
      list_for_each(it, &p->idle) n++;
      return n;
  }
  C
  cy-run .
```

````mistakes
The check the type system cannot do for you is that a node is on the list you think it
is. Passing the wrong pointer type is a compile-time error with both compilers, as above.
The mistake that gets through is `container_of(n, conn, all)` on an idle link:

```console
$ gcc -std=c23 -Wall -Wextra -g -fsanitize=address,undefined mix.c -o mix && ./mix
0
```

No sanitizer and no warning, only a wrong answer. Cure it by structure: one small
function per list (`conn_of_idle`, `conn_of_all`), each the only place that names its
member.
````
