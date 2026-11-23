---
id: ld-preload
title: "LD_PRELOAD into real programs"
summary: "Wrap your allocator in the standard malloc, free, calloc and realloc names, build it as a shared object, and load it ahead of the C library so ls, python3 and sqlite3 run on memory you manage."
minutes: 17
objectives:
  - Expose the allocator under the standard malloc family names
  - Build a shared object and interpose it with LD_PRELOAD
  - Run real programs on your allocator and check their output
sources:
  - title: "ld.so(8): LD_PRELOAD"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
  - title: "GCC: Options for linking (-shared, -fPIC)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Link-Options.html
  - title: "dlsym(3) and symbol interposition"
    url: https://man7.org/linux/man-pages/man3/dlsym.3.html
resources:
  - title: "How to write a malloc and LD_PRELOAD it"
    url: https://danluu.com/malloc-tutorial/
    kind: article
    note: A short walk through interposing a hand-written allocator on real programs.
---

The allocator is finished, but every test so far has called `my_malloc` by name. The real proof is
to make a program that was never written for your allocator use it anyway, without recompiling the
program. Linux offers exactly that hook, `LD_PRELOAD`, an environment variable naming a shared
library the dynamic loader loads before the C library, so the symbols in it win. Define `malloc`
and friends in a preloaded library and every call in `ls`, `python3` or `sqlite3` lands in your
code.

## The standard names, wrapping your own

The loader interposes by symbol name, so the wrappers must be called exactly `malloc`, `free`,
`calloc` and `realloc`. Each is a one-liner over the allocator you built, and after the
`#include "alloc.h"` they are the whole of the finished `preload.c`:

```c
void *malloc(size_t size)           { return my_malloc(size); }
void  free(void *ptr)               { my_free(ptr); }
void *calloc(size_t n, size_t size) { return my_calloc(n, size); }
void *realloc(void *ptr, size_t n)  { return my_realloc(ptr, n); }
```

`preload.c` is compiled with the allocator into a shared object. A shared library needs
*position-independent code*, `-fPIC`, because the loader may map it at any address, and `-shared`
makes the `.so`. Run this in `~/lab/project-allocator/alloc`, where it prints nothing on
success:

```console
$ gcc -std=c23 -fPIC -shared -pthread alloc.c preload.c -o liballoc.so
```

One property of the allocator makes this safe. It never calls the real `malloc`. It gets memory
from `mmap` directly, so when `malloc` is your code there is no recursion and no dependence on the
library you are replacing. An allocator built on top of `malloc` could not be preloaded over
it.

## Running real programs on your allocator

Put the library on `LD_PRELOAD` and run a program. Every allocation it makes is now yours. In
`sqlite3 :memory: 'select 21*2'`, `:memory:` asks for a database that lives only in RAM, and the
second argument is the SQL to run:

```console
$ LD_PRELOAD=./liballoc.so python3 -c 'print(sum(range(1000)))'
499500
$ LD_PRELOAD=./liballoc.so sqlite3 :memory: 'select 21*2'
42
```

Python built and summed a thousand integers, and SQLite parsed and ran a query, both allocating
through your segregated-fit, arena-based allocator, and both produced the right answer, 499500 and
42. The checks grade exactly this. They ignore how fast the program ran and test that its output
is correct under your allocator, which is what proves the allocator is a faithful `malloc`.

```quiz
id: why-preload-works
question: Why does defining `malloc` in a preloaded shared library make `python3` use it, without recompiling python?
options:
  - text: The dynamic loader resolves `malloc` to the first definition it finds, and LD_PRELOAD puts your library ahead of the C library.
    correct: true
    why: Symbol interposition means the preloaded definition wins, so every unresolved `malloc` call in the program binds to yours at load time.
  - text: python is written to check LD_PRELOAD and call your allocator specially.
    why: python does nothing special, and the loader binds the symbol to your library underneath it.
  - text: LD_PRELOAD recompiles python against your library.
    why: Nothing is recompiled, and the substitution happens at load time through symbol resolution.
  - text: Your library patches python's machine code at run time.
    why: No code is patched. The loader resolves the `malloc` symbol to your definition first.
explain: The loader binds each undefined symbol to the first library that defines it, and LD_PRELOAD is searched first. So `malloc` in the preloaded object interposes on every call, with no change to the program.
```

