---
id: the-stack-frame
title: The stack frame
summary: Picture the stack frame a call gets and gives back, and see why a pointer to a local goes stale the moment the function returns, with the sanitizer that catches it.
minutes: 16
objectives:
  - Describe a call's stack frame and what happens to it on return
  - Explain why returning the address of a local is a dangling pointer
  - Read the compiler warning and the AddressSanitizer report that catch it
sources:
  - title: "cppreference: Lifetime"
    url: https://en.cppreference.com/w/c/language/lifetime
  - title: "Modern C, 3rd edition: Function calls and the stack"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "GCC: Options to request or suppress warnings"
    url: https://gcc.gnu.org/onlinedocs/gcc/Warning-Options.html
resources:
  - title: "AddressSanitizer: stack-use-after-return"
    url: https://clang.llvm.org/docs/AddressSanitizer.html
    kind: reference
    note: What the sanitizer detects and how it is turned on.
---

A function's automatic variables live in a block of stack that the function's code
reserves when it is entered, its *stack frame*. When the function returns, it hands that
block straight back for the next call to reuse. Nothing is cleared, and the frame is only
marked free. So a pointer to a local is valid only while the call that owns the local is
running, and in fact only until the end of the block that declares it. This lesson makes
the frame concrete, because handing back a pointer into a frame that is already gone is
one of the most common memory bugs in C.

## A frame is reserved, then given back

Picture the stack while `main` calls `seen`, which calls `stamp`. Each call owns one
frame, and the newest is on top. When a call returns, its frame is popped, and the space
is the next call's to overwrite.

```text
         while stamp() runs            after stamp() returns
       +---------------------+       +---------------------+
top -> | stamp: buf[16], id  |       |  (free: reused by   |
       +---------------------+       |   the next call)    |
       | seen: n, label      |  -->  +---------------------+
       +---------------------+       | seen: n, label      |
       | main: argc, ...     |       +---------------------+
       +---------------------+       | main: argc, ...     |
                                     +---------------------+
```

The address of `buf` is a real address while `stamp` runs. The moment `stamp` returns,
that address still names the same bytes, but they no longer belong to `buf`, and the next
call will put its own locals there. A pointer holding that address is now *dangling*,
pointing at storage whose lifetime has ended.

## Returning a local's address

This is the bug in its simplest form. `stash` saves the address of its local into a
global and returns, and `main` reads through the saved pointer after the frame is gone:

```c
#include <stdio.h>

static int *saved;

static void stash(void) {
    int frame_id = 0xBEEF;   // lives only while stash runs
    saved = &frame_id;       // keep its address past the return
}

int main(void) {
    stash();
    printf("%d\n", *saved);  // read the slot after the frame is gone
    return 0;
}
```

Reading `*saved` is *undefined behaviour*. The object `frame_id` no longer exists, so
the standard says nothing about what the read does. It might print `48879`, might print
garbage or might crash, and the result can change with the optimizer. Undefined behaviour
is not a value you can reason about. It is the absence of any guarantee. The way to see
it clearly is to build with *AddressSanitizer*, or ASan, which adds a check to the
program's memory accesses and stops it at the first invalid one:

```console
$ gcc -g -fsanitize=address,undefined main.c -o prog
$ ./prog
=================================================================
==6221==ERROR: AddressSanitizer: stack-use-after-return on address 0x7b38012f0020 at pc 0x55a435e1a3ef bp 0x7fffcc574be0 sp 0x7fffcc574bd0
READ of size 4 at 0x7b38012f0020 thread T0
    #0 0x55a435e1a3ee in main /home/learner/cap/sar2/main.c:12
Address 0x7b38012f0020 is located in stack of thread T0 at offset 32 in frame
    #0 0x55a435e1a278 in stash /home/learner/cap/sar2/main.c:5

  This frame has 1 object(s):
    [32, 36) 'frame_id' (line 6) <== Memory access at offset 32 is inside this variable
SUMMARY: AddressSanitizer: stack-use-after-return /home/learner/cap/sar2/main.c:12 in main
```

Read the report from the top. The kind is *stack-use-after-return*, a read of a stack
slot after the frame that owned it returned. The `READ of size 4` is the `int`. The two
stack traces are the two halves of the bug. The access happened in `main` at line 12, and
the address belongs to `frame_id`, declared on line 6 in the frame of `stash`, the
function that starts on line 5. ASan names the dead variable for you. The addresses
change from run to run.

