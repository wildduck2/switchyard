---
id: reading-protections
title: "Reading a binary's protections"
summary: "Read which hardening a compiled binary really has: PIE from the ELF type, RELRO from the GNU_RELRO segment and BIND_NOW, the stack canary from __stack_chk_fail, NX from the GNU_STACK flags, and fortify from the _chk symbols."
minutes: 20
objectives:
  - "Read PIE, RELRO, the canary, NX and fortify out of a binary with readelf and nm"
  - "Tell full from partial RELRO, and a missing protection from one that does not apply"
  - "Turn the readings into a script that reports a binary's protections on one line"
sources:
  - title: "readelf(1)"
    url: https://man7.org/linux/man-pages/man1/readelf.1.html
  - title: "elf(5)"
    url: https://man7.org/linux/man-pages/man5/elf.5.html
  - title: "OpenSSF: Compiler options hardening guide for C and C++"
    url: https://best.openssf.org/Compiler-Hardening-Guides/Compiler-Options-Hardening-Guide-for-C-and-C++.html
  - title: "Effective C, 2nd edition"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "Debian wiki: Hardening"
    url: https://wiki.debian.org/Hardening
    kind: guide
    note: Which protections each flag provides, and how a distribution checks them.
  - title: "SEI CERT C Coding Standard"
    url: https://wiki.sei.cmu.edu/confluence/display/c/SEI+CERT+C+Coding+Standard
    kind: reference
    note: The prevention side of this module, for the bugs that survive these protections.
---

You turned the protections on in the last lesson. The question this lesson answers is
the one a release engineer, a security reviewer or you on a Monday morning needs. Did
the binary I am about to ship actually get them? A flag in a Makefile is a claim. The
ELF file is the evidence. A build system can drop a flag silently, a second compile step
can override it, and a binary from a vendor arrives with no Makefile at all.

Tools called `checksec` and `scanelf` print this summary in one command. The sandbox has
neither, and you should be able to produce the answer without them, since each protection
leaves a mark in the file that `readelf` and `nm` read.

## What each protection leaves behind

Every defence from the last lesson is visible in a different part of the ELF file:

| Protection | Where to look | What a protected binary shows |
| --- | --- | --- |
| PIE | `readelf -h`, the `Type` line | `DYN`, not `EXEC` |
| RELRO | `readelf -l` and `readelf -d` | a `GNU_RELRO` segment, plus `BIND_NOW` for full |
| Stack canary | the symbol table | an undefined `__stack_chk_fail` |
| NX (non-executable stack) | `readelf -l`, the `GNU_STACK` line | flags `RW`, not `RWE` |
| Fortify | the symbol table | `__strcpy_chk`, `__printf_chk` and other `_chk` functions |
| Branch protection, CET on x86-64 or BTI and PAC on Arm | `readelf -n` | `x86 feature: IBT, SHSTK` or `AArch64 feature: BTI, PAC` |

The binaries below are the greeter from the last lesson, built three ways in a folder
holding its `main.c`. `hardened` is Ubuntu's defaults at `-O2`, `bare` has everything off
including a stack marked executable, and `mid` is a typical half-hardened legacy build.
These captures come from an Arm host:

```console
$ gcc -std=c23 -O2 main.c -o hardened
$ gcc -std=c23 -O2 -no-pie -fno-pie -fno-stack-protector -D_FORTIFY_SOURCE=0 -fcf-protection=none -Wl,-z,norelro,-z,lazy -z execstack main.c -o bare
$ gcc -std=c23 -O2 -no-pie -fno-pie -fno-stack-protector -D_FORTIFY_SOURCE=0 -fcf-protection=none -Wl,-z,relro,-z,lazy main.c -o mid
```

## PIE: the ELF type

The kernel treats an `EXEC` file as having fixed addresses, and a `DYN` file as
relocatable. For an executable, `DYN` means PIE:

