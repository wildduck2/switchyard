---
id: cross-compiling
title: "Cross-compiling"
summary: "Build a program for a different processor than the one you are on, see why a hosted program needs a target library you do not have, and run a freestanding AArch64 or RISC-V binary under QEMU."
minutes: 20
objectives:
  - Name the build machine and the target, and read a target triple
  - Cross-compile a freestanding program with clang --target and check what it is with file and readelf
  - Run a foreign-architecture binary under qemu-user and explain why it does not run natively
sources:
  - title: "Clang: Cross-compilation"
    url: https://clang.llvm.org/docs/CrossCompilation.html
  - title: "QEMU user mode emulation"
    url: https://www.qemu.org/docs/master/user/main.html
  - title: "Linux system call table by architecture (syscall(2))"
    url: https://man7.org/linux/man-pages/man2/syscall.2.html
  - title: "musl libc: about"
    url: https://musl.libc.org/about.html
resources:
  - title: "RISC-V Linux syscall conventions"
    url: https://github.com/riscv-non-isa/riscv-elf-psabi-doc
    kind: spec
    note: The register assignments for ecall, from the ELF psABI document.
---

Everything you have built so far runs on the machine that built it. A **cross-compile**
builds on one machine, the *host*, for another, the *target*: a router with an Arm
chip, a RISC-V board, a phone. You write the same C, but the compiler must emit the
target's instructions and the target's way of making system calls, because the C
standard describes none of that. The previous lesson showed that sizes and `char` differ
between architectures. This one builds for those architectures and runs the results.

## Build machine and target

Compilers name a machine with a **target triple**: processor, vendor, operating system
and C library environment, in a form like `aarch64-unknown-linux-gnu`. The native
compiler already has one:

```console
$ gcc -dumpmachine
x86_64-linux-gnu
$ clang --target=aarch64-linux-gnu -dumpmachine
aarch64-unknown-linux-gnu
```

GCC is built for one target, so building for another normally means installing a second
GCC, such as an `aarch64-linux-gnu-gcc` package. Clang is different: one `clang` contains
code generators for many targets and you choose with `--target`. That is why this lesson
uses it.

```console
$ clang --print-targets | grep -E 'aarch64 |riscv64|x86-64'
    aarch64     - AArch64 (little endian)
    riscv64     - 64-bit RISC-V
    x86-64      - 64-bit X86: EM64T and AMD64
```

Your code finds out which target it is building for with predefined macros. They are the
`#if` switches for machine-specific code:

```text
x86_64-linux-gnu    __x86_64__
aarch64-linux-gnu   __aarch64__
riscv64-linux-gnu   __riscv and __riscv_xlen (64)
```

## Why a hosted program does not simply cross

Try the obvious thing: the ordinary hello world, with `#include <stdio.h>`, built for
AArch64.

```console
$ clang --target=aarch64-linux-gnu -fuse-ld=lld hosted.c -o hosted-arm
In file included from hosted.c:1:
/usr/include/stdio.h:28:10: fatal error: 'bits/libc-header-start.h' file not found
   28 | #include <bits/libc-header-start.h>
      |          ^~~~~~~~~~~~~~~~~~~~~~~~~~
1 error generated.
```

Clang switched to the AArch64 code generator, but `#include <stdio.h>` still found the
x86-64 glibc headers on this machine, which refer to files that only exist in an AArch64
glibc. A hosted program needs the target's whole C library, headers and compiled
library, in a directory the compiler can be pointed at (a *sysroot*). This sandbox does
not ship an AArch64 glibc, so the rest of the lesson builds programs that need no library
at all.

## A freestanding program that runs on three architectures

Freestanding code (`-ffreestanding -nostdlib`) includes no header and links no library,
so it needs nothing from the target but its kernel. The kernel interface is system
calls, and an architecture picks its own instruction and registers for them. This file
chooses the right wrapper with the predefined macros, then prints which machine it is
running on and two of the implementation-defined facts from last lesson:

