---
id: syscalls
title: System calls by hand
summary: "Make a Linux system call with the syscall instruction from inline assembly, pass its arguments in the right registers, and read a result that reports failure as a negative number."
minutes: 20
objectives:
  - Name the registers the x86-64 Linux syscall convention uses for the number, the arguments and the result
  - Wrap the syscall instruction in a C function with the right operands and clobbers
  - Recognize a failed call as a small negative result, since there is no errno
sources:
  - title: syscall(2)
    url: https://man7.org/linux/man-pages/man2/syscall.2.html
  - title: write(2)
    url: https://man7.org/linux/man-pages/man2/write.2.html
  - title: "System V AMD64 ABI: Linux kernel interface"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
  - title: "GCC: extended asm"
    url: https://gcc.gnu.org/onlinedocs/gcc/Extended-Asm.html
resources:
  - title: read(2)
    url: https://man7.org/linux/man-pages/man2/read.2.html
    kind: reference
    note: The other call this lesson wraps, with its return values and errors.
---

Last lesson ended a program with a `syscall` instruction and a number, and never
explained either. You will use that instruction for every effect a program has on the
world: writing a byte, reading a file, getting memory. Your hosted programs did the same
thing, one layer down. `printf` formats text and calls `write`; `write` in the C
library sets up registers and executes `syscall`. In a freestanding program you write
that last wrapper yourself, and there is nothing mysterious left in it.

## A system call is a function call into the kernel

The kernel's code and data are protected from your program. The `syscall` instruction is
the one sanctioned way across: it switches the processor into kernel mode, runs the
kernel's entry code, which reads your registers to learn what you want, and returns to
the instruction after `syscall`. Which registers carry what is a convention fixed by
the ABI, and it is close to the function-call convention you know, with one difference.

```text
rax   system call number          on return: the result, or -errno
rdi   argument 1
rsi   argument 2
rdx   argument 3
r10   argument 4                  (a function call uses rcx here)
r8    argument 5
r9    argument 6
rcx   destroyed: the CPU saves the return address here
r11   destroyed: the CPU saves the flags here
```

The fourth argument moves from `rcx` to `r10` because the instruction itself
overwrites `rcx` and `r11`. Everything else the kernel preserves, so a wrapper has to
tell the compiler about exactly those two registers, and about memory, since the
kernel reads and writes your buffers behind the compiler's back.

## The call numbers

Each call has a number, fixed per architecture. You do not need to memorize them.
`<sys/syscall.h>` gives them names, and it is a header of macros, so it is safe in a
program with no library.

```console
$ grep -E "__NR_(read|write|mmap|getpid|exit_group|exit) " /usr/include/x86_64-linux-gnu/asm/unistd_64.h
#define __NR_read 0
#define __NR_write 1
#define __NR_mmap 9
#define __NR_getpid 39
#define __NR_exit 60
#define __NR_exit_group 231
```

`SYS_write` is `1`, `SYS_exit_group` is `231`. Note two exits: `exit` (60) ends only the
calling thread, and `exit_group` (231) ends the whole process, which is what C's
`exit` does. For a single-threaded program they behave alike; use `exit_group`.

## The wrapper

The C version of "put values in these registers and execute `syscall`" is an extended
`asm` statement, the one you met in [[c-and-assembly]]. The constraint letters name the
registers: `a` is `rax`, `D` is `rdi`, `S` is `rsi`, `d` is `rdx`.

```c
static inline long sys_call3(long n, long a, long b, long c) {
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(n), "D"(a), "S"(b), "d"(c)
                      : "rcx", "r11", "memory");
    return ret;
}
```

Every part earns its place:

- `"=a"(ret)` reads the result out of `rax`. The call number goes in through `"a"(n)`,
  the same register, which the output then overwrites.
- `volatile` stops the compiler from deleting the statement or merging two of them.
  A syscall has effects the compiler cannot see.
- `"rcx", "r11"` are the registers the instruction destroys. Leave them out and the
  compiler may keep a live value in `rcx` across your call, then read the clobbered one.
