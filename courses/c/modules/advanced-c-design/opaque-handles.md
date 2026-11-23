---
id: opaque-handles
title: "Opaque handles"
summary: "Take the opaque type from the linkage module to a full design: who allocates, how the caller can never look inside, and why a handle can be an index with a generation instead of a pointer."
minutes: 18
objectives:
  - "Design a handle API where the caller never sees layout and cannot misuse lifetime easily"
  - "Explain what the compiler refuses to do with an incomplete type, in both GCC and Clang"
  - "Build a generation-checked handle that turns use-after-close into a clean refusal"
sources:
  - title: "cppreference: Incomplete types"
    url: https://en.cppreference.com/w/c/language/type#Incomplete_types
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "AddressSanitizer"
    url: https://clang.llvm.org/docs/AddressSanitizer.html
resources:
  - title: "Handles are the better pointers (Andre Weissflog)"
    url: https://floooh.github.io/2018/06/17/handles-vs-pointers.html
    kind: article
    note: The generation-checked handle design this lesson builds, argued from a game engine's point of view.
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: Opaque types and the object lifetime rules they lean on.
---

You have already seen the mechanism: a header says `typedef struct ring ring;` and never
shows the fields. That is the easy half. The hard half is the design around it: who
creates the object, who destroys it, what happens when a caller holds on to it too long,
and what you promise about how big it is. Real libraries (`FILE`, SQLite's `sqlite3`,
OpenSSL's `SSL`) answer those questions in the same few ways, and this lesson names them.

## What the compiler refuses

An *incomplete type* is a type the compiler has seen named but not defined. A pointer
to one is fine, because every pointer has one size, but nearly nothing else is. The
header for a table of login sessions declares the type and a handle for it:

```c
typedef struct sessions sessions;                  /* opaque: fields live in session.c */
typedef struct { uint32_t slot, gen; } session_id; /* a handle is a value, not a pointer */

sessions   *sessions_new(void);
void        sessions_free(sessions *s);
session_id  session_open(sessions *s, const char *user);
const char *session_user(const sessions *s, session_id id);
bool        session_close(sessions *s, session_id id);
```

A caller that tries to cheat gets three different errors, because three things need the
definition: asking its size, reaching into it, and declaring one on the stack. GCC first:

```console
$ gcc -std=c23 -Wall -Wextra peek.c session.c -o peek
peek.c: In function 'main':
peek.c:6:28: error: invalid application of 'sizeof' to incomplete type 'sessions'
    6 |     printf("%zu\n", sizeof(sessions));
      |                            ^~~~~~~~
peek.c:7:21: error: invalid use of incomplete typedef 'sessions'
    7 |     printf("%d\n", s->slot[0].gen);
      |                     ^~
peek.c:8:14: error: storage size of 't' isn't known
    8 |     sessions t;
      |              ^
```

Clang reports the same three, and points back at the declaration that left the type
incomplete, which is the most useful part:

```console
$ clang -std=c23 -Wall -Wextra peek.c session.c -o peek
peek.c:6:21: error: invalid application of 'sizeof' to an incomplete type 'sessions' (aka 'struct sessions')
    6 |     printf("%zu\n", sizeof(sessions));
      |                     ^     ~~~~~~~~~~
./session.h:7:16: note: forward declaration of 'struct sessions'
    7 | typedef struct sessions sessions;                  /* opaque: fields live in session.c */
      |                ^
peek.c:7:21: error: incomplete definition of type 'sessions' (aka 'struct sessions')
    7 |     printf("%d\n", s->slot[0].gen);
      |                    ~^
```

The compiler is enforcing your boundary. The consequence worth designing around: since
the caller cannot say `sessions t;`, so *the library must allocate the object*, which is
why every opaque API has a constructor and a destructor, and why the caller holds a
pointer rather than a value. If you ever need callers to place the object themselves (in
a struct, on a stack), the escape hatch is to publish a size and let them supply storage:
that is what `pthread_mutex_t` does, and it makes the size part of the ABI, so you
give back what this lesson bought.

## Pointer handle, or index handle

The simplest handle is the pointer itself: `session *`. It is fast and it needs no table.
Its weakness is that it lets the caller keep a second copy after the object is gone:

```c
conn *a = conn_open("alice");
conn *saved = a;          /* a second copy of the handle, kept in a cache */
conn_close(a);
printf("%s\n", saved->user);
```

```console
$ gcc -std=c23 -g -fsanitize=address stale.c -o stale && ./stale 2>&1 | head -7
=================================================================
==192555==ERROR: AddressSanitizer: heap-use-after-free on address 0xfc1f897e0010 at pc 0xffff8a7b2ccc bp 0xffffd07813b0 sp 0xffffd0780b90
READ of size 2 at 0xfc1f897e0010 thread T0
    #0 0xffff8a7b2cc8 in puts ../../../../src/libsanitizer/sanitizer_common/sanitizer_common_interceptors.inc:1278
    #1 0xaaaae8440ba4 in main /home/learner/opaque/stale.c:19
```

Under the sanitizer this is caught. In production it silently reads freed memory, or
worse, memory that now belongs to a different `conn` the allocator handed out in the
meantime. The library cannot tell, because a freed pointer looks exactly like a live one.

An *index handle* fixes that by not handing out addresses. The library keeps its objects
in a table it owns, and the handle is a small value, a slot number and a *generation*
counter. Closing an object increments the slot's generation, so every handle issued
before the close no longer matches. Here is the core of `session.c`, which the header
never reveals:

```c
struct sessions {
    struct { char user[16]; uint32_t gen; bool used; } slot[NSLOTS];
};

static bool live(const sessions *s, session_id id) {
    return id.slot < NSLOTS && s->slot[id.slot].used && s->slot[id.slot].gen == id.gen;
}

bool session_close(sessions *s, session_id id) {
    if (!live(s, id)) return false;
    s->slot[id.slot].used = false;
    s->slot[id.slot].gen++;          /* every old id for this slot is now stale */
    memset(s->slot[id.slot].user, 0, sizeof s->slot[id.slot].user);
    return true;
}
```

Run a program that opens alice, closes her, opens bob (who reuses the same slot), then
tries the old handle:

```console
$ gcc -std=c23 -Wall -Wextra main.c session.c -o prog && ./prog
a = {slot 0, gen 1}: alice
b = {slot 0, gen 2}: bob
a again: (stale)
close a twice: refused
```

`b` took the slot `a` had, but its generation is 2, so `a`'s `{0, 1}` no longer matches and
the lookup says so. A pointer API could not have told the two apart. Closing twice is
refused instead of corrupting anything. Valgrind finds nothing to report on this program:
the table is one allocation, freed by `sessions_free`.

The costs are real. A lookup does a bounds check and a comparison where a pointer
dereference did none, the table has a fixed or growable capacity you must manage, and a
generation that wraps after four billion reuses of one slot could in theory match an old
handle. For files, sockets and sessions, which are touched far less often than a CPU can
count, those costs are noise. This is the same idea as file descriptors: an `int` you
cannot dereference, which the kernel can always validate.

## A checklist for a handle API

- *One way in and one way out.* A constructor, `_new`, `_open` or `_create`, and one
  destructor, which accepts a null handle the way `free` does.
- *Say who owns what.* If the library keeps the pointer you pass, a name or a buffer,
  the header must say whether it copies. `strncpy` into the object, as above, is the
  safest answer.
- *`const` on queries.* `session_user` takes `const sessions *`, which promises the
  caller that looking does not change anything.
- *Never return a pointer into the table.* `session_user` returns a `const char *`
  into a slot, and it is valid only until the next call that changes that
  session, or copy out.

```quiz
id: handle-incomplete
question: "Why can a caller of an opaque API write `sessions *s` but not `sessions t;`?"
options:
  - text: "A pointer to an incomplete type has a known size, but the object itself does not, so the compiler cannot reserve storage for it"
    correct: true
    why: "Every pointer is the same size, so a `sessions *` is fine. A `sessions` variable needs the struct's size and layout, which only session.c knows."
  - text: "Structs may only be created with `malloc` in C"
    why: "Ordinary structs live on the stack and in statics all the time. Only an incomplete one cannot."
  - text: "The typedef makes the type `const`"
    why: "A typedef adds no qualifiers. The issue is that the definition is missing, not that it is constant."
  - text: "The compiler allows it but the linker rejects it"
    why: "It is a compile error (`storage size of 't' isn't known`), long before the linker runs."
explain: "The pointer is representable, and the object is not. That is why opaque APIs hand out pointers or handle values from a constructor the library controls."
```

```quiz
id: handle-trace
question: "With the session table above: `a = open(\"alice\")` gives {slot 0, gen 1}. Then `close(a)`, then `b = open(\"bob\")`. What does `session_user(s, a)` return, and what is `b`?"
options:
  - text: "NULL (stale), and b is {slot 0, gen 2}"
    correct: true
    why: "Closing bumped slot 0's generation to 2. bob reuses the slot with gen 2, and a's gen 1 no longer matches."
  - text: "\"bob\", and b is {slot 0, gen 2}"
    why: "A pointer handle would show bob. The generation check is exactly what prevents it here."
  - text: "\"alice\", because close only marks the slot unused"
    why: "close also bumps the generation and clears the name, so a stale lookup is refused."
  - text: "Undefined behavior, since a refers to freed storage"
    why: "Nothing was freed: the table's storage lives until sessions_free. The lookup is a plain comparison."
explain: "The slot is reused but the generation is not, so the old handle fails the match and the lookup reports a stale handle. No undefined behavior is involved."
```

## Build a generation-checked table

```task
id: ticket-table
title: Issue and redeem tickets
goal: |
  In `~/lab/advanced-c-design/tickets`, the table is opaque and `tickets_new` and
  `tickets_free` are written. Implement the two stubs in `tickets.c`:

  - `ticket_issue` takes a free slot, stores the value, and returns `{slot, gen}` using
    the slot's current generation. A full table (4 slots) returns `{0, 0}`.
  - `ticket_redeem` succeeds only for a ticket whose slot is in use and whose generation
    matches. It writes the value to `*out`, retires the slot and increments its
    generation. Anything else, including `{0,0}` and a ticket already redeemed, returns
    false.

  The hidden tests include reusing a slot and redeeming the old ticket.
hints:
  - "A slot's generation starts at 1 in `tickets_new`, so `{0, 0}` can never match."
  - "Use the same `live` test in `ticket_redeem` that the lesson used in `session_close`."
  - "Increment the generation on redeem, not on issue."
folder: /home/learner/lab/advanced-c-design/tickets
setup: |
  @include shared/tickets.sh
  prepare_tickets
checks:
  - name: the library builds without warnings
    run: cy-build /home/learner/lab/advanced-c-design/tickets
    expect: ok
  - name: tickets are issued, redeemed once, and stale ones are refused
    run: |
      cy-test /home/learner/lab/advanced-c-design/tickets <<'T'
      #include <cy/assert.h>
      #include "tickets.h"
      CY_TEST(issue_and_redeem) {
          tickets *t = tickets_new();
          ticket_id a = ticket_issue(t, 11);
          ticket_id b = ticket_issue(t, 22);
          int v = 0;
          CY_ASSERT(a.gen != 0 && b.gen != 0);
          CY_ASSERT(a.slot != b.slot);
          CY_ASSERT(ticket_redeem(t, b, &v));
          CY_ASSERT_EQ(v, 22);
          CY_ASSERT(ticket_redeem(t, a, &v));
          CY_ASSERT_EQ(v, 11);
          tickets_free(t);
      }
      CY_TEST(second_redeem_is_refused) {
          tickets *t = tickets_new();
          ticket_id a = ticket_issue(t, 5);
          int v = 0;
          CY_ASSERT(ticket_redeem(t, a, &v));
          CY_ASSERT(!ticket_redeem(t, a, &v));
          tickets_free(t);
      }
      CY_TEST(a_reused_slot_does_not_honor_the_old_ticket) {
          tickets *t = tickets_new();
          ticket_id a = ticket_issue(t, 1);
          int v = 0;
          CY_ASSERT(ticket_redeem(t, a, &v));
          ticket_id b = ticket_issue(t, 2);
          CY_ASSERT_EQ(b.slot, a.slot);
          CY_ASSERT(b.gen != a.gen);
          CY_ASSERT(!ticket_redeem(t, a, &v));
          CY_ASSERT(ticket_redeem(t, b, &v));
          CY_ASSERT_EQ(v, 2);
          tickets_free(t);
      }
      CY_TEST(full_table_and_invalid_ids) {
          tickets *t = tickets_new();
          ticket_id ids[4];
          for (int i = 0; i < 4; i++) ids[i] = ticket_issue(t, i);
          ticket_id none = ticket_issue(t, 99);
          CY_ASSERT_EQ(none.gen, 0);
          int v = 0;
          CY_ASSERT(!ticket_redeem(t, none, &v));
          CY_ASSERT(!ticket_redeem(t, (ticket_id){ 200, 1 }, &v));
          tickets_free(t);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/advanced-c-design/tickets
  cat > tickets.c <<'C'
  #include "tickets.h"

  #include <stdlib.h>

  #define NSLOTS 4

  struct tickets {
      struct { int value; uint32_t gen; bool used; } slot[NSLOTS];
  };

  tickets *tickets_new(void) {
      tickets *t = calloc(1, sizeof *t);
      if (t)
          for (int i = 0; i < NSLOTS; i++) t->slot[i].gen = 1;
      return t;
  }

  void tickets_free(tickets *t) { free(t); }

  ticket_id ticket_issue(tickets *t, int value) {
      for (uint32_t i = 0; i < NSLOTS; i++) {
          if (!t->slot[i].used) {
              t->slot[i].used = true;
              t->slot[i].value = value;
              return (ticket_id){ i, t->slot[i].gen };
          }
      }
      return (ticket_id){ 0, 0 };
  }

  bool ticket_redeem(tickets *t, ticket_id id, int *out) {
      if (id.slot >= NSLOTS || !t->slot[id.slot].used || t->slot[id.slot].gen != id.gen)
          return false;
      *out = t->slot[id.slot].value;
      t->slot[id.slot].used = false;
      t->slot[id.slot].gen++;
      return true;
  }
  C
  cy-run .
```

````mistakes
Handing out a pointer into the table and then letting the table move. A growable table
that `realloc`s its slots invalidates every pointer it ever returned, and the caller has
no way to know. The safe shape is the one in this lesson: return a handle value, never an
address of an element, and look the element up on each call.

The other classic is a header that leaks the layout and an `.c` file that changes it:

```console
$ gcc -std=c23 -Wall -Wextra peek.c session.c -o peek
peek.c:7:21: error: invalid use of incomplete typedef 'sessions'
    7 |     printf("%d\n", s->slot[0].gen);
      |                     ^~
```

If you see this error in someone else's code, they have not made a mistake: the boundary
works. The fix is to call a function the library exposes, or to ask for one.
````
