---
id: elf
title: The ELF file
summary: "A compiled program is an ELF file: a header, a table of sections for the linker, and a table of segments for the loader. Read both with readelf and see why the same bytes are grouped two different ways."
minutes: 16
objectives:
  - Read an ELF file's header, sections and segments with readelf
  - Explain the difference between a section (for the linker) and a segment (for the loader)
  - Name where code, read-only data, writable data and zero-initialized data live
sources:
  - title: "elf(5): the ELF file format"
    url: https://man7.org/linux/man-pages/man5/elf.5.html
  - title: "readelf(1)"
    url: https://man7.org/linux/man-pages/man1/readelf.1.html
  - title: "System V ABI: the ELF generic ABI"
    url: https://refspecs.linuxfoundation.org/elf/gabi4+/contents.html
resources:
  - title: "Modern C, 3rd edition"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
    kind: book
    note: Background on the translation and execution model this module takes apart.
---

Back in [[getting-started]] the `file` command told you that `gcc` produces an
"ELF 64-bit LSB pie executable". You have taken that on faith since. This module
opens the file. *ELF*, the Executable and Linkable Format, is the one container Linux
uses for object files, executables and shared libraries. Understanding it is what
turns the linker from a black box into a tool you can question, and it is the ground
every later lesson in this module stands on.

The program we will take apart is a small sensor summary, in `sensor.c`. It has one of
each kind of data on purpose:

```c
#include <stdio.h>

const char banner[] = "sensor log v1";   /* read-only */
int threshold = 50;                        /* writable, initialized */
int readings[256];                         /* writable, starts at zero */

int over_threshold(const int *r, int n) {
    int count = 0;
    for (int i = 0; i < n; i++)
        if (r[i] > threshold) count++;
    return count;
}

int main(void) {
    printf("%s\n", banner);
    printf("over: %d\n", over_threshold(readings, 256));
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra sensor.c -o sensor
$ ./sensor
sensor log v1
over: 0
$ file sensor
sensor: ELF 64-bit LSB pie executable, x86-64, version 1 (SYSV), dynamically linked, interpreter /lib64/ld-linux-x86-64.so.2, BuildID[sha1]=4380ec19935b07acb21e413bb5c1f246a91f3de6, for GNU/Linux 3.2.0, not stripped
```

The captures in this module come from an x86-64 build. On an Arm host, such as an
Apple Silicon Mac, plain `gcc` builds for Arm. The structure is the same, but the
numbers differ, `file` says `ARM aarch64`, and the interpreter is
`/lib/ld-linux-aarch64.so.1`. To get exactly the bytes shown here on any host, use the
x86-64 toolchain from [[c-and-assembly]], `x86_64-linux-gnu-gcc` in place of `gcc` and
`x86_64-linux-gnu-objdump` in place of `objdump`, and run what it builds with `cy-x86`,
as in `cy-x86 ./sensor`. The BuildID above is a hash of the linked file, and the
cross-compiler on an Arm host produces the same one, byte for byte. `readelf`, `file`,
`size` and `nm` read either kind of file as they are.

## The header

Every ELF file starts with a fixed header that says what the file is and where its
two tables live. `readelf -h` prints it:

```console
$ readelf -h sensor
ELF Header:
  Magic:   7f 45 4c 46 02 01 01 00 00 00 00 00 00 00 00 00 
  Class:                             ELF64
  Data:                              2's complement, little endian
  Version:                           1 (current)
  OS/ABI:                            UNIX - System V
  ABI Version:                       0
  Type:                              DYN (Position-Independent Executable file)
  Machine:                           Advanced Micro Devices X86-64
  Version:                           0x1
  Entry point address:               0x1080
  Start of program headers:          64 (bytes into file)
  Start of section headers:          14144 (bytes into file)
  Flags:                             0x0
  Size of this header:               64 (bytes)
  Size of program headers:           56 (bytes)
  Number of program headers:         14
  Size of section headers:           64 (bytes)
  Number of section headers:         31
  Section header string table index: 30
```

The four magic bytes `7f 45 4c 46` are `\x7f` then `ELF`, and the loader checks them
before anything else. `Class` is 64-bit, `Data` is little-endian, and `Type` is `DYN`,
a position-independent executable, a PIE, the default this toolchain builds. `Machine`
names the instruction set, and the `Entry point` is where execution begins. The other
lines are format versions, the ABI, and the size of each header. The lines that matter
most are the starts and counts of the two tables. The file holds a table of
*program headers*, 14 of them, and a table of *section headers*, 31 of them. Those are
the two views of the file, and the rest of the lesson is about why there are two.

## Sections: the linker's view

A *section* is a named, typed region of the file. Code, each kind of data, the symbol
table and the relocation tables are all sections. The linker works in these units. It
collects the `.text` of every input file into the output's `.text`, and so on.
`readelf -S` lists all 31, with `-W` keeping each on one line, and `grep` picks out the
four that hold the program's own code and data:

```console
$ readelf -SW sensor | grep -E '\.(text|rodata|data|bss) '
  [14] .text             PROGBITS        0000000000001080 001080 000187 00  AX  0   0 16
  [16] .rodata           PROGBITS        0000000000002000 002000 000020 00   A  0   0  8
  [25] .data             PROGBITS        0000000000004000 003000 000014 00  WA  0   0  8
  [26] .bss              NOBITS          0000000000004020 003014 000420 00  WA  0   0 32
```

Four sections hold the four kinds of thing in `sensor.c`, and the flags on the right
spell out the contract:

- `.text` holds the machine code of `over_threshold` and `main`. Its flags are `AX`,
  allocated, so it occupies memory at run time, and executable.
- `.rodata` holds `banner` and the format strings. Its flag is `A` only, allocated and
  readable but not writable. A write through a cast-away `const` lands here, which is
  why it faults at run time.
- `.data` holds `threshold`, which starts at 50. Its flags are `WA`, writable and
  allocated. Its initial bytes are stored in the file.
- `.bss` holds `readings`. Its type is `NOBITS`, so it takes no space in the file at
  all, because every byte starts at zero. The file records only the size, `0x420`, and
  the loader zeroes that much memory. That is why a huge zero-initialized global costs
  nothing on disk. `0x420` is 1056 bytes, the 1024 of `readings` plus the C runtime's
  one-byte `completed.0` flag and the padding that puts `readings` on a 32-byte
  boundary, which `nm sensor` shows at `0x4040`, 32 bytes into the section.

`size` sums these three for a quick picture:

```console
$ size sensor
   text	   data	    bss	    dec	    hex	filename
   1647	    612	   1056	   3315	    cf3	sensor
```

## Segments: the loader's view

The loader does not care about `.rodata` versus `.text`. It cares about memory
permissions, which ranges to map readable, which executable, which writable. A
*segment*, a program header, is a run of sections with the same permissions, described
so the loader can map it in one step. `readelf -l` prints the segments and, at the end,
which sections fall into each, and `-W` keeps each segment on one line:

```console
$ readelf -lW sensor

Elf file type is DYN (Position-Independent Executable file)
Entry point 0x1080
There are 14 program headers, starting at offset 64

Program Headers:
  Type           Offset   VirtAddr           PhysAddr           FileSiz  MemSiz   Flg Align
  PHDR           0x000040 0x0000000000000040 0x0000000000000040 0x000310 0x000310 R   0x8
  INTERP         0x000374 0x0000000000000374 0x0000000000000374 0x00001c 0x00001c R   0x1
      [Requesting program interpreter: /lib64/ld-linux-x86-64.so.2]
  LOAD           0x000000 0x0000000000000000 0x0000000000000000 0x000640 0x000640 R   0x1000
  LOAD           0x001000 0x0000000000001000 0x0000000000001000 0x000215 0x000215 R E 0x1000
  LOAD           0x002000 0x0000000000002000 0x0000000000002000 0x000180 0x000180 R   0x1000
  LOAD           0x002db0 0x0000000000003db0 0x0000000000003db0 0x000264 0x000690 RW  0x1000
  DYNAMIC        0x002dc0 0x0000000000003dc0 0x0000000000003dc0 0x0001f0 0x0001f0 RW  0x8
  NOTE           0x000350 0x0000000000000350 0x0000000000000350 0x000024 0x000024 R   0x4
  NOTE           0x002130 0x0000000000002130 0x0000000000002130 0x000030 0x000030 R   0x8
  NOTE           0x002160 0x0000000000002160 0x0000000000002160 0x000020 0x000020 R   0x4
  GNU_PROPERTY   0x002130 0x0000000000002130 0x0000000000002130 0x000030 0x000030 R   0x8
  GNU_EH_FRAME   0x002020 0x0000000000002020 0x0000000000002020 0x00003c 0x00003c R   0x4
  GNU_STACK      0x000000 0x0000000000000000 0x0000000000000000 0x000000 0x000000 RW  0x10
  GNU_RELRO      0x002db0 0x0000000000003db0 0x0000000000003db0 0x000250 0x000250 R   0x1

 Section to Segment mapping:
  Segment Sections...
   00     
   01     .interp 
   02     .note.gnu.build-id .interp .gnu.hash .dynsym .dynstr .gnu.version .gnu.version_r .rela.dyn .rela.plt 
   03     .init .plt .plt.got .plt.sec .text .fini 
   04     .rodata .eh_frame_hdr .eh_frame .note.gnu.property .note.ABI-tag 
   05     .init_array .fini_array .dynamic .got .data .bss 
   06     .dynamic 
   07     .note.gnu.build-id 
   08     .note.gnu.property 
   09     .note.ABI-tag 
   10     .note.gnu.property 
   11     .eh_frame_hdr 
   12     
   13     .init_array .fini_array .dynamic .got 
```

The `LOAD` segments are the ones the loader maps, and there are four. Segment 02, at
offset 0, is read-only and holds the tables the dynamic linker reads, the interpreter
path and the dynamic symbols. Segment 03 is `R E`, the code. Segment 04 is `R`, the
read-only data. Segment 05 is `RW`, the writable data. Several sections share each one,
as the mapping at the end shows. Notice the writable segment. Its `FileSiz` is `0x264`
but its `MemSiz` is `0x690`. The difference is `.bss`, because the loader maps more
memory than the file provides and zeroes the tail. The other headers describe pieces
for other readers. `INTERP` names the dynamic linker, `DYNAMIC` points it at its
table, `GNU_STACK` with `RW` and no `E` asks for a stack that is not executable, and
`GNU_RELRO` marks a range to make read-only once relocation is done. The same bytes,
grouped two ways:

