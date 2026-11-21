---
id: c-strings
title: C strings
summary: A C string is a char array ending in a zero byte, with no stored length. Use the <string.h> functions that walk to that terminator, and read their contracts before trusting them.
minutes: 17
objectives:
  - Explain that a C string is a NUL-terminated char array with no stored length
  - Use strlen, strcmp, strncmp and strchr, and read each one's contract
  - Compare strings with strcmp, never with ==
sources:
  - title: "cppreference: Null-terminated byte strings"
    url: https://en.cppreference.com/w/c/string/byte
  - title: "Modern C, 3rd edition: Character strings"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "string.h(0p) in POSIX"
    url: https://man7.org/linux/man-pages/man0/string.h.0p.html
resources:
  - title: "cppreference: strlen"
    url: https://en.cppreference.com/w/c/string/byte/strlen
    kind: reference
    note: "The contract to read closely: what it counts and what it requires of its argument."
---

Many languages give you a string type that knows its own length. C does not. A *C
string* is a `char` array whose used bytes are followed by a single zero byte, the *NUL
terminator*, written `'\0'`. There is no length field anywhere, and the length is the
number of characters before that zero. Every function in the standard library's
`<string.h>` is built on this convention, so they all walk the array looking for the
zero, and a string without its terminator sends them reading off the end. This lesson
is about living with that one convention.

## The terminator is a real byte

Write a string literal and the compiler appends the `'\0'` for you, so the array is
one byte longer than the text:

```c
#include <stdio.h>
#include <string.h>

int main(void) {
    char method[] = "GET";     /* 4 bytes: 'G' 'E' 'T' '\0' */

    printf("sizeof method = %zu\n", sizeof method);
    printf("strlen(method) = %zu\n", strlen(method));
    for (size_t i = 0; i < sizeof method; i++)
        printf("  method[%zu] = %d (%c)\n", i, method[i], method[i] ? method[i] : ' ');
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra method.c -o method
$ ./method
sizeof method = 4
strlen(method) = 3
  method[0] = 71 (G)
  method[1] = 69 (E)
  method[2] = 84 (T)
  method[3] = 0 ( )
```

Those are the two different counts. `sizeof method` is 4, the whole array including
the terminator. `strlen(method)` is 3, the characters before it, because `strlen`
counts bytes up to, but not including, the first `'\0'`. The last byte is a real 0, the
integer value zero, which is why `method[3]` prints as `0`. That zero is the only thing
that marks where the string ends, and nothing else records the length.

## Reading a function's contract

Before using a `<string.h>` function, read what it promises and what it demands. Its
manual page and cppreference both state the parameter types, the return value and the
preconditions. Take `strchr`, which finds a byte. Its manual page gives the contract as
`char *strchr(const char *s, int c)`, and it returns a pointer to the first `c` in `s`,
or a null pointer if there is none. Here it splits a header field at its colon:

```c
#include <stdio.h>
#include <string.h>

int main(void) {
    const char *header = "Content-Type: text/html";

    /* find the colon that separates the field name from its value */
    const char *colon = strchr(header, ':');
    if (colon) {
        size_t name_len = (size_t)(colon - header);
        printf("field name is %zu bytes: %.*s\n", name_len, (int)name_len, header);
    }

    printf("strcmp(\"GET\", \"GET\") = %d\n", strcmp("GET", "GET"));
    printf("strcmp(\"GET\", \"POST\") = %d\n", strcmp("GET", "POST"));
    printf("strncmp(\"text/html\", \"text\", 4) = %d\n",
           strncmp("text/html", "text", 4));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra header.c -o header
$ ./header
field name is 12 bytes: Content-Type
strcmp("GET", "GET") = 0
strcmp("GET", "POST") = -1
strncmp("text/html", "text", 4) = 0
```

Take three contracts from this. `strcmp` returns 0 when two strings are equal, a
negative number when the first sorts before the second, and a positive one when it
sorts after, which is why a successful match is `0`, not `1`. `strncmp` compares at
most `n` bytes, so it can test a prefix, and `strncmp("text/html", "text", 4)` is 0
because the first four bytes match. And subtracting two pointers into the same array,
`colon - header`, gives the number of elements between them, here the length of the
field name.

Look at the type `strchr` returns. Before C23 it was always `char *`, even for a
`const char *` argument, a gap kept for historical reasons. C23 closed it. Given a
`const char *`, `strchr` returns a `const char *`, and the sandbox's C library does this
under `-std=c23`, so storing the result in a plain `char *` draws a warning that it
discards `const`. Store it in a `const char *` when the source is const, as above.

## Equality is strcmp, not ==

One habit from other languages has to go. `==` between two strings does not compare
text. Each array decays to a pointer, so `==` compares two addresses, and two distinct
arrays never share one. Both compilers warn, in different words:

```c
#include <stdio.h>

int main(void) {
    char a[] = "GET";
    char b[] = "GET";
    if (a == b)                 /* compares two addresses, never the text */
        printf("same text\n");
    else
        printf("different addresses\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra eq.c -o eq
eq.c: In function 'main':
eq.c:6:11: warning: comparison between two arrays [-Warray-compare]
    6 |     if (a == b)                 /* compares two addresses, never the text */
      |           ^~
eq.c:6:11: note: use '&a[0] == &b[0]' to compare the addresses
$ ./eq
different addresses
```

GCC calls it a comparison between two arrays. Clang frames it as a result that can
never change:

```console
$ clang -std=c23 -Wall -Wextra eq.c -o eq
eq.c:6:11: warning: array comparison always evaluates to false [-Wtautological-compare]
    6 |     if (a == b)                 /* compares two addresses, never the text */
      |           ^
1 warning generated.
```