- `"memory"` says the instruction reads and writes memory arbitrarily, so the
  compiler must store pending values first and reload afterward. Without it, a buffer
  filled just before `write` might not have been stored yet.

The typed wrappers are one line each, with the numbers by name:

```c
static inline long sys_write(int fd, const void *buf, size_t n) {
    return sys_call3(SYS_write, fd, (long)buf, (long)n);
}

[[noreturn]] static inline void sys_exit(int code) {
    sys_call3(SYS_exit_group, code, 0, 0);
    __builtin_unreachable();
}
```

Compile a use of it at `-O2` and the whole wrapper vanishes into a few moves around one
instruction, the number `1` in `eax`, the descriptor in `edi`, the length 22 in `edx` and
the string's address in `rsi`:

```console
$ gcc -ffreestanding -fno-stack-protector -O2 -S -o - ebadf.c | grep -v "^\s*\." | head -11
_start:
	endbr64
	movl	$1, %eax
	movl	$1, %edi
	movl	$22, %edx
	leaq	.LC0(%rip), %rsi
#APP
# 8 "sys.h" 1
	syscall
# 0 "" 2
#NO_APP
```

Calls with more than three arguments need `r10`, `r8` and `r9`, which have no
constraint letter. GCC and Clang both let a local variable be pinned to a register:

```c
static inline long sys_call6(long n, long a, long b, long c, long d, long e, long f) {
    register long r10 __asm__("r10") = d;
    register long r8 __asm__("r8") = e;
    register long r9 __asm__("r9") = f;
    long ret;
    __asm__ volatile ("syscall"
                      : "=a"(ret)
                      : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10), "r"(r8), "r"(r9)
                      : "rcx", "r11", "memory");
    return ret;
}
```

You need it later for `mmap`, which takes six arguments.

## Failure is a small negative number

A hosted `write` returns `-1` on failure and puts the reason in `errno`. That is the
C library's convention, not the kernel's. The kernel returns the **negative errno
value** directly in `rax`: any result between `-4095` and `-1` is an error whose code
is the negation. `EBADF`, "bad file descriptor", is 9, so a `write` to a descriptor that
is not open returns `-9`. Here is a program that writes a line, then makes the failing
call and exits with the error code:

```c
#include "sys.h"

[[noreturn]] __attribute__((force_align_arg_pointer)) void _start(void) {
    sys_write(1, "hello from the kernel\n", 22);
    long r = sys_write(99, "x", 1);
    sys_exit((int)-r);
}
```

`force_align_arg_pointer` makes the compiler realign the stack in the function's own
prologue, which is enough for a `_start` that takes no arguments. The previous lesson's
assembly stub did the same job and also passed `argc`.

```console
$ gcc -ffreestanding -nostdlib -static -fno-stack-protector -o ebadf ebadf.c
$ ./ebadf; echo "exit=$?"
hello from the kernel
exit=9
$ clang -ffreestanding -nostdlib -static -fno-stack-protector -o ebadf2 ebadf.c
$ ./ebadf2; echo "exit=$?"
hello from the kernel
exit=9
```

GCC and Clang agree because the behavior comes from the kernel, not the compiler.
`strace` translates the raw numbers back into the call names and errors you can
read:

```console
$ strace ./ebadf 2>&1 >/dev/null
execve("./ebadf", ["./ebadf"], 0x7ffdbc02ec50 /* 6 vars */) = 0
write(1, "hello from the kernel\n", 22) = 22
write(99, "x", 1)                       = -1 EBADF (Bad file descriptor)
exit_group(9)                           = ?
+++ exited with 9 +++
```

`strace` shows `= -1 EBADF` because it applies the library's convention to the raw
`-9` for display. Your `sys_write` returned `-9` and the exit status shows it as 9.
This makes an error check one comparison, `if (r < 0)`, and a real program that wants
the code takes `-r`. There is no `errno` variable and nothing to set it, which is what
the mistake below runs into.