```text
  file on disk                          memory at run time
  ------------                          ------------------
  .text  .rodata  .data  .bss(size)     [ R tables ][ R-E code ][ R rodata ][ RW data + zeroed bss ]
   \______ sections ______/              \_________________ segments ________________/
      the linker builds these             the loader maps these
```

An object file, a `.o`, which the linker consumes but the loader never runs, has
sections but no segments at all:

```console
$ gcc -std=c23 -c sensor.c -o sensor.o
$ readelf -l sensor.o

There are no program headers in this file.
```

That is the whole distinction in one command. Sections are for linking, segments are
for loading, and a `.o` only ever gets linked.

```quiz
id: section-vs-segment
question: What is the difference between a section and a segment in an ELF file?
options:
  - text: A section is a unit the linker works in, such as code, one kind of data or a table, and a segment is a run of sections the loader maps with one permission set.
    correct: true
    why: The linker merges sections by name, and the loader maps segments by permission. Both describe the same bytes.
  - text: Sections exist only in executables and segments only in object files.
    why: "It is the reverse. An object file has sections but no segments, because it is never loaded."
  - text: A segment holds code and a section holds data.
    why: Both hold whatever bytes they cover. The grouping is by role, link against load, not by code against data.
  - text: They are two names for the same table, printed differently.
    why: "They are two different tables, the section header table and the program header table."
explain: "`readelf -S` shows sections, the linker's view, and `readelf -l` shows segments, the loader's view. A `.o` has the first and not the second."
```

```quiz
id: bss-on-disk
question: "`int readings[256];` is a global. `readelf -S` shows `.bss` with type `NOBITS` and size `0x420`. How much space does this array take in the file on disk?"
options:
  - text: None. `NOBITS` means the file stores only the size, and the loader zeroes that much memory at startup.
    correct: true
    why: A zero-initialized global costs no file bytes, and only its size is recorded.
  - text: "`0x420` bytes, the same as in memory."
    why: That is the memory size, `MemSiz`. `NOBITS` sections are absent from the file.
  - text: "`0x420` bytes, but only in a static build."
    why: The build kind does not change it, and `.bss` is `NOBITS` either way.
  - text: It depends on whether the program reads the array.
    why: The layout is fixed at link time, before the program runs.
explain: "`.bss` holds zero-initialized data. The file records the size, and the loader maps and zeroes the memory. `int readings[256] = {1};` would instead go in `.data` and cost file bytes."
```

## Read a binary's layout

```task
id: read-sections
title: Give a binary a banner and read it back
goal: |
  In `~/lab/linkers-loaders-and-elf/elf`, a stub `main.c` is written that prints the
  wrong thing. Replace it so the program:

  - defines a `const char` global string whose text contains `sensor log v2`,
  - prints that banner, then on the next line prints `ready`,

  and build it with `cy-build`, which writes `./prog`. One check runs the program, and
  the other reads the string straight out of the binary's `.rodata` section with
  `readelf -p`, proving your banner is compiled in, not just printed.
hints:
  - "A `const char banner[] = \"...\";` global lands in `.rodata`."
  - "`readelf -p .rodata prog` dumps that section as text."
  - "`cy-build .` compiles every `.c` in the folder into `./prog`."
folder: /home/learner/lab/linkers-loaders-and-elf/elf
setup: |
  mkdir -p /home/learner/lab/linkers-loaders-and-elf/elf
  cd /home/learner/lab/linkers-loaders-and-elf/elf
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("todo\n");
      return 0;
  }
  C
checks:
  - name: the program prints the banner and ready
    run: cy-run /home/learner/lab/linkers-loaders-and-elf/elf
    expect: |-
      sensor log v2
      ready
  - name: the banner string is in the binary's .rodata
    run: |
      cd /home/learner/lab/linkers-loaders-and-elf/elf
      cy-build . >/dev/null 2>&1
      readelf -p .rodata prog | grep -c 'sensor log v2'
    expect: "1"
solution: |
  cd /home/learner/lab/linkers-loaders-and-elf/elf
  cat > main.c <<'C'
  #include <stdio.h>

  const char banner[] = "sensor log v2";

  int main(void) {
      printf("%s\n", banner);
      printf("ready\n");
      return 0;
  }
  C
  cy-build .
  ./prog
```

````mistakes
A common surprise is running `readelf -l` on an object file and getting nothing:

```console
$ gcc -std=c23 -c sensor.c -o sensor.o
$ readelf -l sensor.o

There are no program headers in this file.
```

Nothing is wrong. A `.o` is input to the linker, never loaded on its own, so it has no
program headers, no segments, to show. Use `readelf -S` to see its sections, which is
all a `.o` has. Reach for `-l` once you have an executable or a shared library, the two
kinds of ELF file the loader maps.
````