```console
$ readelf -hW hardened | grep Type
  Type:                              DYN (Position-Independent Executable file)
$ readelf -hW bare | grep Type
  Type:                              EXEC (Executable file)
```

`file` shows the same fact in words, `pie executable` against plain `executable`:

```console
$ file hardened | sed "s/, BuildID.*//"
hardened: ELF 64-bit LSB pie executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1
$ file bare | sed "s/, BuildID.*//"
bare: ELF 64-bit LSB executable, ARM aarch64, version 1 (SYSV), dynamically linked, interpreter /lib/ld-linux-aarch64.so.1
```

On x86-64 the same lines say `x86-64` and name `/lib64/ld-linux-x86-64.so.2` as the
interpreter. A shared library is also `DYN`, so this one line alone does not tell you a
file is a PIE program, but for a binary you built to run, it does.

## RELRO: a segment and a flag

RELRO has two marks, and you need both to call it full. The segment says which pages
the loader freezes, and `BIND_NOW` says whether the function table is inside them:

```console
$ readelf -lW hardened | grep GNU_RELRO | cut -c1-90
  GNU_RELRO      0x00fd68 0x000000000001fd68 0x000000000001fd68 0x000298 0x000298 R   0x1
$ readelf -dW hardened | grep -E "BIND_NOW|FLAGS "
 0x000000000000001e (FLAGS)              BIND_NOW
$ readelf -lW mid | grep GNU_RELRO | cut -c1-90
  GNU_RELRO      0x00fde8 0x000000000041fde8 0x000000000041fde8 0x000218 0x000218 R   0x1
$ readelf -dW mid | grep -E "BIND_NOW|FLAGS "
$ readelf -lW bare | grep GNU_RELRO
```

`hardened` has both marks, so its RELRO is full. `mid` has the segment and no flag, so
its RELRO is partial and the function pointers are still writable. `bare` has neither,
so it has none. The three
readings are three different answers from the same two commands.

## The canary and fortify: symbols

A function that was compiled with a stack protector calls `__stack_chk_fail` when its
guard value has changed, so the dynamic symbol table of a protected binary lists it as
an undefined symbol, one the C library supplies. The fortified calls appear the same
way, with a `_chk` suffix. `nm -D` lists the dynamic symbols, and it works on a
stripped binary, because the loader needs those names:

```console
$ nm -D hardened | grep -E "stack_chk|_chk@"
                 U __printf_chk@GLIBC_2.17
                 U __stack_chk_fail@GLIBC_2.17
                 U __stack_chk_guard@GLIBC_2.17
                 U __strcpy_chk@GLIBC_2.17
$ nm -D bare | grep -E "stack_chk|_chk@"
$ strip -o stripped hardened
$ nm stripped
nm: stripped: no symbols
$ nm -D stripped | grep -c chk
4
```

`hardened` imports `__strcpy_chk` and `__printf_chk`, the fortified versions of the two
calls in the program, and `__stack_chk_fail`. On Arm it also imports `__stack_chk_guard`,
the global the canary value is read from, where x86-64 reads it from a thread-local slot
and imports no such symbol. The version tags differ too, `GLIBC_2.17` being the first
glibc for 64-bit Arm. `bare` imports none of them. Plain `nm` on the stripped copy finds
nothing, but `nm -D` still finds all four. `readelf -sW` lists the
same dynamic entries and is the one to use in a script, since it needs no option to
reach them.

Be careful about what the absence of a symbol proves. `-fstack-protector-strong` only
guards functions that hold arrays or take a local's address, so a program of small
functions can be built with the flag and still import no `__stack_chk_fail`. And a program
that makes no fortifiable call imports no `_chk` function whatever flags built it. A
missing symbol means "no evidence", and you must read it against what the program does. A
present symbol is solid.

## NX: the GNU_STACK line

*NX*, no-execute, marks memory that holds data as not executable, so injected bytes
cannot be run as code. For the stack, the file says it in the `GNU_STACK` program
header. The flags column holds `RW` when the stack is not executable, and `RWE` when the
program asked for an executable stack, which is what `-z execstack` does:

```console
$ readelf -lW hardened | grep GNU_STACK
  GNU_STACK      0x000000 0x0000000000000000 0x0000000000000000 0x000000 0x000000 RW  0x10
$ readelf -lW bare | grep GNU_STACK
  GNU_STACK      0x000000 0x0000000000000000 0x0000000000000000 0x000000 0x000000 RWE 0x10
```

An executable stack is rare in modern builds and a serious finding when you see it: it
means data on the stack can run as code. Hand-written assembly files and nested
functions are the two usual accidental causes, and the linker marks the whole binary
executable-stack if any one object file asks for it.

## Branch protection: the property note

On CPUs with Intel's control-flow enforcement, the compiler marks a binary as willing to
use *IBT*, indirect branch tracking, and *SHSTK*, the shadow stack, and the marker lives
in a note section. Ubuntu's GCC for x86-64 sets it by default. The Arm host has the
x86-64 cross compiler, and `readelf` reads either target's files, so you can see the note
from here:

```console
$ x86_64-linux-gnu-gcc -std=c23 -O2 main.c -o hardened-x86
$ readelf -n hardened-x86 | grep -E "IBT|SHSTK"
      Properties: x86 feature: IBT, SHSTK
```

Arm's counterparts are *BTI*, branch target identification, *PAC*, pointer
authentication of return addresses, and *GCS*, Arm's guarded control stack. Ubuntu's GCC
for Arm does not turn them on, so the default build has no note, and on an Arm host you
ask for them with `-mbranch-protection=standard`:

```console
$ readelf -n hardened | grep -E "feature"
$ gcc -std=c23 -O2 -mbranch-protection=standard main.c -o hardened-bti
$ readelf -n hardened-bti | grep -E "feature"
      Properties: AArch64 feature: BTI, PAC, GCS
```

The note says the binary can use the features. Whether the kernel enforces them is a
property of the machine and the kernel, and the later mitigations lesson covers it.

## Put the readings in a script

Each readout is a one-line test. Combined, they are the `checksec` you do not have.
Save this as `prot.sh` beside the binaries:

```sh
#!/bin/sh
# prot.sh BINARY: prints one line of the protections BINARY was built with
f=$1
pie=no
readelf -hW "$f" | grep -q 'Type:.*DYN' && pie=yes
relro=none
if readelf -lW "$f" | grep -q GNU_RELRO; then
    relro=partial
    readelf -dW "$f" | grep -q BIND_NOW && relro=full
fi
canary=no
readelf -sW "$f" | grep -q __stack_chk_fail && canary=yes
nx=yes
readelf -lW "$f" | grep GNU_STACK | grep -q RWE && nx=no
fortify=no
readelf -sW "$f" | grep -q '_chk@' && fortify=yes
echo "pie=$pie relro=$relro canary=$canary nx=$nx fortify=$fortify"
```

```console
$ for b in hardened mid bare; do printf "%-9s" $b; sh prot.sh $b; done
hardened pie=yes relro=full canary=yes nx=yes fortify=yes
mid      pie=no relro=partial canary=no nx=yes fortify=no
bare     pie=no relro=none canary=no nx=no fortify=no
$ sh prot.sh stripped
pie=yes relro=full canary=yes nx=yes fortify=yes
$ sh prot.sh hardened-x86
pie=yes relro=full canary=yes nx=yes fortify=yes
```

The script reads only the ELF file, so it gives the same answers for the x86-64 build,
and the stripped copy keeps every mark.

A reviewer can run this over every binary in a release. A `no` is a finding; whether it
is a defect depends on the program, which is why the fortify and canary lines need the
caution from the symbols section. The script also does not tell you whether the binary
has bugs. A fully protected binary with an unchecked length is still exploitable. These
flags only raise the cost of using the bug, which is why the first half of this module is
about not writing it.

