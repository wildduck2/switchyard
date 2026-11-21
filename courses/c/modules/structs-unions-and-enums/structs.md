---
id: structs
title: Structs
summary: Define a struct, read and write its members, and build one in place with designated initializers and compound literals.
minutes: 14
objectives:
  - Define a struct type and access its members through a value and through a pointer
  - Build a struct with a designated initializer, naming only the fields you set
  - Pass an unnamed struct to a function with a compound literal
sources:
  - title: "cppreference: Struct declaration"
    url: https://en.cppreference.com/w/c/language/struct
  - title: "cppreference: Struct and union initialization"
    url: https://en.cppreference.com/w/c/language/struct_initialization
  - title: "Modern C, 3rd edition: Aggregate data types"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "cppreference: Compound literals"
    url: https://en.cppreference.com/w/c/language/compound_literal
    kind: reference
    note: The exact rules for the `(type){ ... }` form and how long its object lives.
  - title: "Beej's Guide to C: structs"
    url: https://beej.us/guide/bgc/html/split/structs.html
    kind: guide
    note: A slower walk through the same ground with more small examples.
---

Every language you have used has a way to group a few values into one named thing,
such as a record, an object or a tuple. C's version is the *struct*, a fixed group of
named members laid out one after another in memory. It is the plainest aggregate C
has. There are no methods, no inheritance and no hidden fields, only the members you
write and the bytes they occupy. A network packet with a source port, a destination
port and a length is a struct, and so is a file header, a cache entry or a parsed
token. This lesson is about defining one and filling it in.

## Defining a struct and reaching its members

A struct definition names a new type and lists its members. Here is one for a packet
summary:

```c
#include <stdio.h>

struct packet {
    int source_port;
    int dest_port;
    long length;
};

int main(void) {
    struct packet p;
    p.source_port = 49152;
    p.dest_port = 443;
    p.length = 1200;

    printf("from %d to %d, %ld bytes\n", p.source_port, p.dest_port, p.length);
    printf("sizeof(struct packet) = %zu\n", sizeof(struct packet));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra packet.c -o packet
$ ./packet
from 49152 to 443, 1200 bytes
sizeof(struct packet) = 16
```

The type's full name is `struct packet`, two words, the keyword `struct` and the *tag*
`packet`, which is the name you give the struct. You reach a member with the `.`
operator, as in `p.source_port`. `sizeof(struct packet)` is 16, the 4 + 4 + 8 bytes of
its members. A struct's size is not always the sum of its members, though. Here the
members happen to line up, and the next lesson shows a struct where the compiler adds
padding between them. For now, a struct is a block of storage big enough to hold all
its members at once, and `%zu` is the format for the `size_t` that `sizeof` returns.

A struct is a value. Assigning one struct to another copies every member:

```c
#include <stdio.h>

struct point { int x, y; };

int main(void) {
    struct point a = { .x = 3, .y = 4 };
    struct point b = a;      // a full copy, not a shared handle
    b.x = 99;
    printf("a = (%d, %d)\n", a.x, a.y);
    printf("b = (%d, %d)\n", b.x, b.y);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra copy.c -o copy
$ ./copy
a = (3, 4)
b = (99, 4)
```

Changing `b` left `a` alone, because `struct point b = a` duplicated the bytes. This
is unlike the object references you may be used to, where two names refer to one
object. A struct passed to a function is copied the same way, so a function that takes
a `struct point` by value cannot change the caller's copy.

## Designated initializers

Writing three assignments after you declare a variable adds noise, and it leaves the
struct holding indeterminate values for the lines in between. In C you can initialize
every member where you declare the variable. The clearest form is the *designated
initializer*, which names each member it sets with `.member = value`:

```c
#include <stdio.h>

struct packet {
    int source_port;
    int dest_port;
    long length;
};

static void describe(const struct packet *p) {
    printf("from %d to %d, %ld bytes\n", p->source_port, p->dest_port, p->length);
}

int main(void) {
    struct packet a = { .dest_port = 443, .source_port = 49152, .length = 1200 };
    struct packet b = { .dest_port = 80 };

    describe(&a);
    describe(&b);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra init.c -o init
$ ./init
from 49152 to 443, 1200 bytes
from 0 to 80, 0 bytes
```

Three things matter here. First, the order is yours. `a` sets `dest_port` before
`source_port`, and the result is the same, because each value is tagged with its
member. Second, any member you leave out is set to zero, which is why `b`, with only
`dest_port`, printed `0` for its source port and length, and why a bare `{ }` or
`{ 0 }` zeroes the whole struct. Third, `describe` takes a `const struct packet *`, a
pointer to a packet it promises not to change, and reaches the members through it with
the *arrow operator*, `->`, where `p->source_port` means `(*p).source_port`. Passing
the address instead of the struct avoids copying 16 bytes into the call, and the next
module relies on that habit heavily.

## Compound literals: a struct with no name

Sometimes you want a struct only to pass it once, without declaring a variable for
it. A *compound literal* builds an unnamed struct value right where you need it,
written as `(struct packet){ ... }`:

