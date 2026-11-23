---
id: reading-declarations
title: Reading declarations
summary: Decode any C declaration by the spiral rule, starting at the name and reading outward, so a pointer to an array or a pointer to a function stops looking like a puzzle.
minutes: 15
objectives:
  - Apply the spiral (right-left) rule to read a declaration from its name outward
  - Tell a pointer to an array from an array of pointers, and a function pointer from a function returning a pointer
  - Write the declaration you mean instead of guessing at parentheses
sources:
  - title: "cppreference: Declarations"
    url: https://en.cppreference.com/w/c/language/declarations
  - title: "cppreference: Pointer declaration"
    url: https://en.cppreference.com/w/c/language/pointer
  - title: "N3220 (C23 working draft): Declarators"
    url: https://www.open-std.org/jtc1/sc22/wg14/www/docs/n3220.pdf
resources:
  - title: "cdecl: C gibberish to English"
    url: https://cdecl.org/
    kind: tool
    note: Type a declaration and it tells you what it means, in English, both ways.
---

C's declaration syntax is famously hard to read, and the reason is a design choice,
"declaration mirrors use". You declare `int *p` because the use `*p` is an `int`, and you
declare `int a[3]` because the use `a[0]` is an `int`. When declarations get bigger, the
`*`, `[]` and `()` pile up around the name and the mirror gets confusing. A mechanical
rule always works, the *spiral* or right-left rule. Start at the name and read outward,
taking what is on the right before what is on the left. Once you have it, a pointer to a
function returning a pointer stops being a riddle. This lesson covers that rule and the
declarations worth recognizing on sight.

## The rule: start at the name, go right, then left

Find the identifier being declared, then read in a spiral. Look right for `[]`, an
array, or `()`, a function, then look left for `*`, a pointer, and keep alternating
outward until you reach the base type. Parentheses group and override that order, as in
arithmetic:

```text
   int *p;              p -> left is *  -> "pointer to"      -> int
                        "p is a pointer to int"

   int (*fp)(int);      fp -> right (blocked by ) ... left * -> "pointer to"
                        -> right () "function (int) returning" -> int
                        "fp is a pointer to function (int) returning int"

   int (*ap)[3];        ap -> left *   -> "pointer to"
                        -> right [3] "array 3 of" -> int
                        "ap is a pointer to array 3 of int"
```

The parentheses steer the spiral. In `int (*fp)(int)`, the `(*fp)` makes you take the
`*`, a pointer, before the `()`, a function, so `fp` is a pointer to a function. Remove
those parentheses, as in `int *fp(int)`, and the default order, right before left, takes
the `()` first, so it is a function returning `int *`. The same tokens with one pair of
parentheses more or less have two unrelated meanings. Here are the shapes worth
recognizing on sight, in a program that compiles and runs:

```c
#include <stdio.h>

static int inc(int n) { return n + 1; }

int main(void) {
    int value = 41;

    int *p = &value;                 // p: pointer to int
    int (*fp)(int) = inc;            // fp: pointer to function (int) returning int
    int (*ap)[3];                    // ap: pointer to array of 3 int

    int row[3] = {7, 8, 9};
    ap = &row;                       // the array only to exercise ap; arrays are module 5

    printf("*p        = %d\n", *p);
    printf("fp(*p)    = %d\n", fp(*p));
    printf("(*ap)[2]  = %d\n", (*ap)[2]);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
*p        = 41
fp(*p)    = 42
(*ap)[2]  = 9
```

Each use mirrors its declaration. `fp` was declared `int (*fp)(int)`, so the use
`fp(*p)` is an `int`. `ap` was declared `int (*ap)[3]`, so `*ap` is the array and
`(*ap)[2]` is an `int`. Reading the declaration tells you how to use the name, and
writing the use you want tells you how to shape the declaration.

## Array of pointers versus pointer to an array

The pair that trips most people is `[]` against `*`, because `[]` binds tighter, being
on the right. Compare:

```text
   int *q[3];       q -> right [3] "array 3 of" -> left * "pointer to" -> int
                    "q is an array of 3 pointers to int"

   int (*r)[3];     r -> left * "pointer to" -> right [3] "array 3 of" -> int
                    "r is a pointer to an array of 3 int"
```

`int *q[3]` is three pointers, an array whose elements are `int *`. `int (*r)[3]` is one
pointer, aimed at an array of three `int`. The parentheses flip which binds first. When
you are unsure, name the thing from the inside out, or paste it into the `cdecl` tool in
this lesson's resources, which translates in both directions.

## Check yourself

