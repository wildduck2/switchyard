---
id: enums
title: Enums
summary: Define an enumeration, set its constants' values, and in C23 fix its underlying type so the enum is exactly the width you want.
minutes: 15
objectives:
  - Define an enum and name its constants, with explicit or running values
  - Explain that an enum constant is an ordinary integer the compiler does not range-check
  - Fix an enum's underlying type in C23 and read the size it produces
sources:
  - title: "cppreference: Enumeration declaration"
    url: https://en.cppreference.com/w/c/language/enum
  - title: "Modern C, 3rd edition: Enumerations"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "N3220 (C23 working draft): 6.7.3.3 Enumeration specifiers"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "Effective C, 2nd edition (Seacord)"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: Chapter on types covers enumerations and the C23 fixed underlying type in prose.
---

When a value can be one of a short list of named cases, such as an HTTP status, a log
level or a direction, you want names in the source, not bare numbers. C's *enum*
defines a set of named integer constants. It is thinner than the enum you may know from
other languages. An enum constant is usually an `int` with a name, the compiler does
not stop you from storing a value outside the list in an enum variable, and before C23
you could not even say how wide the enum was. C23 fixes the last of these, which this
lesson covers after the basics.

## Named constants with values

Declare the constants, giving some of them an explicit value if you like, and the rest
count up from the one before:

```c
#include <stdio.h>

enum http_status {
    HTTP_OK        = 200,
    HTTP_CREATED,           // 201, one past the previous
    HTTP_NOT_FOUND = 404,
    HTTP_TEAPOT    = 418,
};

int main(void) {
    enum http_status s = HTTP_CREATED;
    printf("HTTP_CREATED = %d\n", s);
    printf("HTTP_TEAPOT  = %d\n", HTTP_TEAPOT);
    printf("sizeof(enum http_status) = %zu\n", sizeof(enum http_status));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra status.c -o status
$ ./status
HTTP_CREATED = 201
HTTP_TEAPOT  = 418
sizeof(enum http_status) = 4
```

`HTTP_OK` is 200 because the code says so, and `HTTP_CREATED`, with no value, is one
more, 201. Values need not be unique or ordered, and you can set each one. An
*enumeration constant* like `HTTP_TEAPOT` can go anywhere an integer constant can,
including a `case` label or an array size. Without a fixed underlying type, which the
next section covers, the constants here are `int`, and `sizeof(enum http_status)` is
4. The names exist only in the source. At run time `s` holds the integer 201, which is
why `%d` prints it directly.

## An enum does not constrain its variable

This is the sharp edge for anyone used to a language with stricter enum types. An enum
variable is an integer, and C does not check that it holds one of the listed
constants. You can store any integer in it:

```c
#include <stdio.h>

enum dir { NORTH, EAST, SOUTH, WEST };   // 0, 1, 2, 3

int main(void) {
    enum dir d = 99;        // not one of the four, but C allows it
    printf("d = %d\n", d);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra dir.c -o dir
$ ./dir
d = 99
```

There is no error and no warning, and `d` holds 99. The enum gave you names and a
default numbering, 0, 1, 2 and 3 when you set none, but it did not make the variable
refuse other values. Treat the set of constants as documentation and a convenience, and
validate an incoming integer yourself if it must be one of the cases.

## C23: fix the underlying type

Before C23 the enum's underlying type was the compiler's choice, usually `int` or
`unsigned int`, so an enum cost 4 bytes even when a byte would do, and you could not use
it in a layout that needed an exact width. In C23 you can *fix the underlying type* by
writing `: type` after the tag, and then the enum is that type:

```c
#include <stdio.h>

// C23: one byte, because the underlying type is fixed to unsigned char.
enum log_level : unsigned char {
    LOG_TRACE, LOG_DEBUG, LOG_INFO, LOG_WARN, LOG_ERROR,
};

int main(void) {
    printf("sizeof(enum log_level) = %zu\n", sizeof(enum log_level));
    printf("sizeof(LOG_WARN)       = %zu\n", sizeof(LOG_WARN));
    printf("LOG_ERROR = %d\n", LOG_ERROR);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra level.c -o level
$ ./level
sizeof(enum log_level) = 1
sizeof(LOG_WARN)       = 1
LOG_ERROR = 4
```

The enum is one byte now, because its underlying type is `unsigned char`. Look at the
second line. With a fixed underlying type, each constant has the enum's type too, so
`sizeof(LOG_WARN)` is 1, not the 4 that a plain enum constant, an `int`, would give. A
fixed underlying type also checks the constants at compile time, and a value that does
not fit the type is an error instead of a silent wrap. Fix the underlying type when an
enum sits in a struct whose size matters, or when it must match a one-byte field in a
format.

## Check yourself

