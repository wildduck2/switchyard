---
id: the-manuals
title: The manuals
summary: "A library function's contract lives in its manual page: which header declares it, what its parameters are, and what it returns. Read a man page's SYNOPSIS and RETURN VALUE and use a function from them."
minutes: 13
objectives:
  - Open a function's manual page in section 3 with man
  - Find the header to include and the prototype from the SYNOPSIS
  - Read what a function returns from the RETURN VALUE section and use it
sources:
  - title: "man7.org: abs(3)"
    url: https://man7.org/linux/man-pages/man3/abs.3.html
  - title: "man7.org: man(1)"
    url: https://man7.org/linux/man-pages/man1/man.1.html
  - title: "cppreference: abs, labs, llabs"
    url: https://en.cppreference.com/w/c/numeric/math/abs
resources:
  - title: "man7.org: puts(3)"
    url: https://man7.org/linux/man-pages/man3/puts.3.html
    kind: reference
    note: A second page to read the same way. Its RETURN VALUE explains the number that functions like `puts` give back.
---

When you call a library function, three questions decide whether the call is right.
Which header declares it, what do you pass, and what does it give back? In many
languages you look these up on a web page. On a Unix system the reference is already
installed, one command away. It is the *manual page*, read with `man`, and it is the
authoritative one. This lesson reads a function's contract from its man page and then
uses the function.

## Sections, and section 3

The manual is split into numbered sections. The two you will use most are section 1,
user commands such as `man 1 gcc`, and section 3, library functions. A name can appear
in more than one section, so you often give the number to be sure of getting the
function. `man 3 printf` is the C function, and `man 1 printf` is the shell command of
the same name. For C library functions, ask for section 3.

Open the page for `abs`, which returns the absolute value of an integer:

```console
$ man 3 abs
abs(3)                     Library Functions Manual                     abs(3)

NAME
       abs,  labs, llabs, imaxabs, uabs, ulabs, ullabs, umaxabs - compute the
       absolute value of an integer

LIBRARY
       Standard C library (libc, -lc)

SYNOPSIS
       #include <stdlib.h>

       int abs(int j);
       long labs(long j);
       long long llabs(long long j);
```

This is the top of the page, and it already answers two of the three questions. The
NAME line lists the whole family. Besides `abs`, `labs` and `llabs`, it names `imaxabs`
and unsigned versions such as `uabs`, which come from the next C standard and appear
further down the SYNOPSIS. LIBRARY says the functions live in the standard C library,
`libc`, which every C program is linked with, so you need no extra flag to use them.

## Reading the SYNOPSIS

The SYNOPSIS is the contract, written in C. Its first line names the header.
`#include <stdlib.h>` is the header you must include to call these functions, and it
is the most useful line on the page. When the compiler says a function is undeclared,
its man page tells you which `#include` you forgot.

Below the header is a family of prototypes. `abs` works on `int`, and `labs` and
`llabs` do the same for `long` and `long long`. C has no overloading, so each type
needs a function with its own name, and you pick the one whose type matches your value.
For an `int`, the line is `int abs(int j)`. It takes one `int`, called `j`, and returns
an `int`.

## Reading the RETURN VALUE

The third question, what you get back, has a section of its own further down the page,
RETURN VALUE:

```
RETURN VALUE
       Returns the absolute value of the integer argument, of the appropriate
       integer type for the function.
```

For `abs`, that means `abs(-42)` is `42` and `abs(17)` is `17`. Other functions say
much more here. Many return a special value on failure that you are expected to check,
and this section is where that rule is written down. Read RETURN VALUE before you use a
function, and your code will check the errors it is supposed to check.

With the header and the return value known, the program is short:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    printf("%d\n", abs(-42));
    printf("%d\n", abs(17));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
42
17
```

`<stdlib.h>` is included because the SYNOPSIS said so, and the results match what the
RETURN VALUE promised.

```quiz
id: synopsis-header
question: You call `abs` and the compiler says it is undeclared. Which part of `man 3 abs` tells you the fix?
options:
  - text: The SYNOPSIS, whose first line is `#include <stdlib.h>`.
    correct: true
    why: The SYNOPSIS names the header to include, which is what an "undeclared function" error is missing.
  - text: The NAME section, which lists related functions.
    why: NAME gives a one-line summary and related names, not the header.
  - text: The RETURN VALUE section.
    why: That tells you what the function gives back, not which header declares it.
  - text: The LIBRARY section.
    why: LIBRARY names the library to link, here the standard one, which is linked automatically. The header is in the SYNOPSIS.
explain: "The SYNOPSIS's `#include` line is the header. An undeclared standard function almost always means that `#include` is missing."
```

```quiz
id: section-number
question: Why write `man 3 printf` rather than `man printf`?
options:
  - text: "`printf` exists in more than one section, and the 3 asks for the C library function instead of the shell command in section 1."
    correct: true
    why: Section 3 is library functions. Without the number you may get section 1's command of the same name.
  - text: The number is the number of arguments the function takes.
    why: It is the manual section, not an argument count.
  - text: Without a number, `man` searches the internet.
    why: "`man` reads the pages installed on the system, and the number only picks the section."
  - text: Section 3 pages are shorter.
    why: The number selects the section (library functions), not a length.
explain: "Sections group the manual: 1 is commands, 3 is library functions. Give the number when a name lives in several."
```

## Use a function from its page

```task
id: use-from-manual
title: Read abs from the manual and use it
goal: |
  In `~/lab/getting-started/absolutes`, write `main.c` that uses `abs`, read from its
  manual page. Include the header its SYNOPSIS names, and print the absolute value of
  `-128` and of `64`, each on its own line, so the program prints exactly:

  ```
  128
  64
  ```

  Build with `gcc -std=c23 -Wall -Wextra main.c -o prog`. The check uses `cy-run`,
  which builds `main.c` and runs it.
hints:
  - "`man 3 abs` shows `#include <stdlib.h>` in its SYNOPSIS. You need that header as well as `<stdio.h>`."
  - "`abs(-128)` is one integer, so print it with `%d`."
folder: /home/learner/lab/getting-started/absolutes
setup: |
  mkdir -p /home/learner/lab/getting-started/absolutes
checks:
  - name: the program prints the absolute values
    run: cy-run /home/learner/lab/getting-started/absolutes
    expect: |-
      128
      64
solution: |
  mkdir -p /home/learner/lab/getting-started/absolutes
  cd /home/learner/lab/getting-started/absolutes
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>

  int main(void) {
      printf("%d\n", abs(-128));
      printf("%d\n", abs(64));
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
Leave out the header the SYNOPSIS named, and GCC gives its version of an error from the
lesson on reading diagnostics:

```console
$ gcc -std=c23 -Wall -Wextra noinc.c -o noinc
noinc.c: In function 'main':
noinc.c:4:20: error: implicit declaration of function 'abs' [-Wimplicit-function-declaration]
    4 |     printf("%d\n", abs(-42));
      |                    ^~~
noinc.c:2:1: note: include '<stdlib.h>' or provide a declaration of 'abs'
    1 | #include <stdio.h>
  +++ |+#include <stdlib.h>
    2 |
```

`abs` is declared in `<stdlib.h>`, not in `<stdio.h>`, so without that header the
compiler has never heard of `abs`. The note names the header, and the `+++` line shows
it added after line 1. The SYNOPSIS tells you the same header before you compile, so
you do not have to learn it from the error.
````
