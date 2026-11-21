---
id: hardening-flags
title: "Hardening flags"
summary: "A handful of compiler and linker flags turn many memory bugs from silent corruption into an immediate abort: _FORTIFY_SOURCE, the stack protector, PIE, full RELRO and, on GCC 14 and later, -fhardened for the set."
minutes: 22
objectives:
  - "Build with _FORTIFY_SOURCE=3 and see it abort on an overflow that the sanitizers did not need"
  - "Say what the stack protector, PIE and RELRO each defend, and the flag for each"
  - "Know what -fhardened turns on and what it leaves to you"
sources:
  - title: "GCC: Program instrumentation options (-fhardened, -fstack-protector, -ftrivial-auto-var-init)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Instrumentation-Options.html
  - title: "OpenSSF: Compiler options hardening guide for C and C++"
    url: https://best.openssf.org/Compiler-Hardening-Guides/Compiler-Options-Hardening-Guide-for-C-and-C++.html
  - title: "Debian wiki: Hardening"
    url: https://wiki.debian.org/Hardening
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "Red Hat: Recommended compiler and linker flags for GCC"
    url: https://developers.redhat.com/blog/2018/03/21/compiler-and-linker-flags-gcc
    kind: article
    note: A distribution's own list of the flags here, with the reason for each.
  - title: "readelf(1)"
    url: https://man7.org/linux/man-pages/man1/readelf.1.html
    kind: reference
    note: The tool that shows whether a build kept these protections, which the next lesson uses.
---

The earlier lessons removed bugs. This one assumes a bug survived anyway, and asks the
compiler and the dynamic loader to make it harder to exploit and louder when it fires.
None of these flags repair a program. Each one converts a class of silent corruption into
a crash at the moment the damage happens, which is a vulnerability that can no longer be
quietly used. They cost little, and every mainstream Linux distribution turns most of
them on by default. The sandbox's GCC is Ubuntu's, and it does, which makes this lesson
slightly odd: to show the effect of a flag you have to switch the default off first.

## The set at a glance

| Defence | Flag | What it stops |
| --- | --- | --- |
| Checked library calls | `-O2 -D_FORTIFY_SOURCE=3` | `memcpy`, `strcpy`, `sprintf` and friends overflowing a buffer whose size the compiler can see |
| Stack canary | `-fstack-protector-strong` | An overflow that reaches a function's saved return address |
| Stack clash | `-fstack-clash-protection` | A huge stack allocation that jumps over the guard page |
| Position-independent code | `-fPIE -pie` | An attacker knowing where your code is in memory |
| Read-only relocations | `-Wl,-z,relro,-z,now` | Overwriting the table of function pointers the loader fills in |
| Control-flow check | `-fcf-protection=full` on x86-64, `-mbranch-protection=standard` on Arm | Jumping into the middle of a function, using CET on x86-64 or pointer authentication and branch targets on Arm, on CPUs that support them |
| Zeroed locals | `-ftrivial-auto-var-init=zero` | Reading a leftover value from an uninitialized variable |

## _FORTIFY_SOURCE: calls that know the size

Here is the string overflow from the strings module, with the buffer small and the
source arriving at run time. These captures come from an Arm host, in a folder holding
this `main.c`:

```c
#include <stdio.h>
#include <string.h>

static void greet(const char *name) {
    char buf[16];
    strcpy(buf, name);
    printf("hello, %s\n", buf);
}

int main(int argc, char **argv) {
    greet(argc > 1 ? argv[1] : "world");
    return 0;
}
```

Build it with every protection off, then switch them on one at a time. The input is a
48-byte name:

```console
$ L=AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
$ gcc -std=c23 -O2 -fno-stack-protector -D_FORTIFY_SOURCE=0 -fcf-protection=none main.c -o bare
$ ./bare $L; echo "exit=$?"
hello, AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
exit=0
```

