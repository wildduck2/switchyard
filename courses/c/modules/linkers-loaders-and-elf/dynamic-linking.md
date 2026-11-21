---
id: dynamic-linking
title: Dynamic linking
summary: "A dynamically linked program does not carry its libraries: it records their names and lets the loader find them at startup. Read the NEEDED list and the runpath with readelf -d, and watch ldd resolve them."
minutes: 16
objectives:
  - Build a shared object with a soname and link a program against it
  - Read a binary's NEEDED libraries and runpath with readelf -d, and resolve them with ldd
  - Explain what the dynamic loader does between exec and main
sources:
  - title: "ld.so(8): the dynamic loader"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
  - title: "GCC: Options for Linking"
    url: https://gcc.gnu.org/onlinedocs/gcc/Link-Options.html
  - title: "System V ABI: dynamic linking"
    url: https://refspecs.linuxfoundation.org/elf/gabi4+/contents.html
resources:
  - title: "How To Write Shared Libraries (Drepper)"
    url: https://www.akkadia.org/drepper/dsohowto.pdf
    kind: article
    note: The definitive long-form account of ELF dynamic linking, sonames and versioning.
---

Static linking copies a library's code into your program. Dynamic linking does the
opposite. It leaves the code in a separate `.so` file and records only its name in
your binary. When the program starts, a small program called the *dynamic loader*,
`ld-linux-x86-64.so.2` on x86-64, the interpreter named in the ELF lesson, runs first,
finds each named library, maps it in, and wires up the references before `main` ever
runs. This lesson reads the notes the linker leaves for that loader.

The library is a one-function statistics unit. `stats.h` declares it:

```c
double stats_mean(const int *data, int n);
```

`stats.c` defines it:

```c
#include "stats.h"
double stats_mean(const int *data, int n) {
    long sum = 0;
    for (int i = 0; i < n; i++) sum += data[i];
    return n ? (double)sum / n : 0.0;
}
```

And `app.c` summarises some latencies with it:

```c
#include <stdio.h>
#include "stats.h"
int main(void) {
    int latency[] = { 12, 45, 9, 30, 18 };
    printf("mean %.1f\n", stats_mean(latency, 5));
    return 0;
}
```

## Build a shared object with a soname

A shared library's code must be *position-independent*, because it may be mapped at a
different address in every process, so compile with `-fPIC`, then build the `.so` with
`-shared`. Give it a *soname*, the name programs record and the loader searches for,
conventionally `lib<name>.so.<major>`:

```console
$ gcc -std=c23 -Wall -Wextra -fPIC -c stats.c -o stats.o
$ gcc -shared -Wl,-soname,libstats.so.1 -o libstats.so.1 stats.o
$ ln -sf libstats.so.1 libstats.so
$ file libstats.so.1
libstats.so.1: ELF 64-bit LSB shared object, x86-64, version 1 (SYSV), dynamically linked, BuildID[sha1]=ef0a9eb704c1dd320c6e312fc7d9f81e0cc72ca8, not stripped
```

The `ln -sf libstats.so.1 libstats.so` creates the unversioned name the linker looks
for with `-lstats` at build time, and the versioned `libstats.so.1` is what programs
load at run time. With that split, a bug-fixed `libstats.so.1.2` can replace
`libstats.so.1.1` under the same soname without relinking anything.

## Link against it, and find it at run time

Link the program with `-L.` and `-lstats`, and bake in a *runpath* so the loader can
find a sibling `.so`. As [[program-structure-and-linkage]] covered, `$ORIGIN` means the
directory the executable sits in:

```console
$ gcc -std=c23 -Wall -Wextra app.c -L. -lstats -Wl,-rpath,'$ORIGIN' -o app
$ ./app
mean 22.8
```

This `app` does not contain `stats_mean`. It contains a note that says "I need a
library whose soname is `libstats.so.1`". `ldd` runs the loader's search and reports
what each note resolves to. `ldd` works by starting the loader, so it only reads a
program built for the host, and this capture comes from a native build on an Arm host,
in a folder named `~/dyn`:

```console
$ ldd app
	linux-vdso.so.1 (0x0000ffff8f597000)
	libstats.so.1 => /home/learner/dyn/libstats.so.1 (0x0000ffff8f4f0000)
	libc.so.6 => /usr/lib/aarch64-linux-gnu/libc.so.6 (0x0000ffff8f320000)
	/lib/ld-linux-aarch64.so.1 (0x0000ffff8f550000)
```

The library resolved through the runpath, `libc.so.6` resolved from the system path,
and `ld-linux` is the loader itself. `linux-vdso` is a virtual library the kernel
injects, with no file on disk behind it. On an x86-64 host the C library comes from
`/usr/lib/x86_64-linux-gnu` and the last line names `/lib64/ld-linux-x86-64.so.2`, and
the addresses differ on every run because the loader maps each library at a random
base.

## The dynamic section

The notes live in a section called `.dynamic`. `readelf -d` prints it, and it is the
contract between your binary and the loader. Back on the x86-64 build:

