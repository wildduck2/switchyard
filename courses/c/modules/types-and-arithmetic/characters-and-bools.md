---
id: characters-and-bools
title: Characters and booleans
summary: Use char as the small integer it really is, know that a character constant has type int and that char's signedness is platform-defined, and use C23's bool, true and false as keywords.
minutes: 16
objectives:
  - Treat char as a one-byte integer, and know that plain char's signedness is implementation-defined
  - Explain why a character constant like 'A' has type int, not char
  - Use C23's bool, true and false without including <stdbool.h>
sources:
  - title: "cppreference: Character constant"
    url: https://en.cppreference.com/w/c/language/character_constant
  - title: "cppreference: bool"
    url: https://en.cppreference.com/w/c/language/bool_constant
  - title: "Modern C, 3rd edition: Basic values and data"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "cppreference: Escape sequences"
    url: https://en.cppreference.com/w/c/language/escape
    kind: reference
    note: The full table of \n, \t, \0, \xNN and the rest.
  - title: "GCC: Options controlling C dialect (-fsigned-char)"
    url: https://gcc.gnu.org/onlinedocs/gcc/C-Dialect-Options.html
    kind: docs
    note: How to pin plain char's signedness instead of relying on the platform default.
---

C has no separate character type the way higher-level languages do. A **`char`** is
an integer, one byte wide, and the letter `'A'` is just the number 65 wearing a
costume. That design is why C text handling is fast and why it is full of small traps:
the signedness of `char` is not even fixed across platforms, and a character constant
is not the type you would guess. This lesson makes a `char` an integer in your mind,
and then adds C23's proper boolean.

## A char is a one-byte integer

Store a letter in a `char` and you can do arithmetic on it, because it holds that
letter's code. The character constant `'A'` is its code, 65 in ASCII. One surprise up
front: in C, a character constant has type `int`, not `char`, so it is four bytes as a
value even though a `char` variable is one:

```c
#include <stdio.h>

int main(void) {
    char letter = 'A';
    printf("'A' as a number is %d\n", letter);
    printf("sizeof('A') = %d, sizeof(char) = %d\n", (int)sizeof('A'), (int)sizeof(char));

    char c = 200;                    /* 200 does not fit a signed char here */
    printf("char c = 200 prints as %d\n", c);

    unsigned char u = 200;
    printf("unsigned char u = 200 prints as %d\n", u);

    char tab = '\t', nul = '\0';
    printf("tab is %d, NUL is %d\n", tab, nul);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra chars.c -o chars
$ ./chars
'A' as a number is 65
sizeof('A') = 4, sizeof(char) = 1
char c = 200 prints as -56
unsigned char u = 200 prints as 200
tab is 9, NUL is 0
```

Three things to read off that output. `'A'` really is 65. `sizeof('A')` is 4 because
the constant is an `int`, while `sizeof(char)` is 1. And the line that matters most:
`char c = 200` printed `-56`. On this platform, plain `char` is *signed*, so its range
is -128 to 127 and 200 does not fit; the value wrapped to -56. The `unsigned char`
held 200 fine.

Plain `char`'s signedness is **implementation-defined**: signed on x86-64 Linux,
unsigned on some ARM systems. So `char` comes in three distinct types, not two:
`char`, `signed char` and `unsigned char`, and plain `char` is its own type separate
from the other two even though it behaves like one of them. The rule that follows:
when you do arithmetic on bytes, or hold a value that might exceed 127, say which you
mean with `unsigned char` or `signed char`, and leave plain `char` for text.

The escape sequences in the last line are how you write characters you cannot type:
`'\t'` is a tab (code 9), `'\0'` is the NUL character (code 0) that will mark the end
of a C string in a later module. Each is a single `char`, not two.

## C23's real boolean

Before C23 you reached for `<stdbool.h>` to get `bool`, `true` and `false`, which were
macros over the clumsier `_Bool`. C23 makes **`bool`**, **`true`** and **`false`**
keywords of the language, so they just work, no header needed. A `bool` holds only 0
or 1, and converting any nonzero value to it gives 1:

```c
#include <stdio.h>

int main(void) {
    bool ready = true;
    bool done = false;
    printf("ready=%d done=%d\n", ready, done);
    printf("sizeof(bool) = %d\n", (int)sizeof(bool));

    bool from_int = 42;              /* any nonzero becomes 1 */
    printf("bool from 42 = %d\n", from_int);
    bool from_zero = 0;
    printf("bool from 0  = %d\n", from_zero);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra bools.c -o bools
$ ./bools
ready=1 done=0
sizeof(bool) = 1
bool from 42 = 1
bool from 0  = 0
```

