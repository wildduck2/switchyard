---
id: freestanding
title: Freestanding and nostdlib
summary: "Build a program with no C library at all: the two flags that remove it, the _start symbol you must now provide, and the exit system call you must now make yourself."
minutes: 20
objectives:
  - Explain what -ffreestanding asks of the compiler and what -nostdlib asks of the linker
  - Write a _start that reads argc and argv from the initial stack and ends the process
  - Predict what happens when _start returns instead of exiting
sources:
  - title: "GCC: options controlling C dialect (-ffreestanding)"
    url: https://gcc.gnu.org/onlinedocs/gcc/C-Dialect-Options.html
  - title: "GCC: options for linking (-nostdlib)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Link-Options.html
  - title: "System V AMD64 ABI: process initialization"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
resources:
  - title: execve(2)
    url: https://man7.org/linux/man-pages/man2/execve.2.html
    kind: reference
    note: What the kernel does to start a program, and what it hands the new process on its stack.
---

You have written `main` in every C program so far, and `main` is not where a
process starts. Look at the first instructions of a plain hosted `hello`:

```console
$ objdump -d hello --no-show-raw-insn | grep -A12 "<_start>:"
0000000000000680 <_start>:
     680:	bti	c
     684:	mov	x29, #0x0
     688:	mov	x30, #0x0
     68c:	mov	x5, x0
     690:	ldr	x1, [sp]
     694:	add	x2, sp, #0x8
     698:	mov	x6, sp
     69c:	adrp	x0, 1f000
     6a0:	ldr	x0, [x0, #4080]
     6a4:	mov	x3, #0x0
     6a8:	bl	610 <__libc_start_main@plt>
```

The kernel jumps to a symbol called `_start`, which the C library supplied in a file
called `crt1.o` and your linker added without being asked. It lines the stack up, loads
the address of `main` into `x0`, and calls `__libc_start_main`, which sets up the
thread, the buffers behind `printf`, and the exit handlers, then calls your `main`, and
when `main` returns calls `exit`. Everything around `main` is a *runtime* that you
never wrote and rarely thought about.

This module takes the runtime away. A *freestanding* program is one that does not
assume a C library or an operating-system-aware startup: it is what a kernel, a
bootloader or a tiny tool looks like. You will provide `_start` yourself, talk to the
kernel directly, and rebuild the library functions you need.

These programs run straight on the sandbox's processor with no emulator, so the
assembly and the system-call numbers here are the machine's own: 64-bit Arm, AArch64.
The shapes are the same on x86-64, which the assembly and exploitation modules use, and
where a number or a register differs the text gives both. The compiler is the plain
`gcc`, and the program runs with `./prog`.

## Two flags, two different jobs

People write `-ffreestanding -nostdlib` together, but each flag talks to a different
tool.

- *`-ffreestanding`* is for the compiler. It says the standard library may not
  exist, so the compiler must not assume that a function named `memcpy` or `strlen`
  means what the standard says, and that `main` is not special. Only a handful of
  headers are guaranteed in a freestanding program: `<stddef.h>`, `<stdint.h>`,
  `<stdarg.h>`, `<stdbool.h>`, `<limits.h>`, `<float.h>`, `<stdalign.h>`,
  `<stdnoreturn.h>`, `<iso646.h>`, and in C23 `<stdbit.h>` and `<stdckdint.h>`.
- *`-nostdlib`* is for the linker. It drops `crt1.o` (the `_start` file), the C
  library, and the compiler's support library from the link, so the only code in the
  program is code you wrote.

Neither implies the other, and using only one gives a real error. With
`-ffreestanding` alone the link still adds the C library's `_start`, and yours collides
with it. With `-nostdlib` alone and no `_start` at all, the linker can only warn:

```console
$ gcc -ffreestanding -static -o t2 tiny.c
/usr/bin/aarch64-linux-gnu-ld.bfd: /tmp/ccHAK0oe.o: in function `_start':
tiny.c:(.text+0x0): multiple definition of `_start'; /usr/lib/gcc/aarch64-linux-gnu/15/../../../aarch64-linux-gnu/crt1.o:(.text+0x0): first defined here
/usr/bin/aarch64-linux-gnu-ld.bfd: /usr/lib/gcc/aarch64-linux-gnu/15/../../../aarch64-linux-gnu/crt1.o: in function `_start':
(.text+0x38): undefined reference to `main'
collect2: error: ld returned 1 exit status
$ gcc -ffreestanding -nostdlib -static -o m hello_main.c
/usr/bin/aarch64-linux-gnu-ld.bfd: warning: cannot find entry symbol _start; defaulting to 000000000040010c
$ ./m
Segmentation fault (core dumped)
```

