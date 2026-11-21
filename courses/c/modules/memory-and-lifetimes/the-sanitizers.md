---
id: the-sanitizers
title: Meeting the bug classes
summary: Trigger the four classic heap bugs on purpose, a leak, a double free, a use after free and an uninitialized read, and read the AddressSanitizer and valgrind reports that name each one.
minutes: 20
objectives:
  - Name the four heap bug classes and what each one does wrong
  - Build with AddressSanitizer and read its heap-use-after-free, overflow and leak reports
  - Run valgrind and read its definitely-lost and invalid-read reports, and know which tool catches what
sources:
  - title: "AddressSanitizer documentation"
    url: https://clang.llvm.org/docs/AddressSanitizer.html
  - title: "Valgrind: Memcheck manual"
    url: https://valgrind.org/docs/manual/mc-manual.html
  - title: "GCC: Program instrumentation options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Instrumentation-Options.html
resources:
  - title: "LeakSanitizer documentation"
    url: https://clang.llvm.org/docs/LeakSanitizer.html
    kind: reference
    note: The leak detector that ships inside AddressSanitizer.
---

Manual memory makes four mistakes possible that a garbage-collected language rules out.
You can leak a block by losing the last pointer to it, free a block twice, use a block after
freeing it, or read bytes you never wrote. The compiler catches only the simplest cases,
because these bugs happen at run time and depend on the path taken. Two tools catch them
there. *AddressSanitizer*, or ASan, is compiled into the program, and *valgrind* runs the
program on a simulated CPU. This course's graders are built on them, so this lesson is where
you learn to read what they say. Each section writes one bug on purpose and reads the
report.

## Building with the sanitizers

ASan is a compiler flag. Add `-fsanitize=address,undefined`, and `-g` for line numbers, and
the program carries extra code that checks every load, store, `malloc` and `free`:

```console
$ gcc -g -fsanitize=address,undefined prog.c -o prog && ./prog
```

The `,undefined` turns on *UBSan*, which catches undefined operations such as signed
overflow or a misaligned access. valgrind needs no special build, only `-g`, and you run the
ordinary program under it:

```console
$ gcc -g prog.c -o prog && valgrind --leak-check=full ./prog
```

ASan is faster and gives tidy reports. valgrind needs no special build and catches
uninitialized reads that ASan misses. Real projects use both, which is why this module does.

Each report below is cut to the lines that matter. A full ASan report also lists the C
library frames under each trace, such as `__libc_start_main`, and ends with a map of ASan's
shadow memory. The addresses change from run to run.

## Use after free

Reading or writing a block after `free` is a *use after free*. The address still points at
the old bytes, but the allocator has taken them back:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    int *seq = malloc(4 * sizeof *seq);
    seq[0] = 100;
    free(seq);
    printf("%d\n", seq[0]);   // read after free
    return 0;
}
```

```console
$ gcc -g -fsanitize=address,undefined main.c -o prog && ./prog
=================================================================
==6241==ERROR: AddressSanitizer: heap-use-after-free on address 0x7b23d73e0010 at pc 0x5616dcc75357 bp 0x7fff616b54c0 sp 0x7fff616b54b0
READ of size 4 at 0x7b23d73e0010 thread T0
    #0 0x5616dcc75356 in main /home/learner/cap/uaf/main.c:8
0x7b23d73e0010 is located 0 bytes inside of 16-byte region [0x7b23d73e0010,0x7b23d73e0020)
freed by thread T0 here:
    #0 0x7f03d8e7d3ff in free
    #1 0x5616dcc752f7 in main /home/learner/cap/uaf/main.c:7
previously allocated by thread T0 here:
    #0 0x7f03d8e7e60f in malloc
    #1 0x5616dcc7527e in main /home/learner/cap/uaf/main.c:5
SUMMARY: AddressSanitizer: heap-use-after-free /home/learner/cap/uaf/main.c:8 in main
```

ASan gives you three lines at once. The access is at line 8, the block was freed at line 7,
and it was allocated at line 5. That is the whole life of the block, so you fix it by moving
the use before the free or the free after the use. valgrind reports the same bug as an
`Invalid read of size 4`, naming the free and the allocation the same way, and then lets the
program go on to print `100` from the freed block.

This simplest case, a use right after the free in the same function, is one GCC also sees at
compile time. Its `-Wuse-after-free` warning is part of `-Wall`:

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
main.c: In function 'main':
main.c:8:5: warning: pointer 'seq' used after 'free' [-Wuse-after-free]
    8 |     printf("%d\n", seq[0]);   // read after free
      |     ^~~~~~~~~~~~~~~~~~~~~~
main.c:7:5: note: call to 'free' here
    7 |     free(seq);
      |     ^~~~~~~~~
```

Clang gives no warning here, and neither compiler can follow a free in one function and a use
in another. The sanitizers can.

## Heap buffer overflow

