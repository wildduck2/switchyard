---
id: static-musl
title: Static linking with musl
summary: "Link a hosted program statically against musl, a small C library, and measure how much smaller and quicker to start it is than the same program on glibc, static or dynamic."
minutes: 18
objectives:
  - Build the same program dynamically on glibc, statically on glibc, and statically on musl
  - Compare the three by file size, by the system calls made at start-up, and by what ldd reports
  - Name where musl differs from glibc and when a static musl binary is the right choice
sources:
  - title: musl libc
    url: https://musl.libc.org/
  - title: "musl libc: functional differences from glibc"
    url: https://wiki.musl-libc.org/functional-differences-from-glibc.html
  - title: "GCC: options for linking (-static)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Link-Options.html
resources:
  - title: ldd(1)
    url: https://man7.org/linux/man-pages/man1/ldd.1.html
    kind: reference
    note: What ldd prints for a dynamic executable, and why it refuses to run on a static one.
---

The rest of this module wrote its own mini-libc, and the point was to see how little
sits between your code and the kernel. The finished tool is not "write everything
yourself". It is picking a C library that gives you `printf` and `malloc` without the
weight you saw in the first lesson. *musl* is one: a small, standards-focused C
library for Linux that is designed to link statically. This lesson builds one program
three ways and measures the differences, which is how you decide whether to use it.

## One program, three builds

```c
#include <stdio.h>

int main(void) {
    puts("hello from musl");
    return 0;
}
```

The sandbox has glibc, the usual library, and `musl-tools`, which provides
`musl-gcc`, a wrapper that runs GCC against musl's headers and library instead. The
`-static` flag tells the linker to copy the library code into the program rather than
loading `libc.so` at start-up. Build the three, plus two shrunk with `-Os` (optimize for
size) and `-s` (strip the symbol table):

```console
$ gcc -o hello-dyn hello.c
$ gcc -static -o hello-glibc hello.c
$ musl-gcc -static -o hello-musl hello.c
$ musl-gcc -static -Os -s -o hello-musl-small hello.c
$ gcc -static -Os -s -o hello-glibc-small hello.c
$ ls -l hello-dyn hello-glibc hello-musl hello-musl-small hello-glibc-small | awk '{print $5, $9}'
70448 hello-dyn
711960 hello-glibc
603608 hello-glibc-small
77456 hello-musl
66952 hello-musl-small
```

The dynamically linked file is the smallest on disk, 70448 bytes, because nearly all of
its code lives in `libc.so.6` on the machine and is shared by every program. The two
static builds each carry their own copy of what they use. Statically linked glibc is
711960 bytes for a program that prints one line, and shrinking it with `-Os -s` only
gets it to 603608. Statically linked musl is 77456 bytes, and 66952 shrunk, about a
ninth of the glibc size.

The sizes are not the only difference. `file` and `ldd` show what each binary needs at
run time:

```console
$ file hello-musl | cut -c1-120
hello-musl: ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), statically linked, with debug_info, not stripped
$ ldd hello-musl
	not a dynamic executable
$ ldd hello-glibc
	not a dynamic executable
$ ldd hello-dyn | head -3
	linux-vdso.so.1 (0x0000ffff85e49000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffff85c00000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffff85e00000)
```

`not a dynamic executable` is `ldd`'s way of saying the binary needs nothing else: no
loader, no library files. A static binary runs on any AArch64 Linux with a kernel new
enough, which is why static musl is the usual choice for a single-file tool copied into
a container image with nothing in it.

Size per binary matters less than size across a system, where the shared library is paid
for once. Think of the static choice as buying independence with disk space, and musl
as making the price small.

## Start-up: counting system calls

A freestanding program in the first lesson made no call before its own code. How many
does a hosted program make before `main`? `strace -c` counts every system call a process
makes and prints a summary line:

```console
$ strace -c ./hello-dyn 2>&1 >/dev/null | tail -1
100.00    0.000162           4        33         1 total
$ strace -c ./hello-glibc 2>&1 >/dev/null | tail -1
100.00    0.000000           0        14           total
$ strace -c ./hello-musl 2>&1 >/dev/null | tail -1
100.00    0.000000           0         4         1 total
```

The number before the last word is the call count, and the one before it is the number
that failed. The dynamic program makes 33 calls, most of them the loader finding and
mapping `libc.so.6`. Static glibc makes 14, and musl makes 4. Here is the whole of
musl's:

```console
$ strace ./hello-musl 2>&1 >/dev/null
execve("./hello-musl", ["./hello-musl"], 0xffffd85d7eb0 /* 17 vars */) = 0
set_tid_address(0x420720)               = 247605
ioctl(1, TIOCGWINSZ, 0xffffc65eadb0)    = -1 ENOTTY (Inappropriate ioctl for device)
writev(1, [{iov_base="hello from musl", iov_len=15}, {iov_base="\n", iov_len=1}], 2) = 16
exit_group(0)                           = ?
+++ exited with 0 +++
```