A `bool` is one byte and normalizes on assignment: `42` becomes `1`, not `42`, which
is what makes `bool` safer than an `int` flag. Printing one needs `%d`, since a `bool`
promotes to `int` when passed to `printf`. Use `bool` for a true/false flag and the
reader knows at a glance it is never meant to hold 2.

## Check yourself

```quiz
id: constant-type
question: What is the type of the character constant `'A'` in C?
options:
  - text: "`int`"
    correct: true
    why: In C, a character constant has type `int`, so `sizeof('A')` is 4.
  - text: "`char`"
    why: "That is C++. In C the constant is an `int`, even though a `char` variable holding it is one byte."
  - text: "`unsigned char`"
    why: Its value is 65, but its type is `int`, not any `char` type.
  - text: "It depends on the platform."
    why: The type is always `int`; only plain `char`'s signedness is platform-dependent.
explain: "`sizeof('A')` is 4 because `'A'` is an `int`. A `char` variable is still one byte."
```

```quiz
id: trace-char-200
question: "On x86-64 Linux, `char c = 200; printf(\"%d\\n\", c);`. What prints?"
options:
  - text: "-56"
    correct: true
    why: Plain `char` is signed here, range -128..127, so 200 wraps to 200 - 256 = -56.
  - text: "200"
    why: That would need `unsigned char`; plain `char` is signed on this platform and cannot hold 200.
  - text: "It is undefined behaviour."
    why: Converting an out-of-range value to a signed type is implementation-defined, not undefined, and here it gives -56.
  - text: "127"
    why: It does not saturate at the maximum; the conversion yields -56.
explain: "Plain `char` is signed on x86-64 Linux. Use `unsigned char` to hold 128 through 255."
```

```quiz
id: bool-normalize
question: "`bool b = 42; printf(\"%d\\n\", b);`. What prints?"
options:
  - text: "1"
    correct: true
    why: Converting any nonzero value to `bool` yields 1.
  - text: "42"
    why: A `bool` does not store 42; it normalizes nonzero to 1.
  - text: "It does not compile without `<stdbool.h>`."
    why: In C23, `bool`, `true` and `false` are keywords; no header is needed.
  - text: "0"
    why: Only 0 converts to 0 (false); 42 is nonzero, so it becomes 1 (true).
explain: "Any nonzero value becomes `true` (1); that normalization is what makes `bool` a clean flag."
```

## Build it yourself

```task
id: letter-codes
title: Letters and their codes
goal: |
  In `~/lab/types-and-arithmetic/letters`, write `main.c` that prints the numeric
  code of the letter `'Z'` and the character whose code is 97. Print the character
  with `%c` and the code with `%d`. It must print exactly:

  ```
  'Z' has code 90
  code 97 is 'a'
  ```
hints:
  - "A `char` holding `'Z'` can be printed as a number with `%d` and as a letter with `%c`."
  - "`%c` prints the character for a code, so `printf(\"%c\", 97)` prints `a`."
folder: /home/learner/lab/types-and-arithmetic/letters
setup: |
  mkdir -p /home/learner/lab/types-and-arithmetic/letters
  [ -f /home/learner/lab/types-and-arithmetic/letters/main.c ] && exit 0
  cat > /home/learner/lab/types-and-arithmetic/letters/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("'Z' has code 0\n");
      printf("code 97 is '?'\n");
      return 0;
  }
  C
checks:
  - name: the codes and characters are printed correctly
    run: cy-run /home/learner/lab/types-and-arithmetic/letters
    expect: |-
      'Z' has code 90
      code 97 is 'a'
solution: |
  cd /home/learner/lab/types-and-arithmetic/letters
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      char letter = 'Z';
      printf("'%c' has code %d\n", letter, letter);
      int code = 97;
      printf("code %d is '%c'\n", code, code);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
Because plain `char`'s signedness varies, code that stuffs a value above 127 into one
is quietly wrong on half of all platforms. With `-Wconversion`, GCC flags the
constant that will not fit:

```console
$ gcc -std=c23 -Wall -Wextra -Wconversion cc.c -o cc
cc.c: In function 'main':
cc.c:3:18: warning: conversion from 'int' to 'char' changes value from '200' to '-56' [-Wconversion]
    3 |     char level = 200;
      |                  ^~~
```

Clang reports the same mistake under a different flag name, `-Wconstant-conversion`,
and shows the value it will become:

```console
$ clang -std=c23 -Wall -Wextra -Wconversion cc.c -o cc
cc.c:3:18: warning: implicit conversion from 'int' to 'char' changes value from 200 to -56 [-Wconstant-conversion]
    3 |     char level = 200;
      |          ~~~~~   ^~~
```

The fix is to pick the type that matches the data: `unsigned char` for a raw byte that
ranges 0 to 255, plain `char` only for text.
````