```c
#if defined(__x86_64__)
#define ARCH "x86-64"
#define SYS_WRITE 1
#define SYS_EXIT 60

static long sys3(long n, long a, long b, long c) {
    long r;
    __asm__ volatile("syscall"
                     : "=a"(r)
                     : "a"(n), "D"(a), "S"(b), "d"(c)
                     : "rcx", "r11", "memory");
    return r;
}
#elif defined(__aarch64__)
#define ARCH "aarch64"
#define SYS_WRITE 64
#define SYS_EXIT 93

static long sys3(long n, long a, long b, long c) {
    register long x0 __asm__("x0") = a;
    register long x1 __asm__("x1") = b;
    register long x2 __asm__("x2") = c;
    register long x8 __asm__("x8") = n;
    __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory");
    return x0;
}
#else
#error "no system call wrapper for this architecture"
#endif

static void put(const char *s) {
    unsigned long n = 0;
    while (s[n])
        n++;
    sys3(SYS_WRITE, 1, (long)s, (long)n);
}

void _start(void) {
    char c = (char)200;

    put("arch: " ARCH "\n");
    put(c < 0 ? "char: signed\n" : "char: unsigned\n");
    put(sizeof(long) == 8 ? "long: 8 bytes\n" : "long: 4 bytes\n");
    sys3(SYS_EXIT, 0, 0, 0);
    for (;;) {
    }
}
```

The x86-64 wrapper is the `syscall` instruction with the call number in `rax` and the
arguments in `rdi`, `rsi` and `rdx`. On AArch64 the instruction is `svc #0`, the call
number goes in `x8`, the arguments in `x0` to `x2`, and the numbers themselves differ:
`write` is 1 on x86-64 and 64 on AArch64, `exit` is 60 and 93. Build it for the host and
run it:

```console
$ clang --target=x86_64-linux-gnu -ffreestanding -nostdlib -static -fuse-ld=lld -O2 probe.c -o probe-x86_64
$ ./probe-x86_64
arch: x86-64
char: signed
long: 8 bytes
```

Now the same source for AArch64, and a look at what came out:

```console
$ clang --target=aarch64-linux-gnu -ffreestanding -nostdlib -static -fuse-ld=lld -O2 probe.c -o probe-aarch64
$ file probe-aarch64
probe-aarch64: ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked
$ readelf -h probe-aarch64 | grep Machine
  Machine:                           AArch64
$ ./probe-aarch64
zsh:1: exec format error: ./probe-aarch64
```

The build worked: `-static` with Clang's own linker (`-fuse-ld=lld`) gives a complete
executable with no libc and no loader. `file` and `readelf` read the ELF header, which
names the machine. And the kernel refuses to run it, with `exec format error`: the
x86-64 CPU cannot execute AArch64 instructions. `llvm-objdump -d --no-show-raw-insn` reads
them for you without running them:

```console
$ llvm-objdump -d --no-show-raw-insn probe-aarch64 | sed -n 5,13p

00000000002101ac <_start>:
  2101ac:      	mov	w0, #0x1                // =1
  2101b0:      	nop
  2101b4:      	adr	x1, 0x20018c
  2101b8:      	mov	w2, #0xe                // =14
  2101bc:      	mov	w8, #0x40               // =64
  2101c0:      	svc	#0
  2101c4:      	mov	w0, #0x1                // =1
```

There is the system call set up by hand: fd 1 in `w0`, the buffer address in `x1`, the
length 14 in `w2`, call number 64 in `w8`, then `svc #0`.

## Run it under QEMU

**QEMU** user-mode emulation runs a program built for another architecture by translating
its instructions one block at a time and forwarding its system calls to your own kernel.
The command is named for the target architecture, and you give it the program:

```console
$ qemu-aarch64 ./probe-aarch64
arch: aarch64
char: unsigned
long: 8 bytes
```