With nothing watching, nothing noticed. The 48 bytes ran far past `buf`, and the program
printed and exited 0. GCC inlined `greet` into `main`, so `buf` lives in `main`'s frame,
and GCC for Arm keeps a function's saved frame pointer and return address at the bottom of
its frame, below the locals. The overflow ran upward, away from them, over the frame of the
C library code that called `main`, and that code calls `exit` instead of returning through
what was overwritten. On x86-64, where the return address sits just above the locals, the
same build crashes with a segmentation fault when the function returns. Either way this
is the corruption an exploit would aim, and a crash is the lucky outcome. Now the stack
protector alone, and then fortify alone:

```console
$ gcc -std=c23 -O2 -fstack-protector-strong -D_FORTIFY_SOURCE=0 main.c -o canary
$ ./canary $L; echo "exit=$?"
hello, AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
*** stack smashing detected ***: terminated
[1]    132806 abort      ./canary $L
exit=134
$ gcc -std=c23 -O2 -fno-stack-protector -D_FORTIFY_SOURCE=2 main.c -o fort
$ ./fort $L; echo "exit=$?"
*** buffer overflow detected ***: terminated
[1]    132844 abort      ./fort $L
exit=134
```

Both abort, but at different moments. The canary notices afterward. The copy happened,
`printf` even printed the long name, and only when `main`, which holds the inlined
`greet`, was about to return did it find its guard value changed. `_FORTIFY_SOURCE`
notices during the copy. With optimization on, the headers replace `strcpy(buf, name)`
with `__strcpy_chk(buf, name, 16)`, passing the size the compiler knew for `buf`, and the
C library checks that before it writes a byte. The overflow never happens, and nothing is
printed. The `abort` lines are zsh reporting `SIGABRT`, and 134 is 128 plus 6. The default
build gets both:

```console
$ gcc -std=c23 -O2 main.c -o def
$ ./def $L; echo "exit=$?"
*** buffer overflow detected ***: terminated
[1]    132883 abort      ./def $L
exit=134
$ ./def Ada; echo "exit=$?"
hello, Ada
exit=0
```

An honest input is unaffected. Two things decide whether fortify can help. It needs
optimization, because the size is derived by the optimizer, and the same program built
at `-O0` is unprotected:

```console
$ gcc -std=c23 -O0 -D_FORTIFY_SOURCE=3 -fno-stack-protector main.c -o o0
$ ./o0 $L; echo "exit=$?"
hello, AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA
[1]    132939 bus error  ./o0 $L
exit=135
```

At `-O0` nothing is inlined, so `greet` has its own frame below `main`'s, and the overflow
ran up into `main`'s saved return address. When `main` returned it jumped to an address
made of `A`s, and the kernel reported the bad jump as a bus error, `SIGBUS`, signal 7.

And it needs a size to compare against. Level 2 knows the size of an array or of an
allocation whose size is a compile-time constant. Level 3 adds
`__builtin_dynamic_object_size`, which follows a size computed at run time, such as the
argument of `malloc`. Here is a buffer whose size comes from the command line, and a
fill that may exceed it:

```c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

int main(int argc, char **argv) {
    size_t cap = argc > 1 ? strtoul(argv[1], nullptr, 10) : 8;
    size_t n = argc > 2 ? strtoul(argv[2], nullptr, 10) : 16;
    char *buf = malloc(cap);
    if (!buf) return 1;
    memset(buf, 'x', n);
    printf("filled %zu bytes of %zu, first is %c\n", n, cap, buf[0]);
    free(buf);
    return 0;
}
```

```console
$ for v in 0 2 3; do echo "--- gcc _FORTIFY_SOURCE=$v"; gcc -std=c23 -O2 -Wall -Wextra -D_FORTIFY_SOURCE=$v main.c -o p$v; ./p$v 8 16; echo "exit=$?"; done
--- gcc _FORTIFY_SOURCE=0
filled 16 bytes of 8, first is x
exit=0
--- gcc _FORTIFY_SOURCE=2
filled 16 bytes of 8, first is x
exit=0
--- gcc _FORTIFY_SOURCE=3
*** buffer overflow detected ***: terminated
exit=134
$ ./p3 32 16; echo "exit=$?"
filled 16 bytes of 32, first is x
exit=0
```