## Check yourself

```quiz
id: read-relro
question: "`readelf -lW prog` shows a `GNU_RELRO` line, and `readelf -dW prog | grep BIND_NOW` prints nothing. What do you report?"
options:
  - text: "Partial RELRO. The segment is there, but lazy binding keeps the function table writable."
    correct: true
    why: "Full RELRO needs BIND_NOW so every function is resolved at startup and the whole table can be frozen."
  - text: "Full RELRO, since GNU_RELRO is present."
    why: "The segment alone is partial. BIND_NOW is what makes it full."
  - text: "No RELRO, because BIND_NOW is missing."
    why: "The GNU_RELRO segment shows some relocation data is made read-only, so it is partial, not none."
  - text: "The binary is not a PIE."
    why: "RELRO and PIE are independent. This reading says nothing about the ELF type."
explain: "`GNU_RELRO` plus `BIND_NOW` is full RELRO. `GNU_RELRO` alone is partial, and neither means none."
```

```quiz
id: read-stack
question: "`readelf -lW prog | grep GNU_STACK` ends with `RWE 0x10`. What does that say?"
options:
  - text: "The program asked for an executable stack, so NX is off for the stack, which is a finding."
    correct: true
    why: "The E flag in the GNU_STACK header means the stack may be executed, and a protected binary shows RW."
  - text: "The stack is read, write and encrypted."
    why: "E in the flags column stands for execute, as in R, W and E."
  - text: "The stack is fine, because every binary shows RWE."
    why: "Modern builds show RW. RWE appears only when an object file or -z execstack asked for it."
  - text: "It means the binary is a position-independent executable."
    why: "PIE is read from the ELF type in the header, not from GNU_STACK."
explain: "`RW` is a non-executable stack, which is what you want. `RWE` means executable, from `-z execstack` or an object file lacking the note."
```

```quiz
id: read-canary
question: "`nm -D prog | grep stack_chk` prints nothing, but the program was built with `-fstack-protector-strong`. Which is the most likely explanation?"
options:
  - text: "No function in it has an array or a local whose address is taken, so none was guarded."
    correct: true
    why: "The strong variant protects only functions with such locals, so a program without any imports no __stack_chk_fail."
  - text: "The flag is silently ignored by GCC."
    why: "GCC honors it, and the symbol appears whenever at least one function is protected."
  - text: "nm -D cannot read symbols from a PIE."
    why: "nm -D reads the dynamic symbol table of any dynamically linked ELF, PIE or not."
  - text: "The binary was stripped, which removes dynamic symbols."
    why: "Stripping does not remove the dynamic symbols the loader needs."
explain: "A missing `__stack_chk_fail` is absence of evidence. With `-fstack-protector-strong` only some functions get a canary, so read the result against what the code does."
```

## Report a binary's protections

```task
id: prot-script
title: Write the checksec you do not have
goal: |
  In `~/lab/secure-coding/prot`, `prot.sh` takes a binary and should print one line:

  ```
  pie=yes relro=full canary=yes nx=yes fortify=yes
  ```

  `pie` is `yes` for an ELF type of `DYN`. `relro` is `none`, `partial` (a `GNU_RELRO`
  segment) or `full` (that plus `BIND_NOW`). `canary` is `yes` when `__stack_chk_fail`
  is in the symbol table. `nx` is `no` when the `GNU_STACK` flags include `E`, else
  `yes`. `fortify` is `yes` when a `_chk` function is imported. The starter prints
  question marks. Setup builds four binaries into `bins/`, one of them stripped; run
  `sh prot.sh bins/mid` to test one.
hints:
  - "`readelf -hW \"$f\" | grep -q 'Type:.*DYN' && pie=yes` sets the first field. Use `readelf -lW` and `readelf -dW` for RELRO."
  - "Use `readelf -sW`, not plain `nm`, for the symbols: it still works on the stripped binary."
  - "Match `_chk@` for fortify, since `__stack_chk_fail` has no `@` right after `_chk`."
