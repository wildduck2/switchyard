---
id: plt-and-got
title: The PLT and GOT
summary: "A call into a shared library goes through two tables the loader fills: the GOT holds the resolved address, the PLT is the stub that jumps through it. See the stub in objdump, the JUMP_SLOT relocation, and lazy binding versus the secure BIND_NOW default."
minutes: 18
objectives:
  - Read a call through the PLT in objdump output and name the GOT entry it uses
  - Explain lazy binding and the resolve-on-first-call path through the PLT stub
  - Tell lazy binding from BIND_NOW and read which one a binary uses
sources:
  - title: "objdump(1)"
    url: https://man7.org/linux/man-pages/man1/objdump.1.html
  - title: "ld.so(8): LD_BIND_NOW and lazy binding"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
  - title: "System V x86-64 psABI"
    url: https://gitlab.com/x86-psABIs/x86-64-ABI
resources:
  - title: "How To Write Shared Libraries (Drepper)"
    url: https://www.akkadia.org/drepper/dsohowto.pdf
    kind: article
    note: Section 1.5 walks the PLT/GOT and the lazy-resolution trampoline in full detail.
---

The previous lesson left one thing unexplained: when your code calls a function in a
shared library, the compiler cannot know its address, because the library is placed
only at run time. It cannot even leave a relocation for the linker to patch, since the
linker does not know either. So the call goes through two tables the dynamic loader
fills in. The *GOT*, the Global Offset Table, is an array of addresses, one slot per
imported symbol, filled with the real address at run time. The *PLT*, the Procedure
Linkage Table, is a small code stub per symbol that jumps to whatever the GOT slot
holds. This is the indirection that makes a call to `puts` work without the compiler
knowing where `puts` is. The stubs are x86-64 instructions, read in AT&T syntax the way
[[c-and-assembly]] showed, so on an Arm host build with the x86-64 tools from the ELF
lesson to see these bytes.

`hello.c` has two calls to the same library function, so we can see the stub reused:

```c
#include <stdio.h>

int main(void) {
    puts("first call");
    puts("second call");
    return 0;
}
```

## A call through the PLT

Disassemble `main`. Build with `-no-pie` here so the addresses are fixed and the
disassembly is easy to read. The mechanism is the same in a PIE.

```console
$ gcc -std=c23 -Wall -Wextra -no-pie hello.c -o hello
$ objdump -d --no-show-raw-insn -M att hello | sed -n '/<main>:/,/ret/p'
0000000000401136 <main>:
  401136:	endbr64
  40113a:	push   %rbp
  40113b:	mov    %rsp,%rbp
  40113e:	lea    0xebf(%rip),%rax        # 402004 <_IO_stdin_used+0x4>
  401145:	mov    %rax,%rdi
  401148:	call   401040 <puts@plt>
  40114d:	lea    0xebb(%rip),%rax        # 40200f <_IO_stdin_used+0xf>
  401154:	mov    %rax,%rdi
  401157:	call   401040 <puts@plt>
  40115c:	mov    $0x0,%eax
  401161:	pop    %rbp
  401162:	ret
```

Both calls go to the same address, `401040 <puts@plt>`, which is not `puts` itself but
its PLT stub. The compiler emitted a plain `call` to a stub it can place, and left the
real address to be supplied through the GOT. Every imported function follows the same
pattern.

## Lazy binding and the stub

Historically the loader did not resolve every symbol at startup. It resolved each on
its first call, *lazy binding*, so a program that never calls a function never pays to
look it up. This `-no-pie` build is lazily bound already. Ubuntu's GCC adds `-z now`,
which turns on the eager `BIND_NOW` described below, only to position-independent
executables, so a `-no-pie` build keeps the classic lazy layout, and adding
`-Wl,-z,lazy` to it changes not a single byte. Disassemble the two PLT sections:

```console
$ objdump -d --no-show-raw-insn -M att -j .plt -j .plt.sec hello

hello:     file format elf64-x86-64


Disassembly of section .plt:

0000000000401020 <.plt>:
  401020:	push   0x2fca(%rip)        # 403ff0 <_GLOBAL_OFFSET_TABLE_+0x8>
  401026:	jmp    *0x2fcc(%rip)        # 403ff8 <_GLOBAL_OFFSET_TABLE_+0x10>
  40102c:	nopl   0x0(%rax)
  401030:	endbr64
  401034:	push   $0x0
  401039:	jmp    401020 <_init+0x20>
  40103e:	xchg   %ax,%ax

Disassembly of section .plt.sec:

0000000000401040 <puts@plt>:
  401040:	endbr64
  401044:	jmp    *0x2fb6(%rip)        # 404000 <puts@GLIBC_2.2.5>
  40104a:	nopw   0x0(%rax,%rax,1)
```

