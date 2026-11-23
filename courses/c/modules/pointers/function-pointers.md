---
id: function-pointers
title: Function pointers
summary: Hold a function's address in a variable, call through it, and pass one function to another as a callback so behaviour becomes data you can choose at run time.
minutes: 16
objectives:
  - Declare a function pointer and assign a function to it
  - Call a function through a pointer, with and without explicit * and &
  - Pass a function as a callback parameter to vary what another function does
sources:
  - title: "cppreference: Pointer declaration"
    url: https://en.cppreference.com/w/c/language/pointer
  - title: "cppreference: Function declarations"
    url: https://en.cppreference.com/w/c/language/function_declaration
  - title: "Modern C, 3rd edition: Function pointers"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "cppreference: qsort"
    url: https://en.cppreference.com/w/c/algorithm/qsort
    kind: reference
    note: The standard library's canonical callback, a comparison function passed by pointer.
---

A function lives at an address, just as data does, and that address has a type, the
function's signature. A *function pointer* holds such an address, so you can store a
function in a variable, keep a function in a table and pass a function to another
function. That last use matters most. With a *callback* you write a routine once, and
the caller plugs in the behaviour, such as a comparison, an event handler or an
operation to apply, so behaviour becomes a value you choose at run time. This lesson
covers the syntax, which looks strange at first, and the pattern that makes it worth
learning.

## A function's name is its address

Write a function's name without parentheses and you get its address, with no `&`
needed, although `&` is allowed and means the same thing. You spell the type of that
address by moving the name into `(*name)` in a declaration that otherwise looks like the
function's:

```text
   int add(int, int);           a function
   int (*f)(int, int);          f: a pointer to such a function

   f = add;      or   f = &add;      (same thing)
   f(3, 4);      or   (*f)(3, 4);    (same thing)
```

The parentheses around `*f` are required. Without them, `int *f(int, int)` is a
function returning `int *`, a completely different thing, which the next lesson picks
apart. Here is the idea in a running program:

```c
#include <stdio.h>

static int add(int a, int b) { return a + b; }
static int sub(int a, int b) { return a - b; }

static int combine(int (*op)(int, int), int x, int y) {
    return op(x, y);             // call through the pointer
}

int main(void) {
    int (*f)(int, int) = add;    // the function's name is its address
    printf("f(3, 4)        = %d\n", f(3, 4));
    printf("(*f)(3, 4)     = %d\n", (*f)(3, 4));

    printf("combine(add..) = %d\n", combine(add, 10, 3));
    printf("combine(sub..) = %d\n", combine(sub, 10, 3));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
f(3, 4)        = 7
(*f)(3, 4)     = 7
combine(add..) = 13
combine(sub..) = 7
```

`f` is a pointer to "function taking two `int`s and returning `int`", and `f = add`
stored `add`'s address in it. `f(3, 4)` and `(*f)(3, 4)` are identical calls. You may
call through a function pointer with or without the explicit `*`, because a function's
name and a pointer to it are interchangeable at the call, and both yield `7`.

## A callback is behaviour passed as an argument

`combine` shows why this is useful. It does not know whether it is adding or
subtracting. It takes a function pointer `op` and calls `op(x, y)`, and the caller
decides by passing `add` or `sub`, so one `combine` gives two behaviours, chosen where it
is called. Every callback in C has this shape. A function takes a function pointer
parameter and calls it, and you supply the function that fills in the specific step.

The standard library's `qsort` works this way. You give it the array and a pointer to
a comparison function, and `qsort` calls your comparison whenever it needs to order two
elements, without ever knowing what they are. The sorting logic is written once, and the
decision about which comes first is a callback you pass in. You will write such a
comparator when arrays and `qsort` arrive, and the type you are learning now, a function
pointer parameter, is what makes it possible.

A function pointer is an ordinary value, so you can also keep one in a variable,
reassign it to pick between behaviours at run time, and call it later:

```c
int (*op)(int, int) = add;
if (subtract_mode)
    op = sub;
int result = op(x, y);   // whichever was chosen
```

A table of them, `int (*ops[2])(int, int) = { add, sub };`, is a jump table, which
dispatches on an index instead of a chain of `if`s. That array form waits for
[[arrays-and-strings]], but it is the same pointer type stored several times.

## Check yourself

```quiz
id: fp-decl
question: Which declares `f` as a pointer to a function taking two `int`s and returning `int`?
options:
  - text: "`int (*f)(int, int);`"
    correct: true
    why: The parentheses around `*f` bind the pointer to the function type.
  - text: "`int *f(int, int);`"
    why: That declares a function returning `int *`, not a pointer to a function.
  - text: "`int f(int, int)*;`"
    why: That is not valid declaration syntax.
  - text: "`int (*f)(int, int)*;`"
    why: The trailing `*` is a syntax error.
explain: "`int (*f)(int, int)` is a function pointer, and without the inner parentheses it becomes a function returning `int *`."
```

