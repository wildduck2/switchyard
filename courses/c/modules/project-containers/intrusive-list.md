---
id: intrusive-list
title: "An intrusive list"
summary: "Link elements through a node embedded inside them, so the list allocates nothing of its own, and recover the element from its node with container_of."
minutes: 18
objectives:
  - Embed the list link inside the element, so the list owns no memory
  - Splice and unsplice nodes in a circular list with a sentinel, with no special cases
  - Recover the enclosing element from a node with container_of and offsetof
sources:
  - title: "cppreference: offsetof"
    url: https://en.cppreference.com/w/c/types/offsetof
  - title: "Modern C, 3rd edition: Pointers and structures"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: struct and member access"
    url: https://en.cppreference.com/w/c/language/struct
resources:
  - title: "The Linux kernel linked list"
    url: https://www.kernel.org/doc/html/latest/core-api/kernel-api.html#list-management-functions
    kind: reference
    note: The intrusive list this lesson builds is the pattern the kernel's list.h uses everywhere.
---

Every container so far has owned the memory for what it holds: the vector copies elements into
its block, the map `strdup`s its keys. An **intrusive list** is the opposite idea, and it is how
operating-system kernels keep track of their objects. The list stores nothing. Instead, each
element that wants to be on the list carries a small **link** node *inside* itself, and the list
is just those links spliced together. No allocation happens to put an element on the list, an
element can be on several lists at once through several links, and removing it is a pointer
update with nothing to free. The trick that makes it work is recovering the element from a bare
link, which C does with `offsetof`.

## The link lives in the element

A job that wants to sit in a work queue embeds a `list_node`:

```c
typedef struct {
    int         id;
    const char *verb;
    list_node   link;     /* the list link lives inside the job */
} job;
```

The list itself is a **sentinel**: one `list_node` that is not inside any element and stands for
both ends of the list. The list is **circular**, so the sentinel's `next` is the first element's
link and its `prev` is the last, and an empty list is a sentinel pointing at itself.

```text
list.sentinel <------------------------------.
   next -> [job1.link] -> [job2.link] -> [job3.link] -.
   prev <--------------------------------------------'
(an empty list: sentinel.next and sentinel.prev both point at the sentinel)
```

The payoff of the circular sentinel is that splicing has no special cases. Pushing to the back
links a node in just before the sentinel, whether the list is empty or long:

```c
void list_push_back(list *l, list_node *n) {
    list_node *tail = l->sentinel.prev;
    n->prev = tail;
    n->next = &l->sentinel;
    tail->next = n;
    l->sentinel.prev = n;
}

void list_remove(list_node *n) {
    n->prev->next = n->next;
    n->next->prev = n->prev;
    n->prev = n->next = nullptr;
}
```

`list_remove` patches the two neighbors to point past `n` and needs no reference to the list
head at all, because every node knows its own neighbors. That is why an element can remove
itself in constant time from wherever it is.

## From a node back to its element

Walking the list gives you `list_node` pointers, but the data you want is the `job` around each
one. `container_of` performs that step: given a pointer to a member, the type of the whole
struct, and the member's name, it subtracts the member's offset to find the start of the struct.

```c
#define container_of(ptr, type, member) \
    ((type *)((unsigned char *)(ptr) - offsetof(type, member))
```

`offsetof(type, member)` is how many bytes into the struct the member sits. If `link` is 16
bytes into a `job`, then a `job`'s address is its `link`'s address minus 16. The cast to
`unsigned char *` makes that subtraction count in bytes. Pop each link and recover its job:

```console
$ cy-run /home/learner/lab/project-containers/containers
offsetof(job, link) = 16
queue: #1:fetch #2:parse #3:store
empty now? yes
```

The three jobs lived in a stack array; the list held only their links, and `container_of` turned
each popped link back into the job that owns it. The valgrind check on this container reports no
allocation at all, because the list never made any.

```quiz
id: intrusive-no-alloc
question: What makes a list "intrusive," and what does the list itself allocate?
options:
  - text: The link node is embedded inside each element, so the list stores only spliced links and allocates nothing of its own.
    correct: true
    why: "Intrusive means the link lives in the element; the list is just those links joined, with no per-node allocation."
  - text: The list copies each element into a node it allocates, like the vector copies into its block.
    why: That is a node-owning list; an intrusive list stores no copies and allocates nothing.
  - text: The list allocates one node per element but frees them automatically.
    why: An intrusive list allocates no nodes at all; the links are already inside the elements.
  - text: Intrusive means the list may modify the elements' data fields.
    why: It only uses the embedded link; the term refers to where the link lives, not to touching other fields.
explain: "An intrusive list threads a link node that lives inside each element. The list owns no memory: putting an element on it is a splice, and taking it off frees nothing."
```

```quiz
id: container-of-trace
question: "A node pointer `n` points at the `link` member of a `job`, and `offsetof(job, link)` is 16. How does `container_of(n, job, link)` find the job?"
options:
  - text: It subtracts 16 bytes from `n`'s address, giving the address of the enclosing `job`.
    correct: true
    why: "The member sits 16 bytes into the struct, so the struct starts 16 bytes before the member."
  - text: It adds 16 bytes to `n`'s address.
    why: The member is *after* the struct's start, so the struct is found by subtracting the offset, not adding it.
  - text: It reads a pointer stored just before `n` that points at the job.
    why: No back-pointer is stored; the address is computed purely from the offset.
  - text: It searches the list for a job whose `link` equals `n`.
    why: No search happens; `container_of` is constant-time pointer arithmetic using `offsetof`.
explain: "`container_of` subtracts the member's offset from the member's address. If `link` is 16 bytes into a `job`, the `job` begins 16 bytes before `n`."
```