The report is cut here after its summary line. The full one also lists the C library
frames below `main`, a hint about false positives and a map of ASan's shadow memory, but
the lines above carry the diagnosis. This check is on by default in current GCC and Clang.
Run the same program with `ASAN_OPTIONS=detect_stack_use_after_return=0` and it prints
`48879`, the stale value, with no complaint. The rest of the module uses the same habit,
building with `-fsanitize=address` and letting the tool point at the exact line.

## The compiler often warns first

When a function returns the address of its local directly, the compiler can see the
mistake without running anything. Here is `latest.c`:

```c
int *latest(void) {
    int frame_id = 0xBEEF;
    return &frame_id;
}

int main(void) {
    return *latest() == 0xBEEF;
}
```

GCC warns:

```console
$ gcc -std=c23 -Wall -Wextra latest.c -o latest
latest.c: In function 'latest':
latest.c:3:12: warning: function returns address of local variable [-Wreturn-local-addr]
    3 |     return &frame_id;
      |            ^~~~~~~~~
```

Clang catches the same mistake under a different flag name and wording:

```console
$ clang -std=c23 -Wall -Wextra latest.c -o latest
latest.c:3:13: warning: address of stack memory associated with local variable 'frame_id' returned [-Wreturn-stack-address]
    3 |     return &frame_id;
      |             ^~~~~~~~
1 warning generated.
```

GCC calls it `-Wreturn-local-addr` and Clang calls it `-Wreturn-stack-address`. Both are
on by default, even without `-Wall`.

GCC can also follow the address one step further. Its `-Wdangling-pointer` warning, part
of `-Wall`, sees `stash` store the address of its local in a global, so building the first
program in this lesson already warns:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'stash':
main.c:7:11: warning: storing the address of local variable 'frame_id' in 'saved' [-Wdangling-pointer=]
    7 |     saved = &frame_id;       // keep its address past the return
      |     ~~~~~~^~~~~~~~~~~
main.c:6:9: note: 'frame_id' declared here
    6 |     int frame_id = 0xBEEF;   // lives only while stash runs
      |         ^~~~~~~~
main.c:3:13: note: 'saved' declared here
    3 | static int *saved;
      |             ^~~~~
```

The first line names the store and the two notes name the local and the global. GCC
catches an out-parameter, `*out = &frame_id`, the same way. Clang says nothing about
either. Neither compiler can follow the address once it is passed to a function defined
in another file, such as `keep(&frame_id)`, or along any other path it cannot see while
compiling one file. That is where ASan earns its place, because it checks the read itself
at run time.

## The fixes

You have met one fix already, which is to give the data a longer storage duration. A
`static` local lives for the whole run, so its address never dangles, at the cost that
every call shares the one object. The other fix, for data that belongs to one call and
must outlive it, is the heap. `malloc` storage lives until you free it, independent of
any frame, and the next lesson covers it. What you must never do is return, or save, a
pointer into a frame that is about to be popped.

## Check yourself

```quiz
id: frame-lifetime
question: When does the stack frame for a function call stop being valid?
options:
  - text: When the call returns, and its space is then free for the next call to reuse.
    correct: true
    why: A frame is reserved on entry and released on return, regardless of pointers still aimed at it.
  - text: When the program exits.
    why: That is static duration. A frame is released as soon as its call returns.
  - text: When you call `free` on it.
    why: Stack frames are not freed by hand. Only heap blocks are.
  - text: When the variable goes out of scope but the frame stays alive.
    why: The frame itself is handed back on return, and the whole block is gone.
explain: A frame lives for exactly one call. On return its storage is released, so any pointer into it dangles.
```

```quiz
id: trace-dangling-return
question: "A function does `int n = 5; return &n;` and the caller reads `*p` through the returned pointer. What is the result?"
options:
  - text: "Undefined behaviour, because the pointer dangles into a frame that has returned."
    correct: true
    why: "`n`'s lifetime ended with the call, so the read has no defined result."
  - text: Always 5, because the bytes are not cleared on return.
    why: The bytes may still read 5, or may not. Undefined behaviour guarantees nothing, and the optimizer can change it.
  - text: Always a crash.
    why: It may crash, print 5 or print garbage, and a crash is only one possibility.
  - text: A compile error, because you cannot take the address of a local.
    why: Taking the address is fine. Using it after the frame is gone is the bug.
