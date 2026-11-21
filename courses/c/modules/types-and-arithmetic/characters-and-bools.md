---
id: characters-and-bools
title: Characters and booleans
summary: Use char as the small integer it is, know that a character constant has type int and that char's signedness depends on the platform, and use C23's bool, true and false as keywords.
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

C has no separate character type the way higher-level languages do. A `char` is an
integer one byte wide, and the letter `'A'` is the number 65. That design makes C's
text handling fast, and it also sets small traps. The signedness of `char` is not even
fixed across platforms, and a character constant does not have the type you would
guess. This lesson treats a `char` as the integer it is, then adds C23's real boolean
type.

## A char is a one-byte integer

Store a letter in a `char` and you can do arithmetic on it, because it holds the
letter's code. The character constant `'A'` is its code, 65 in ASCII. One surprise
comes first. In C a character constant has type `int`, not `char`, so as a value it is
four bytes, even though a `char` variable is one:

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

Read three things off that output. `'A'` is 65. `sizeof('A')` is 4 because the
constant is an `int`, while `sizeof(char)` is 1. And `char c = 200` printed `-56`. On
x86-64 Linux, where this output was captured, plain `char` is signed, so its range is
-128 to 127 and 200 does not fit. The conversion gave -56, which is 200 minus 256. The
`unsigned char` held 200 without trouble. If your sandbox runs on an Arm machine, such
as a Mac with Apple silicon, that line prints `200` instead, for the reason in the next
paragraph.

Plain `char`'s signedness is *implementation-defined*. It is signed on x86-64 Linux and
unsigned on Arm Linux, so the same program prints `-56` on one machine and `200` on the
other. That is why C has three distinct character types, `char`, `signed char` and
`unsigned char`. Plain `char` is a type of its own, separate from the other two, even
though it behaves like one of them. So when you do arithmetic on bytes, or hold a value
that might exceed 127, say which you mean with `unsigned char` or `signed char`, and
keep plain `char` for text.

The escape sequences in the last line are how you write characters you cannot type.
`'\t'` is a tab, code 9, and `'\0'` is the NUL character, code 0, which marks the end
of a C string in a later module. Each is a single `char`, even though it takes two
characters to write.

## C23's real boolean

Before C23 you included `<stdbool.h>` to get `bool`, `true` and `false`, which were
macros over the older name `_Bool`. C23 makes `bool`, `true` and `false` keywords of
the language, so they work with no header. A `bool` holds only 0 or 1, and converting
any nonzero value to it gives 1:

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

A `bool` is one byte, and assigning to it normalizes the value, so `42` becomes `1`.
That makes a `bool` safer than an `int` flag. Printing one takes `%d`, since a `bool`
is promoted to `int` when it is passed to `printf`. Use `bool` for a true or false
flag, and a reader knows at a glance that it is never meant to hold 2.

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
    why: The type is always `int`. Only plain `char`'s signedness depends on the platform.
explain: "`sizeof('A')` is 4 because `'A'` is an `int`. A `char` variable is still one byte."
```

```quiz
id: trace-char-200
question: "On x86-64 Linux, `char c = 200; printf(\"%d\\n\", c);`. What prints?"
options:
  - text: "-56"
    correct: true
    why: Plain `char` is signed on x86-64, with range -128..127, so 200 becomes 200 minus 256, which is -56.
  - text: "200"
    why: That needs `unsigned char`, or an Arm machine, where plain `char` is unsigned. On x86-64 plain `char` is signed and cannot hold 200.
  - text: "It is undefined behaviour."
    why: Converting an out-of-range value to a signed type is implementation-defined, not undefined, and here it gives -56.
  - text: "127"
    why: It does not stop at the maximum. The conversion gives -56.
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
    why: A `bool` does not store 42. It normalizes any nonzero value to 1.
  - text: "It does not compile without `<stdbool.h>`."
    why: In C23, `bool`, `true` and `false` are keywords, so no header is needed.
  - text: "0"
    why: Only 0 converts to 0, which is false. 42 is nonzero, so it becomes 1, which is true.
explain: "Any nonzero value becomes `true`, which is 1, and that normalization makes `bool` a clean flag."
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
Because plain `char`'s signedness varies, code that stores a value above 127 in one is
wrong on every platform where `char` is signed, and nothing fails at run time. With
`-Wconversion`, GCC flags the constant that will not fit. This is the output on
x86-64. On Arm, where 200 fits in a plain `char`, neither compiler warns, which is one
more reason to say what you mean:

```console
$ gcc -std=c23 -Wall -Wextra -Wconversion cc.c -o cc
cc.c: In function 'main':
cc.c:3:18: warning: conversion from 'int' to 'char' changes value from '200' to '-56' [-Wconversion]
    3 |     char level = 200;
      |                  ^~~
```

Clang reports the same mistake under a different flag name, `-Wconstant-conversion`,
and also shows the value it will become:

```console
$ clang -std=c23 -Wall -Wextra -Wconversion cc.c -o cc
cc.c:3:18: warning: implicit conversion from 'int' to 'char' changes value from 200 to -56 [-Wconstant-conversion]
    3 |     char level = 200;
      |          ~~~~~   ^~~
1 warning generated.
```

The fix is to pick the type that matches the data, `unsigned char` for a raw byte that
ranges from 0 to 255, and plain `char` only for text.
````