That is a real AArch64 program printing what only an AArch64 build can know: `char` is
unsigned there, as the last lesson's table said. The program did not become portable by
being compiled twice; the one source, with an `#if` per architecture, did.

QEMU's user mode needs the program to use only system calls, which is why static and
freestanding binaries run so easily. A dynamically linked foreign binary would need the
target's loader and libc libraries on the host too.

## A target the code does not know yet

Adding RISC-V is the same work: a new branch with its own registers. Until it exists,
the file says so:

```console
$ clang --target=riscv64-linux-gnu -march=rv64gc -ffreestanding -nostdlib -static -fuse-ld=lld -O2 probe.c -o probe-riscv64 2>&1 | head -3
probe.c:28:2: error: "no system call wrapper for this architecture"
   28 | #error "no system call wrapper for this architecture"
      |  ^
```

That `#error` is the portability tool working: the build stops with a message naming the
gap instead of producing a program that crashes on the target. The follow-up errors Clang
prints are fallout from the missing wrapper.

## Another route: a static musl binary

For a hosted program, the portable move on one architecture is to link everything
statically against a small libc. `musl-gcc` builds against musl and `-static` copies the
library into the file:

```console
$ musl-gcc -static hosted.c -o hosted-musl && ./hosted-musl
hello
$ gcc hosted.c -o hosted-glibc && ldd hosted-glibc
	linux-vdso.so.1 (0x00007f54dae54000)
	libc.so.6 => /usr/lib/x86_64-linux-gnu/libc.so.6 (0x00007f54dac1f000)
	/lib64/ld-linux-x86-64.so.2 (0x00007f54dae56000)
$ ldd hosted-musl
	not a dynamic executable
```

The musl binary needs no libc on the machine it runs on, so you can copy it to any
x86-64 Linux, including one with a different glibc or none. It is also bigger than a
dynamic program (24840 bytes against 15952 here), and still far smaller than a glibc
static build (816936). Dropping the library entirely, as `probe-aarch64` did, makes a
program of about a kilobyte.

```quiz
id: cross-what-is-target
question: "You run `clang --target=riscv64-linux-gnu -c prog.c` on an x86-64 laptop. Which machine is the host and which is the target?"
options:
  - text: "The laptop (x86-64) is the host that builds; RISC-V is the target the code is for."
    correct: true
    why: "The host runs the compiler; the target is the architecture of the code it produces."
  - text: "RISC-V is the host and x86-64 is the target."
    why: "The compiler runs on the x86-64 machine, so that is the host."
  - text: "Both are the host, since Clang runs on both."
    why: "The compiler runs only on the laptop. RISC-V is only the architecture of the output."
  - text: "There is no target until you link."
    why: "The target is chosen with --target and affects every compile, not just the link."
explain: "The host is where the compiler runs and the target is where the output runs. Cross-compiling means they differ."
```

```quiz
id: cross-exec-format
question: "You run `./probe-aarch64` directly on the x86-64 laptop. What happens, and why?"
options:
  - text: "`exec format error`: the x86-64 CPU cannot execute AArch64 instructions."
    correct: true
    why: "The ELF header says AArch64, so the kernel refuses to execute it natively."
  - text: "It runs but prints the wrong architecture."
    why: "It never starts, so it prints nothing at all."
  - text: "It runs slowly because the kernel emulates it."
    why: "The kernel does not emulate other architectures. QEMU does, when you name it."
  - text: "`Segmentation fault`, because the memory layout differs."
    why: "The kernel rejects the file before running any of its code."
explain: "A native binary for a different machine cannot run directly. `exec format error` is the kernel saying the ELF machine does not match; `qemu-aarch64 ./prog` translates it."
```

