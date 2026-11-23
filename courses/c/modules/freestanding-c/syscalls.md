---
id: syscalls
title: System calls by hand
summary: "Make a Linux system call with the svc instruction from inline assembly, pass its arguments in the right registers, and read a result that reports failure as a negative number."
minutes: 20
objectives:
  - Name the registers the AArch64 Linux syscall convention uses for the number, the arguments and the result
  - Wrap the svc instruction in a C function with the right operands and clobbers
  - Recognize a failed call as a small negative result, since there is no errno
sources:
  - title: syscall(2)
    url: https://man7.org/linux/man-pages/man2/syscall.2.html
  - title: write(2)
    url: https://man7.org/linux/man-pages/man2/write.2.html
  - title: "Linux system call tables, by architecture"
    url: https://man7.org/linux/man-pages/man2/syscalls.2.html
  - title: "GCC: extended asm"
    url: https://gcc.gnu.org/onlinedocs/gcc/Extended-Asm.html
resources:
  - title: read(2)
    url: https://man7.org/linux/man-pages/man2/read.2.html
    kind: reference
    note: The other call this lesson wraps, with its return values and errors.
---

Last lesson ended a program with a `svc #0` instruction and a number, and never
explained either. You will use that instruction for every effect a program has on the
world: writing a byte, reading a file, getting memory. Your hosted programs did the same
thing, one layer down. `printf` formats text and calls `write`; `write` in the C
library sets up registers and executes `svc #0`. In a freestanding program you write
that last wrapper yourself, and there is nothing mysterious left in it.

The machine here is AArch64, so the instruction is `svc` and the registers are the Arm
ones. On x86-64 the instruction is `syscall` and the registers are `rax`, `rdi` and the
rest; the shape is the same, and the text points out where a number or a register
differs.

## A system call is a function call into the kernel

The kernel's code and data are protected from your program. The `svc #0` instruction is
the one sanctioned way across: it switches the processor into kernel mode, runs the
kernel's entry code, which reads your registers to learn what you want, and returns to
the instruction after `svc`. Which registers carry what is a convention fixed by the
ABI, and it is close to the function-call convention you know, with one addition.

```text
x8    system call number          (a function call does not pass arguments in x8)
x0    argument 1                  on return: the result, or -errno
x1    argument 2
x2    argument 3
x3    argument 4
x4    argument 5
x5    argument 6
```

The arguments sit in `x0` to `x5`, exactly the registers a function call uses, so the
only addition is the call number in `x8`. The `svc` instruction destroys no registers,
so a wrapper has to tell the compiler about nothing but memory, since the kernel reads
and writes your buffers behind the compiler's back. (On x86-64 the `syscall` instruction
destroys `rcx` and `r11`, so that wrapper must also list those two.)

## The call numbers

Each call has a number, fixed per architecture. You do not need to memorize them.
`<sys/syscall.h>` gives them names, and it is a header of macros, so it is safe in a
program with no library.

```console
$ grep -E "__NR_(read|write|mmap|getpid|exit_group|exit) " /usr/include/aarch64-linux-gnu/asm/unistd_64.h
#define __NR_read 63
#define __NR_write 64
#define __NR_mmap 222
#define __NR_getpid 172
#define __NR_exit 93
#define __NR_exit_group 94
```

`SYS_write` is `64`, `SYS_exit_group` is `94`. Note two exits: `exit` (93) ends only the
calling thread, and `exit_group` (94) ends the whole process, which is what C's `exit`
does. For a single-threaded program they behave alike; use `exit_group`. The numbers
differ on x86-64, where `write` is 1 and `exit_group` is 231, which is why the header,
not a literal, is the thing to use.

## The wrapper

The C version of "put values in these registers and execute `svc`" is an extended `asm`
statement, the one you met in [[c-and-assembly]]. The AArch64 syscall registers have no
short constraint letters, so each is pinned with a local variable bound to a register,
the mechanism the six-argument x86-64 wrapper also needed:

```c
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
```

Every part earns its place:

- `"+r"(x0)` carries argument 1 in and the result out: the call number and the first
  argument go in, and the kernel returns in the same register, `x0`.
- The `register long x8 __asm__("x8") = n` declarations fix which hardware register
  holds each value, and listing them as `"r"` inputs makes the compiler load them
  before `svc`.
- `volatile` stops the compiler from deleting the statement or merging two of them.
  A syscall has effects the compiler cannot see.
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
instruction, the number `64` in `x8`, the descriptor `1` in `x0`, the length `22` in
`x2` and the string's address in `x1`:

```console
$ gcc -ffreestanding -fno-stack-protector -O2 -S -o - ebadf.c | grep -v "^\s*\." | head -12
_start:
	adrp	x1, .LC0
	mov	x8, 64
	mov	x0, 1
	add	x1, x1, :lo12:.LC0
	mov	x2, 22
#APP
// 5 "sys.h" 1
	svc #0
// 0 "" 2
#NO_APP
	mov	x8, 94
```

Calls with more than three arguments need `x3`, `x4` and `x5`. The three-argument
wrapper already pins its registers this way, so the six-argument one simply adds three
more register variables:

