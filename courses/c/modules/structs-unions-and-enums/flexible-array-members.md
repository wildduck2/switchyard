---
id: flexible-array-members
title: Flexible array members
summary: Give a struct a variable-length tail with a flexible array member, and hold the header and its tail in one block of memory.
minutes: 15
objectives:
  - Declare a flexible array member and know where it must appear
  - Size and allocate a struct plus its tail in one request
  - Say why one block beats a struct that holds a separate pointer
sources:
  - title: "cppreference: Struct declaration (flexible array member)"
    url: https://en.cppreference.com/w/c/language/struct
  - title: "Effective C, 2nd edition (Seacord)"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "Modern C, 3rd edition: Aggregate data types"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "N3220 (C23 working draft): 6.7.3.2 on the flexible array member"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
    kind: spec
    note: The paragraph that defines the incomplete trailing array and its rules.
---

A length-prefixed message has a small fixed header, such as a type and a length,
followed by a run of bytes whose count is known only at run time. You could put a
`size_t len` and an `unsigned char *data` pointer in a struct and allocate the bytes
separately, but then every message takes two allocations, two frees and two cache
misses to read. C has a better fit. A struct can end in an array with no size, a
*flexible array member*, and you allocate the header and its tail together in one
block. This lesson shows the one allocation this module needs, and the heap it relies
on gets a module of its own next.

## A struct that ends in a tail

Write the array last, with empty brackets and no size:

```c
#include <stdio.h>
#include <stdlib.h>
#include <stddef.h>

// A length-prefixed message: a fixed header then its bytes, in one block.
struct message {
    int    topic;
    size_t len;
    unsigned char data[];   // flexible array member, no size here
};

int main(void) {
    const char *body = "PUBLISH";
    size_t n = 7;

    struct message *m = malloc(sizeof *m + n);   // header + n tail bytes, one call
    if (!m) return 1;
    m->topic = 42;
    m->len = n;
    for (size_t i = 0; i < n; i++) m->data[i] = (unsigned char)body[i];

    printf("sizeof(struct message) = %zu\n", sizeof(struct message));
    printf("offsetof(data)         = %zu\n", offsetof(struct message, data));
    printf("topic=%d body=%.*s\n", m->topic, (int)m->len, m->data);

    free(m);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra message.c -o message
$ ./message
sizeof(struct message) = 16
offsetof(data)         = 16
topic=42 body=PUBLISH
```

The flexible array member `data[]` contributes nothing to `sizeof(struct message)`,
which is 16, the size of the header alone with its padding. `offsetof(data)` is also
16, so the tail begins exactly where the header ends. The member is a named handle on
whatever bytes follow the header in memory, and the struct type itself neither knows
nor reserves how many there are.

## Allocating the one block

Because the struct's `sizeof` leaves out the tail, you ask for the header plus the tail
yourself, with `malloc(sizeof *m + n)`. The `sizeof *m` is the 16-byte header, and
since `*m` is the struct `m` points to, the size follows the type even if you change it.
The `+ n` is the room for `n` tail bytes. One call returns one block. `m->data[i]` then
indexes into the part past the header, and `m->topic` and `m->len` live in the header
in front of it. One `free(m)` releases all of it, because it is all one allocation:

```text
one malloc returns one block:

offset 0           16                    16 + n
  +----------------+----------------------+
  |     header     |   data[] tail bytes  |
  | topic | len    |  (len bytes)         |
  +----------------+----------------------+
   sizeof *m = 16        n bytes
```

Compare the alternative, a struct with `unsigned char *data` pointing at a second
allocation. That works, but it costs two `malloc` calls and two `free` calls, it leaks
the tail if you free the header and forget the tail, and it puts the header and its
bytes in different places in memory. The flexible array member keeps a message to one
allocation and one contiguous span, which is why serializers, string builders and
packet buffers use it.

```note
This is the one lesson in the module that allocates on the heap, because a flexible
array member has nothing to point at without it. `malloc` reserves a block and `free`
returns it. A whole module on the heap, on what can go wrong and on the tools that
catch it, comes next. Everywhere else, prefer a struct on the stack or a compound
literal.
```

## Where it may appear

A flexible array member comes with rules the compiler enforces. It must be the last
member, and the struct must have at least one member before it, so that the tail has a
fixed header to sit behind. A struct with a flexible array member cannot be an element
of an array, because the compiler would not know the stride, and you cannot initialize
the tail in a brace initializer, because its size is not part of the type. You fill the
tail after allocating, as the example did with its loop.

## Check yourself