Levels 0 and 2 write 16 bytes into an 8-byte heap block without a sound, and level 3
refuses, while a legitimate 16 bytes into 32 still works. zsh prints no `abort` notice
for a command inside a `for` loop, so the message and the 134 are all that show. Clang 21
accepts `-D_FORTIFY_SOURCE=3` too and detects this same case:

```console
$ clang -std=c23 -O2 -D_FORTIFY_SOURCE=3 main.c -o c3 && ./c3 8 16; echo "exit=$?"
*** buffer overflow detected ***: terminated
[1]    133253 abort      ./c3 8 16
exit=134
```

The practical rule is to build release code at `-O2 -D_FORTIFY_SOURCE=3`. It is a net, not a substitute for AddressSanitizer
in tests, because it only sees calls it can size.

## The stack protector and PIE

The *stack protector* is the canary you saw abort above. The compiler places a random
value just above a function's local buffers, between them and whatever an overflow would
reach next, and checks it before returning. `-fstack-protector-strong` guards every
function that has an array or takes a local's address, which is most of the risky ones,
and `-fstack-protector-all` guards every function at a cost. The mechanism is the next lesson's reading target, as
the symbol `__stack_chk_fail`.

*PIE*, a position-independent executable, lets the kernel load the program at a
different address on every run. That is ASLR, address space layout randomization, applied
to the program's own code and not just the libraries. Without it the code is at a fixed
address an attacker can write down. In a new folder, with this `main.c`:

```c
#include <stdio.h>

int main(void) {
    printf("main is at %p\n", (void *)main);
    return 0;
}
```

```console
$ gcc -std=c23 -no-pie -fno-pie main.c -o fixed
$ gcc -std=c23 -fPIE -pie main.c -o pie
$ ./fixed; ./fixed; ./fixed
main is at 0x4006ac
main is at 0x4006ac
main is at 0x4006ac
$ ./pie; ./pie; ./pie
main is at 0xaaaab34607a8
main is at 0xaaaae96f07a8
main is at 0xaaaad80907a8
$ readelf -h fixed | grep Type
  Type:                              EXEC (Executable file)
$ readelf -h pie | grep Type
  Type:                              DYN (Position-Independent Executable file)
```

The fixed binary is `EXEC`, with its addresses baked in. The PIE one is `DYN`, the same
type as a shared library, and the loader slides it to a new base each time. That
randomization is only useful together with the other defences, because an attacker who
cannot predict addresses cannot easily aim a corrupted pointer.

## RELRO: freezing the loader's tables

A dynamically linked program calls library functions, `printf` for instance, through a
table of pointers, the *GOT* or global offset table, that the loader fills in. If the
table stays writable, a single wild write that reaches it can replace `printf`'s entry
with an address of the attacker's choosing, and the next call goes there. *RELRO*,
relocation read-only, makes the loader remap the table read-only once it is filled.
There are two strengths, and `readelf` tells them apart. In the same folder:

```console
$ gcc -std=c23 -Wl,-z,norelro,-z,lazy main.c -o none
$ gcc -std=c23 -Wl,-z,relro,-z,lazy main.c -o partial
$ gcc -std=c23 -Wl,-z,relro,-z,now main.c -o full
$ for b in none partial full; do echo "== $b"; readelf -lW $b | grep GNU_RELRO | cut -c1-60; readelf -dW $b | grep -E "BIND_NOW|FLAGS "; done
== none
== partial
  GNU_RELRO      0x00fdc8 0x000000000001fdc8 0x000000000001f
== full
  GNU_RELRO      0x00fd90 0x000000000001fd90 0x000000000001f
 0x000000000000001e (FLAGS)              BIND_NOW
```

