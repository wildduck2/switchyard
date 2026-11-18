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
0000000000001060 <_start>:
    1060:	endbr64
    1064:	xor    %ebp,%ebp
    1066:	mov    %rdx,%r9
    1069:	pop    %rsi
    106a:	mov    %rsp,%rdx
    106d:	and    $0xfffffffffffffff0,%rsp
    1071:	push   %rax
    1072:	push   %rsp
    1073:	xor    %r8d,%r8d
    1076:	xor    %ecx,%ecx
    1078:	lea    0xca(%rip),%rdi        # 1149 <main>
    107f:	call   *0x2f53(%rip)        # 3fd8 <__libc_start_main@GLIBC_2.34>
```

The kernel jumps to a symbol called `_start`, which the C library supplied in a file
called `crt1.o` and your linker added without being asked. It lines the stack up, loads
the address of `main` into `rdi`, and calls `__libc_start_main`, which sets up the
thread, the buffers behind `printf`, and the exit handlers, then calls your `main`, and
when `main` returns calls `exit`. Everything around `main` is a **runtime** that you
never wrote and rarely thought about.

This module takes the runtime away. A **freestanding** program is one that does not
assume a C library or an operating-system-aware startup: it is what a kernel, a
bootloader or a tiny tool looks like. You will provide `_start` yourself, talk to the
kernel directly, and rebuild the library functions you need.

## Two flags, two different jobs

People write `-ffreestanding -nostdlib` together, but each flag talks to a different
tool.

- **`-ffreestanding`** is for the compiler. It says the standard library may not
  exist, so the compiler must not assume that a function named `memcpy` or `strlen`
  means what the standard says, and that `main` is not special. Only a handful of
  headers are guaranteed in a freestanding program: `<stddef.h>`, `<stdint.h>`,
  `<stdarg.h>`, `<stdbool.h>`, `<limits.h>`, `<float.h>`, `<stdalign.h>`,
  `<stdnoreturn.h>`, `<iso646.h>`, and in C23 `<stdbit.h>` and `<stdckdint.h>`.
- **`-nostdlib`** is for the linker. It drops `crt1.o` (the `_start` file), the C
  library, and the compiler's support library from the link, so the only code in the
  program is code you wrote.

Neither implies the other, and using only one gives a real error. With
`-ffreestanding` alone the link still adds the C library's `_start`, and yours collides
with it. With `-nostdlib` alone and no `_start` at all, the linker can only warn:

```console
$ gcc -ffreestanding -static -o t2 tiny.c
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccUJgVe2.o: in function `_start':
tiny.c:(.text+0x0): multiple definition of `_start'; /usr/lib/gcc/x86_64-linux-gnu/15/../../../x86_64-linux-gnu/crt1.o:(.text+0x0): first defined here
/usr/bin/x86_64-linux-gnu-ld.bfd: /usr/lib/gcc/x86_64-linux-gnu/15/../../../x86_64-linux-gnu/crt1.o: in function `_start':
(.text+0x1b): undefined reference to `main'
collect2: error: ld returned 1 exit status
$ gcc -ffreestanding -nostdlib -static -o m hello_main.c
/usr/bin/x86_64-linux-gnu-ld.bfd: warning: cannot find entry symbol _start; defaulting to 0000000000401000
$ ./m
Segmentation fault (core dumped)
```

The warning is the dangerous one, because it still produces a program. With no
`_start` the linker picked the start of the code, which is `main` here, and the
program ran its two instructions and then jumped to nowhere. We add `-static` as well:
there is no dynamic loader in a program with no libraries.

## The smallest possible program

A program that does nothing but end must do the one thing a C library normally does
last: ask the kernel to terminate the process. That is a **system call**, and on
x86-64 Linux it is the `syscall` instruction with the call number in `rax` and the
first argument in `rdi`. The next lesson takes that apart. For now, take it as given
that call number 60 is `exit` and its argument is the status:

```c
[[noreturn]] void _start(void) {
    __asm__ volatile ("syscall" : : "a"(60), "D"(42) : "rcx", "r11", "memory");
    __builtin_unreachable();
}
```

```console
$ gcc -ffreestanding -nostdlib -static -o tiny tiny.c
$ ./tiny; echo "exit=$?"
exit=42
$ ls -l tiny
-rwxr-xr-x 1 learner learner 9168 Nov 18 21:24 tiny
$ nm tiny
0000000000403000 R __bss_start
0000000000403000 R _edata
0000000000403000 R _end
0000000000401000 T _start
```

The whole program is one symbol, 142 bytes of code and no libraries. The 9168 bytes on
disk are ELF headers and alignment. Compare that to `hello` from earlier, 15952 bytes
that depend on a dynamic loader and `libc.so.6` before the first instruction of
`main` runs.

## Why returning from _start crashes

`_start` is not a function that someone called. Nothing pushed a return address
before the kernel jumped to it, so `ret` at the end of a C `_start` pops whatever is
on top of the stack, which is the number of arguments:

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
address 1 (`argc`, when the program had no arguments). Every freestanding `_start`
must end in an exit system call and never return.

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

A normal C function expects its caller to have pushed a return address, so inside it
the stack pointer is 8 bytes off a 16-byte boundary. At `_start` it is exactly on one.
A C `_start` compiled the usual way therefore runs with a misaligned stack, which
works until some instruction requires 16-byte alignment and then crashes in a way
that looks unrelated. The robust design is a few lines of assembly that capture the
stack pointer, align it, and call an ordinary C function with it.

## A real _start

This is the entry stub the rest of the module uses. It is three files. `sys.h` holds the
two system calls we need, and the next lesson opens it up:

```c
#ifndef SYS_H
#define SYS_H
#include <stddef.h>
#include <sys/syscall.h>