The runtime does little. `set_tid_address` registers where the kernel should clear the
thread id on exit. The `ioctl` asks whether standard output is a terminal, to choose
line buffering, which it is not here. Then one `writev`, and `exit_group`. There is no
`arch_prctl`: on AArch64 the thread-local storage pointer is a register the kernel sets
at start-up, where x86-64 needs a system call for it. Compare glibc, which adds `brk`
calls for its heap, `readlinkat` of `/proc/self/exe`, `getrandom` for a pointer
guard, `rseq`, `prlimit64`, and an `mprotect`:

```console
$ strace ./hello-glibc 2>&1 >/dev/null
execve("./hello-glibc", ["./hello-glibc"], 0xffffe974b660 /* 17 vars */) = 0
brk(NULL)                               = 0x72e1000
brk(0x72e1ae0)                          = 0x72e1ae0
set_tid_address(0x72e1448)              = 247610
set_robust_list(0x72e1100, 24)          = 0
rseq(0x72e17a0, 0x20, 0, 0xd428bc00)    = 0
prlimit64(0, RLIMIT_STACK, NULL, {rlim_cur=8192*1024, rlim_max=RLIM64_INFINITY}) = 0
getrandom("\x28\x2c\x66\x6e\x6e\xd2\xf9\xde", 8, GRND_NONBLOCK) = 8
readlinkat(AT_FDCWD, "/proc/self/exe", "/home/learner/hello-glibc", 4096) = 25
brk(NULL)                               = 0x72e1ae0
brk(0x7400000)                          = 0x7400000
mprotect(0x49c000, 16384, PROT_READ)    = 0
fstat(1, {st_mode=S_IFCHR|0666, st_rdev=makedev(0x1, 0x3), ...}) = 0
write(1, "hello from musl\n", 16)       = 16
exit_group(0)                           = ?
+++ exited with 0 +++
```

All of that is features: a heap set up before any `malloc`, protections against
exploits, a rolling restart sequence for threads. None is wrong; musl chooses to do less
up front. To see whether it shows, time 500 runs of each binary in a loop:

```console
$ for p in hello-dyn hello-glibc hello-musl; do echo -n "$p "; ( time ( i=0; while [ $i -lt 500 ]; do ./$p >/dev/null; i=$((i+1)); done ) ) 2>&1 | grep real; done
hello-dyn real	0m0.201s
hello-glibc real	0m0.158s
hello-musl real	0m0.127s
```

The times are the whole loop, so they include the shell's own cost of starting a process
500 times. The ordering is stable (a second run gave 0.282, 0.163 and 0.131 seconds) and the
numbers here are one machine's: dynamic is slowest because of the loader, musl is
fastest because it does least. The gap is about a tenth of a millisecond per start, nothing for a long-running
service and real for a tool run ten thousand times in a build.

## What musl changes

musl is smaller because it omits and simplifies, and it is a different library, not a
subset. Two things show up in practice.

First, some glibc-specific interfaces do not exist. `<execinfo.h>`, the header for
`backtrace`, is glibc's alone. A program that includes it does not build with `musl-gcc`.

Second, static glibc is allowed but has a catch, which the linker tells you. Name
lookups in glibc load shared libraries at run time, so a "static" program that calls
`getaddrinfo` (the file `dns.c` looks up `localhost` with it) is not fully static. musl's resolver is built in:

```console
$ gcc -static -o dns-glibc dns.c
/usr/bin/aarch64-linux-gnu-ld.bfd: /tmp/cc5Xz7zn.o: in function `main':
dns.c:(.text+0x38): warning: Using 'getaddrinfo' in statically linked applications requires at runtime the shared libraries from the glibc version used for linking
$ musl-gcc -static -o dns-musl dns.c
$ ls -l dns-glibc dns-musl | awk '{print $5,$9}'
946432 dns-glibc
155440 dns-musl
```

The warning is real and worth reading: a glibc binary built "statically" for a machine
with a different glibc may not resolve names. The musl build has no warning and is
155440 bytes against nearly a megabyte.

The choice follows from that. Use static musl for a self-contained tool: one file to
copy, a small image, a fast start. Stay on the system's glibc when you need its
extras or must share one library across many programs. And a freestanding build from the
earlier lessons is the extreme end of the same scale, at a couple of kilobytes with no
library whatever.

```quiz
id: why-musl-small
question: "Why is `hello-musl` 77456 bytes but `hello-glibc` 711960, when both are static and print one line?"
options:
  - text: "Linking statically copies in the library code the program uses, and glibc's runtime and `stdio` pull in far more code than musl's."
    correct: true
    why: A static link has no shared library to lean on, so the size is the library's own weight. musl is built to be small.
  - text: "musl compresses its binaries and glibc does not."
    why: Neither compresses the output, and the difference is how much code each library links in.
  - text: "`hello-glibc` still contains the dynamic loader and `hello-musl` does not."
    why: Neither has a loader. Both are statically linked, and ldd says not a dynamic executable for both.
  - text: "`-static` only works correctly with musl."
    why: glibc supports it (with caveats for name lookup) and produced a working binary above.