`none` has neither line. `partial` has the `GNU_RELRO` segment, the range the loader
makes read-only, but with *lazy binding* the function entries are filled in on first
call, so those entries must stay writable and are outside the frozen range. `full` adds
`BIND_NOW`. The loader resolves every function at startup, so the entire table can be
frozen before `main` runs. The cost is a slightly slower start, and it is worth it.
`-Wl,-z,relro,-z,now` is the whole recipe.

## One flag for all of it: -fhardened

GCC 14 added `-fhardened`, which turns on the recommended set for you, as the flag dump
shows. Plain `-O2` first, then with the flag:

```console
$ gcc -std=c23 -O2 -Q --help=common -x c /dev/null | grep -E "trivial-auto|fhardened"
  -Wtrivial-auto-var-init     		[disabled]
  -fhardened                  		[disabled]
  -ftrivial-auto-var-init=[uninitialized|pattern|zero] 	uninitialized
$ gcc -std=c23 -O2 -fhardened -Q --help=common -x c /dev/null | grep -E "trivial-auto|stack-clash|stack-protector-strong|cf-protection=|-fhardened"
  -Wtrivial-auto-var-init     		[disabled]
  -fcf-protection             		-fcf-protection=full
  -fcf-protection=[full|branch|return|none|check] 	none
  -fhardened                  		[enabled]
  -fstack-clash-protection    		[enabled]
  -fstack-protector-strong    		[enabled]
  -ftrivial-auto-var-init=[uninitialized|pattern|zero] 	zero
```

On this Arm host the dump says `-fcf-protection=full` was requested and then shows the
setting as `none`, because CET exists only on x86-64. Arm's counterpart,
`-mbranch-protection=standard`, which adds pointer authentication and branch-target
instructions, is not part of `-fhardened` in this GCC, and an Arm build that wants it adds
the flag itself. On top of what the dump lists, `-fhardened` also selects PIE,
`-Wl,-z,relro,-z,now` and `-D_FORTIFY_SOURCE=3` where the optimization level allows it. Two cautions. At
`-O0` GCC says so rather than quietly leaving fortify off, and on this Ubuntu build,
whose own specs already define `_FORTIFY_SOURCE`, it warns that it will not override
it:

```console
$ gcc -std=c23 -fhardened main.c -o h0
cc1: warning: '_FORTIFY_SOURCE' is not enabled by '-fhardened' because optimizations are turned off [-Whardened]
$ gcc -std=c23 -O2 -fhardened main.c -o h
cc1: warning: '_FORTIFY_SOURCE' is not enabled by '-fhardened' because it was specified in '-D' or '-U' [-Whardened]
```

And Clang has no such flag, so a build that must work with both spells the set out:

```console
$ clang -fhardened main.c -o h
clang: error: unknown argument: '-fhardened'
```

The Clang spelling of the same set is `-O2 -D_FORTIFY_SOURCE=3 -fstack-protector-strong
-fstack-clash-protection -fcf-protection=full -ftrivial-auto-var-init=zero -fPIE -pie
-Wl,-z,relro,-z,now`, which builds with Clang 21 as written on x86-64. For Arm, replace
`-fcf-protection=full` with `-mbranch-protection=standard`.

The last item, `-ftrivial-auto-var-init=zero`, deserves its own small demonstration,
because it is the one flag here that changes what a correct-looking bug prints. A
function reads a local array it never wrote, and a previous call has left bytes on the
stack where that array now lives:

```c
#include <stdio.h>

static void fill(void) {
    volatile int scratch[8];
    (void)scratch;
    for (int i = 0; i < 8; i++) scratch[i] = 0x41414141;
}

static int read_uninit(void) {
    int pad[8];
    return pad[3];
}

int main(void) {
    fill();
    printf("pad[3] = 0x%x\n", read_uninit());
    return 0;
}
```