The warning is the dangerous one, because it still produces a program. With no
`_start` the linker picked the start of the code, which is `main` here, and the
program ran its two instructions and then jumped to nowhere. We add `-static` as well:
there is no dynamic loader in a program with no libraries.

## The smallest possible program

A program that does nothing but end must do the one thing a C library normally does
last: ask the kernel to terminate the process. That is a *system call*, and on
AArch64 Linux it is the `svc #0` instruction with the call number in `x8` and the
first argument in `x0` (on x86-64 it is `syscall`, with the number in `rax`). The next
lesson takes that apart. For now, take it as given that call number 93 is `exit` and its
argument is the status:

```c
[[noreturn]] void _start(void) {
    register long x8 __asm__("x8") = 93;
    register long x0 __asm__("x0") = 42;
    __asm__ volatile ("svc #0" : : "r"(x8), "r"(x0) : "memory");
    __builtin_unreachable();
}
```

```console
$ gcc -ffreestanding -nostdlib -static -o tiny tiny.c
$ ./tiny; echo "exit=$?"
exit=42
$ nm tiny
000000000041ffe8 R __bss_start
000000000041ffe8 R _edata
000000000041ffe8 R _end
000000000040010c T _start
$ ls -l tiny | awk '{print $5}'
1400
```

The whole program is one symbol and no libraries, and 1400 bytes on disk, almost all of
it ELF headers and alignment. Compare that to `hello` from earlier, 70448 bytes that
depend on a dynamic loader and `libc.so.6` before the first instruction of `main`
runs.

## Why returning from _start crashes

`_start` is not a function that someone called. On AArch64 a `ret` jumps to whatever
address is in the link register `x30`, which the kernel leaves at zero on a new process,
so the `ret` the compiler puts at the end of a C `_start` jumps to address 0:

```c
void _start(void) {
}
```

```console
$ gcc -ffreestanding -nostdlib -static -o fall fall.c
$ ./fall; echo "exit=$?"
Segmentation fault (core dumped)
exit=139
```

Exit status 139 is 128 plus signal 11, `SIGSEGV`. The processor tried to run code at
address 0. (On x86-64 the same empty `_start` ends in a `ret` that pops a return address
off the stack, where the kernel left `argc`, and jumps there instead; either way it is a
jump to an address that is not code.) Every freestanding `_start` must end in an exit
system call and never return.

## What the kernel hands you

On entry the stack pointer addresses a small block the kernel built, and the System V
ABI documents it. This is also where `argc` and `argv` come from, which a normal
program receives as the arguments of `main` after the runtime has read them from here.

```text
higher addresses
  ...
  envp strings, argv strings
  NULL                   end of envp
  envp[1]
  envp[0]
  NULL                   end of argv
  argv[1]
  argv[0]
  argc          <- rsp on entry to _start, 16-byte aligned
lower addresses
```

The AArch64 ABI requires the stack pointer to stay 16-byte aligned, and the kernel
hands it to `_start` already aligned. A C `_start` compiled the usual way can still push
it off that boundary before the first call that assumes alignment, and then crash in a
way that looks unrelated. The robust design is a few lines of assembly that capture the
stack pointer, align it, and call an ordinary C function with it. (The x86-64 version
has the same shape and the same reason: there the kernel leaves the pointer one word off
a 16-byte boundary, so the stub rounds it down.)

## A real _start

This is the entry stub the rest of the module uses. It is three files. `sys.h` holds the
two system calls we need, and the next lesson opens it up:

```c
#ifndef SYS_H
#define SYS_H
#include <stddef.h>
#include <sys/syscall.h>

static inline long sys_call3(long n, long a, long b, long c) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    __asm__ volatile ("svc #0"
                      : "+r"(x0)
                      : "r"(x1), "r"(x2), "r"(x8)
                      : "memory");
    return x0;
}

static inline long sys_write(int fd, const void *buf, size_t n) {
    return sys_call3(SYS_write, fd, (long)buf, (long)n);
}

[[noreturn]] static inline void sys_exit(int code) {
    sys_call3(SYS_exit_group, code, 0, 0);
    __builtin_unreachable();
}
#endif
```

`start.c` is the runtime. The top-level `__asm__` defines the `_start` symbol directly,
because only assembly can run before there is a valid C frame:

```c
#include "sys.h"

int app_main(int argc, char **argv);

void c_start(long *sp) {
    int argc = (int)sp[0];
    char **argv = (char **)(sp + 1);
    sys_exit(app_main(argc, argv));
}

__asm__(".globl _start\n"
        "_start:\n"
        "    mov x29, #0\n"
        "    mov x0, sp\n"
        "    and sp, x0, #-16\n"
        "    bl c_start\n");
```