explain: "Both binaries carry their library inside. glibc's static runtime and I/O layer are large, and musl's are small, so the same one-line program is about a ninth the size."
```

```quiz
id: dynamic-start
question: "Why does the dynamically linked `hello-dyn` make 33 system calls before printing, against 4 for static musl?"
options:
  - text: "The loader opens and maps `libc.so.6` and its cache, and the C runtime then sets up its heap and protections, all before `main`."
    correct: true
    why: The strace shows openat, mmap and pread64 of the library, plus the setup calls glibc makes.
  - text: "Dynamic programs use `write` more often."
    why: Each runs one write, and the difference is all before main.
  - text: "Static programs skip `execve`."
    why: Every process begins with execve, static or not.
  - text: "The count includes the kernel's own work."
    why: strace shows only the calls the process made.
explain: "A dynamic program's start-up includes finding, opening and mapping its shared libraries. A static musl program has only a few runtime setup calls."
```

## Measure it yourself

```task
id: musl-size
title: Build with musl and compare
goal: |
  In `~/lab/freestanding-c/musl`, `ldflags` already holds `-static`. Write `main.c`
  so the program prints exactly:

  ```
  hello from musl
  ```

  Build and run it with musl using `CC=musl-gcc cy-run .`. The checks build it with
  musl, confirm the result has no dynamic loader, and compare its size to the same
  source linked statically against glibc.
hints:
  - "`puts(\"hello from musl\")` from `<stdio.h>` is enough."
  - "`cy-run` honors the `CC` environment variable, so `CC=musl-gcc cy-run .` builds with musl."
  - "Read the size with `ls -l prog`."
folder: /home/learner/lab/freestanding-c/musl
setup: |
  @include shared/lib.sh
  mkdir -p /home/learner/lab/freestanding-c/musl
  cd /home/learner/lab/freestanding-c/musl
  keep ldflags <<'X'
  -static
  X
checks:
  - name: The musl build prints the greeting
    run: CC=musl-gcc cy-run /home/learner/lab/freestanding-c/musl
    expect: hello from musl
  - name: The binary is static, with no interpreter
    run: |
      cd /home/learner/lab/freestanding-c/musl
      CC=musl-gcc cy-run . > /dev/null && echo "interp: $(readelf -lW prog | grep -c INTERP)"
    expect: "interp: 0"
  - name: It is under a fifth the size of static glibc
    run: |
      cd /home/learner/lab/freestanding-c/musl
      CC=musl-gcc cy-run . > /dev/null || exit 1
      gcc -std=c23 -static main.c -o /tmp/musl-task-glibc || exit 1
      [ "$(stat -c %s prog)" -lt $(( $(stat -c %s /tmp/musl-task-glibc) / 5 )) ] && echo "much smaller"
    expect: much smaller
solution: |
  cd /home/learner/lab/freestanding-c/musl
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      puts("hello from musl");
      return 0;
  }
  C
  CC=musl-gcc cy-run .
  ls -l prog
```

````mistakes
A header that only glibc has fails at compile time with musl, before the linker is
involved. `backtrace` lives in `<execinfo.h>`, which musl does not ship:

```c
#include <execinfo.h>
#include <stdio.h>

int main(void) {
    void *frames[8];
    int n = backtrace(frames, 8);
    printf("%d frames\n", n);
    return 0;
}
```

```console
$ gcc -o bt-glibc bt.c && ./bt-glibc
4 frames
$ musl-gcc -static -o bt-musl bt.c
bt.c:1:10: fatal error: execinfo.h: No such file or directory
    1 | #include <execinfo.h>
      |          ^~~~~~~~~~~~
compilation terminated.
```

The same code works on glibc and does not build on musl. Moving a program to musl
means finding every glibc extension it uses, and the compiler finds them for you as
missing headers or undefined references.

The other mistake is leaving `-static` off. `musl-gcc` alone links dynamically, against
musl's own loader rather than glibc's, and the result is not portable to a machine that
does not have it:

```console
$ musl-gcc -o hello-musl-dyn hello.c
$ file hello-musl-dyn | cut -c1-200
hello-musl-dyn: ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-musl-aarch64.so.1, with debug_info, not stripped
```

It runs here because the sandbox has musl's runtime installed, which is why it is easy
to miss. The interpreter named in `file`'s output is the tell: a static build says
`statically linked` and names none.
````