explain: Returning a local's address gives a dangling pointer. Reading through it is undefined, and ASan reports stack-use-after-return.
```

```quiz
id: which-tool-catches
question: A function passes `&local` to `keep()`, which is defined in another file and saves the pointer in a global. Later code reads through that pointer. Which tool catches the bug?
options:
  - text: AddressSanitizer at run time, reporting stack-use-after-return.
    correct: true
    why: Neither compiler can see into `keep()` while compiling this file, so only a check at run time sees the stale read.
  - text: GCC's `-Wdangling-pointer` warning at compile time.
    why: It catches a store into a global or an out-parameter inside the same function, but it cannot follow the pointer into a function in another file.
  - text: The linker.
    why: The linker resolves symbols. It does not reason about object lifetimes.
  - text: Nothing can catch this class of bug.
    why: ASan is built for this, and building with `-fsanitize=address` reports it.
explain: The compilers warn only about what they can see in one file. Once the address leaves through a call they cannot follow, the run-time sanitizer is what flags the stale access.
```

## Build it yourself

```task
id: stale-label
title: Stop a label from dangling
goal: |
  In `~/lab/memory-and-lifetimes/idlabel`, `id_label()` formats a request id as a string
  like `id=7` and returns it, but it builds the string in an automatic local array and
  returns a pointer into its own frame, so by the time the caller reads the result, the
  frame is gone. The test builds with AddressSanitizer and fails on the stale pointer. Give the
  buffer a storage duration that outlives the call so the returned pointer stays valid.
hints:
  - "The buffer is declared inside `id_label`, and its frame is released when the function returns."
  - "A `static` buffer lives for the whole run, so a pointer into it never dangles."
folder: /home/learner/lab/memory-and-lifetimes/idlabel
setup: |
  mkdir -p /home/learner/lab/memory-and-lifetimes/idlabel
  cd /home/learner/lab/memory-and-lifetimes/idlabel
  [ -f idlabel.h ] || cat > idlabel.h <<'H'
  const char *id_label(int id);
  H
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include "idlabel.h"
  int main(void) {
      printf("%s\n", id_label(7));
      return 0;
  }
  M
  [ -f idlabel.c ] || cat > idlabel.c <<'C'
  #include <stdio.h>
  #include "idlabel.h"

  const char *id_label(int id) {
      char buf[16];                 /* automatic: dies when this returns */
      snprintf(buf, sizeof buf, "id=%d", id);
      return buf;
  }
  C
checks:
  - name: the returned label survives the call
    run: |
      cy-test /home/learner/lab/memory-and-lifetimes/idlabel <<'T'
      #include <cy/assert.h>
      #include "idlabel.h"
      CY_TEST(labels) {
          CY_ASSERT_STR(id_label(7), "id=7");
          CY_ASSERT_STR(id_label(42), "id=42");
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/memory-and-lifetimes/idlabel
  cat > idlabel.c <<'C'
  #include <stdio.h>
  #include "idlabel.h"

  const char *id_label(int id) {
      static char buf[16];          /* static: outlives the call */
      snprintf(buf, sizeof buf, "id=%d", id);
      return buf;
  }
  C
  cy-build .
```

````mistakes
A tempting variant is to build a string in a local array and return the array, as the
task's `id_label` does. The compiler sees this one too:

```c
#include <stdio.h>

const char *id_label(int id) {
    char buf[16];
    snprintf(buf, sizeof buf, "id=%d", id);
    return buf;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -c label.c
label.c: In function 'id_label':
label.c:6:12: warning: function returns address of local variable [-Wreturn-local-addr]
    6 |     return buf;
      |            ^~~
```

Do not reach for a cast to quiet it. The warning is correct, and silencing it leaves a
dangling pointer. The `static` buffer from the task is one fix, with a catch worth
stating. Every call shares the one buffer, so a second call overwrites the first call's
string. When each result must stand on its own, allocate it on the heap instead, which
the next lesson introduces.
````
