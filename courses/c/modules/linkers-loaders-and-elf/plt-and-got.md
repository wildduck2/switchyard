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
fills in. The **GOT** (Global Offset Table) is an array of addresses, one slot per
imported symbol, filled with the real address at run time. The **PLT** (Procedure
Linkage Table) is a small code stub per symbol that jumps to whatever the GOT slot
holds. This is the indirection that makes a call to `puts` work without the compiler
knowing where `puts` is. The optimizer lives here, in [[c-and-assembly]]'s world of
instructions.

A program with two calls to the same library function, so we can see the stub reused:

```c
#include <stdio.h>

int main(void) {
    puts("first call");
    puts("second call");
    return 0;
}
```

## A call through the PLT

Disassemble `main`. (We build with `-no-pie` here so the addresses are fixed and the
disassembly is easy to read; the mechanism is identical in a PIE.)

```console
$ gcc -std=c23 -Wall -Wextra -no-pie hello.c -o hello
$ objdump -d --no-show-raw-insn -M att hello | sed -n '/<main>:/,/ret/p'
0000000000401136 <main>:
  401136:	endbr64
  40113e:	lea    0xebf(%rip),%rax
  401145:	mov    %rax,%rdi
  401148:	call   401040 <puts@plt>
  40114d:	lea    0xebb(%rip),%rax
  401154:	mov    %rax,%rdi
  401157:	call   401040 <puts@plt>
  40115c:	mov    $0x0,%eax
  401162:	ret
```

Both calls go to the same address, `401040 <puts@plt>`: not `puts` itself, but its PLT
stub. The compiler emitted a plain `call` to a stub it *can* place, and left the real
address to be supplied through the GOT. Same pattern for every imported function.

## Lazy binding and the stub

Historically the loader did not resolve every symbol at startup; it resolved each on
its **first call** (lazy binding), so a program that never calls a function never pays
to look it up. Build with `-Wl,-z,lazy` to see that classic layout, then disassemble
the `.plt`:

```console
$ gcc -std=c23 -Wall -Wextra -no-pie -Wl,-z,lazy hello.c -o hello_lazy
$ objdump -d --no-show-raw-insn -M att -j .plt hello_lazy
0000000000401020 <.plt>:
  401020:	push   0x2fca(%rip)        # 403ff0 <_GLOBAL_OFFSET_TABLE_+0x8>
  401026:	jmp    *0x2fcc(%rip)        # 403ff8 <_GLOBAL_OFFSET_TABLE_+0x10>
  40102c:	nopl   0x0(%rax)
  401030:	endbr64
  401034:	push   $0x0
  401039:	jmp    401020 <_init+0x20>
```