```console
$ gcc -std=c23 -O0 -Wall -Wextra main.c -o plain
main.c: In function 'read_uninit':
main.c:11:15: warning: 'pad' is used uninitialized [-Wuninitialized]
   11 |     return pad[3];
      |            ~~~^~~
main.c:10:9: note: 'pad' declared here
   10 |     int pad[8];
      |         ^~~
$ ./plain
pad[3] = 0x41414141
$ gcc -std=c23 -O0 -ftrivial-auto-var-init=zero main.c -o zero && ./zero
pad[3] = 0x0
```

Uninitialized memory leaked a value from an unrelated call, a classic information leak.
With the flag every automatic variable starts as zero, and the leak is gone. The bug is
still there, and the warning is still right. The flag limits the damage, and the fix is
to initialize `pad`.

## Check yourself

```quiz
id: fortify-o0
question: "A program is built with `gcc -O0 -D_FORTIFY_SOURCE=3 main.c` and overflows a 16-byte buffer through `strcpy`. What happens?"
options:
  - text: "Nothing is detected, because _FORTIFY_SOURCE needs optimization to know the buffer's size."
    correct: true
    why: "The checked calls are chosen by the optimizer, so at -O0 the plain strcpy is used and the overflow goes unreported."
  - text: "The program aborts with '*** buffer overflow detected ***'."
    why: "That message appears at -O1 and above. At -O0 the headers do not substitute the checked function."
  - text: "The build fails with an error about -O0."
    why: "The flag is accepted. It just has no effect without optimization."
  - text: "The stack protector catches it instead, always."
    why: "The canary is a separate flag, and it is not on in this command (Ubuntu's default aside)."
explain: "`_FORTIFY_SOURCE` works through optimizer-derived sizes, so build release code at `-O2` or higher. At `-O0` it does nothing."
```

```quiz
id: relro-which
question: "`readelf` shows a `GNU_RELRO` segment and no `BIND_NOW` flag. Which RELRO level is it?"
options:
  - text: "Partial. The loader freezes part of the relocation data, but lazy binding leaves the function table writable."
    correct: true
    why: "Without BIND_NOW the entries are resolved on first call, so they cannot be made read-only before main runs."
  - text: "Full, because GNU_RELRO is what full RELRO means."
    why: "Full needs BIND_NOW as well, so every function is resolved at startup and the whole table can be frozen."
  - text: "None, because RELRO is absent without BIND_NOW."
    why: "The GNU_RELRO segment is present, so some relocation data is made read-only."
  - text: "It is not possible to tell from readelf."
    why: "The segment and the BIND_NOW flag together identify all three levels."
explain: "`GNU_RELRO` alone is partial, and with `BIND_NOW` it is full. Build with `-Wl,-z,relro,-z,now` for full."
```

```quiz
id: pie-trace
question: "A program prints `(void *)main` on three runs. Built with `-no-pie` it prints `0x401136` each time. What does a `-pie` build print?"
options:
  - text: "A different address each run, because the loader picks a new base."
    correct: true
    why: "A PIE is a DYN object the kernel maps at a random base under ASLR, so addresses change per run."
  - text: "The same address each run, but a larger one."
    why: "A fixed address is the -no-pie case, and a PIE is relocated each time it starts."
  - text: "0x0, because PIE hides addresses."
    why: "PIE changes where the code is loaded, not what a pointer to it prints."
  - text: "It does not compile, since main's address cannot be taken."
    why: "Taking the address of main is allowed. It just prints a randomized value in a PIE."
explain: "A position-independent executable is loaded at a random base each run (ASLR), so `main`'s address changes. A non-PIE binary has fixed addresses."
```

## Build it hardened