```quiz
id: trace-callback
question: "Given `int mul(int a,int b){return a*b;}` and `int run(int (*op)(int,int),int x,int y){return op(x,y);}`, what does `run(mul, 4, 5)` return?"
options:
  - text: "20"
    correct: true
    why: "`run` calls `op(4, 5)`, and `op` is `mul`, so it returns `4 * 5`."
  - text: "9"
    why: That would be addition, and the callback passed is `mul`.
  - text: The address of `mul`.
    why: "`run` calls through the pointer and returns the result, not the address."
  - text: It is undefined because you cannot pass a function.
    why: Passing a function, meaning its address, to a function pointer parameter is well defined.
explain: "`run` invokes the callback `op`, which is `mul`, so it computes `4 * 5`, which is 20."
```

```quiz
id: name-is-address
question: "For a function `void f(void);`, what is the type and value of the expression `f` (no parentheses)?"
options:
  - text: Its address, of type `void (*)(void)`, and `&f` gives the same thing.
    correct: true
    why: A function name without parentheses is its address, and `&` is allowed but not needed.
  - text: A call to `f`, running its body.
    why: A call needs parentheses, `f()`. Bare `f` is the function's address.
  - text: A syntax error, because you must write `&f`.
    why: Bare `f` is valid and already yields the address.
  - text: The function's return value.
    why: No call happens, so there is no return value, and `f` is the address.
explain: A function name decays to its address. `f` and `&f` both give a `void (*)(void)`.
```

## Build it yourself

```task
id: pass-a-callback
title: Pass an operation as a callback
goal: |
  In `~/lab/pointers/callback`, write `main.c` with two functions
  `int add(int, int)` and `int mul(int, int)`, and a function
  `int combine(int (*op)(int, int), int x, int y)` that returns `op(x, y)`. Call
  `combine` once with `add` and once with `mul`, both on `6` and `7`, and print exactly:

  ```
  add = 13
  mul = 42
  ```
hints:
  - "The callback parameter is `int (*op)(int, int)`, and inside `combine` you call `op(x, y)`."
  - "Pass the function by name, as in `combine(add, 6, 7)`."
folder: /home/learner/lab/pointers/callback
setup: |
  mkdir -p /home/learner/lab/pointers/callback
  [ -f /home/learner/lab/pointers/callback/main.c ] && exit 0
  cat > /home/learner/lab/pointers/callback/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("add = 0\n");
      printf("mul = 0\n");
      return 0;
  }
  C
checks:
  - name: combine applies each callback
    run: cy-run /home/learner/lab/pointers/callback
    expect: |-
      add = 13
      mul = 42
  - name: the source takes a function pointer parameter
    run: grep -q '(\*op)(int, int)' /home/learner/lab/pointers/callback/main.c
solution: |
  cd /home/learner/lab/pointers/callback
  cat > main.c <<'C'
  #include <stdio.h>

  static int add(int a, int b) { return a + b; }
  static int mul(int a, int b) { return a * b; }

  static int combine(int (*op)(int, int), int x, int y) {
      return op(x, y);
  }

  int main(void) {
      printf("add = %d\n", combine(add, 6, 7));
      printf("mul = %d\n", combine(mul, 6, 7));
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
A function pointer carries the full signature, and assigning a function with the wrong
signature is a type error. Here a three-argument function is assigned to a pointer to a
two-argument function:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:4:27: error: initialization of 'int (*)(int,  int)' from incompatible pointer type 'int (*)(int,  int,  int)' [-Wincompatible-pointer-types]
    4 |     int (*op)(int, int) = scale;
      |                           ^~~~~
main.c:2:12: note: 'scale' declared here
    2 | static int scale(int a, int b, int c) { return a * b * c; }
      |            ^~~~~
```

Clang spells out that the function pointer types do not match:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:4:11: error: incompatible function pointer types initializing 'int (*)(int, int)' with an expression of type 'int (int, int, int)' [-Wincompatible-function-pointer-types]
    4 |     int (*op)(int, int) = scale;
      |           ^               ~~~~~
1 error generated.
```

The signature is part of the type, so the number of parameters and their types must
match exactly. Calling through a mismatched pointer would be undefined behaviour, so the
compiler does you a favour by stopping the assignment. Fix the pointer's declared
signature to match the function you mean to store.
````