`mov x29, #0` clears the frame pointer to mark the outermost frame for debuggers. `mov
x0, sp` passes the original stack pointer as `c_start`'s first argument, and `and sp, x0,
#-16` rounds the stack down to a 16-byte boundary before `bl` branches to the C
function. `c_start` reads
`argc` from the first slot and `argv` from the slots after it, calls the program's
real entry point, and exits with its return value, which is the job `main`'s return
used to do. `app.c` is an ordinary program:

```c
#include "sys.h"

static size_t length(const char *s) {
    size_t n = 0;
    while (s[n])
        n++;
    return n;
}

static void say(const char *s) {
    sys_write(1, s, length(s));
    sys_write(1, "\n", 1);
}

int app_main(int argc, char **argv) {
    say("hello, bare metal");
    for (int i = 0; i < argc; i++)
        say(argv[i]);
    return argc;
}
```

```console
$ cat cflags ldflags
-ffreestanding -fno-stack-protector
-nostdlib -static
$ cy-run . one two
hello, bare metal
./prog
one
two
$ ./prog x y z > /dev/null; echo "exit=$?"
exit=4
```

`-fno-stack-protector` is in the flags because the stack protector reads a canary from
thread-local storage that only a C runtime sets up. The exit status is `argc`, 4, and
the program name counts. Use `strace` to see what the process asked the kernel for:

```console
$ strace ./prog one 2>&1 >/dev/null
execve("./prog", ["./prog", "one"], 0xfffffe599f48 /* 17 vars */) = 0
write(1, "hello, bare metal", 17)       = 17
write(1, "\n", 1)                       = 1
write(1, "./prog", 6)                   = 6
write(1, "\n", 1)                       = 1
write(1, "one", 3)                      = 3
write(1, "\n", 1)                       = 1
exit_group(2)                           = ?
+++ exited with 2 +++
```

Every line is a call this program made. The hosted `hello` makes dozens of calls for one
line of output (the last lesson counts them). The two calls per line are also visible:
with no `printf` there is no buffer to join the text and the newline.

```quiz
id: flag-jobs
question: "What is the difference between `-ffreestanding` and `-nostdlib`?"
options:
  - text: "`-ffreestanding` tells the compiler not to assume a standard library. `-nostdlib` tells the linker not to add `crt1.o` and the C library."
    correct: true
    why: One configures code generation and name assumptions, the other the link. A freestanding program normally needs both.
  - text: "`-ffreestanding` removes the C library and `-nostdlib` makes the compiler stricter."
    why: It is the other way around, and neither makes the compiler stricter.
  - text: They are two spellings of the same flag.
    why: Using only one gives a different real failure each time, shown above.
  - text: "`-nostdlib` removes `main`'s special meaning."
    why: That is a compiler matter, which `-ffreestanding` controls.
explain: "`-ffreestanding` is the compiler's flag (no assumed library, `main` not special). `-nostdlib` is the linker's flag (no startup file, no library)."
```

```quiz
id: trace-return
question: "A freestanding program defines `void _start(void) { }` and is run with one argument. What happens?"
options:
  - text: "`ret` jumps to the link register `x30`, which the kernel left at 0, the CPU runs code at address 0, and the process dies with SIGSEGV."
    correct: true
    why: On AArch64 a return goes to x30, not a stack slot, and the kernel zeroes x30 on a new process, so the ret lands on address 0.
  - text: It returns to the kernel, which exits with status 0.
    why: The kernel does not call `_start`, and it jumps to it, so there is nowhere to return.
  - text: It exits with status 1, the number of arguments.
    why: Nothing reads argc as a status, and the program just runs off into a bad address.
  - text: It runs forever because there is no code after the function.
    why: The processor executes the `ret` and jumps to a bad address, which faults immediately.
explain: "`_start` is jumped to, never called, so the `ret` at the end goes to x30, which the kernel left at 0, and the process faults. End `_start` with an exit system call."
```

## Write the entry point