static inline long sys_call3(long n, long a, long b, long c) {
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(n), "D"(a), "S"(b), "d"(c)
                      : "rcx", "r11", "memory");
    return ret;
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
        "    xorl %ebp, %ebp\n"
        "    movq %rsp, %rdi\n"
        "    andq $-16, %rsp\n"
        "    call c_start\n");
```

`xorl %ebp, %ebp` marks the outermost frame for debuggers. `movq %rsp, %rdi` passes the
original stack pointer as `c_start`'s first argument, and `andq $-16, %rsp` rounds the
stack down to a 16-byte boundary before `call` pushes a return address. `c_start` reads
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
execve("./prog", ["./prog", "one"], 0x7ffdc588d358 /* 6 vars */) = 0
write(1, "hello, bare metal", 17)       = 17
write(1, "\n", 1)                       = 1
write(1, "./prog", 6)                   = 6
write(1, "\n", 1)                       = 1
write(1, "one", 3)                      = 3
write(1, "\n", 1)                       = 1
exit_group(2)                           = ?
+++ exited with 2 +++
```

Every line is a call this program made. The hosted `hello` makes 35 calls in total
for one line of output (the last lesson counts them). The two calls per line are also visible: with no
`printf` there is no buffer to join the text and the newline.

```quiz
id: flag-jobs
question: "What is the difference between `-ffreestanding` and `-nostdlib`?"
options:
  - text: "`-ffreestanding` tells the compiler not to assume a standard library; `-nostdlib` tells the linker not to add `crt1.o` and the C library."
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
  - text: "`ret` pops `argc` as a return address, the CPU jumps to address 2, and the process dies with SIGSEGV."
    correct: true
    why: Nothing pushed a return address, so the value on top of the stack is argc (2 with one argument plus the program name).
  - text: It returns to the kernel, which exits with status 0.
    why: The kernel does not call `_start`; it jumps to it, so there is nowhere to return.
  - text: It exits with status 1, the number of arguments.
    why: Nothing reads argc as a status; the program just runs off into a bad address.
  - text: It runs forever because there is no code after the function.
    why: The processor executes the `ret` and jumps to a bad address, which faults immediately.
explain: "`_start` is jumped to, never called, so a `ret` uses `argc` as the return address and the process faults. End `_start` with an exit system call."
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
  - "At entry `rsp` points at `argc`, and `argv[0]` is the next 8-byte slot. Hand the original `rsp` to a C function in `rdi`."
  - "Use `__asm__(\".globl _start\\n_start:\\n ...\")` at file scope, with `andq $-16, %rsp` before `call c_start`."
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
          "    xorl %ebp, %ebp\n"
          "    movq %rsp, %rdi\n"
          "    andq $-16, %rsp\n"
          "    call c_start\n");
  C
  cy-run . one two
```

````mistakes
The mistakes here are all link-time or start-up failures, and each message tells you
which half of the pair you forgot.

Forgetting `_start` is only a warning, then a crash:

```console
$ gcc -ffreestanding -nostdlib -static -o m hello_main.c
/usr/bin/x86_64-linux-gnu-ld.bfd: warning: cannot find entry symbol _start; defaulting to 0000000000401000
$ ./m
Segmentation fault (core dumped)
```

Clang says the same thing with the same linker. Always read link warnings in a
freestanding build; the linker is telling you the program has no real entry point.

Writing a `_start` but leaving `-nostdlib` off gives the clash shown earlier,
`multiple definition of _start`, because `crt1.o` is back in the link and wants a
`main`.

The compiler can also call library functions you never wrote. Initializing a large
struct can become a call to `memset`. GCC inlines it at `-O0`, so the program above
links; Clang calls the function, and there is none:

```console
$ gcc -ffreestanding -nostdlib -static -o implicit implicit.c; echo rc=$?
rc=0
$ clang -ffreestanding -nostdlib -static -o implicit implicit.c
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/implicit-c9fda4.o: in function `build':
implicit.c:(.text+0x3a): undefined reference to `memset'
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

`-ffreestanding` does not stop either compiler from emitting `memset`, `memcpy`,
`memmove` and `memcmp`; it only stops it from assuming the standard's meaning of other
names. A freestanding program must define those four itself, which the next lessons do.
Turning on the stack protector has the same shape: `-fstack-protector-strong` links
against `__stack_chk_fail`, which only the C library provides.
````