Clang is right. `a` and `b` are different arrays, so their addresses differ, and
`a == b` is always false. To compare the text, call `strcmp(a, b) == 0`.

## Check yourself

```quiz
id: strlen-vs-sizeof
question: "`char tag[16] = \"POST\";` What are `strlen(tag)` and `sizeof tag`?"
options:
  - text: "4 and 16"
    correct: true
    why: strlen counts the 4 characters before the NUL, and sizeof is the whole 16-byte array.
  - text: "4 and 4"
    why: sizeof measures the declared array, 16 bytes, not the string length.
  - text: "5 and 16"
    why: strlen does not count the terminator, so it is 4, not 5.
  - text: "16 and 16"
    why: strlen stops at the first NUL after POST, giving 4, not 16.
explain: "`strlen` counts the characters before the first `'\\0'`, 4, and `sizeof` is the array's declared size, 16."
```

```quiz
id: strcmp-return
question: "`if (strcmp(method, \"GET\") == 1)` is meant to run when `method` is \"GET\". Does it?"
options:
  - text: No, because strcmp returns 0 on a match, so the test should be `== 0`.
    correct: true
    why: A matching comparison returns 0, and a positive value means the first string sorts after the second.
  - text: Yes, because strcmp returns 1 when the strings are equal.
    why: strcmp returns 0 for equal strings, not 1.
  - text: Yes, because any non-zero result means a match.
    why: Non-zero means the strings differ, and zero means they match.
  - text: Only when `method` is longer than "GET".
    why: Length does not decide it, and equal contents give exactly 0.
explain: "`strcmp` returns 0 for equal strings, a negative value for less and a positive value for greater. Test equality with `== 0`."
```

```quiz
id: eq-trace
question: "`char x[] = \"id\"; char y[] = \"id\";` then `printf(\"%d\\n\", x == y);`. What prints, or is it undefined?"
options:
  - text: "`0`, after a compiler warning"
    correct: true
    why: x and y are distinct arrays at different addresses, so x == y compares those addresses and is false, 0, and both compilers warn.
  - text: "`1`, because the text matches"
    why: "`==` compares addresses, not text, so the matching contents are never looked at."
  - text: "It is undefined behaviour."
    why: Comparing two pointers is well defined, and the result is false here.
  - text: "A compile error."
    why: It compiles, with a warning, because comparing array addresses is legal, only useless.
explain: "`x` and `y` are separate arrays, so their first-element addresses differ and `x == y` is 0. Use `strcmp(x, y) == 0` for the text."
```

## Build it yourself

```task
id: has-prefix
title: Does a string start with a prefix?
goal: |
  In `~/lab/arrays-and-strings/prefix`, finish `has_prefix()` in `prefix.c` so it
  returns 1 when `s` begins with `prefix` and 0 otherwise. An empty prefix always
  matches. Use the `<string.h>` functions instead of indexing byte by byte.
hints:
  - "`strlen(prefix)` is how many leading bytes of `s` must match."
  - "`strncmp(s, prefix, strlen(prefix)) == 0` is the whole test, because it compares exactly that many bytes."
folder: /home/learner/lab/arrays-and-strings/prefix
setup: |
  mkdir -p /home/learner/lab/arrays-and-strings/prefix
  cd /home/learner/lab/arrays-and-strings/prefix
  [ -f prefix.h ] || cat > prefix.h <<'H'
  int has_prefix(const char *s, const char *prefix);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "prefix.h"
  int main(void) {
      printf("%d %d\n", has_prefix("GET /x", "GET"), has_prefix("POST /x", "GET"));
      return 0;
  }
  M
  [ -f prefix.c ] || cat > prefix.c <<'C'
  #include <string.h>
  #include "prefix.h"

  int has_prefix(const char *s, const char *prefix) {
      (void)s; (void)prefix;
      return 0;   /* TODO: 1 if s starts with prefix */
  }
  C
checks:
  - name: prefixes are detected and non-prefixes rejected
    run: |
      cy-test /home/learner/lab/arrays-and-strings/prefix <<'T'
      #include <cy/assert.h>
      #include "prefix.h"
      CY_TEST(prefixes) {
          CY_ASSERT_EQ(has_prefix("Content-Type: x", "Content-"), 1);
          CY_ASSERT_EQ(has_prefix("GET", "GET"), 1);
          CY_ASSERT_EQ(has_prefix("GET", "GETX"), 0);
          CY_ASSERT_EQ(has_prefix("POST", "GET"), 0);
          CY_ASSERT_EQ(has_prefix("anything", ""), 1);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/arrays-and-strings/prefix
  cat > prefix.c <<'C'
  #include <string.h>
  #include "prefix.h"

  int has_prefix(const char *s, const char *prefix) {
      return strncmp(s, prefix, strlen(prefix)) == 0;
  }
  C
  cy-build .
```

````mistakes
The bug this task heads off is comparing strings with `==`. A request router written
this way almost never matches, and sends everything to the fallback without a word:

```console
$ gcc -std=c23 -Wall -Wextra route.c -o route
route.c: In function 'main':
route.c:6:16: warning: comparison with string literal results in unspecified behavior [-Waddress]
    6 |     if (method == "GET")
      |                ^~
```

`method == "GET"` compares `method`'s address with the literal's address. Whether two
identical literals share an address is unspecified, as the warning says, so the result
depends on the compiler and is almost always false, and the branch is dead. The
`-Waddress` warning catches it. Replace the test with `strcmp(method, "GET") == 0`.
````
