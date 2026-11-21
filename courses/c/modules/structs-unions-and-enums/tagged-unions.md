---
id: tagged-unions
title: Tagged unions
summary: Combine an enum tag and a union into one struct to model a value that is one of several shapes, and read it safely by always checking the tag first.
minutes: 17
objectives:
  - Build a tagged union from an enum tag and a union of payloads
  - Read a tagged union safely by switching on its tag
  - Use an anonymous union to reach the active member without an extra name
sources:
  - title: "cppreference: Union declaration"
    url: https://en.cppreference.com/w/c/language/union
  - title: "Modern C, 3rd edition: Unions and memory"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: struct declaration (anonymous members)"
    url: https://en.cppreference.com/w/c/language/struct
resources:
  - title: "Effective C, 2nd edition (Seacord)"
    url: https://nostarch.com/effective-c-2nd-edition
    kind: book
    note: Uses tagged unions in its chapters on data structures and parsing.
---

A union on its own is unsafe. It holds one of its members, but it does not remember
which, so reading the wrong one reinterprets bytes that were never meant for that type.
The fix is to pair the union with a value that records the active member, and wrap both
in a struct. That pairing is a *tagged union*, also called a discriminated union or a
sum type. An enum *tag* says which case is live, and a union holds that case's payload.
It is how C models a value that is one of several shapes, such as a token from a
parser, a message in a protocol or a cell in a spreadsheet. This lesson builds one and
shows the discipline that keeps it safe.

## A token that is one of several shapes

Here is one token from a config parser. The tag names the shape, and the union carries
the payload for that shape and nothing else:

```c
#include <stdio.h>

// One token from a config parser: each shape carries its own payload.
enum token_kind : unsigned char { TOK_NULL, TOK_INT, TOK_BOOL, TOK_WORD };

struct token {
    enum token_kind kind;
    union {
        long        as_int;
        bool        as_bool;
        const char *as_word;
    };                       // anonymous union: reach members directly
};

static void print_token(struct token t) {
    switch (t.kind) {
        case TOK_NULL: printf("null\n");                                  break;
        case TOK_INT:  printf("int %ld\n", t.as_int);                     break;
        case TOK_BOOL: printf("bool %s\n", t.as_bool ? "true" : "false"); break;
        case TOK_WORD: printf("word %s\n", t.as_word);                    break;
    }
}

int main(void) {
    struct token stream[] = {
        { .kind = TOK_INT,  .as_int  = 1500 },
        { .kind = TOK_BOOL, .as_bool = true },
        { .kind = TOK_WORD, .as_word = "timeout" },
        { .kind = TOK_NULL },
    };

    printf("sizeof(struct token) = %zu\n", sizeof(struct token));
    for (size_t i = 0; i < sizeof stream / sizeof stream[0]; i++)
        print_token(stream[i]);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra token.c -o token
$ ./token
sizeof(struct token) = 16
int 1500
bool true
word timeout
null
```

The struct is 16 bytes, an 8-byte union large enough for the widest member, the
`const char *`, plus a one-byte tag and padding to align the union. Every value, whatever
its shape, costs the same 16 bytes, because the union reserves room for its largest
case. `print_token` reads the payload only after the `switch` has established which case
is live, so it never touches `as_word` on an integer token or `as_int` on a boolean one.
That is the safety rule, that the tag decides which member you may read.

## The anonymous union reaches members directly

The union above has no member name of its own, only a type. That makes it an
*anonymous union*, and its members are reached as if they belonged to the enclosing
struct, so you write `t.as_int` instead of `t.payload.as_int`. It is a small convenience
that keeps tagged union code readable, and you can give the union a name instead when
you want the grouping to be explicit. Either way, the tag and the union are two members
of one struct, set together and read together.

A designated initializer sets the tag and the one live member at once, as the array
above did with `{ .kind = TOK_INT, .as_int = 1500 }`. Set the tag to match the member
you fill, every time, and the invariant that `print_token` relies on holds.

## Reading the wrong case is on you

The compiler lays out the union and trusts you to use the tag. It does not, and cannot,
check that `t.kind` matches the member you read, because the tag's value is known only
at run time. Read `t.as_word` on a token whose `kind` is `TOK_INT`, and you treat the
integer `1500` as a pointer and follow it, which is undefined behaviour and usually a
crash. Nothing in the type system stops you. What does is the discipline of always
branching on the tag before touching the union, and setting the tag whenever you set a
member. Real parsers keep the reading logic in one function per type, like
`print_token`, so that the discipline lives in one place.

## Check yourself

```quiz
id: tagged-size
question: "`struct token` has an `unsigned char kind` and an anonymous union of `long`, `bool` and `const char *`. On 64-bit Linux, what is `sizeof(struct token)`?"
options:
  - text: "16"
    correct: true
    why: "The union is 8 bytes, the size of its widest member, the pointer, and the 1-byte tag plus padding to the union's 8-byte alignment makes 16."
  - text: "10"
    why: "That sums the tag and a pointer without alignment, but the union must start on an 8-byte boundary, which forces padding."
  - text: "24"
    why: "The union overlaps its members in 8 bytes instead of summing `long` + `bool` + pointer."
  - text: "8"
    why: "The tag needs its own byte outside the union, and alignment rounds the total up past 8."
explain: "A tagged union is one tag plus a union sized to its largest member, with the struct padded to the union's alignment, here 1 + 7 padding + 8 = 16."
```

