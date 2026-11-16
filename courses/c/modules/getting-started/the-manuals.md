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
    note: A second page to read the same way; its RETURN VALUE explains the number that functions like `puts` give back.
---

When you call a library function, three questions decide whether the call is right:
which header declares it, what to pass, and what it gives back. In a language with an
online reference open in a tab, you look these up on a web page. On a Unix system the
reference is already installed, one command away, and it is the authoritative one: the
**manual page**, read with `man`. This lesson reads a function's contract from its man
page and then uses it.

## Sections, and section 3

The manual is split into numbered sections. The two you will use most are section 1,
user commands like `man 1 gcc`, and section 3, library functions. A name can appear in
more than one section, so you often give the number to be sure you get the function:
`man 3 printf` is the C function, while `man 1 printf` is the shell command of the same
name. For C library functions, reach for section 3.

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

This is the top of the page, and it already answers two of the three questions.

## Reading the SYNOPSIS

The **SYNOPSIS** is the contract in C itself. Its first line is the header:

- `#include <stdlib.h>` is the header you must include to call these functions. This is
  the single most useful line on the page. When a function is "undeclared," its man page
  tells you which `#include` you forgot.

Below the header are the prototypes, a family of them. `abs` works on `int`; `labs`
and `llabs` are the same idea for `long` and `long long`, because C has no overloading
and each width needs its own name. You pick the one whose type matches your value. For
an `int`, the line is `int abs(int j)`: it takes one `int`, called `j`, and returns an
`int`.

## Reading the RETURN VALUE

The third question, what you get back, has its own section further down the page.
Scroll to **RETURN VALUE**:

```
RETURN VALUE
       Returns the absolute value of the integer argument, of the appropriate
       integer type for the function.
```

For `abs`, that means `abs(-42)` is `42` and `abs(17)` is `17`. Some functions have a
far more interesting RETURN VALUE, which is exactly why you read it: many return a
special value on failure that you are expected to check, and the page is where that
rule is written down. Reading RETURN VALUE before you use a function is the habit that
separates code that handles errors from code that ignores them.

With the header and the return value in hand, the call writes itself:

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
    why: LIBRARY names the library to link (here the standard one, automatic); the header is in the SYNOPSIS.
explain: "The SYNOPSIS's `#include` line is the header. An undeclared standard function almost always means that `#include` is missing."
```

```quiz
id: section-number
question: Why write `man 3 printf` rather than `man printf`?
options:
  - text: "`printf` exists in more than one section; the 3 asks for the C library function, not the shell command in section 1."
    correct: true
    why: Section 3 is library functions; without the number you may get section 1's command of the same name.
  - text: The number is the number of arguments the function takes.
    why: It is the manual section, not an argument count.
  - text: Without a number, `man` searches the internet.
    why: "`man` reads the pages installed on the system; the number only picks which section."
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
  - "`man 3 abs` shows `#include <stdlib.h>` in its SYNOPSIS; you need that header as well as `<stdio.h>`."
  - "`abs(-128)` is one integer; print it with `%d`."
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
Skip the header the SYNOPSIS named, and you meet an error from the last lesson:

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

`abs` is declared in `<stdlib.h>`, not `<stdio.h>`, and without it the compiler has
never heard of `abs`. The note even prints the line to add. This is the loop the man
page closes: the SYNOPSIS tells you the header before you compile, so you never have to
learn it from the error afterward.
````