`main` called `puts@plt` at `401040`, in `.plt.sec`. That stub is two instructions, an
`endbr64` landing pad for the CET control-flow protection Ubuntu's GCC turns on, and a
`jmp` through the GOT slot for `puts` at `404000`. On the first call that slot does not
hold `puts`. It holds `401030`, an entry in `.plt` that pushes `$0x0`, the index of
`puts`'s relocation, and jumps to `401020`, the common resolver trampoline at the top
of `.plt`. The trampoline pushes the GOT entry the loader left for itself and jumps
into the loader. The loader looks up `puts`, writes its real address into the GOT slot,
and jumps there. Every later call finds the resolved address already in the slot and
skips the resolver. The relocation and the slot's starting value show the setup:

```console
$ readelf -r hello | sed -n '/.rela.plt/,/^$/p'
Relocation section '.rela.plt' at offset 0x4c0 contains 1 entry:
  Offset          Info           Type           Sym. Value    Sym. Name + Addend
000000404000  000200000007 R_X86_64_JUMP_SLO 0000000000000000 puts@GLIBC_2.2.5 + 0
$ readelf -x .got.plt hello | grep '^  0x'
  0x00403fe8 083e4000 00000000 00000000 00000000 .>@.............
  0x00403ff8 00000000 00000000 30104000 00000000 ........0.@.....
```

The one `.rela.plt` entry is an `R_X86_64_JUMP_SLOT`, which `readelf` cuts to
`R_X86_64_JUMP_SLO` to fit its column, the relocation type that says "fill this GOT
slot, at `0x404000`, with the address of `puts`". The hex dump has no row of its own
for `0x404000`. It is the third group in the row that starts at `0x403ff8`, 8 bytes in,
and read little-endian, `30104000 00000000` is `0x401030`, the `push $0x0` entry. The
first call goes stub, GOT slot, push index, resolver. After that it goes stub, GOT
slot, straight to `puts`.

You can watch the binding with the loader's own trace. `LD_DEBUG` is read by the loader
of the host, so this capture comes from a native `-no-pie` build on an Arm host, where
glibc's version for the symbol is `GLIBC_2.17`. An x86-64 build reports `GLIBC_2.2.5`,
the version in the relocation above, and the x86-64 C library path:

```console
$ LD_DEBUG=bindings ./hello 2>&1 | grep puts
    103345:	binding file ./hello [0] to /usr/lib/aarch64-linux-gnu/libc.so.6 [0]: normal symbol `puts' [GLIBC_2.17]
```

## BIND_NOW: the secure default

Lazy binding keeps the GOT writable while the program runs, which an attacker who can
write memory can abuse. Modern toolchains therefore default to *full RELRO* with
`BIND_NOW`, which resolves every symbol at startup and then makes the GOT read-only.
The `-no-pie` build has neither flag, so `grep` prints nothing for it. A default build,
which is a PIE, has both:

```console
$ readelf -d hello | grep -E 'FLAGS|BIND'
$ gcc -std=c23 -Wall -Wextra hello.c -o hello_pie
$ readelf -d hello_pie | grep -E 'FLAGS|BIND'
 0x000000000000001e (FLAGS)              BIND_NOW
 0x000000006ffffffb (FLAGS_1)            Flags: NOW PIE
```

Same PLT and GOT structure, different timing. The slots are filled before `main` and
then frozen. A PIE built with `-Wl,-z,lazy` goes back to lazy binding, and setting
`LD_BIND_NOW=1` in the environment forces eager resolution at run time on any binary.
The cost of `BIND_NOW` is a slower startup for a program with many imports, and the
benefit is one less writable, jumpable table, which is why it is the default.

```quiz
id: plt-target
question: "In `objdump -d`, `main` contains `call 401040 <puts@plt>`. What is at `401040`?"
options:
  - text: "`puts`'s PLT stub, which jumps through `puts`'s GOT slot to wherever the loader put the real `puts`."
    correct: true
    why: The compiler calls the stub it can place, and the real address lives in the GOT, filled at run time.
  - text: "The `puts` function itself, copied into the executable."
    why: "`puts` is in `libc.so.6`, and the executable holds only a stub that reaches it through the GOT."
  - text: "A copy of the GOT slot's address, as data."
    why: "`401040` is executable code, a stub, and the slot is data in `.got.plt`."
  - text: "The dynamic loader's entry point."
    why: The stub may lead into the loader on the first lazy call, but `401040` is `puts`'s own PLT entry.