folder: /home/learner/lab/secure-coding/prot
setup: |
  mkdir -p /home/learner/lab/secure-coding/prot/bins
  cd /home/learner/lab/secure-coding/prot
  [ -f target.c ] || cat > target.c <<'M'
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
  [ -f bins/hardened ] || gcc -std=c23 -O2 target.c -o bins/hardened
  [ -f bins/stripped ] || strip -o bins/stripped bins/hardened
  [ -f bins/mid ] || gcc -std=c23 -O2 -no-pie -fno-pie -fno-stack-protector -D_FORTIFY_SOURCE=0 -fcf-protection=none -Wl,-z,relro,-z,lazy target.c -o bins/mid
  [ -f bins/bare ] || gcc -std=c23 -O2 -no-pie -fno-pie -fno-stack-protector -D_FORTIFY_SOURCE=0 -fcf-protection=none -Wl,-z,norelro,-z,lazy -z execstack target.c -o bins/bare
  [ -f bins/nofort ] || gcc -std=c23 -O2 -fstack-protector-strong -D_FORTIFY_SOURCE=0 target.c -o bins/nofort
  [ -f prot.sh ] || cat > prot.sh <<'S'
  #!/bin/sh
  # prot.sh BINARY: print one line such as: pie=yes relro=full canary=yes nx=yes fortify=yes
  f=$1
  echo "pie=? relro=? canary=? nx=? fortify=?"
  S
checks:
  - name: a fully hardened binary, stripped or not, reads all yes
    run: cd /home/learner/lab/secure-coding/prot && { sh prot.sh bins/hardened; sh prot.sh bins/stripped; } | uniq
    expect: pie=yes relro=full canary=yes nx=yes fortify=yes
  - name: a half-hardened binary reads partial RELRO and no canary
    run: cd /home/learner/lab/secure-coding/prot && sh prot.sh bins/mid
    expect: pie=no relro=partial canary=no nx=yes fortify=no
  - name: a bare binary with an executable stack reads no everywhere
    run: cd /home/learner/lab/secure-coding/prot && sh prot.sh bins/bare
    expect: pie=no relro=none canary=no nx=no fortify=no
  - name: a binary built without fortify reads fortify=no and nothing else missing
    run: cd /home/learner/lab/secure-coding/prot && sh prot.sh bins/nofort
    expect: pie=yes relro=full canary=yes nx=yes fortify=no
solution: |
  cd /home/learner/lab/secure-coding/prot
  cat > prot.sh <<'S'
  #!/bin/sh
  f=$1
  pie=no
  readelf -hW "$f" | grep -q 'Type:.*DYN' && pie=yes
  relro=none
  if readelf -lW "$f" | grep -q GNU_RELRO; then
      relro=partial
      readelf -dW "$f" | grep -q BIND_NOW && relro=full
  fi
  canary=no
  readelf -sW "$f" | grep -q __stack_chk_fail && canary=yes
  nx=yes
  readelf -lW "$f" | grep GNU_STACK | grep -q RWE && nx=no
  fortify=no
  readelf -sW "$f" | grep -q '_chk@' && fortify=yes
  echo "pie=$pie relro=$relro canary=$canary nx=$nx fortify=$fortify"
  S
  for b in hardened mid bare; do sh prot.sh bins/$b; done
```

````mistakes
Reading the stack canary with plain `nm`. On a stripped binary there is no static symbol
table, so `nm` reports nothing at all, and a script built on it calls a protected
binary unprotected:

```console
$ strip -o stripped hardened
$ nm stripped
nm: stripped: no symbols
$ nm -D stripped | grep -c chk
3
```

The dynamic symbols survive stripping because the loader resolves them at run time.
Use `nm -D` or `readelf -sW`, both of which read them. The same trap catches a
`grep __stack_chk_fail` over `nm` output in a shell script for a third-party binary,
which is almost always stripped.
````