```task
id: harden-build
title: Turn the protections on explicitly
goal: |
  In `~/lab/secure-coding/harden`, `main.c` is the greeter from this lesson. The folder's
  `cflags` and `ldflags` files, which `cy-build` and `cy-run` read as extra compiler and
  linker flags, come from an old Makefile and turn every protection off. Rewrite them so
  the program is built with fortify, a stack protector, PIE and full RELRO, spelled out
  rather than left to the distribution's defaults. An honest name must still work and a
  48-character one must abort.
hints:
  - "`cflags` is one line of compiler flags: `-O2 -D_FORTIFY_SOURCE=3 -fstack-protector-strong -fPIE`."
  - "`ldflags` is one line of linker flags: `-pie -Wl,-z,relro,-z,now`."
  - "Check with `cy-build .` and `readelf -hW prog | grep Type`: it must say `DYN`."
folder: /home/learner/lab/secure-coding/harden
setup: |
  mkdir -p /home/learner/lab/secure-coding/harden
  cd /home/learner/lab/secure-coding/harden
  [ -f cflags ] || printf -- '-O0 -fno-stack-protector -D_FORTIFY_SOURCE=0 -no-pie\n' > cflags
  [ -f ldflags ] || printf -- '-Wl,-z,norelro,-z,lazy\n' > ldflags
  [ -f main.c ] || cat > main.c <<'M'
  #include <stdio.h>
  #include <string.h>

  static void greet(const char *name) {
      char buf[16];
      strcpy(buf, name);
      printf("hello, %s\n", buf);
  }

  int main(int argc, char **argv) {
      greet(argc > 1 ? argv[1] : "world");
      return 0;
  }
  M
checks:
  - name: the program is position-independent
    run: |
      cd /home/learner/lab/secure-coding/harden
      cy-build . | grep -qx ok || { echo build failed; exit 1; }
      readelf -hW prog | grep -c 'Type:.*DYN'
    expect: "1"
  - name: RELRO is full, with both GNU_RELRO and BIND_NOW
    run: |
      cd /home/learner/lab/secure-coding/harden
      cy-build . | grep -qx ok || { echo build failed; exit 1; }
      { readelf -lW prog | grep GNU_RELRO; readelf -dW prog | grep BIND_NOW; } | wc -l
    expect: "2"
  - name: the stack protector is compiled in
    run: |
      cd /home/learner/lab/secure-coding/harden
      cy-build . | grep -qx ok || { echo build failed; exit 1; }
      readelf -sW prog | grep -q __stack_chk_fail && echo yes || echo no
    expect: "yes"
  - name: an honest name works and a long one is stopped by fortify
    run: |
      cd /home/learner/lab/secure-coding/harden
      cy-build . | grep -qx ok || { echo build failed; exit 1; }
      long=$(printf 'A%.0s' $(seq 48))
      printf '%s;%s\n' "$(./prog Ada)" "$(./prog $long 2>&1 | grep -c 'buffer overflow detected')"
    expect: "hello, Ada;1"
solution: |
  cd /home/learner/lab/secure-coding/harden
  printf -- '-O2 -D_FORTIFY_SOURCE=3 -fstack-protector-strong -fPIE\n' > cflags
  printf -- '-pie -Wl,-z,relro,-z,now\n' > ldflags
  cy-build .
  ./prog Ada
```

````mistakes
Turning on `_FORTIFY_SOURCE` and not optimizing. The flag is accepted without a word and
the build is exactly as unprotected as before. GCC's own `-fhardened` is the one tool
that tells you:

```console
$ gcc -std=c23 -fhardened main.c -o h0
cc1: warning: '_FORTIFY_SOURCE' is not enabled by '-fhardened' because optimizations are turned off [-Whardened]
```

With a bare `-D_FORTIFY_SOURCE=3` at `-O0` there is no message at all, and the
overflowing run ends in the bus error you saw above, or a segmentation fault on x86-64,
instead of the abort. If a
hardened build "works" but the overflow still corrupts memory, check the optimization
level first.
````