```task
id: bare-start
title: Write the entry point
goal: |
  In `~/lab/freestanding-c/bare`, `app.c` holds a finished `app_main(argc, argv)`
  that prints `hello, bare metal` and then each argument on its own line, and
  returns `argc`. `start.c` is a stub whose `_start` returns, so the program
  crashes.

  Rewrite `start.c` so the program starts correctly: define `_start` in top-level
  assembly that aligns the stack and calls a C function `c_start`, which reads
  `argc` and `argv` from the initial stack and ends the process with
  `sys_exit(app_main(argc, argv))`.

  Build and run it with `cy-run . one two` from the folder.
hints:
  - "At entry `sp` points at `argc`, and `argv[0]` is the next 8-byte slot. Hand the original `sp` to a C function in `x0`."
  - "Use `__asm__(\".globl _start\\n_start:\\n ...\")` at file scope, with `and sp, x0, #-16` before `bl c_start`."
  - "In `c_start(long *sp)`, `argc` is `sp[0]` and `argv` is `(char **)(sp + 1)`."
folder: /home/learner/lab/freestanding-c/bare
setup: |
  @include shared/lib.sh
  @include shared/sys.sh
  mkdir -p /home/learner/lab/freestanding-c/bare
  cd /home/learner/lab/freestanding-c/bare
  keep cflags <<'X'
  -ffreestanding -fno-stack-protector
  X
  keep ldflags <<'X'
  -nostdlib -static
  X
  sys_small
  force app.c <<'X'
  #include "sys.h"

  static size_t length(const char *s) {
      size_t n = 0;
      while (s[n])
          n++;
      return n;
  }

  static void say(const char *s) {
      sys_write(1, s, length(s));
      sys_write(1, "\n", 1);
  }

  int app_main(int argc, char **argv) {
      say("hello, bare metal");
      for (int i = 0; i < argc; i++)
          say(argv[i]);
      return argc;
  }
  X
  keep start.c <<'X'
  #include "sys.h"

  int app_main(int argc, char **argv);

  void _start(void) {
  }
  X
checks:
  - name: The program prints its greeting and arguments
    run: cy-run /home/learner/lab/freestanding-c/bare one two
    expect: |
      hello, bare metal
      ./prog
      one
      two
  - name: The exit status is argc
    run: |
      cd /home/learner/lab/freestanding-c/bare
      cy-build . > /dev/null
      ./prog a b c > /dev/null
      echo "exit=$?"
    expect: exit=4
  - name: It runs with no libc and no dynamic loader
    run: |
      cd /home/learner/lab/freestanding-c/bare
      cy-run . | grep -q bare && echo "interp: $(readelf -lW prog | grep -c INTERP)"
    expect: "interp: 0"
solution: |
  cd /home/learner/lab/freestanding-c/bare
  cat > start.c <<'C'
  #include "sys.h"

  int app_main(int argc, char **argv);

  void c_start(long *sp) {
      int argc = (int)sp[0];
      char **argv = (char **)(sp + 1);
      sys_exit(app_main(argc, argv));
  }

  __asm__(".globl _start\n"
          "_start:\n"
          "    mov x29, #0\n"
          "    mov x0, sp\n"
          "    and sp, x0, #-16\n"
          "    bl c_start\n");
  C
  cy-run . one two
```

````mistakes
The mistakes here are all link-time or start-up failures, and each message tells you
which half of the pair you forgot.

Forgetting `_start` is only a warning, then a crash:

```console
$ gcc -ffreestanding -nostdlib -static -o m hello_main.c
/usr/bin/aarch64-linux-gnu-ld.bfd: warning: cannot find entry symbol _start; defaulting to 000000000040010c
$ ./m
Segmentation fault (core dumped)
```

Clang says the same thing with the same linker. Always read link warnings in a
freestanding build; the linker is telling you the program has no real entry point.

Writing a `_start` but leaving `-nostdlib` off gives the clash shown earlier,
`multiple definition of _start`, because `crt1.o` is back in the link and wants a
`main`.

The compiler can also call library functions you never wrote. Initializing a large
struct and returning it can become calls to `memset` and `memcpy`. GCC inlines them at
`-O0`, so the program above links; Clang calls the functions, and there are none:

```console
$ gcc -ffreestanding -nostdlib -static -o implicit implicit.c; echo rc=$?
rc=0
$ clang -ffreestanding -nostdlib -static -o implicit implicit.c
/usr/bin/aarch64-linux-gnu-ld.bfd: /tmp/implicit-7b3d89.o: in function `_start':
implicit.c:(.text+0x28): undefined reference to `memcpy'
/usr/bin/aarch64-linux-gnu-ld.bfd: /tmp/implicit-7b3d89.o: in function `build':
implicit.c:(.text+0x68): undefined reference to `memset'
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

`-ffreestanding` does not stop either compiler from emitting `memset`, `memcpy`,
`memmove` and `memcmp`; it only stops it from assuming the standard's meaning of other
names. A freestanding program must define those four itself, which the next lessons do.
Turning on the stack protector has the same shape: `-fstack-protector-strong` links
against `__stack_chk_fail`, which only the C library provides.
````