```c
static inline long sys_call6(long n, long a, long b, long c, long d, long e, long f) {
    register long x8 __asm__("x8") = n;
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x3 __asm__("x3") = d;
    register long x4 __asm__("x4") = e;
    register long x5 __asm__("x5") = f;
    __asm__ volatile ("svc #0"
                      : "+r"(x0)
                      : "r"(x1), "r"(x2), "r"(x3), "r"(x4), "r"(x5), "r"(x8)
                      : "memory");
    return x0;
}
```

You need it later for `mmap`, which takes six arguments.

## Failure is a small negative number

A hosted `write` returns `-1` on failure and puts the reason in `errno`. That is the
C library's convention, not the kernel's. The kernel returns the negative errno value
directly in `x0`: any result between `-4095` and `-1` is an error whose code is the
negation. `EBADF`, "bad file descriptor", is 9, so a `write` to a descriptor that
is not open returns `-9`. Here is a program that writes a line, then makes the failing
call and exits with the error code:

```c
#include "sys.h"

[[noreturn]] void _start(void) {
    sys_write(1, "hello from the kernel\n", 22);
    long r = sys_write(99, "x", 1);
    sys_exit((int)-r);
}
```

A `_start` that takes no arguments and only makes system calls needs no assembly stub on
AArch64: the kernel delivers an aligned stack and the function keeps it aligned. (On
x86-64 you add `force_align_arg_pointer`, or the previous lesson's stub, because the
entry stack sits one word off a 16-byte boundary.)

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
execve("./ebadf", ["./ebadf"], 0xffffe4aec5b0 /* 17 vars */) = 0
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
id: svc-no-clobber
question: "Why does the AArch64 syscall wrapper list only `\"memory\"` as a clobber, while the x86-64 one also lists `\"rcx\"` and `\"r11\"`?"
options:
  - text: The `svc` instruction preserves every register, so there is nothing to declare but memory, and on x86-64 `syscall` destroys `rcx` and `r11`.
    correct: true
    why: The clobber list names registers the instruction itself changes. svc changes none, and syscall writes the return address to rcx and the flags to r11.
  - text: AArch64 has fewer registers, so there are none to clobber.
    why: AArch64 has thirty-one general registers, more than x86-64. The reason is that svc leaves them alone.
  - text: The `"memory"` clobber already covers the registers.
    why: "`\"memory\"` is about memory, not registers. Register clobbers are listed separately, and svc simply needs none."
  - text: GCC adds the register clobbers automatically on AArch64.
    why: The compiler adds nothing, and the wrapper declares exactly what the instruction disturbs, which for svc is only memory.
explain: "A clobber list names what the instruction destroys. `svc` destroys no registers, so only `\"memory\"` is needed. X86-64's `syscall` destroys `rcx` and `r11`, so that wrapper lists them too."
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
explain: "A raw system call reports failure as `-errno` in `x0`. `write` to a closed descriptor returns `-EBADF`, which is `-9`, and negating gives the 9 the program exits with."
```

## Build the wrappers

```task
id: write-wrappers
title: Write the syscall wrappers
goal: |
  In `~/lab/freestanding-c/syscalls`, `sys.h` has the wrappers but `sys_call3`
  does nothing and returns `-38`, and `sys_read` and `sys_getpid` are stubs.

  Fill them in: `sys_call3` executes the `svc #0` instruction with the number in `x8`
  and three arguments in `x0`, `x1` and `x2`, and returns `x0`; `sys_read(fd, buf, n)`
  wraps `SYS_read`; `sys_getpid()` wraps `SYS_getpid`.

  The checks test the wrappers against a pipe and against `getpid`, then build
  `demo/hello.c`, a freestanding program that uses them, and run it.
hints:
  - "Pin each register with `register long x0 __asm__(\"x0\") = a;` and the same for `x1`, `x2` and `x8` (the number), then list them as `\"r\"` operands."
  - "Use `\"+r\"(x0)` for the output, since `x0` carries argument 1 in and the result out, and clobber only `\"memory\"`."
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

  [[noreturn]] void _start(void) {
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

[[noreturn]] void _start(void) {
    if (sys_write(99, "x", 1) < 0)
        sys_exit(errno);
    sys_exit(0);
}
```

```console
$ gcc -ffreestanding -nostdlib -static -fno-stack-protector -o errno errno.c
/usr/bin/aarch64-linux-gnu-ld.bfd: /tmp/ccvK7st2.o: in function `_start':
errno.c:(.text+0xb4): undefined reference to `__errno_location'
collect2: error: ld returned 1 exit status
$ clang -ffreestanding -nostdlib -static -fno-stack-protector -o errno errno.c
/usr/bin/aarch64-linux-gnu-ld.bfd: /tmp/errno-ac7b39.o: in function `_start':
errno.c:(.text+0x24): undefined reference to `__errno_location'
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

In glibc, `errno` is a macro that expands to a call to `__errno_location`, a function
in the library you removed. Both compilers agree, and both leave the message to the
linker. The fix is to use the value the call already returned: `-r`.

The quieter mistake is treating the result as a count without looking. `sys_write`
returns `-9` and the program carries on as though it wrote something. Test `r < 0`
before you use `r`.

Leaving `"memory"` out of the clobber list is the dangerous omission: it compiles and
often works, because the compiler happened to have the buffer in memory already, then
breaks when an optimization keeps the bytes in a register across the call. A wrapper
that works at `-O0` and fails at `-O2` has usually done this.
````
