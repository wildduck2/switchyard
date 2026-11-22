---
id: cross-compiling
title: "Cross-compiling"
summary: "Build a program for a different processor than the one you are on, see why a hosted program needs a target library you do not have, and run a freestanding AArch64 or RISC-V binary under QEMU."
minutes: 20
objectives:
  - Name the build machine and the target, and read a target triple
  - Cross-compile a freestanding program with clang --target and check what it is with file and readelf
  - Run a foreign-architecture binary under qemu-user and explain how the kernel finds the emulator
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

Everything you have built so far runs on the machine that built it. A *cross-compile*
builds on one machine, the *host*, for another, the *target*: an x86-64 server, a
RISC-V board, a microcontroller. You write the same C, but the compiler must emit the
target's instructions and the target's way of making system calls, because the C
standard describes none of that. The previous lesson showed that sizes and `char` differ
between architectures. This one builds for those architectures and runs the results.

## Build machine and target

Compilers name a machine with a *target triple*: processor, vendor, operating system
and C library environment, in a form like `aarch64-unknown-linux-gnu`. The native
compiler already has one:

```console
$ gcc -dumpmachine
aarch64-linux-gnu
$ clang --target=x86_64-linux-gnu -dumpmachine
x86_64-unknown-linux-gnu
```

This machine is AArch64, so its `gcc` is built for AArch64. Building for another target
with GCC normally means installing a second GCC, such as the `x86_64-linux-gnu-gcc`
package this sandbox has. Clang is different: one `clang` contains code generators for
many targets and you choose with `--target`. That is why this lesson uses it.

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
RISC-V.

```console
$ clang --target=riscv64-linux-gnu -march=rv64gc -fuse-ld=lld hosted.c -o hosted-riscv
In file included from hosted.c:1:
/usr/include/stdio.h:28:10: fatal error: 'bits/libc-header-start.h' file not found
   28 | #include <bits/libc-header-start.h>
      |          ^~~~~~~~~~~~~~~~~~~~~~~~~~
1 error generated.
```

Clang switched to the RISC-V code generator, but `#include <stdio.h>` still found the
host's AArch64 glibc headers, which refer to files that only exist in a RISC-V glibc. A
hosted program needs the target's whole C library, headers and compiled library, in a
directory the compiler can be pointed at (a *sysroot*). This sandbox has the native
AArch64 C library and an x86-64 cross library, but no RISC-V one, so the rest of the
lesson builds programs that need no library at all.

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
`write` is 1 on x86-64 and 64 on AArch64, `exit` is 60 and 93. Build it for the host,
AArch64, and run it directly:

```console
$ clang --target=aarch64-linux-gnu -ffreestanding -nostdlib -static -fuse-ld=lld -O2 probe.c -o probe-aarch64
$ ./probe-aarch64
arch: aarch64
char: unsigned
long: 8 bytes
```

Now the same source for x86-64, and a look at what came out:

```console
$ clang --target=x86_64-linux-gnu -ffreestanding -nostdlib -static -fuse-ld=lld -O2 probe.c -o probe-x86_64
$ file probe-x86_64
probe-x86_64: ELF 64-bit LSB executable, x86-64, version 1 (SYSV), statically linked
$ readelf -h probe-x86_64 | grep Machine
  Machine:                           Advanced Micro Devices X86-64
```

The build worked: `-static` with Clang's own linker (`-fuse-ld=lld`) gives a complete
executable with no libc and no loader. `file` and `readelf` read the ELF header, which
names a machine this CPU does not speak: an x86-64 binary built on an AArch64 box.
`llvm-objdump -d --no-show-raw-insn` reads its instructions without running them:

```console
$ llvm-objdump -d --no-show-raw-insn probe-x86_64 | sed -n 5,12p

00000000002011b0 <_start>:
  2011b0:      	leaq	-0x101e(%rip), %rsi
  2011b7:      	movl	$0x1, %eax
  2011bc:      	movl	$0x1, %edi
  2011c1:      	movl	$0xd, %edx
  2011c6:      	syscall
  2011c8:      	leaq	-0x1053(%rip), %rsi
  2011cf:      	movl	$0x1, %eax
```