```c
#include <stdio.h>

struct packet {
    int source_port;
    int dest_port;
    long length;
};

static void describe(const struct packet *p) {
    printf("from %d to %d, %ld bytes\n", p->source_port, p->dest_port, p->length);
}

int main(void) {
    describe(&(struct packet){ .source_port = 5000, .dest_port = 53, .length = 40 });
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra literal.c -o literal
$ ./literal
from 5000 to 53, 40 bytes
```

`(struct packet){ ... }` is a real object with an address, which is why `&` works on
it, and it is initialized like a named struct, designated fields and all. Its storage
lasts to the end of the enclosing block, so passing its address into `describe` for
that one call is safe. A compound literal is the readable way to hand a function a
one-off struct, or to write a default value inline.

## Check yourself

```quiz
id: dot-vs-arrow
question: "`p` is a `struct packet *`. Which expression reads its `length` member?"
options:
  - text: "`p->length`"
    correct: true
    why: "`->` dereferences the pointer and selects the member, so it means `(*p).length`."
  - text: "`p.length`"
    why: "`.` works on a struct value, not a pointer to one. `p` is a pointer here."
  - text: "`*p.length`"
    why: "This parses as `*(p.length)`, and `p` is not a struct, so it does not compile."
  - text: "`length(p)`"
    why: "A struct member is not a function, and there is no call syntax for it."
explain: "Use `.` on a struct value and `->` on a pointer to one. `p->length` is shorthand for `(*p).length`."
```

```quiz
id: trace-partial-init
question: "`struct packet b = { .dest_port = 80 };` then `printf(\"%d %ld\\n\", b.source_port, b.length);`. What prints, or is it undefined?"
options:
  - text: "0 0"
    correct: true
    why: "Any member left out of an initializer list is set to zero, so both are 0."
  - text: "An indeterminate value for each, so it is undefined."
    why: "That is true for `struct packet b;` with no initializer, but naming even one member zero-fills the rest."
  - text: "80 80"
    why: "`.dest_port = 80` sets only `dest_port`, and the others are not copied from it."
  - text: "It does not compile, because two members are missing."
    why: "A designated initializer may set any subset of members, and the rest default to zero."
explain: "Once an aggregate has an initializer, every member you do not mention is zero-initialized. `{ }` zeroes the whole struct."
```

## Build it yourself

```task
id: model-a-record
title: Model a sensor reading
goal: |
  In `~/lab/structs-unions-and-enums/reading`, write `main.c` that defines a
  `struct reading` with an `int sensor_id`, a `double celsius` and a
  `long timestamp`. Build one reading with a designated initializer for sensor 7, 21.5
  degrees and timestamp 1700000000, and a second with only `.sensor_id = 9` set. Print
  exactly:

  ```
  sensor 7: 21.5C at 1700000000
  sensor 9: 0C at 0
  ```

  The check uses `cy-run`, which compiles `main.c` and runs it.
hints:
  - "A designated initializer names each member, as in `{ .sensor_id = 7, .celsius = 21.5, .timestamp = 1700000000 }`."
  - "Members you leave out are set to zero, so the second reading needs only `.sensor_id`."
  - "`%g` prints `21.5` and `0` without trailing zeros, and `%ld` prints the `long`."
folder: /home/learner/lab/structs-unions-and-enums/reading
setup: |
  mkdir -p /home/learner/lab/structs-unions-and-enums/reading
  [ -f /home/learner/lab/structs-unions-and-enums/reading/main.c ] && exit 0
  cat > /home/learner/lab/structs-unions-and-enums/reading/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("sensor 0: 0C at 0\n");
      return 0;
  }
  C
checks:
  - name: the two readings print with their defaults
    run: cy-run /home/learner/lab/structs-unions-and-enums/reading
    expect: |-
      sensor 7: 21.5C at 1700000000
      sensor 9: 0C at 0
solution: |
  cd /home/learner/lab/structs-unions-and-enums/reading
  cat > main.c <<'C'
  #include <stdio.h>

  struct reading {
      int sensor_id;
      double celsius;
      long timestamp;
  };

  int main(void) {
      struct reading a = { .sensor_id = 7, .celsius = 21.5, .timestamp = 1700000000 };
      struct reading b = { .sensor_id = 9 };
      printf("sensor %d: %gC at %ld\n", a.sensor_id, a.celsius, a.timestamp);
      printf("sensor %d: %gC at %ld\n", b.sensor_id, b.celsius, b.timestamp);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
Two structs of the same type cannot be compared with `==`. C has no built-in
comparison of members, partly because padding between members holds unspecified bytes
that a comparison of raw memory would read:

```console
$ gcc -std=c23 -Wall -Wextra cmp.c -o cmp
cmp.c: In function 'main':
cmp.c:6:11: error: invalid operands to binary == (have 'struct point' and 'struct point')
    6 |     if (a == b) printf("equal\n");
      |           ^~
```

Clang rejects it too, and underlines both operands:

```console
$ clang -std=c23 -Wall -Wextra cmp.c -o cmp
cmp.c:6:11: error: invalid operands to binary expression ('struct point' and 'struct point')
    6 |     if (a == b) printf("equal\n");
      |         ~ ^  ~
1 error generated.
```

To compare two structs, compare the members you care about yourself, as in
`a.x == b.x && a.y == b.y`. Comparing the raw bytes with `memcmp` is a trap, because
the padding bytes may differ even when every member matches.
````