```quiz
id: cross-hosted-fail
question: "`clang --target=aarch64-linux-gnu hosted.c` fails with `'bits/libc-header-start.h' file not found`. What is missing?"
options:
  - text: "The AArch64 C library's headers and libraries, a sysroot for the target."
    correct: true
    why: "Clang found the host's headers, which refer to files only the target's glibc provides."
  - text: "The `-std=c23` flag."
    why: "The standard flag has no effect on where the C library's headers come from."
  - text: "A newer version of Clang."
    why: "Clang 21 supports AArch64 fully. The target's libc is what is absent."
  - text: "QEMU, which must be installed to compile."
    why: "QEMU runs binaries; it plays no part in compiling."
explain: "A hosted cross-build needs the target's libc headers and libraries. Without them, freestanding code or a cross toolchain with a sysroot is the way."
```

## Add RISC-V to the probe

The starter has the x86-64 and AArch64 branches. Add the third. RISC-V Linux uses the
`ecall` instruction, with the call number in `a7`, the arguments in `a0` to `a2`, and the
result back in `a0`. The numbers for `write` and `exit` are 64 and 93, the same as
AArch64.

````task
id: add-riscv
title: Add a RISC-V branch and run it under QEMU
goal: |
  In `~/lab/standards-and-portability/riscv`, `probe.c` handles x86-64 and AArch64 and
  stops with `#error` on RISC-V. Add a branch for `defined(__riscv) && __riscv_xlen == 64`
  that sets `ARCH` to `"riscv64"` and defines `sys3` with `ecall`. Then build it for
  `riscv64-linux-gnu` with `-march=rv64gc` and run it under `qemu-riscv64`. It must print
  `arch: riscv64`, `char: unsigned` and `long: 8 bytes`.
hints:
  - "Use `register long a0 __asm__(\"a0\") = a;` and the same for `a1`, `a2` and `a7` (the call number), then `__asm__ volatile(\"ecall\" : \"+r\"(a0) : \"r\"(a1), \"r\"(a2), \"r\"(a7) : \"memory\");`."
  - "`SYS_WRITE` is 64 and `SYS_EXIT` is 93 on RISC-V, as on AArch64."
  - "Build: `clang --target=riscv64-linux-gnu -march=rv64gc -ffreestanding -nostdlib -static -fuse-ld=lld -O2 probe.c -o probe-riscv64`, then `qemu-riscv64 ./probe-riscv64`."
folder: /home/learner/lab/standards-and-portability/riscv
setup: |
  mkdir -p /home/learner/lab/standards-and-portability/riscv
  cd /home/learner/lab/standards-and-portability/riscv
  [ -f probe.c ] || cat > probe.c <<'C'
  #if defined(__x86_64__)
  #define ARCH "x86-64"
  #define SYS_WRITE 1
  #define SYS_EXIT 60

  static long sys3(long n, long a, long b, long c) {
      long r;
      __asm__ volatile("syscall"
                       : "=a"(r)
                       : "a"(n), "D"(a), "S"(b), "d"(c)
                       : "rcx", "r11", "memory");
      return r;
  }
  #elif defined(__aarch64__)
  #define ARCH "aarch64"
  #define SYS_WRITE 64
  #define SYS_EXIT 93

  static long sys3(long n, long a, long b, long c) {
      register long x0 __asm__("x0") = a;
      register long x1 __asm__("x1") = b;
      register long x2 __asm__("x2") = c;
      register long x8 __asm__("x8") = n;
      __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory");
      return x0;
  }
  #else
  #error "no system call wrapper for this architecture"
  #endif

  static void put(const char *s) {
      unsigned long n = 0;
      while (s[n])
          n++;
      sys3(SYS_WRITE, 1, (long)s, (long)n);
  }

  void _start(void) {
      char c = (char)200;

      put("arch: " ARCH "\n");
      put(c < 0 ? "char: signed\n" : "char: unsigned\n");
      put(sizeof(long) == 8 ? "long: 8 bytes\n" : "long: 4 bytes\n");
      sys3(SYS_EXIT, 0, 0, 0);
      for (;;) {
      }
  }
  C