```quiz
id: enum-running-value
question: "`enum e { A = 1, B, C = 10, D };`. What are `B` and `D`?"
options:
  - text: "`B` is 2 and `D` is 11."
    correct: true
    why: "Each constant without a value is one more than the previous, so `B` follows `A`=1 and `D` follows `C`=10."
  - text: "`B` is 1 and `D` is 3."
    why: "Counting does not restart at each explicit value, so `B` continues from `A`=1."
  - text: "`B` is 2 and `D` is 4."
    why: "`D` follows `C`=10, not its position in the list, so it is 11."
  - text: "It does not compile, because the values are not contiguous."
    why: "Enum values may be set freely and need not be contiguous or unique."
explain: "An enum constant without a value takes the previous constant's value plus one, so a later explicit value moves the running count."
```

```quiz
id: enum-fixed-size
question: "In C23, `enum color : unsigned char { RED, GREEN, BLUE };`. What is `sizeof(enum color)` and `sizeof(RED)`?"
options:
  - text: "Both are 1."
    correct: true
    why: "The fixed underlying type `unsigned char` sizes the enum and its constants at one byte each."
  - text: "`sizeof(enum color)` is 1 but `sizeof(RED)` is 4."
    why: "With a fixed underlying type the constants take the enum's type, so `RED` is one byte too."
  - text: "Both are 4."
    why: "Fixing the type to `unsigned char` makes the enum one byte, not the default `int` size of 4."
  - text: "It does not compile, because C has no fixed underlying type."
    why: "C23 added exactly this syntax, `: type` after the tag."
explain: "A C23 fixed underlying type sets the enum's representation and its constants' type, so both are `sizeof(unsigned char)`, which is 1."
```

## Build it yourself

```task
id: byte-sized-enum
title: A one-byte state enum
goal: |
  In `~/lab/structs-unions-and-enums/state`, write `main.c` with a C23 enum
  `enum conn_state : unsigned char { CLOSED, LISTEN, SYN_SENT, ESTABLISHED }`. Print
  the value of `ESTABLISHED`, the size of the enum, and confirm an enum variable set to
  `SYN_SENT` reads back right. It must print exactly:

  ```
  ESTABLISHED = 3
  sizeof(enum conn_state) = 1
  state = 2
  ```
hints:
  - "Fix the underlying type with `: unsigned char` right after the tag name."
  - "The constants with no value count up from 0, so `CLOSED` is 0, `LISTEN` is 1, and so on."
  - "`%d` prints an enum value, and `%zu` prints the `sizeof`."
folder: /home/learner/lab/structs-unions-and-enums/state
setup: |
  mkdir -p /home/learner/lab/structs-unions-and-enums/state
  [ -f /home/learner/lab/structs-unions-and-enums/state/main.c ] && exit 0
  cat > /home/learner/lab/structs-unions-and-enums/state/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("ESTABLISHED = 0\n");
      printf("sizeof(enum conn_state) = 0\n");
      printf("state = 0\n");
      return 0;
  }
  C
checks:
  - name: the enum is one byte and numbers its states from zero
    run: cy-run /home/learner/lab/structs-unions-and-enums/state
    expect: |-
      ESTABLISHED = 3
      sizeof(enum conn_state) = 1
      state = 2
solution: |
  cd /home/learner/lab/structs-unions-and-enums/state
  cat > main.c <<'C'
  #include <stdio.h>

  enum conn_state : unsigned char { CLOSED, LISTEN, SYN_SENT, ESTABLISHED };

  int main(void) {
      enum conn_state s = SYN_SENT;
      printf("ESTABLISHED = %d\n", ESTABLISHED);
      printf("sizeof(enum conn_state) = %zu\n", sizeof(enum conn_state));
      printf("state = %d\n", s);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
A `switch` over an enum that forgets a case is a common bug, and the compiler catches
it. `-Wswitch`, part of `-Wall`, warns when a `switch` on an enum value leaves out one of
the constants and has no `default`. GCC names the missing one:

```console
$ gcc -std=c23 -Wall -Wextra switch.c -o switch
switch.c: In function 'name':
switch.c:6:5: warning: enumeration value 'WEST' not handled in switch [-Wswitch]
    6 |     switch (d) {
      |     ^~~~~~
```

Clang gives the same warning, pointing at the switched value:

```console
$ clang -std=c23 -Wall -Wextra switch.c -o switch
switch.c:6:13: warning: enumeration value 'WEST' not handled in switch [-Wswitch]
    6 |     switch (d) {
      |             ^
1 warning generated.
```

This is one of the enum's real benefits. Add a new constant later, and every `switch`
that handles each case without a `default` gets a warning, which points you at the code
to update. A `default` case silences the warning, so leave it off a `switch` meant to
handle every constant, and let the compiler find the ones you miss.
````
