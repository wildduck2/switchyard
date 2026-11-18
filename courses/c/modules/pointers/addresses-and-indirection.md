---
id: addresses-and-indirection
title: Addresses and indirection
summary: Take the address of an object with &, read and write through it with *, and picture the address model that makes a pointer just another number with a type.
minutes: 15
objectives:
  - Take the address of an object with & and store it in a typed pointer
  - Read and write the pointed-to object through *
  - Explain what a pointer holds and why its type matters
sources:
  - title: "cppreference: Pointer declaration"
    url: https://en.cppreference.com/w/c/language/pointer
  - title: "cppreference: Member access and indirection operators"
    url: https://en.cppreference.com/w/c/language/operator_member_access
  - title: "Modern C, 3rd edition: Pointers"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "Beej's Guide to C: Pointers"
    url: https://beej.us/guide/bgc/html/split/pointers.html
    kind: guide
    note: A patient first pass over & and * with more worked examples.
---

In the languages you already know, a variable is a name and the runtime decides where
it lives. C puts that decision in the open: every object sits at a numbered **address**
in memory, and you are allowed to hold that number, pass it around, and reach back
through it to the object. That is what a **pointer** is, a value that holds an address.
Pointers are the reason C can hand a function something to modify, share one buffer
between callers, and build linked structures, and they are the reason a C bug can
scribble over memory that was never yours. This lesson is the address model and the two
operators that work it.

## Every object has an address

Think of memory as one long row of byte-sized cells, each with a number. When you
declare `int ttl = 64;`, the compiler reserves four adjacent cells for it and remembers
the address of the first one. The **address-of operator** `&` hands you that number.

```text
address:  ...  0x7ffc...26c  0x7ffc...26d  0x7ffc...26e  0x7ffc...26f  ...
            +--------------+--------------+--------------+--------------+
ttl (int):  |      64      |       |      |      |       |      |      |
            +--------------+--------------+--------------+--------------+
            ^
            &ttl is this address
```

A pointer variable holds such an address. You declare one by writing `*` in front of the
name: `int *p` reads as "`p` is a pointer to `int`". The **indirection operator** `*`,
used on an existing pointer, goes to the address it holds and gives you the object
there, to read or to assign.

```c
#include <stdio.h>

int main(void) {
    int ttl = 64;
    int *p = &ttl;

    printf("ttl  = %d\n", ttl);
    printf("&ttl = %p\n", (void*)&ttl);
    printf("p    = %p\n", (void*)p);
    printf("*p   = %d\n", *p);

    *p = 32;
    printf("ttl is now %d\n", ttl);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
ttl  = 64
&ttl = 0x7ffc7b39e26c
p    = 0x7ffc7b39e26c
*p   = 64
ttl is now 32
```

Line by line: `&ttl` is the address of `ttl`, printed with the `%p` format for a
pointer. `p` holds that same address, so the two lines match. `*p` follows the address
and finds the `64`. The last step, `*p = 32`, writes *through* the pointer: it does not
change `p`, it changes the object `p` points at, which is `ttl` itself. That is the
whole power of a pointer in one line, reaching another object by its address.

Two notes on the printing. You cast the address to `void*` for `%p` because that is the
format's declared type; the next lessons return to `void*`. And the exact hex digits are
not meaningful and will differ every time you run the program, because the operating
system loads it at a fresh base address each time:

```console
$ ./prog
&ttl = 0x7fff53e495ac
```

Same program, a different address. Never write a test, or a lesson, that depends on a
particular address. What is stable is the *relationship*: `p == &ttl`, and `*p == ttl`.

## A pointer has a type, and the type is half the information

A pointer is not just an address. `int *` and `char *` both hold an address of the same
width, but they mean different things, because the type tells `*` how many bytes to read
and how to interpret them. Dereferencing an `int *` reads four bytes as an integer;
dereferencing a `char *` reads one byte as a character.

```c
#include <stdio.h>

int main(void) {
    int  count = 7;
    char flag  = 'Y';
    int  *pc = &count;
    char *pf = &flag;

    printf("int*  is %d bytes, points at %d\n", (int)sizeof pc, *pc);
    printf("char* is %d bytes, points at %c\n", (int)sizeof pf, *pf);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
int*  is 8 bytes, points at 7
char* is 8 bytes, points at Y
```

Both pointers are 8 bytes on this machine, because an address is an address regardless
of what it points at (on x86-64 that is a 64-bit number). But `*pc` yields an `int` and
`*pf` yields a `char`, decided entirely by the pointer's type, not by the bytes in
memory. This is why a pointer's type is load-bearing: it is the instruction for reading
what is there. Give a pointer the wrong type and `*` will misread the bytes, which is a
whole family of bugs you will meet later.

## Reading and writing are the same operator

