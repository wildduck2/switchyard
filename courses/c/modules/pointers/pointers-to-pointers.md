---
id: pointers-to-pointers
title: Pointers to pointers
summary: Use a pointer to a pointer so a function can change which object the caller's pointer points at, and read the extra level of indirection without losing the thread.
minutes: 15
objectives:
  - Declare and dereference an int ** and follow each level of indirection
  - Pass the address of a pointer so a function can re-point the caller's pointer
  - Explain why passing a pointer by value cannot change the caller's pointer
sources:
  - title: "cppreference: Pointer declaration"
    url: https://en.cppreference.com/w/c/language/pointer
  - title: "cppreference: Array declaration"
    url: https://en.cppreference.com/w/c/language/array
  - title: "Modern C, 3rd edition: Pointers"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
resources:
  - title: "Beej's Guide to C: Pointers II"
    url: https://beej.us/guide/bgc/html/split/pointers2.html
    kind: guide
    note: A second pass over pointers that works through multiple levels of indirection.
---

A pointer is an object, and like any object it has an address, so you can point at it.
A **pointer to a pointer**, `int **`, holds the address of an `int *`. The reason this
matters is concrete and shows up constantly: a function receives a copy of its
arguments, so if you want a function to change *which object your pointer points at*, a
plain `int *` is not enough, it can only change the pointed-to `int`. You have to hand it
the address of your pointer, an `int **`, so it can write a new address into the pointer
itself. This lesson is that one move, and how to read the extra `*` without getting lost.

## One more level of the same idea

Everything you know about `&` and `*` repeats at the next level. If `p` is an `int *`,
then `&p` is an `int **`: the address of the pointer. Dereferencing it once, `*pp`, gives
back the `int *`; dereferencing twice, `**pp`, gives the `int`.

```text
   int value = 200;
   int *p    = &value;     p  holds the address of value
   int **pp  = &p;         pp holds the address of p

   pp  --->  p  --->  value
   *pp is p          **pp is value
```

```c
#include <stdio.h>

void aim_at(int **slot, int *target) {
    *slot = target;              // writes through two levels: changes the caller's pointer
}

int main(void) {
    int primary = 100;
    int backup  = 200;

    int *current = &primary;
    printf("current -> %d\n", *current);

    aim_at(&current, &backup);   // pass the address OF the pointer
    printf("current -> %d\n", *current);

    int **pp = &current;         // a pointer to the pointer
    printf("**pp = %d, levels cost %d bytes each\n", **pp, (int)sizeof(int *));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
current -> 100
current -> 200
**pp = 200, levels cost 8 bytes each
```

`aim_at` takes an `int **`. Inside it, `*slot` is the caller's pointer `current`, and
`*slot = target` writes `backup`'s address into `current`. That is why the second print
shows `200`: the function changed which object `current` points at, not the value of any
`int`. The call passes `&current`, the address of the pointer, which is the whole trick.
Every level is just another 8-byte address; the only new skill is counting the stars.

## Why a plain pointer cannot do it

It is tempting to pass the pointer itself and assign to it inside the function. That
compiles, but it changes nothing the caller can see, because the function got a *copy* of
the pointer:

```c
#include <stdio.h>

void aim_at(int *slot, int *target) {
    slot = target;               // only the local copy moves
}

int main(void) {
    int primary = 100, backup = 200;
    int *current = &primary;
    aim_at(current, &backup);
    printf("current -> %d\n", *current);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'aim_at':
main.c:3:18: warning: parameter 'slot' set but not used [-Wunused-but-set-parameter]
    3 | void aim_at(int *slot, int *target) {
      |             ~~~~~^~~~
current -> 100
```

`current` is still `100`: `aim_at` reassigned its own local `slot`, which vanished when
the function returned. The compiler even hints at the waste, "parameter set but not
used", because the write to `slot` has no effect anyone can observe. To change the
caller's pointer you must pass its address, `int **`, and assign through `*slot`. This is
the same reason a function that wants to change an `int` takes `int *`: to change an
`X`, take a pointer to `X`. To change an `int *`, take a pointer to `int *`.

## Arrays of pointers, in one line

The other common `int **` is an array of pointers. A row of `int *` values sits in
memory like any array, and its name decays to the address of its first element, an
`int **`. You will meet this properly with arrays and with the argument vector
`char **argv`; for now it is enough to recognize the type. A quick look, with a minimal
local array (arrays are [[arrays-and-strings]]):

```c
int a = 1, b = 2, c = 3;
int *row[3] = { &a, &b, &c };   // three pointers in a row
int **pp = row;                 // row decays to int **
// *pp is &a, **pp is 1; *(pp + 1) is &b, **(pp + 1) is 2
```

Both uses are the same type for the same reason: an `int **` is the address of an
`int *`, whether that `int *` is a single variable or the first of several.

## Check yourself

