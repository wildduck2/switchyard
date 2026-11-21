---
id: symbols-and-relocations
title: Symbols and relocations
summary: "A symbol is a name with an address, and a relocation is a hole the linker patches once the address is known. Read both with nm and readelf -r, and watch an undefined symbol become a resolved one after the link."
minutes: 16
objectives:
  - Read a symbol table with nm and tell a defined symbol from an undefined one
  - Read the relocations in an object file with readelf -r
  - Explain how the linker turns undefined references into addresses, and what an undefined-reference error means
sources:
  - title: "nm(1)"
    url: https://man7.org/linux/man-pages/man1/nm.1.html
  - title: "System V ABI: relocation"
    url: https://refspecs.linuxfoundation.org/elf/gabi4+/contents.html
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "readelf(1)"
    url: https://man7.org/linux/man-pages/man1/readelf.1.html
    kind: reference
    note: The -s (symbols) and -r (relocations) options this lesson uses.
---

When you split a program across files, one file calls a function another defines. The
compiler translating the first file does not know where that function will end up,
because it is in another object, not yet placed. So the compiler leaves two things
behind for the linker. A *symbol* is a name paired with an address, recorded in a
table. A *relocation* is a note that says "patch the bytes at this spot once you know
the address of that symbol". Linking is, mostly, resolving symbols and applying
relocations. This lesson makes both visible, on an x86-64 build as in the rest of the
module.

A packet checksum, split in two files:

```c
/* main.c */
#include <stdio.h>

extern unsigned checksum(const unsigned char *data, int n);

unsigned char packet[] = { 0x08, 0x00, 0x1a, 0x2b };

int main(void) {
    printf("checksum: %u\n", checksum(packet, 4));
    return 0;
}
```

```c
/* sum.c */
unsigned checksum(const unsigned char *data, int n) {
    unsigned s = 0;
    for (int i = 0; i < n; i++)
        s += data[i];
    return s;
}
```

## The symbol table: nm

`nm` lists the symbols in an object file. Compile both without linking and look at
`main.o`:

```console
$ gcc -std=c23 -Wall -Wextra -c main.c sum.c
$ nm main.o
                 U checksum
0000000000000000 T main
0000000000000000 D packet
                 U printf
```

The letter is the symbol's kind:

- `T`, for text, means defined here, in code. `main` is defined in `main.o`, at offset
  0 of its `.text`.
- `D`, for data, means defined here, in initialized data. `packet` sits in `.data`.
- `U` means undefined, used here and defined elsewhere. `checksum` and `printf` have
  no address in `main.o`, only a name and the promise that someone provides them.
  A lowercase letter would mean a local symbol. These are uppercase, so they are
  global and visible to the linker.

`sum.o` is the other half of the bargain. It defines what `main.o` is missing:

```console
$ nm sum.o
0000000000000000 T checksum
```

## Relocations: readelf -r

Where `main` calls `checksum`, the compiler had to emit a `call` instruction, but it
could not fill in the target address. It emitted a placeholder and a relocation
pointing at it. `readelf -r` lists them, one table per section that needs patching:

```console
$ readelf -r main.o

Relocation section '.rela.text' at offset 0x1f8 contains 4 entries:
  Offset          Info           Type           Sym. Value    Sym. Name + Addend
00000000000b  000400000002 R_X86_64_PC32     0000000000000000 packet - 4
000000000018  000600000004 R_X86_64_PLT32    0000000000000000 checksum - 4
000000000021  000300000002 R_X86_64_PC32     0000000000000000 .rodata - 4
000000000030  000700000004 R_X86_64_PLT32    0000000000000000 printf - 4

Relocation section '.rela.eh_frame' at offset 0x258 contains 1 entry:
  Offset          Info           Type           Sym. Value    Sym. Name + Addend
000000000020  000200000002 R_X86_64_PC32     0000000000000000 .text + 0
```

The first table, `.rela.text`, lists four holes in `main`'s code, each naming the
symbol that fills it:

- `checksum` and `printf` are the two calls. Their type is `R_X86_64_PLT32`, a 32-bit,
  PC-relative patch at a call site. The `PLT` part matters once a call crosses into a
  shared library, which the next few lessons cover.
- `packet` is `R_X86_64_PC32`, the address of the array, written PC-relative so the
  code works wherever it is loaded, which is the point of a PIE.
- `.rodata - 4` is the format string `"checksum: %u\n"`, referred to by its section
  instead of a name.

The second table patches `.eh_frame`, the unwinding information debuggers and C++
exceptions use, so it can point at the code in `.text`. On an Arm build the same holes
exist with Arm's relocation types, such as `R_AARCH64_CALL26` for a call. The `Offset`
is where in `.text` the hole is, and `- 4` is the addend, the correction for
PC-relative addressing. The linker computes each target, subtracts the right amount,
and writes 4 bytes into the gap. After that the code is complete.

```text
  main.o before linking            app after linking
  ---------------------            -----------------
  call <hole>  --- reloc --->      call checksum      (hole filled with the
       ^ names "checksum"               ^ real offset  resolved, relative address)
```

## Linking resolves them

Link the two objects and the undefined symbols find their definitions:

```console
$ gcc main.o sum.o -o app
$ ./app
checksum: 77
$ nm app | grep -E ' (checksum|main|packet)$'
0000000000001184 T checksum
0000000000001149 T main
0000000000004010 D packet
```

Every symbol now has a real address, and there are no `U` lines for these names. Leave
`sum.o` off the link and the linker has nothing to resolve `checksum` with. This is
the error you have hit before, now readable:

```console
$ gcc main.o -o app2
/usr/bin/x86_64-linux-gnu-ld.bfd: main.o: in function `main':
main.c:(.text+0x18): undefined reference to `checksum'
collect2: error: ld returned 1 exit status
```

`main.c:(.text+0x18)` is exactly the relocation at `Offset 0x18` you just saw. The
linker reached that hole, looked for `checksum`, found no definition, and stopped. The
linker's name, `x86_64-linux-gnu-ld.bfd`, is the x86-64 build's, and an Arm build names
its own.
Clang's driver wraps the same linker, so the linker's line is identical and only the
last line differs:

```console
$ clang main.o -o app3
/usr/bin/x86_64-linux-gnu-ld.bfd: main.o: in function `main':
main.c:(.text+0x18): undefined reference to `checksum'
clang: error: linker command failed with exit code 1 (use -v to see invocation)
```

```quiz
id: nm-letters
question: "`nm main.o` prints `U checksum` and `T main`. What do `U` and `T` mean?"
options:
  - text: "`U` is undefined, used here and defined elsewhere, and `T` is defined here in the text, or code, section."
    correct: true
    why: An undefined symbol is a promise the linker must keep from another object, and a `T` symbol is a definition.
  - text: "`U` means unsigned and `T` means a typedef."
    why: "`nm` reports linkage, not C types. The letters are symbol kinds."
  - text: "`U` is a local symbol, and `T` is a global one."
    why: Case marks local against global, with lowercase local. `U` and `T` are both shown uppercase here.
  - text: "`U` means unused and the linker will drop it."
    why: "`U` is undefined, the opposite of unused. It is referenced but not defined here."
explain: "`U` symbols are what the linker must resolve, and `T` and `D` symbols are what it resolves them with. An unresolved `U` is the undefined-reference error."
```

```quiz
id: undefined-ref
question: "You compile `main.c` and `sum.c` to objects, then run `gcc main.o -o app` (forgetting `sum.o`). The error is `undefined reference to 'checksum'` at `.text+0x18`. Why `0x18`?"
options:
  - text: It is the offset of the relocation for the `checksum` call, the hole the linker could not fill because no object defined the symbol.
    correct: true
    why: "`readelf -r main.o` lists that relocation at `Offset 0x18`, and the linker names it when resolution fails."
  - text: It is the line number in `main.c` where `checksum` is called.
    why: It is a byte offset into `.text`, not a line number, and the `main.c:(...)` form shows both the file and the offset.
  - text: It is the address `checksum` would have had if it were defined.
    why: "`checksum` has no address here, which is the problem. `0x18` is where it is used."
  - text: It is a random value that changes every build.
    why: The offset is fixed by the code layout in `main.o` and is stable across builds.
explain: "The message points at the relocation. `main.o` has a hole at `.text+0x18` naming `checksum`, and with no definition supplied the linker cannot patch it."
```

## Resolve a symbol by hand

```task
id: resolve-symbol
title: Define the symbol the linker is missing
goal: |
  In `~/lab/linkers-loaders-and-elf/symbols`, `main.c` is written and calls
  `checksum`, but no file defines it, so the project does not link. Add a `sum.c`
  that defines

  ```
  unsigned checksum(const unsigned char *data, int n);
  ```

  returning the sum of the `n` bytes, so the program prints `checksum: 77`. One check
  runs it, and the other confirms `checksum` is a defined `T` symbol in the linked
  binary, not an undefined `U`.
hints:
  - "`main.c` declares `checksum` with `extern`, so match that signature exactly."
  - "The sum of `0x08 + 0x00 + 0x1a + 0x2b` is 77."
  - "`cy-build .` links every `.c` in the folder, so add `sum.c` and it is picked up."
folder: /home/learner/lab/linkers-loaders-and-elf/symbols
setup: |
  mkdir -p /home/learner/lab/linkers-loaders-and-elf/symbols
  cd /home/learner/lab/linkers-loaders-and-elf/symbols
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  extern unsigned checksum(const unsigned char *data, int n);

  unsigned char packet[] = { 0x08, 0x00, 0x1a, 0x2b };

  int main(void) {
      printf("checksum: %u\n", checksum(packet, 4));
      return 0;
  }
  C
checks:
  - name: the program computes the checksum
    run: cy-run /home/learner/lab/linkers-loaders-and-elf/symbols
    expect: "checksum: 77"
  - name: checksum is a defined symbol in the binary
    run: |
      cd /home/learner/lab/linkers-loaders-and-elf/symbols
      cy-build . >/dev/null 2>&1
      nm prog | grep -c ' T checksum'
    expect: "1"
solution: |
  cd /home/learner/lab/linkers-loaders-and-elf/symbols
  cat > sum.c <<'C'
  unsigned checksum(const unsigned char *data, int n) {
      unsigned s = 0;
      for (int i = 0; i < n; i++)
          s += data[i];
      return s;
  }
  C
  cy-build .
  ./prog
```

````mistakes
When a program grows, the undefined-reference error usually means the opposite of what
it looks like. The function is not wrong. The object or library defining it was left off
the link:

```console
$ gcc main.o -o app2
/usr/bin/x86_64-linux-gnu-ld.bfd: main.o: in function `main':
main.c:(.text+0x18): undefined reference to `checksum'
collect2: error: ld returned 1 exit status
```

Read it as a question the linker is asking, "who defines `checksum`?". Run `nm` on each
object to find the `T` that answers it, and make sure that object, or its library, is on
the command line. A declaration in a header is only a promise. The definition has to be
compiled and linked in, or the hole stays open.
````