```quiz
id: fam-sizeof
question: "For `struct message { int topic; size_t len; unsigned char data[]; };`, what does `sizeof(struct message)` include?"
options:
  - text: "Only the header, meaning `topic`, `len` and padding, because the flexible array member adds nothing."
    correct: true
    why: "The tail has no size in the type, so `sizeof` measures the header alone."
  - text: "The header plus one byte for `data`."
    why: "An empty-bracket array contributes zero to the type's size, not one byte."
  - text: "The header plus whatever you last passed to `malloc`."
    why: "`sizeof` is a compile-time property of the type, so it cannot know a run-time allocation."
  - text: "It does not compile, because `data` has no size."
    why: "An unsized trailing array is what a flexible array member is, and it is allowed as the last member."
explain: "A flexible array member has no size in the type. `sizeof` gives the header size, and you add the tail's bytes yourself when allocating."
```

```quiz
id: fam-alloc
question: "To hold a `struct message` whose tail is `n` bytes, which allocation is right?"
options:
  - text: "`malloc(sizeof *m + n)`"
    correct: true
    why: "The header size plus `n` tail bytes, in one block, is exactly the room needed."
  - text: "`malloc(sizeof *m)`"
    why: "That reserves only the header, so writing to `data[0..n)` would run off the end of the block."
  - text: "`malloc(n)`"
    why: "That leaves no room for `topic` and `len`, and the header needs its bytes too."
  - text: "`malloc(sizeof *m * n)`"
    why: "That multiplies the header size by `n`, far more than needed, and still not the right shape."
explain: "A flexible array member is allocated as `sizeof(struct) + count * sizeof(element)`. Here the element is one byte, so it is `sizeof *m + n`."
```

## Build it yourself

```task
id: build-a-message
title: Pack a message in one block
goal: |
  `~/lab/structs-unions-and-enums/msg/main.c` has a `struct message` with a flexible
  array member but allocates and fills it wrong, so it prints nothing useful. Fix
  `main` so it allocates the header plus the tail in one `malloc`, copies the word
  `CONNECT` into the tail, sets `len` to 7, frees the block, and prints exactly:

  ```
  len=7 body=CONNECT
  ```

  Keep it to a single allocation and free it before returning.
hints:
  - "`malloc(sizeof *m + n)` reserves the header and `n` tail bytes in one block."
  - "Copy the bytes after allocating, because you cannot initialize a flexible array member in braces."
  - "`printf(\"%.*s\", (int)m->len, m->data)` prints exactly `len` bytes of the tail."
folder: /home/learner/lab/structs-unions-and-enums/msg
setup: |
  mkdir -p /home/learner/lab/structs-unions-and-enums/msg
  [ -f /home/learner/lab/structs-unions-and-enums/msg/main.c ] && exit 0
  cat > /home/learner/lab/structs-unions-and-enums/msg/main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>

  struct message {
      size_t len;
      unsigned char data[];
  };

  int main(void) {
      struct message *m = malloc(sizeof *m);   /* TODO: room for the tail too */
      m->len = 0;                              /* TODO: set the real length */
      printf("len=%zu body=%.*s\n", m->len, (int)m->len, m->data);
      /* TODO: free the block */
      return 0;
  }
  C
checks:
  - name: the message carries its body in one block
    run: cy-run /home/learner/lab/structs-unions-and-enums/msg
    expect: "len=7 body=CONNECT"
solution: |
  cd /home/learner/lab/structs-unions-and-enums/msg
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>
  #include <string.h>

  struct message {
      size_t len;
      unsigned char data[];
  };

  int main(void) {
      const char *body = "CONNECT";
      size_t n = 7;
      struct message *m = malloc(sizeof *m + n);
      if (!m) return 1;
      m->len = n;
      memcpy(m->data, body, n);
      printf("len=%zu body=%.*s\n", m->len, (int)m->len, m->data);
      free(m);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
You cannot fill a flexible array member with a brace initializer, because the type has
no size for the tail, so there is no storage for the braces to fill. GCC says so:

```console
$ gcc -std=c23 -Wall -Wextra badinit.c -o badinit
badinit.c: In function 'main':
badinit.c:9:44: error: non-static initialization of a flexible array member
    9 |     struct message m = { .len = 3, .data = { 1, 2, 3 } };
      |                                            ^
```

Clang rejects it too and points back at the member's declaration:

```console
$ clang -std=c23 -Wall -Wextra badinit.c -o badinit
badinit.c:9:44: error: initialization of flexible array member is not allowed
    9 |     struct message m = { .len = 3, .data = { 1, 2, 3 } };
      |                                            ^
badinit.c:5:19: note: initialized flexible array member 'data' is here
    5 |     unsigned char data[];
      |                   ^
1 error generated.
```

GCC's wording, "non-static", is there because GCC accepts initializing the tail of a
static object as an extension. Both errors also point at the deeper problem. This
`struct message m` is an automatic variable on the stack, which gives the tail no room
at all. A flexible array member is useful only behind an allocation whose size you
chose, which is why the working example put it behind `malloc` and filled the tail
afterward.
````