The stub for `puts` begins at `401030`. On the first call it does **not** jump to
`puts`: it pushes `$0x0` (the index of `puts`'s relocation) and jumps to `401020`, the
common resolver trampoline, which calls into the loader. The loader looks up `puts`,
writes its real address into the GOT slot, and jumps there. Every later call finds the
resolved address already in the slot and skips the resolver. The GOT slot starts out
pointing back into the PLT, which is what makes the first call trigger resolution:

```console
$ readelf -r hello_lazy | sed -n '/.rela.plt/,/^$/p'
Relocation section '.rela.plt' at offset 0x4c0 contains 1 entry:
  Offset          Info           Type           Sym. Value    Sym. Name + Addend
000000404000  000200000007 R_X86_64_JUMP_SLO 0000000000000000 puts@GLIBC_2.2.5 + 0
$ readelf -x .got.plt hello_lazy | tail -2
  0x00403fe8 083e4000 00000000 00000000 00000000 .>@.............
  0x00403ff8 00000000 00000000 30104000 00000000 ........0.@.....
```

The one `.rela.plt` entry is a **`R_X86_64_JUMP_SLOT`**: the relocation type that says
"fill this GOT slot (at `0x404000`) with the address of `puts`." And the GOT slot's
initial value, read little-endian, is `0x00401030`, the address of `puts`'s own PLT
stub, one instruction in. First call goes stub, push index, resolver; after that, stub,
GOT slot, straight to `puts`.

You can watch it happen with the loader's own trace:

```console
$ LD_DEBUG=bindings ./hello_lazy 2>&1 | grep puts
     62395:	binding file ./hello_lazy [0] to /usr/lib/x86_64-linux-gnu/libc.so.6 [0]: normal symbol `puts' [GLIBC_2.2.5]
```

## BIND_NOW: the secure default

Lazy binding keeps the GOT writable while the program runs, which an attacker who can
write memory can abuse. Modern toolchains therefore default to **full RELRO** with
**`BIND_NOW`**: resolve every symbol at startup, then make the GOT read-only. The
default build you first saw is already this way:

```console
$ readelf -d hello | grep -E 'FLAGS|BIND'
 0x000000000000001e (FLAGS)              BIND_NOW
 0x000000006ffffffb (FLAGS_1)            Flags: NOW PIE
```

Same PLT/GOT structure, different timing: the slots are filled before `main` and then
frozen. You can force the old behaviour per run with `LD_BIND_NOW=` unset and a
`-z lazy` binary, or force eager resolution on any binary with `LD_BIND_NOW=1`. The
cost of `BIND_NOW` is a slower startup for a program with many imports; the benefit is
one less writable, jumpable table, which is why it is the default.

```quiz
id: plt-target
question: "In `objdump -d`, `main` contains `call 401040 <puts@plt>`. What is at `401040`?"
options:
  - text: "`puts`'s PLT stub, which jumps through `puts`'s GOT slot to wherever the loader put the real `puts`."
    correct: true
    why: The compiler calls the stub it can place; the real address lives in the GOT, filled at run time.
  - text: "The `puts` function itself, copied into the executable."
    why: "`puts` is in `libc.so.6`; the executable holds only a stub that reaches it through the GOT."
  - text: "A copy of the GOT slot's address, as data."
    why: "`401040` is executable code (a stub), not the data slot; the slot is in `.got.plt`."
  - text: "The dynamic loader's entry point."
    why: The stub may call into the loader on the first lazy call, but `401040` is `puts`'s own PLT entry.
explain: "A call to an imported function targets its PLT stub, which jumps through the matching GOT slot. The GOT holds the resolved address; the PLT is the code that uses it."
```

```quiz
id: lazy-vs-now
question: "A binary built with `-Wl,-z,lazy` has a GOT slot for `puts` that initially contains `0x401030`, the address of `puts`'s own PLT stub. Why point the slot back at the PLT?"
options:
  - text: So the first call, jumping through the slot, lands back in the stub and triggers the resolver; the loader then overwrites the slot with the real address.
    correct: true
    why: "That back-reference is the lazy-binding trick: the first call resolves the symbol, later calls use the cached address."
  - text: Because the loader never fills GOT slots for functions.
    why: It does fill them; the initial PLT-pointing value is what makes the *first* call resolve it.
  - text: To make every call go through the resolver, every time.
    why: Only the first call resolves; the slot is then overwritten so later calls skip the resolver.
  - text: It is a bug; the slot should start at zero.
    why: A zero slot would crash the first call; pointing at the stub is the deliberate design.
explain: "Lazy binding starts each GOT slot pointing into the PLT so the first call reaches the resolver. `BIND_NOW` fills the slots at startup instead and freezes the GOT."
```

## Make binding lazy and read the result

```task
id: force-lazy
title: Switch a binary from BIND_NOW to lazy binding
goal: |
  In `~/lab/linkers-loaders-and-elf/plt`, `hello.c` calls `puts` twice. Built with
  the toolchain default, the binary is `BIND_NOW` (full RELRO). Add an `ldflags` file
  so `cy-build` links it with **lazy** binding instead, then build:

  - write `ldflags` containing `-Wl,-z,lazy`,
  - run `cy-build .` (it reads `ldflags` and writes `./prog`).

  One check confirms the program still prints both lines. The other reads the dynamic
  flags: a lazy binary has **no** `BIND_NOW` flag, where the default build has one.
hints:
  - "The `ldflags` file holds extra linker flags, one line; `cy-build` passes them through."
  - "`-Wl,-z,lazy` tells the linker to request lazy binding (not `-z now`)."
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
called, which may be deep in a long-running program:

```console
$ ./server
listening...
(hours later, on the first request that calls it)
./server: symbol lookup error: ./server: undefined symbol: handle_request
```

`BIND_NOW` turns that into a clean failure at startup instead, which is one more
reason it is the default. When you deliberately use `-z lazy`, test every code path, or
force eager resolution once at launch with `LD_BIND_NOW=1 ./server` to surface a
missing symbol immediately rather than mid-run.
````