There is the system call set up by hand: the buffer address into `%rsi`, call number 1
(`write`) into `%eax`, fd 1 into `%edi`, the length 13 into `%edx`, then `syscall`. These
are x86-64 instructions, which this AArch64 CPU has no way to execute.

## Run it under QEMU

*QEMU* user-mode emulation runs a program built for another architecture by translating
its instructions one block at a time and forwarding its system calls to your own kernel.
The command is named for the target architecture, and you give it the program:

```console
$ qemu-x86_64 ./probe-x86_64
arch: x86-64
char: signed
long: 8 bytes
```

That is a real x86-64 program printing what only an x86-64 build can know: `char` is
signed there, as the last lesson's table said. The program did not become portable by
being compiled twice; the one source, with an `#if` per architecture, did.

This sandbox goes one step further. It registers QEMU with the kernel through
`binfmt_misc`, so running `./probe-x86_64` on its own hands the file to the emulator and
you see the output as if it were native. On a machine without that registration the
kernel refuses a foreign ELF with `exec format error`, and you name the emulator
yourself, as above. Naming it is the portable habit, since the registration is a property
of the host, not of your program.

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
	linux-vdso.so.1 (0x0000ffffbcddc000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffffbcba0000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffffbcda0000)
$ ldd hosted-musl
	not a dynamic executable
```

The musl binary needs no libc on the machine it runs on, so you can copy it to any
AArch64 Linux, including one with a different glibc or none. It is also bigger than a
dynamic program (77456 bytes against 70448 here), and still far smaller than a glibc
static build (711960). Dropping the library entirely, as the freestanding probes did,
makes a program smaller still.

```quiz
id: cross-what-is-target
question: "You run `clang --target=riscv64-linux-gnu -c prog.c` on an x86-64 laptop. Which machine is the host and which is the target?"
options:
  - text: "The laptop (x86-64) is the host that builds. RISC-V is the target the code is for."
    correct: true
    why: "The host runs the compiler, and the target is the architecture of the code it produces."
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
question: "You run `./probe-x86_64` on an AArch64 machine with no emulator registered. What happens, and why?"
options:
  - text: "`exec format error`: the AArch64 CPU cannot execute x86-64 instructions, and nothing is there to translate them."
    correct: true
    why: "The ELF header says x86-64, so with no emulator the kernel refuses the file."
  - text: "It runs but prints the wrong architecture."
    why: "It never starts, so it prints nothing at all."
  - text: "It runs slowly because the kernel emulates it."
    why: "The kernel itself does not emulate other architectures. QEMU does, whether you name it or the kernel finds it through binfmt_misc."
  - text: "`Segmentation fault`, because the memory layout differs."
    why: "The kernel rejects the file before running any of its code."
explain: "A native binary for a different machine cannot run directly. With QEMU registered through binfmt_misc the kernel hands it to the emulator. Without that, `exec format error`, and `qemu-x86_64 ./prog` runs it explicitly."
```

```quiz
id: cross-hosted-fail
question: "`clang --target=riscv64-linux-gnu hosted.c` fails with `'bits/libc-header-start.h' file not found`. What is missing?"
options:
  - text: "The RISC-V C library's headers and libraries, a sysroot for the target."
    correct: true
    why: "Clang found the host's headers, which refer to files only the target's glibc provides."
  - text: "The `-std=c23` flag."
    why: "The standard flag has no effect on where the C library's headers come from."
  - text: "A newer version of Clang."
    why: "Clang 21 supports RISC-V fully. The target's libc is what is absent."
  - text: "QEMU, which must be installed to compile."
    why: "QEMU runs binaries. It plays no part in compiling."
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
Assuming a cross-built binary runs anywhere. On a machine with no emulator registered,
running a foreign binary directly fails with `exec format error`: the kernel checks the
ELF machine and refuses. This sandbox has QEMU registered through `binfmt_misc`, so it
runs the binary under emulation instead, which can hide the problem until you reach a
machine that does not. Name the emulator, `qemu-x86_64 ./probe-x86_64`, or run on real
hardware. `file` tells you in one line which machine a binary is for, the first thing to
check when "it works on my machine" and not on the board.

Cross-compiling a hosted program and getting a header error. `'bits/libc-header-start.h'
file not found` means the compiler used the host's C headers. Either build freestanding,
or install the target's cross toolchain and point the compiler at its sysroot.
````