```quiz
id: r10-not-rcx
question: "Why does the fourth syscall argument go in `r10` instead of `rcx`, where a function call puts it?"
options:
  - text: The `syscall` instruction overwrites `rcx` with the return address, so it cannot carry an argument.
    correct: true
    why: The CPU saves the return address in rcx and the flags in r11, which is also why a wrapper lists both as clobbered.
  - text: "`rcx` is reserved for the kernel's stack pointer."
    why: The stack pointer is rsp. The clash is that syscall itself stores the return address in rcx.
  - text: Linux inherited the convention from 32-bit x86, which had no `rcx`.
    why: 32-bit x86 has ecx. The choice comes from what the instruction destroys.
  - text: Using `rcx` works, but `r10` is faster.
    why: Using rcx would pass a value the instruction destroys before the kernel reads it.
explain: "`syscall` clobbers `rcx` (return address) and `r11` (flags), so the fourth argument moves to `r10`. That is also why those two registers are in the clobber list."
```

```quiz
id: trace-ebadf
question: "`long r = sys_write(99, \"x\", 1);` runs in a program where descriptor 99 is not open. What is `r`, and what does `sys_exit((int)-r)` exit with?"
options:
  - text: "`r` is `-9`, and the exit status is 9."
    correct: true
    why: The kernel returns the negated errno, EBADF is 9, and negating it again gives 9.
  - text: "`r` is `-1`, and the exit status is 1."
    why: -1 is what the C library's write returns, with the reason in errno. The raw call returns -9.
  - text: "`r` is `0`, and the exit status is 0."
    why: 0 would mean zero bytes were written. A bad descriptor is an error.
  - text: "`r` is `99`, the descriptor."
    why: The result is a byte count or a negative error, never an echo of an argument.
explain: "A raw system call reports failure as `-errno` in `rax`. `write` to a closed descriptor returns `-EBADF`, which is `-9`; negating gives the 9 the program exits with."
```

## Build the wrappers

```task
id: write-wrappers
title: Write the syscall wrappers
goal: |
  In `~/lab/freestanding-c/syscalls`, `sys.h` has the wrappers but `sys_call3`
  does nothing and returns `-38`, and `sys_read` and `sys_getpid` are stubs.

  Fill them in: `sys_call3` executes the `syscall` instruction with the number and
  three arguments in the right registers and returns `rax`; `sys_read(fd, buf, n)`
  wraps `SYS_read`; `sys_getpid()` wraps `SYS_getpid`.

  The checks test the wrappers against a pipe and against `getpid`, then build
  `demo/hello.c`, a freestanding program that uses them, and run it.
hints:
  - "The constraints are `\"=a\"(ret)` for the result and `\"a\"`, `\"D\"`, `\"S\"`, `\"d\"` for number and three arguments."
  - "Clobber `\"rcx\"`, `\"r11\"` and `\"memory\"`, and write `__asm__ volatile`."
  - "`sys_read` and `sys_getpid` are one `sys_call3` line each, with `SYS_read` and `SYS_getpid`."
folder: /home/learner/lab/freestanding-c/syscalls
setup: |
  @include shared/lib.sh
  mkdir -p /home/learner/lab/freestanding-c/syscalls/demo
  cd /home/learner/lab/freestanding-c/syscalls
  keep sys.h <<'X'
  #ifndef SYS_H
  #define SYS_H
  #include <stddef.h>
  #include <sys/syscall.h>

  static inline long sys_call3(long n, long a, long b, long c) {
      (void)n;
      (void)a;
      (void)b;
      (void)c;
      return -38;
  }

  static inline long sys_write(int fd, const void *buf, size_t n) {
      return sys_call3(SYS_write, fd, (long)buf, (long)n);
  }

  static inline long sys_read(int fd, void *buf, size_t n) {
      (void)fd;
      (void)buf;
      (void)n;
      return -38;
  }

  static inline long sys_getpid(void) {
      return -38;
  }

  [[noreturn]] static inline void sys_exit(int code) {
      sys_call3(SYS_exit_group, code, 0, 0);
      __builtin_unreachable();
  }
  #endif
  X
  force demo/hello.c <<'X'
  #include "../sys.h"

  [[noreturn]] __attribute__((force_align_arg_pointer)) void _start(void) {
      sys_write(1, "hello from the kernel\n", 22);
      long r = sys_write(99, "x", 1);
      sys_exit((int)-r);
  }
  X
checks:
  - name: write and read move bytes through a pipe
    run: |
      cy-test /home/learner/lab/freestanding-c/syscalls <<'C'
      #include <cy/assert.h>
      #include <unistd.h>
      #include "sys.h"
      CY_TEST(pipe_roundtrip) {
          int fd[2];
          CY_ASSERT_EQ(pipe(fd), 0);
          CY_ASSERT_EQ(sys_write(fd[1], "abc", 3), 3);
          char buf[4] = {0};
          CY_ASSERT_EQ(sys_read(fd[0], buf, 3), 3);
          CY_ASSERT_STR(buf, "abc");
          close(fd[0]);
          close(fd[1]);
      }
      C
    expect: ok
  - name: a failed call returns the negative errno
    run: |
      cy-test /home/learner/lab/freestanding-c/syscalls <<'C'
      #include <cy/assert.h>
      #include "sys.h"
      CY_TEST(ebadf) {
          CY_ASSERT_EQ(sys_write(-1, "x", 1), -9);
          char c;
          CY_ASSERT_EQ(sys_read(-1, &c, 1), -9);
      }
      C
    expect: ok
  - name: getpid returns this process's id
    run: |
      cy-test /home/learner/lab/freestanding-c/syscalls <<'C'
      #include <cy/assert.h>
      #include <unistd.h>
      #include "sys.h"
      CY_TEST(pid) {
          CY_ASSERT(sys_getpid() > 0);
          CY_ASSERT_EQ(sys_getpid(), getpid());
      }
      C
    expect: ok
  - name: The freestanding demo writes and exits with 9
    run: |
      cd /home/learner/lab/freestanding-c/syscalls/demo
      gcc -std=c23 -ffreestanding -fno-stack-protector -nostdlib -static -o hello hello.c 2>&1 | head -3
      ./hello
      echo "exit=$?"
    expect: |
      hello from the kernel
      exit=9
solution: |
  cd /home/learner/lab/freestanding-c/syscalls
  cat > sys.h <<'C'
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

  static inline long sys_read(int fd, void *buf, size_t n) {
      return sys_call3(SYS_read, fd, (long)buf, (long)n);
  }

  static inline long sys_getpid(void) {
      return sys_call3(SYS_getpid, 0, 0, 0);
  }

  [[noreturn]] static inline void sys_exit(int code) {
      sys_call3(SYS_exit_group, code, 0, 0);
      __builtin_unreachable();
  }
  #endif
  C
  cd demo
  gcc -std=c23 -ffreestanding -fno-stack-protector -nostdlib -static -o hello hello.c && ./hello; echo "exit=$?"
```

````mistakes
There is no `errno` in a program with no C library. The header exists, so this
compiles; the variable it names does not:

```c
#include <errno.h>
#include "sys.h"

[[noreturn]] __attribute__((force_align_arg_pointer)) void _start(void) {
    if (sys_write(99, "x", 1) < 0)
        sys_exit(errno);
    sys_exit(0);
}
```

```console
$ gcc -ffreestanding -nostdlib -static -fno-stack-protector -o errno errno.c
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccZJOwUk.o: in function `_start':
errno.c:(.text+0xb1): undefined reference to `__errno_location'
collect2: error: ld returned 1 exit status
$ clang -ffreestanding -nostdlib -static -fno-stack-protector -o errno errno.c
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/errno-5a5f75.o: in function `_start':
errno.c:(.text+0x25): undefined reference to `__errno_location'
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

In glibc, `errno` is a macro that expands to a call to `__errno_location`, a function
in the library you removed. Both compilers agree, and both leave the message to the
linker. The fix is to use the value the call already returned: `-r`.

The quieter mistake is treating the result as a count without looking. `sys_write`
returns `-9` and the program carries on as though it wrote something. Test `r < 0`
before you use `r`.

Leaving `"rcx"` and `"r11"` out of the clobber list is the dangerous omission: it
compiles and often works, because the compiler happened not to keep a live value
there, then breaks when a different optimization level changes the register choice. A
wrapper that works at `-O0` and fails at `-O2` has usually done this.
````