```quiz
id: tagged-wrong-read
question: "A token has `kind == TOK_INT` and `as_int == 1500`. Code reads `t.as_word` (a `const char *`) and prints it with `%s`. What happens?"
options:
  - text: "Undefined behaviour, because the integer 1500 is read as a pointer and dereferenced, usually crashing."
    correct: true
    why: "The union stored a `long`, and reading it as a pointer and following it treats 1500 as an address."
  - text: "It prints `1500` as text."
    why: "`%s` does not convert the integer. It follows the bytes as a pointer, which here point nowhere valid."
  - text: "The compiler rejects it, since the tag is `TOK_INT`."
    why: "The compiler cannot check the run-time tag against the member you read, so nothing stops the mismatch."
  - text: "It prints an empty string."
    why: "There is no defined result, because the bytes of 1500 are not a valid string pointer."
explain: "The tag is the only thing that says which member is live, and the compiler does not enforce it. Always switch on the tag before reading the union."
```

## Build it yourself

```task
id: value-eval
title: Read a tagged value safely
goal: |
  A `struct value` models a parsed value: an `enum value_kind { VAL_INT, VAL_BOOL,
  VAL_NIL }` tag and an anonymous union with `long i` and `bool b`. In
  `~/lab/structs-unions-and-enums/value`, finish `describe` in `value.c` so it returns
  the right string for each kind: `"int"` for `VAL_INT`, `"bool"` for `VAL_BOOL`, and
  `"nil"` for `VAL_NIL`, reading the union only through the tag. The test builds one
  value of each kind and checks the result.
hints:
  - "`switch (v.kind)` with a `case` per constant, and return the matching string."
  - "You do not need to read `v.i` or `v.b` to name the kind, because the tag is enough."
  - "Leave off a `default` so the compiler warns if a case is missing."
folder: /home/learner/lab/structs-unions-and-enums/value
setup: |
  mkdir -p /home/learner/lab/structs-unions-and-enums/value
  cd /home/learner/lab/structs-unions-and-enums/value
  [ -f value.h ] || cat > value.h <<'H'
  enum value_kind : unsigned char { VAL_INT, VAL_BOOL, VAL_NIL };

  struct value {
      enum value_kind kind;
      union {
          long i;
          bool b;
      };
  };

  const char *describe(struct value v);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "value.h"
  int main(void) {
      struct value v = { .kind = VAL_INT, .i = 7 };
      printf("%s\n", describe(v));
      return 0;
  }
  M
  [ -f value.c ] || cat > value.c <<'C'
  #include "value.h"
  const char *describe(struct value v) {
      (void)v;
      return "?";        /* TODO: return "int", "bool" or "nil" by the tag */
  }
  C
checks:
  - name: describe names each kind by its tag
    run: |
      cy-test /home/learner/lab/structs-unions-and-enums/value <<'T'
      #include <cy/assert.h>
      #include "value.h"
      CY_TEST(kinds) {
          CY_ASSERT_STR(describe((struct value){ .kind = VAL_INT,  .i = 42 }), "int");
          CY_ASSERT_STR(describe((struct value){ .kind = VAL_BOOL, .b = true }), "bool");
          CY_ASSERT_STR(describe((struct value){ .kind = VAL_NIL }), "nil");
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/structs-unions-and-enums/value
  cat > value.c <<'C'
  #include "value.h"
  const char *describe(struct value v) {
      switch (v.kind) {
          case VAL_INT:  return "int";
          case VAL_BOOL: return "bool";
          case VAL_NIL:  return "nil";
      }
      return "?";
  }
  C
  cy-build .
```

````mistakes
The classic tagged union bug is a `switch` arm that forgets its `break` and falls into
the next case, reading a member the tag never selected. With a tag of `TOK_INT`, this
code runs the `TOK_WORD` arm too and prints the integer as a string pointer. GCC catches
the fall-through under `-Wextra`:

```console
$ gcc -std=c23 -Wall -Wextra fall.c -o fall
fall.c: In function 'print_token':
fall.c:7:24: warning: this statement may fall through [-Wimplicit-fallthrough=]
    7 |         case TOK_INT:  printf("int %ld\n", t.as_int);   // no break
      |                        ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~
fall.c:8:9: note: here
    8 |         case TOK_WORD: printf("word %s\n", t.as_word);
      |         ^~~~
```

Clang does not warn under `-Wall -Wextra` alone. Its fall-through check is a separate
flag, `-Wimplicit-fallthrough`, and with it Clang suggests both fixes:

```console
$ clang -std=c23 -Wall -Wextra -Wimplicit-fallthrough fall.c -o fall
fall.c:8:9: warning: unannotated fall-through between switch labels [-Wimplicit-fallthrough]
    8 |         case TOK_WORD: printf("word %s\n", t.as_word);
      |         ^
fall.c:8:9: note: insert '[[fallthrough]];' to silence this warning
    8 |         case TOK_WORD: printf("word %s\n", t.as_word);
      |         ^
      |         [[fallthrough]]; 
fall.c:8:9: note: insert 'break;' to avoid fall-through
    8 |         case TOK_WORD: printf("word %s\n", t.as_word);
      |         ^
      |         break; 
1 warning generated.
```

A missing `break` in a tagged union `switch` is more than a logic slip, because it reads
the wrong union member. Turn the warning on, which GCC's `-Wextra` does and Clang needs
named, end every case with `break` or `return`, and when you do mean to fall through,
mark it with `[[fallthrough]];` so that the next reader knows it was deliberate.
````