`*p` is an expression that stands for the object itself. On the right of an assignment it
reads that object; on the left it writes it. `int x = *p;` copies the pointed-to value
into `x`; `*p = 10;` stores `10` where `p` points. There is no separate "set through
pointer" operator: the same `*p` is a readable and writable name for the target. Keep
that in mind when you pass `&something` to a function, because the function can now write
your variable, not just read it.

## Check yourself

```quiz
id: what-is-a-pointer
question: What does the value of an `int *` hold?
options:
  - text: The address in memory where an `int` lives.
    correct: true
    why: A pointer is a value that holds an address; its type says what sort of object is there.
  - text: A copy of the `int`'s value.
    why: That is what dereferencing gives you. The pointer itself holds the address, not the value.
  - text: The name of the variable, as text.
    why: There are no variable names at run time; a pointer is a numeric address.
  - text: An index into a table the runtime keeps.
    why: C has no such table. The pointer is the machine address itself.
explain: A pointer holds an address. `*` follows that address to the object; the pointer's type says how to read it.
```

```quiz
id: trace-indirection
question: "`int a = 5; int *p = &a; *p = *p + 3; printf(\"%d\\n\", a);`. What prints, or is it undefined?"
options:
  - text: "8"
    correct: true
    why: "`*p` names `a`, so `*p = *p + 3` reads 5, adds 3, and writes 8 back into `a`."
  - text: "5"
    why: Writing through `p` changes `a`, because `p` holds `a`'s address.
  - text: "3"
    why: "`*p + 3` is 8, not 3; the old value is read before the write."
  - text: "It is undefined: you cannot change a variable through a pointer."
    why: "This is exactly what pointers are for, and it is fully defined here."
explain: "`*p` is a writable name for `a`. The statement reads `a` (5), adds 3, and stores 8 in `a`."
```

```quiz
id: pointer-size
question: On this x86-64 machine, what is `sizeof(char *)` compared with `sizeof(int *)`?
options:
  - text: Equal, because both hold an address, which is 8 bytes here.
    correct: true
    why: A pointer's size is the width of an address, independent of the pointed-to type.
  - text: "`char *` is 1 byte and `int *` is 4 bytes."
    why: That is the size of the pointed-to type, not of the pointer. Both pointers are 8 bytes.
  - text: It depends on how many objects each points at.
    why: A pointer holds one address of fixed width regardless of what is there.
  - text: "`int *` is larger because an `int` is larger."
    why: The pointed-to type sets how `*` reads memory, not how wide the address is.
explain: Every object pointer on this machine is an 8-byte address. The type governs dereferencing, not the pointer's own size.
```

## Build it yourself

```task
id: write-through-pointer
title: Change a value through a pointer
goal: |
  In `~/lab/pointers/indirect`, write `main.c` that declares `int ttl = 64;`, takes a
  pointer to it, decrements the value by one *through the pointer* (not by touching
  `ttl` directly), and prints exactly:

  ```
  ttl via pointer = 63
  ```
hints:
  - "`int *p = &ttl;` makes `p` point at `ttl`."
  - "`*p = *p - 1;` reads and writes `ttl` through the pointer."
folder: /home/learner/lab/pointers/indirect
setup: |
  mkdir -p /home/learner/lab/pointers/indirect
  [ -f /home/learner/lab/pointers/indirect/main.c ] && exit 0
  cat > /home/learner/lab/pointers/indirect/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int ttl = 64;
      printf("ttl via pointer = %d\n", ttl);
      return 0;
  }
  C
checks:
  - name: the program decrements through a pointer
    run: cy-run /home/learner/lab/pointers/indirect
    expect: "ttl via pointer = 63"
  - name: the source uses the indirection operator
    run: grep -q '\*p' /home/learner/lab/pointers/indirect/main.c
solution: |
  cd /home/learner/lab/pointers/indirect
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int ttl = 64;
      int *p = &ttl;
      *p = *p - 1;
      printf("ttl via pointer = %d\n", ttl);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
The commonest beginner slip is to confuse the address with the value: printing a
pointer where you meant to print what it points at.

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:6:20: warning: format '%d' expects argument of type 'int', but argument 2 has type 'int *' [-Wformat=]
    6 |     printf("ttl = %d\n", p);
      |                   ~^     ~
      |                    |     |
      |                    int   int *
      |                   %ls
```

`-Wformat` (part of `-Wall`) caught that `p` is an `int *`, not an `int`: you wanted
`*p`. Clang words the same warning its own way and still names both types:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:6:26: warning: format specifies type 'int' but the argument has type 'int *' [-Wformat]
    6 |     printf("ttl = %d\n", p);
      |                   ~~     ^
1 warning generated.
```

The fix is `*p` to print the pointed-to `int`, or `%p` with `(void*)p` if you really did
want the address. Reaching for `*` when you mean the value, and `&` when you mean the
address, is the habit this module builds.
````