```console
$ readelf -d app

Dynamic section at offset 0x2d98 contains 29 entries:
  Tag        Type                         Name/Value
 0x0000000000000001 (NEEDED)             Shared library: [libstats.so.1]
 0x0000000000000001 (NEEDED)             Shared library: [libc.so.6]
 0x000000000000001d (RUNPATH)            Library runpath: [$ORIGIN]
 0x000000000000000c (INIT)               0x1000
 0x000000000000000d (FINI)               0x1214
 0x0000000000000019 (INIT_ARRAY)         0x3d88
 0x000000000000001b (INIT_ARRAYSZ)       8 (bytes)
 0x000000000000001a (FINI_ARRAY)         0x3d90
 0x000000000000001c (FINI_ARRAYSZ)       8 (bytes)
 0x000000006ffffef5 (GNU_HASH)           0x390
 0x0000000000000005 (STRTAB)             0x490
 0x0000000000000006 (SYMTAB)             0x3b8
 0x000000000000000a (STRSZ)              203 (bytes)
 0x000000000000000b (SYMENT)             24 (bytes)
 0x0000000000000015 (DEBUG)              0x0
 0x0000000000000003 (PLTGOT)             0x3fa8
 0x0000000000000002 (PLTRELSZ)           72 (bytes)
 0x0000000000000014 (PLTREL)             RELA
 0x0000000000000017 (JMPREL)             0x670
 0x0000000000000007 (RELA)               0x5b0
 0x0000000000000008 (RELASZ)             192 (bytes)
 0x0000000000000009 (RELAENT)            24 (bytes)
 0x000000000000001e (FLAGS)              BIND_NOW
 0x000000006ffffffb (FLAGS_1)            Flags: NOW PIE
 0x000000006ffffffe (VERNEED)            0x570
 0x000000006fffffff (VERNEEDNUM)         1
 0x000000006ffffff0 (VERSYM)             0x55c
 0x000000006ffffff9 (RELACOUNT)          3
 0x0000000000000000 (NULL)               0x0
```

Reading the important tags:

- `NEEDED` is one entry per library the loader must bring in, your `libstats.so.1` and
  `libc.so.6`. These are sonames, not paths, and the loader searches for them.
- `RUNPATH` is the `$ORIGIN` you baked in, the first place the loader looks.
- `STRTAB`, `SYMTAB`, `JMPREL`, `RELA` and their sizes point the loader at the dynamic
  symbols and the holes it fills, the symbol and relocation tables now used at load
  time instead of link time.
- `FLAGS` with `BIND_NOW` says resolve every symbol at startup, before `main`. That is
  this toolchain's secure default, and the PLT and GOT lesson shows the older lazy
  alternative and the machinery underneath both.

The rest are addresses the loader needs, such as `INIT` and `FINI`, the code run before
`main` and after it returns, and the version requirements in `VERNEED`.

```text
  exec("./app")
      -> kernel maps app, sees INTERP, loads ld-linux
          -> loader reads .dynamic: for each NEEDED soname, find and map the .so
              -> apply relocations (fill the GOT)
                  -> run INIT_ARRAY (constructors)
                      -> jump to app's entry, then main
```

## ldd and a missing library

Build without a runpath and the binary still records `NEEDED libstats.so.1`, but the
loader cannot find it, and `ldd` shows the hole exactly as a failed launch would. On
either host:

```console
$ gcc -std=c23 app.c -L. -lstats -o app_nopath
$ ldd app_nopath | grep stats
	libstats.so.1 => not found
```

`not found` at `ldd` time is the same condition as `error while loading shared
libraries` at run time, a `NEEDED` note with no file behind it. The fix is to make the
library findable, by runpath, which is best, by installing it on the system path, or by
`LD_LIBRARY_PATH`, which is worst, since every launch must set it.

```quiz
id: what-app-contains
question: "You link `app` against `libstats.so.1` dynamically. Where does `stats_mean`'s code live in the final `app` binary?"
options:
  - text: Not in `app` at all. `app` records a `NEEDED libstats.so.1` note, and the loader maps the library's code at startup.
    correct: true
    why: Dynamic linking keeps the code in the `.so`, and the executable only names the library it needs.
  - text: Copied into `app`'s `.text`, like a static library.
    why: That is static linking. A dynamic link leaves the code in the shared object.
  - text: In `app`'s `.data` section, as an embedded copy.
    why: No library code is embedded, only the soname and relocation notes.
  - text: Both in `app` and in the `.so`, for safety.
    why: There is one copy, in the `.so`, shared by every program that loads it.
explain: "`readelf -d app` shows `NEEDED libstats.so.1` and no `stats_mean` code. The loader supplies the code at run time from the shared object."
```