```quiz
id: levels
question: "If `int value = 9; int *p = &value; int **pp = &p;`, what is `**pp`?"
options:
  - text: "9, the `int` two levels down."
    correct: true
    why: "`*pp` is `p`, and `*p` is `value`, so `**pp` is `9`."
  - text: "The address of `value`."
    why: That is `*pp` (which equals `p`), after one dereference, not two.
  - text: "The address of `p`."
    why: That is `pp` itself, before any dereference.
  - text: It is undefined; you cannot chain dereferences.
    why: 'Chaining is defined: each `*` follows one level.'
explain: "`pp` -> `p` -> `value`. `*pp` is `p`; `**pp` is `value`, which is `9`."
```

```quiz
id: trace-retarget
question: "A function `void set(int **s, int *t){ *s = t; }` is called as `set(&q, &y)` where `int *q = &x;`. After the call, what does `q` point at?"
options:
  - text: "`y`, because `*s` is `q` and the function wrote `&y` into it."
    correct: true
    why: Passing `&q` lets the function assign through `*s`, changing `q` to point at `y`.
  - text: "Still `x`, because functions cannot change the caller's pointer."
    why: They can, when handed the pointer's address; that is what `int **` is for.
  - text: "`y`'s value copied into `x`."
    why: No `int` is written; only which object `q` points at changes.
  - text: It is undefined behaviour.
    why: Assigning through a valid `int **` is well defined.
explain: "`set` receives `&q`, so `*s` names `q`. `*s = t` makes `q` point at `y`."
```

```quiz
id: why-double-star
question: Why must a function take `int **` to change which object the caller's `int *` points at?
options:
  - text: Arguments are passed by value, so only the pointer's address lets the function reach the caller's pointer.
    correct: true
    why: A copy of the pointer cannot be reassigned in a way the caller sees; its address can.
  - text: Because `int *` cannot be a parameter type.
    why: It can; it just cannot let the function re-point the caller's pointer.
  - text: Because `**` is faster than `*`.
    why: Speed is irrelevant; the issue is reaching the caller's pointer object.
  - text: It does not; assigning to an `int *` parameter changes the caller's pointer.
    why: That assigns only the local copy, which the caller never sees.
explain: C passes copies. To modify the caller's pointer, pass its address as `int **` and assign through it.
```

## Build it yourself

```task
id: retarget-pointer
title: Re-point a caller's pointer
goal: |
  In `~/lab/pointers/retarget`, write `main.c` with a function
  `void retarget(int **slot, int *target)` that makes the caller's pointer point at
  `target`. In `main`, set `int *current = &primary;` (with `primary = 1`, `backup = 2`),
  print the value, call `retarget` to aim `current` at `backup`, and print again. Output
  exactly:

  ```
  before = 1
  after = 2
  ```
hints:
  - "The parameter is `int **slot`; inside, `*slot = target;` changes the caller's pointer."
  - "Call it as `retarget(&current, &backup);`, passing the address of the pointer."
folder: /home/learner/lab/pointers/retarget
setup: |
  mkdir -p /home/learner/lab/pointers/retarget
  [ -f /home/learner/lab/pointers/retarget/main.c ] && exit 0
  cat > /home/learner/lab/pointers/retarget/main.c <<'C'
  #include <stdio.h>

  int main(void) {
      int primary = 1, backup = 2;
      int *current = &primary;
      (void)backup;
      printf("before = %d\n", *current);
      printf("after = %d\n", *current);
      return 0;
  }
  C
checks:
  - name: the function re-points the caller's pointer
    run: cy-run /home/learner/lab/pointers/retarget
    expect: |-
      before = 1
      after = 2
  - name: the source uses a pointer to a pointer
    run: grep -q 'int \*\*' /home/learner/lab/pointers/retarget/main.c
solution: |
  cd /home/learner/lab/pointers/retarget
  cat > main.c <<'C'
  #include <stdio.h>

  static void retarget(int **slot, int *target) {
      *slot = target;
  }

  int main(void) {
      int primary = 1, backup = 2;
      int *current = &primary;
      printf("before = %d\n", *current);
      retarget(&current, &backup);
      printf("after = %d\n", *current);
      return 0;
  }
  C
  gcc -std=c23 -Wall -Wextra main.c -o prog
  ./prog
```

````mistakes
The easiest `int **` bug is losing count of the stars: passing a pointer where an
address of a pointer is wanted, so the function gets an `int *` instead of an `int **`.

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:11:14: error: passing argument 1 of 'retarget' from incompatible pointer type [-Wincompatible-pointer-types]
   11 |     retarget(current, &backup);
      |              ^~~~~~~
      |              |
      |              int *
main.c:3:28: note: expected 'int **' but argument is of type 'int *'
    3 | static void retarget(int **slot, int *target) {
      |                      ~~~~~~^~~~
```

The error names exactly what went wrong: the function `expected 'int **'` but got
`int *`, because the call passed `current` rather than `&current`. The fix is the
ampersand: `retarget(&current, &backup)`. When a level of indirection goes missing, the
compiler usually tells you both the type it wanted and the type it got, so read those two
lines and count the stars.
````