```quiz
id: read-fp
question: What does `double (*g)(double)` declare?
options:
  - text: "`g` is a pointer to a function taking a `double` and returning a `double`."
    correct: true
    why: "The `(*g)` takes the pointer first, then the `()` makes it a function type."
  - text: "`g` is a function returning a pointer to `double`."
    why: "That would be `double *g(double)`, without the parentheses around `*g`."
  - text: "`g` is an array of function pointers."
    why: There is no `[]`, so no array is involved.
  - text: "`g` is a pointer to a `double`."
    why: The `(double)` makes it a function type, not a plain data pointer.
explain: 'Parentheses around `*g` bind the pointer to the function type, so `g` is a pointer to `double(double)`.'
```

```quiz
id: array-vs-pointer
question: How do `int *a[4]` and `int (*b)[4]` differ?
options:
  - text: "`a` is an array of 4 pointers to int, and `b` is a pointer to an array of 4 int."
    correct: true
    why: "`[]` binds before `*` in `a`, and the parentheses make `*` bind first in `b`."
  - text: They are two spellings of the same type.
    why: The parentheses change which of `*` and `[]` binds first, giving different types.
  - text: "`a` is a pointer to an array, and `b` is an array of pointers."
    why: It is the other way around, and the parenthesized one is the pointer to an array.
  - text: Both are arrays of pointers.
    why: Only `a` is. `b` is a single pointer to an array.
explain: "`int *a[4]` reads `[]` first, giving an array of pointers, and `int (*b)[4]` reads `*` first, giving a pointer to an array."
```

```quiz
id: missing-parens
question: "You wrote `int *make(void)` meaning a pointer to a function. What did you declare?"
options:
  - text: A function named `make` taking no arguments and returning `int *`.
    correct: true
    why: Without parentheses around `*make`, the `()` binds first, so it is a function returning `int *`.
  - text: A pointer to a function returning `int`.
    why: That needs `int (*make)(void)`, with the parentheses around `*make`.
  - text: A pointer to an `int`.
    why: The `(void)` makes it a function, not a plain pointer.
  - text: A syntax error.
    why: It is valid, and it declares a function, not a function pointer.
explain: "`int *make(void)` is a function returning `int *`. For a function pointer, parenthesize: `int (*make)(void)`."
```

## Build it yourself

```task
id: declare-fp
title: Declare and use a function pointer
goal: |
  In `~/lab/pointers/declare`, write `main.c` with a function `int twice(int n)` that
  returns `n * 2`. In `main`, declare a pointer to a function taking an `int` and
  returning an `int`, assign `twice` to it, call it on `21` through the pointer, and
  print exactly:

  ```
  twice(21) = 42
  ```
hints:
  - "The declaration is `int (*fp)(int) = twice;`, with parentheses around `*fp`."
  - "Call it as `fp(21)`, and the result is `twice(21)`."
folder: /home/learner/lab/pointers/declare
setup: |
  mkdir -p /home/learner/lab/pointers/declare
  [ -f /home/learner/lab/pointers/declare/main.c ] && exit 0
  cat > /home/learner/lab/pointers/declare/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("twice(21) = 0\n");
      return 0;
  }
  C
checks:
  - name: the function pointer calls through to twice
    run: cy-run /home/learner/lab/pointers/declare
    expect: "twice(21) = 42"
  - name: the source declares a function pointer
    run: grep -q '(\*fp)(int)' /home/learner/lab/pointers/declare/main.c
solution: |
  cd /home/learner/lab/pointers/declare
  cat > main.c <<'C'
  #include <stdio.h>

  static int twice(int n) { return n * 2; }

  int main(void) {
      int (*fp)(int) = twice;
      printf("twice(21) = %d\n", fp(21));
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
The classic declaration bug is leaving out the parentheses that make a function
pointer, and then trying to initialize the result like a variable. `int *fp(int) = inc;`
declares a function `fp`, which cannot be given an initializer:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:4:5: error: function 'fp' is initialized like a variable
    4 |     int *fp(int) = inc;   // meant int (*fp)(int)
      |     ^~~
```

Clang says the same in its own words:

```console
$ clang -std=c23 -Wall -Wextra main.c -o prog
main.c:4:10: error: illegal initializer (only variables can be initialized)
    4 |     int *fp(int) = inc;   // meant int (*fp)(int)
      |          ^
1 error generated.
```

Both compilers are telling you that you declared a function, not a pointer. The spiral
reads `()` before `*`, so `fp` is a function returning `int *`, and a function cannot
have `= inc`. The fix is the parentheses the rule shows you need, as in
`int (*fp)(int) = inc;`. When a declaration does not do what you meant, read it by the
spiral, and you will usually find a parenthesis missing or out of place.
````