Writing past the end of a block is a *heap buffer overflow*. Here the loop runs one index
too far:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    int *row = malloc(4 * sizeof *row);        // indices 0..3
    for (int i = 0; i <= 4; i++) row[i] = i;   // writes row[4]
    printf("%d\n", row[3]);
    free(row);
    return 0;
}
```

```console
$ gcc -g -fsanitize=address,undefined main.c -o prog && ./prog
=================================================================
==6734==ERROR: AddressSanitizer: heap-buffer-overflow on address 0x7bd4ca3e0020 at pc 0x55b165d1c371 bp 0x7ffd234d65d0 sp 0x7ffd234d65c0
WRITE of size 4 at 0x7bd4ca3e0020 thread T0
    #0 0x55b165d1c370 in main /home/learner/cap/hbo/main.c:6
0x7bd4ca3e0020 is located 0 bytes after 16-byte region [0x7bd4ca3e0010,0x7bd4ca3e0020)
allocated by thread T0 here:
    #0 0x7fb4cbda960f in malloc
    #1 0x55b165d1c2bf in main /home/learner/cap/hbo/main.c:5
```

The giveaway is "0 bytes after 16-byte region". The write lands exactly one element past
the four-`int` block, at line 6, and the program stops there before it prints anything. The
fix is the loop bound, `i < 4`.

## A leak

A *leak* is a block you allocate and never free, because you lost the last pointer to it.
LeakSanitizer, built into ASan, reports leaks when the program exits:

```c
#include <stdlib.h>
#include <string.h>

static char *make_label(void) {
    char *s = malloc(8);
    if (s != nullptr) strcpy(s, "req-7");
    return s;
}

int main(void) {
    // the label is made but never freed
    char *label = make_label();
    return label == nullptr;
}
```

```console
$ gcc -g -fsanitize=address,undefined main.c -o prog && ./prog
=================================================================
==6273==ERROR: LeakSanitizer: detected memory leaks

Direct leak of 8 byte(s) in 1 object(s) allocated from:
    #0 0x7f833793b60f in malloc
    #1 0x55755963b2a1 in make_label /home/learner/cap/leak/main.c:5
    #2 0x55755963b437 in main /home/learner/cap/leak/main.c:12
SUMMARY: AddressSanitizer: 8 byte(s) leaked in 1 allocation(s).
```

The report points at the allocation that was never freed, the `malloc` at line 5, reached
from the call at line 12. valgrind calls the same thing `definitely lost`:

```console
$ gcc -g main.c -o prog && valgrind --leak-check=full ./prog
==6287== 8 bytes in 1 blocks are definitely lost in loss record 1 of 1
==6287==    at 0x4850858: malloc (vg_replace_malloc.c:447)
==6287==    by 0x400117E: make_label (main.c:5)
==6287==    by 0x40011CE: main (main.c:12)
==6287== LEAK SUMMARY:
==6287==    definitely lost: 8 bytes in 1 blocks
```

"Definitely lost" means no pointer to the block survives, so it can never be freed, which
makes it a true leak. The fix is to free the block on every path, including early returns.

## The uninitialized read, and who catches it

Reading `malloc` memory before you write it is an *uninitialized read*, and the bytes are
indeterminate. ASan does not catch this one, because the memory is validly allocated.
valgrind does, because it tracks which bits have been defined:

```c
#include <stdio.h>
#include <stdlib.h>

int main(void) {
    int *counts = malloc(4 * sizeof *counts);
    int total = 0;
    for (int i = 0; i < 4; i++) total += counts[i];   // read before set
    printf("%d\n", total);
    free(counts);
    return 0;
}
```

```console
$ gcc -g main.c -o prog && valgrind ./prog
==6338== Use of uninitialised value of size 8
==6338==    at 0x48D1062: _itoa_word
==6338==    by 0x48DE767: __vfprintf_internal
==6338==    by 0x40011EE: main (main.c:8)
```

valgrind reports the bug where the undefined value is finally used, inside `printf` called
from line 8, not where it was read, because it follows the undefined bits through `total`.
It prints a few more errors of the same kind from inside `printf`, and then the program
prints `0`. Fresh memory from the kernel happens to be zero, which is how this bug hides in
testing. Add `--track-origins=yes`, as valgrind's last line suggests, and each error also
says "Uninitialised value was created by a heap allocation" and names the `malloc` on line 5.

The fix is to initialize, either with `calloc`, which zeroes, or by writing every element
before reading it. Clang's MemorySanitizer, `-fsanitize=memory`, catches uninitialized
reads too, but GCC has no equivalent. That is why the graders run both tools. `cy-test`
builds with ASan and UBSan, and `cy-mem` runs valgrind, so between them they cover all four
kinds of bug.

## Check yourself

```quiz
id: which-tool-uninit
question: A program reads a `malloc`'d array before writing it. Which tool reports an uninitialized read?
options:
  - text: valgrind, which tracks which bytes have been defined.
    correct: true
    why: The memory is validly allocated, so ASan has nothing to report. valgrind tracks which bytes are defined and flags the read.
  - text: AddressSanitizer, as a heap-use-after-free.
    why: There is no free involved, and ASan does not track uninitialized reads of valid memory.
  - text: The compiler, as a hard error.
    why: The compiler cannot see that a heap element is read before being written at run time.
  - text: The linker.
    why: Whether bytes are defined is a run-time property, and the linker has no view of it.