```quiz
id: why-no-recursion
question: Why is it safe for this allocator to become the system `malloc` under LD_PRELOAD, when an allocator built on top of `malloc` would not be?
options:
  - text: It gets memory from mmap directly, so when it is `malloc` it never calls the function it is replacing.
    correct: true
    why: With no call back to the real malloc, there is no infinite recursion and no dependence on the library being interposed.
  - text: Because it only runs in single-threaded programs.
    why: It is thread-safe and runs under multithreaded programs too, and the key is that it does not call malloc.
  - text: Because LD_PRELOAD disables the C library's malloc entirely.
    why: The C library is still present, and what matters is that your code does not call into it.
  - text: Because calloc zeroes memory, which breaks the recursion.
    why: Zeroing is unrelated, and the safety comes from getting memory straight from the kernel.
explain: If `malloc` were implemented by calling `malloc`, interposing it would recurse forever. This allocator asks the kernel for pages with mmap, so as the system `malloc` it stands on its own.
```

## Interpose it

```task
id: implement-preload
title: Wrap the allocator and preload it into real programs
goal: |
  In `~/lab/project-allocator/alloc`, `alloc.c` is the finished allocator and `preload.c` has the
  four wrappers stubbed to return nothing. Implement them. `malloc` returns `my_malloc(size)`, `free`
  calls `my_free(ptr)`, `calloc` returns `my_calloc(n, size)`, and `realloc` returns
  `my_realloc(ptr, size)`. The checks build `liballoc.so` and run real programs under it.
hints:
  - "Each wrapper is one line forwarding to the matching `my_` function."
  - "The names must be exactly `malloc`, `free`, `calloc`, `realloc` for the loader to interpose them."
  - "The checks compile with `-fPIC -shared`, so your job is only the four function bodies."
folder: /home/learner/lab/project-allocator/alloc
setup: |
  @include shared/preload.sh
  prepare_preload
checks:
  - name: the sources build clean
    run: cy-build /home/learner/lab/project-allocator/alloc
    expect: ok
  - name: python runs correctly under the preloaded allocator
    run: |
      cd /home/learner/lab/project-allocator/alloc
      gcc -std=c23 -fPIC -shared -pthread alloc.c preload.c -o liballoc.so 2>/dev/null
      LD_PRELOAD=./liballoc.so python3 -c 'print(sum(range(1000)))'
    expect: "499500"
  - name: ls runs correctly under the preloaded allocator
    run: |
      cd /home/learner/lab/project-allocator/alloc
      gcc -std=c23 -fPIC -shared -pthread alloc.c preload.c -o liballoc.so 2>/dev/null
      : > preload_marker.txt
      LD_PRELOAD=./liballoc.so ls preload_marker.txt
    expect: preload_marker.txt
  - name: sqlite runs correctly under the preloaded allocator
    run: |
      cd /home/learner/lab/project-allocator/alloc
      gcc -std=c23 -fPIC -shared -pthread alloc.c preload.c -o liballoc.so 2>/dev/null
      LD_PRELOAD=./liballoc.so sqlite3 :memory: 'select 21*2'
    expect: "42"
solution: |
  cd /home/learner/lab/project-allocator/alloc
  cat > preload.c <<'C'
  /* preload.c: the standard allocator names C programs call, each a thin wrapper over the allocator
   * we built. Compiled into a shared object and placed on LD_PRELOAD, these interpose on a real
   * program's malloc, free, calloc and realloc. */
  #include "alloc.h"

  void *malloc(size_t size)           { return my_malloc(size); }
  void  free(void *ptr)               { my_free(ptr); }
  void *calloc(size_t n, size_t size) { return my_calloc(n, size); }
  void *realloc(void *ptr, size_t n)  { return my_realloc(ptr, n); }
  C
  gcc -std=c23 -fPIC -shared -pthread alloc.c preload.c -o liballoc.so
```

````mistakes
The wrappers come as a set. Interpose `malloc` but leave `free` to the C library, and a program
allocates through your code and then hands your pointer to glibc's `free`, which does not recognise
it. Build the library from a `preload.c` that defines only `malloc`:

```c
#include "alloc.h"
void *malloc(size_t n) { return my_malloc(n); }
/* free left to glibc, which is now handed pointers it never allocated */
```

```console
$ LD_PRELOAD=./liballoc.so ls
free(): invalid size
[1]    66615 abort      LD_PRELOAD=./liballoc.so ls --color=tty
$ echo "exit $?"
exit 134
```

glibc's `free` inspects its own metadata just before the pointer, finds your header instead,
prints `free(): invalid size` and calls `abort`. The second line is zsh reporting the death by
`SIGABRT`, with the process ID, and it shows `ls` expanded to the sandbox's `ls --color=tty`
alias. 134 is 128 plus 6, the number of `SIGABRT`, and there is no "core dumped" because the
sandbox's core file size limit is 0. The allocation functions and the deallocation functions
have to come from the same allocator, so interpose the whole family or none of it.
````