explain: "A call to an imported function targets its PLT stub, which jumps through the matching GOT slot. The GOT holds the resolved address, and the PLT is the code that uses it."
```

```quiz
id: lazy-vs-now
question: "A lazily bound binary has a GOT slot for `puts` that initially contains `0x401030`, an entry in `puts`'s part of the PLT. Why point the slot back at the PLT?"
options:
  - text: So the first call, jumping through the slot, lands back in the PLT and triggers the resolver, and the loader then overwrites the slot with the real address.
    correct: true
    why: "That back-reference is the lazy-binding trick. The first call resolves the symbol, and later calls use the cached address."
  - text: Because the loader never fills GOT slots for functions.
    why: It does fill them, and the initial PLT-pointing value is what makes the first call resolve it.
  - text: To make every call go through the resolver, every time.
    why: Only the first call resolves, and the slot is then overwritten so later calls skip the resolver.
  - text: It is a bug, and the slot should start at zero.
    why: A zero slot would crash the first call. Pointing at the PLT is the deliberate design.
explain: "Lazy binding starts each GOT slot pointing into the PLT so the first call reaches the resolver. `BIND_NOW` fills the slots at startup instead and freezes the GOT."
```

## Make binding lazy and read the result

```task
id: force-lazy
title: Switch a binary from BIND_NOW to lazy binding
goal: |
  In `~/lab/linkers-loaders-and-elf/plt`, `hello.c` calls `puts` twice. Built with
  the toolchain default, a PIE, the binary is `BIND_NOW`, with full RELRO. Add an
  `ldflags` file so `cy-build` links it with lazy binding instead, then build:

  - write `ldflags` containing `-Wl,-z,lazy`
  - run `cy-build .`, which reads `ldflags` and writes `./prog`

  One check confirms the program still prints both lines. The other reads the dynamic
  flags, because a lazy binary has no `BIND_NOW` flag, where the default build has one.
hints:
  - "The `ldflags` file holds extra linker flags on one line, and `cy-build` passes them through."
  - "`-Wl,-z,lazy` tells the linker to request lazy binding, the opposite of `-z now`."
  - "`readelf -d prog | grep -c BIND_NOW` is 0 for a lazy binary, 1 for the default."
folder: /home/learner/lab/linkers-loaders-and-elf/plt
setup: |
  mkdir -p /home/learner/lab/linkers-loaders-and-elf/plt
  cd /home/learner/lab/linkers-loaders-and-elf/plt
  [ -f hello.c ] || cat > hello.c <<'C'
  #include <stdio.h>

  int main(void) {
      puts("first call");
      puts("second call");
      return 0;
  }
  C
  rm -f ldflags prog
checks:
  - name: the program prints both lines
    run: cy-run /home/learner/lab/linkers-loaders-and-elf/plt
    expect: |-
      first call
      second call
  - name: the binary is bound lazily, not BIND_NOW
    run: |
      cd /home/learner/lab/linkers-loaders-and-elf/plt
      cy-build . >/dev/null 2>&1
      readelf -d prog | grep -c BIND_NOW
    expect: "0"
solution: |
  cd /home/learner/lab/linkers-loaders-and-elf/plt
  cat > ldflags <<'F'
  -Wl,-z,lazy
  F
  cy-build .
  ./prog
```

````mistakes
Lazy binding can hide a missing symbol until the exact moment the function is first
called, which may be deep in a long-running program. `server.c` announces itself, then
handles one request per line of input with a function from a shared library:

```c
#include <stdio.h>

void handle_request(void);

int main(void) {
    puts("listening...");
    fflush(stdout);
    char line[64];
    while (fgets(line, sizeof line, stdin))
        handle_request();
    return 0;
}
```

`handler.c` provides the function:

```c
#include <stdio.h>

void handle_request(void) { puts("handled"); }
```

Build the library, link the server lazily against it, then replace the library with a
build of `handler2.c`, which defines no `handle_request` at all:

```c
int handler_version = 2;
```

```console
$ gcc -std=c23 -Wall -Wextra -fPIC -shared -Wl,-soname,libhandler.so handler.c -o libhandler.so
$ gcc -std=c23 -Wall -Wextra server.c -L. -lhandler -Wl,-rpath,'$ORIGIN' -Wl,-z,lazy -o server
$ printf 'GET /\n' | ./server
listening...
handled
$ gcc -std=c23 -Wall -Wextra -fPIC -shared -Wl,-soname,libhandler.so handler2.c -o libhandler.so
```

The server now starts as if nothing were wrong:

```console
$ printf 'GET /\n' | ./server
listening...
./server: symbol lookup error: ./server: undefined symbol: handle_request
$ printf 'GET /\n' | LD_BIND_NOW=1 ./server
./server: symbol lookup error: ./server: undefined symbol: handle_request
```

It got as far as `listening...` and died on the first request, when the call to
`handle_request` reached the resolver and the loader found nothing to bind it to. In a
real server that first request might come hours later. With `LD_BIND_NOW=1`, the second
run, the loader resolves everything before `main`, so the same error arrives before the
server prints a word. `BIND_NOW` turns a late failure into a clean failure at startup,
which is one more reason it is the default. When you deliberately use `-z lazy`, test
every code path, or force eager resolution at launch with `LD_BIND_NOW=1` to surface a
missing symbol immediately instead of mid-run.
````