```quiz
id: ldd-not-found
question: "`ldd app` prints `libstats.so.1 => not found`. What happens when you run `./app`, and what is the cleanest fix?"
options:
  - text: It fails at startup with `error while loading shared libraries`, and the fix is to relink with a runpath, `-Wl,-rpath,'$ORIGIN'`, so the loader finds a sibling `.so`.
    correct: true
    why: "`not found` means the `NEEDED` note has no file behind it, and a runpath travels inside the binary and points the loader at it."
  - text: It runs anyway, because `ldd` is only advisory.
    why: "`ldd`'s resolution is the loader's, so `not found` means the real launch fails too."
  - text: It runs but `stats_mean` returns zero.
    why: The program never starts, because the loader aborts before `main`.
  - text: Rebuild the `.so` with `-fPIC` to fix it.
    why: "`-fPIC` is about building the `.so`, not about the loader finding it. The problem is the search path."
explain: "A missing `NEEDED` library aborts the launch. Make the library findable, a runpath being best, instead of relying on `LD_LIBRARY_PATH` at every launch."
```

## Link against a shared library

```task
id: link-shared
title: Build a shared library and make the program find it
goal: |
  In `~/lab/linkers-loaders-and-elf/dynamic`, `stats.h`, `stats.c` and `app.c` are
  written. Build a shared library and an executable that loads it at run time:

  - compile with `-fPIC`, `gcc -std=c23 -fPIC -c stats.c -o stats.o`
  - build the shared object with a soname,
    `gcc -shared -Wl,-soname,libstats.so.1 -o libstats.so.1 stats.o`
  - make the link name, `ln -sf libstats.so.1 libstats.so`
  - link with a runpath, `gcc -std=c23 app.c -L. -lstats -Wl,-rpath,'$ORIGIN' -o app`,
    then run `./app`

  One check runs `app`, which prints `mean 22.8`, and the others confirm `app` records
  a `NEEDED` note for your library and a runpath, so the loader resolves it with no
  environment set. The checks run `./app` directly, so build with plain `gcc` for your
  own host.
hints:
  - "Keep the single quotes in `-Wl,-rpath,'$ORIGIN'` so the shell does not expand it."
  - "`-lstats` finds `libstats.so`, the symlink, and the loader later wants `libstats.so.1`, the soname."
  - "`readelf -d app` lists the `NEEDED` libraries and the `RUNPATH`."
folder: /home/learner/lab/linkers-loaders-and-elf/dynamic
setup: |
  mkdir -p /home/learner/lab/linkers-loaders-and-elf/dynamic
  cd /home/learner/lab/linkers-loaders-and-elf/dynamic
  [ -f stats.h ] || cat > stats.h <<'C'
  double stats_mean(const int *data, int n);
  C
  [ -f stats.c ] || cat > stats.c <<'C'
  #include "stats.h"
  double stats_mean(const int *data, int n) {
      long sum = 0;
      for (int i = 0; i < n; i++) sum += data[i];
      return n ? (double)sum / n : 0.0;
  }
  C
  [ -f app.c ] || cat > app.c <<'C'
  #include <stdio.h>
  #include "stats.h"
  int main(void) {
      int latency[] = { 12, 45, 9, 30, 18 };
      printf("mean %.1f\n", stats_mean(latency, 5));
      return 0;
  }
  C
checks:
  - name: the program loads the library and prints the mean
    run: |
      cd /home/learner/lab/linkers-loaders-and-elf/dynamic
      ./app
    expect: "mean 22.8"
  - name: app needs the shared library by soname
    run: readelf -d /home/learner/lab/linkers-loaders-and-elf/dynamic/app 2>/dev/null | grep -c 'NEEDED.*libstats.so.1'
    expect: "1"
  - name: app carries a runpath so the loader finds it
    run: readelf -d /home/learner/lab/linkers-loaders-and-elf/dynamic/app 2>/dev/null | grep -cE 'RUNPATH|RPATH'
    expect: "1"
solution: |
  cd /home/learner/lab/linkers-loaders-and-elf/dynamic
  gcc -std=c23 -Wall -Wextra -fPIC -c stats.c -o stats.o
  gcc -shared -Wl,-soname,libstats.so.1 -o libstats.so.1 stats.o
  ln -sf libstats.so.1 libstats.so
  gcc -std=c23 -Wall -Wextra app.c -L. -lstats -Wl,-rpath,'$ORIGIN' -o app
  ./app
```

````mistakes
A shared library that builds cleanly can still fail to start:

```console
$ ./app_nopath
./app_nopath: error while loading shared libraries: libstats.so.1: cannot open shared object file: No such file or directory
```

The `-L.` you compiled with guided the linker, not the loader that runs later. Confirm
the gap with `ldd app_nopath`, which prints `=> not found`, then fix it at build time
with `-Wl,-rpath,'$ORIGIN'` so the runpath travels inside the binary. A second, quieter
trap is omitting the soname. Without `-Wl,-soname,...`, the program records the name
the linker found. Linked with `-lstats` that is `libstats.so`, the unversioned name, so
a later `libstats.so` with an incompatible interface would be loaded in its place, and
the versioning scheme above stops working. Linked by path, as in
`gcc app.c /home/learner/nos/libstats.so`, it records that whole path, and the program
only runs while the library stays exactly there. Always give a `.so` a soname.
````