explain: ASan catches out-of-bounds accesses and use after free, and valgrind also catches uninitialized reads. The graders use both.
```

```quiz
id: trace-uaf-report
question: "An ASan report says `heap-use-after-free`, with a READ at main.c:8, `freed` at main.c:7, and `previously allocated` at main.c:5. What is the fix?"
options:
  - text: Reorder so the read at line 8 happens before the free at line 7, or move the free after the last use.
    correct: true
    why: The block is read after it was freed, and keeping the use before the free removes the bug.
  - text: Call `free` a second time after line 8.
    why: That adds a double free. The block must be read while still alive, not freed again.
  - text: Replace `malloc` at line 5 with `calloc`.
    why: Zeroing does not help, because the block is freed before the read regardless of its contents.
  - text: Remove the `-fsanitize=address` flag so the report goes away.
    why: Silencing the tool leaves the bug, and the access order is what must change.
explain: ASan prints the access, the free and the allocation, and a use after free is fixed by ordering the use before the free.
```

```quiz
id: leak-definitely-lost
question: "valgrind's leak summary says `definitely lost: 8 bytes in 1 blocks`. What does that mean?"
options:
  - text: No pointer to that block survives, so it can never be freed, which is a true leak.
    correct: true
    why: '"Definitely lost" is valgrind''s category for a block with no remaining reference.'
  - text: The block was freed twice.
    why: That is an invalid free, a different report, and "definitely lost" is a block never freed.
  - text: The block was read after being freed.
    why: That is an invalid read, and "definitely lost" is about a block with no surviving pointer.
  - text: valgrind is unsure whether it leaked.
    why: '"Possibly lost" is the unsure category, and "definitely lost" is certain.'
explain: '"Definitely lost" means the last pointer to a block was dropped, so it leaked. Free it on every path.'
```

## Build it yourself

```task
id: fix-use-after-free
title: Fix a use after free until cy-mem is clean
goal: |
  In `~/lab/memory-and-lifetimes/samples`, `main.c` fills a heap array of samples, frees
  it, and only then reads the last element, a use after free. Running `cy-mem` reports
  `Invalid read`. Reorder the program so every read of the array happens before `free`, so
  that it still prints:

  ```
  last sample 30
  ```

  and `cy-mem` reports `ok`.
hints:
  - "The read `samples[n - 1]` happens after `free(samples)`, and the block is gone by then."
  - "Read the value while the block is still alive, then free it after the last use."
folder: /home/learner/lab/memory-and-lifetimes/samples
setup: |
  mkdir -p /home/learner/lab/memory-and-lifetimes/samples
  [ -f /home/learner/lab/memory-and-lifetimes/samples/main.c ] && exit 0
  cat > /home/learner/lab/memory-and-lifetimes/samples/main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>

  int main(void) {
      size_t n = 4;
      int *samples = malloc(n * sizeof *samples);
      if (samples == nullptr) return 1;
      for (size_t i = 0; i < n; i++) samples[i] = (int)(i * 10);
      free(samples);                     /* freed too early */
      int last = samples[n - 1];         /* use after free */
      printf("last sample %d\n", last);
      return 0;
  }
  C
checks:
  - name: the program prints the last sample
    run: cy-run /home/learner/lab/memory-and-lifetimes/samples
    expect: "last sample 30"
  - name: valgrind finds no invalid read
    run: cy-mem /home/learner/lab/memory-and-lifetimes/samples
    expect: ok
solution: |
  cd /home/learner/lab/memory-and-lifetimes/samples
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>

  int main(void) {
      size_t n = 4;
      int *samples = malloc(n * sizeof *samples);
      if (samples == nullptr) return 1;
      for (size_t i = 0; i < n; i++) samples[i] = (int)(i * 10);
      int last = samples[n - 1];         /* read while still valid */
      printf("last sample %d\n", last);
      free(samples);                     /* freed after the last use */
      return 0;
  }
  C
  cy-build .
  ./prog
```

````mistakes
A double free reads much like a use after free under ASan, and the stack traces tell them
apart. This program frees the same block twice:

```c
#include <stdlib.h>

int main(void) {
    int *p = malloc(sizeof *p);
    free(p);
    free(p);   // the same block again
    return 0;
}
```

```console
$ gcc -g -fsanitize=address,undefined main.c -o prog && ./prog
=================================================================
==6307==ERROR: AddressSanitizer: attempting double-free on 0x7c1254be0010 in thread T0:
    #0 0x7ff2566fc3ff in free
    #1 0x55e50a1521da in main /home/learner/cap/df/main.c:6
freed by thread T0 here:
    #0 0x7ff2566fc3ff in free
    #1 0x55e50a1521ce in main /home/learner/cap/df/main.c:5
```

The `attempting double-free` header, with a `freed by thread T0 here` trace, means the block
was already released at line 5 when line 6 freed it again. GCC's `-Wuse-after-free` warns
about this straight-line case at compile time too. When you chase a report, always read the
header word first, such as `heap-use-after-free`, `heap-buffer-overflow`, `double-free` or
`detected memory leaks`. It tells you which bug you are looking at before you read a single
address.
````