## Build the intrusive list

```task
id: implement-list
title: Implement init, push, pop and remove
goal: |
  In `~/lab/project-containers/containers`, `list.c` has every function stubbed. Implement the
  circular, sentinel-based list:

  - `list_init`: make the sentinel's `next` and `prev` both point at the sentinel.
  - `list_push_back` / `list_push_front`: splice a node in just before / just after the sentinel.
  - `list_remove`: patch the node's two neighbors to skip it, then clear its links.
  - `list_pop_front`: return `nullptr` if empty, else remove and return the first node.
  - `list_empty`: true when the sentinel's `next` is the sentinel itself.

  The list allocates nothing; the hidden tests put stack elements on it, walk them with
  `container_of`, remove from the middle, and run under the sanitizers.
hints:
  - "An empty list is `sentinel.next == &l->sentinel`; both `list_empty` and `list_pop_front` lean on that."
  - "`list_push_back` links before the sentinel: `tail = sentinel.prev; n between tail and sentinel`."
  - "Have `list_pop_front` call `list_remove` so the splice logic lives in one place."
folder: /home/learner/lab/project-containers/containers
setup: |
  @include shared/list.sh
  prepare_list
checks:
  - name: the library still builds clean
    run: cy-build /home/learner/lab/project-containers/containers
    expect: ok
  - name: order, container_of, and middle removal all work
    run: |
      cy-test /home/learner/lab/project-containers/containers <<'T'
      #include <cy/assert.h>
      #include <stddef.h>
      #include "containers.h"
      typedef struct { int v; list_node link; } item;
      CY_TEST(order_front_and_back) {
          list l; list_init(&l);
          CY_ASSERT(list_empty(&l));
          item a = {.v = 1}, b = {.v = 2}, c = {.v = 3};
          list_push_back(&l, &a.link);
          list_push_back(&l, &b.link);
          list_push_front(&l, &c.link);     /* c, a, b */
          int seen[3]; int n = 0;
          for (list_node *nd = list_pop_front(&l); nd; nd = list_pop_front(&l))
              seen[n++] = container_of(nd, item, link)->v;
          CY_ASSERT_EQ(n, 3);
          CY_ASSERT_EQ(seen[0], 3);
          CY_ASSERT_EQ(seen[1], 1);
          CY_ASSERT_EQ(seen[2], 2);
          CY_ASSERT(list_empty(&l));
      }
      CY_TEST(remove_from_the_middle) {
          list l; list_init(&l);
          item a = {.v = 10}, b = {.v = 20}, c = {.v = 30};
          list_push_back(&l, &a.link);
          list_push_back(&l, &b.link);
          list_push_back(&l, &c.link);
          list_remove(&b.link);             /* take the middle out */
          CY_ASSERT_EQ(container_of(list_pop_front(&l), item, link)->v, 10);
          CY_ASSERT_EQ(container_of(list_pop_front(&l), item, link)->v, 30);
          CY_ASSERT(list_empty(&l));
      }
      T
    expect: ok
  - name: the list allocates nothing, clean under valgrind
    run: cy-mem /home/learner/lab/project-containers/containers
    expect: ok
solution: |
  cd /home/learner/lab/project-containers/containers
  cat > list.c <<'C'
  #include "containers.h"

  void list_init(list *l) {
      l->sentinel.next = &l->sentinel;
      l->sentinel.prev = &l->sentinel;
  }

  void list_push_back(list *l, list_node *n) {
      list_node *tail = l->sentinel.prev;
      n->prev = tail;
      n->next = &l->sentinel;
      tail->next = n;
      l->sentinel.prev = n;
  }

  void list_push_front(list *l, list_node *n) {
      list_node *head = l->sentinel.next;
      n->prev = &l->sentinel;
      n->next = head;
      head->prev = n;
      l->sentinel.next = n;
  }

  void list_remove(list_node *n) {
      n->prev->next = n->next;
      n->next->prev = n->prev;
      n->prev = n->next = nullptr;
  }

  list_node *list_pop_front(list *l) {
      if (list_empty(l)) return nullptr;
      list_node *n = l->sentinel.next;
      list_remove(n);
      return n;
  }

  bool list_empty(const list *l) {
      return l->sentinel.next == &l->sentinel;
  }
  C
  cy-build .
```

````mistakes
Because the list owns nothing, freeing is the caller's job, and the intrusive design makes one
mistake easy: freeing an element while still holding its node to walk from. Here a loop frees
each job but then reads the freed node's `next`:

```console
==24424==ERROR: AddressSanitizer: heap-use-after-free on address 0x7bad7b3e0050 ...
READ of size 8 at 0x7bad7b3e0050 thread T0
    #0 0x562568ac3001 in main /home/learner/lab/.../lt.c:7

0x7bad7b3e0050 is located 16 bytes inside of 24-byte region ...
freed by thread T0 here:
    #1 0x562568ac3022 in main /home/learner/lab/.../lt.c:7
```

"16 bytes inside a 24-byte region" is the `next` field, read out of a job that was already
freed, and 16 is exactly the `offsetof(job, link)` plus the link's own `next` offset. The fix is
to read the next pointer *before* freeing the element, the same discipline `arena_free` uses:
save `next`, then free, then advance. The link is part of the element, so freeing the element
frees the link.
````