checks:
  - name: the RISC-V build runs under QEMU and reports itself
    run: |
      cd /home/learner/lab/standards-and-portability/riscv && t=$(mktemp -d) && clang --target=riscv64-linux-gnu -march=rv64gc -ffreestanding -nostdlib -static -fuse-ld=lld -O2 probe.c -o "$t/p" 2>&1 && timeout 20 qemu-riscv64 "$t/p"
    expect: |
      arch: riscv64
      char: unsigned
      long: 8 bytes
  - name: the output is a RISC-V ELF that exits 0
    run: |
      cd /home/learner/lab/standards-and-portability/riscv && t=$(mktemp -d) && clang --target=riscv64-linux-gnu -march=rv64gc -ffreestanding -nostdlib -static -fuse-ld=lld -O2 probe.c -o "$t/p" 2>/dev/null && readelf -h "$t/p" | grep -o 'RISC-V' && timeout 20 qemu-riscv64 "$t/p" >/dev/null && echo exit0
    expect: |
      RISC-V
      exit0
solution: |
  cd /home/learner/lab/standards-and-portability/riscv
  cat > probe.c <<'C'
  #if defined(__x86_64__)
  #define ARCH "x86-64"
  #define SYS_WRITE 1
  #define SYS_EXIT 60

  static long sys3(long n, long a, long b, long c) {
      long r;
      __asm__ volatile("syscall"
                       : "=a"(r)
                       : "a"(n), "D"(a), "S"(b), "d"(c)
                       : "rcx", "r11", "memory");
      return r;
  }
  #elif defined(__aarch64__)
  #define ARCH "aarch64"
  #define SYS_WRITE 64
  #define SYS_EXIT 93

  static long sys3(long n, long a, long b, long c) {
      register long x0 __asm__("x0") = a;
      register long x1 __asm__("x1") = b;
      register long x2 __asm__("x2") = c;
      register long x8 __asm__("x8") = n;
      __asm__ volatile("svc #0" : "+r"(x0) : "r"(x1), "r"(x2), "r"(x8) : "memory");
      return x0;
  }
  #elif defined(__riscv) && __riscv_xlen == 64
  #define ARCH "riscv64"
  #define SYS_WRITE 64
  #define SYS_EXIT 93

  static long sys3(long n, long a, long b, long c) {
      register long a0 __asm__("a0") = a;
      register long a1 __asm__("a1") = b;
      register long a2 __asm__("a2") = c;
      register long a7 __asm__("a7") = n;
      __asm__ volatile("ecall" : "+r"(a0) : "r"(a1), "r"(a2), "r"(a7) : "memory");
      return a0;
  }
  #else
  #error "no system call wrapper for this architecture"
  #endif

  static void put(const char *s) {
      unsigned long n = 0;
      while (s[n])
          n++;
      sys3(SYS_WRITE, 1, (long)s, (long)n);
  }

  void _start(void) {
      char c = (char)200;

      put("arch: " ARCH "\n");
      put(c < 0 ? "char: signed\n" : "char: unsigned\n");
      put(sizeof(long) == 8 ? "long: 8 bytes\n" : "long: 4 bytes\n");
      sys3(SYS_EXIT, 0, 0, 0);
      for (;;) {
      }
  }
  C
  clang --target=riscv64-linux-gnu -march=rv64gc -ffreestanding -nostdlib -static -fuse-ld=lld -O2 probe.c -o probe-riscv64
  qemu-riscv64 ./probe-riscv64
````

````mistakes
Running a foreign binary directly. The kernel checks the ELF machine and refuses (zsh words it as `exec format error`):

```console
$ ./probe-aarch64
zsh:1: exec format error: ./probe-aarch64
```

Run it through the emulator for that architecture, `qemu-aarch64 ./probe-aarch64`, or on
real hardware. `file` tells you in one line which machine a binary is for, which is the
first thing to check when "it works on my machine" and not on the board.

Cross-compiling a hosted program and getting a header error. `'bits/libc-header-start.h'
file not found` means the compiler used the host's C headers. Either build freestanding,
or install the target's cross toolchain and point the compiler at its sysroot.
````
