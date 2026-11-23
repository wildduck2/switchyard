---
id: libraries
title: Static and shared libraries
summary: "Package compiled units into a library other programs link against: a static archive the linker copies in, or a shared object the loader finds at run time. Build each by hand and link against it with -L and -l."
minutes: 18
objectives:
  - Build a static library with ar and link a program against it with -L and -l
  - Build a shared library with -fPIC and -shared and link against it
  - Make a shared library findable at run time with an rpath or LD_LIBRARY_PATH
sources:
  - title: "ar(1)"
    url: https://man7.org/linux/man-pages/man1/ar.1.html
  - title: "GCC: Options for Linking"
    url: https://gcc.gnu.org/onlinedocs/gcc/Link-Options.html
  - title: "ld.so(8): the dynamic loader"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
resources:
  - title: "GCC: Code Generation Conventions (-fPIC)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Code-Gen-Options.html
    kind: reference
    note: What position-independent code is and why a shared object needs it.
---

You have been linking object files by naming them on the command line. That does not
scale, because a program should not have to know every `.o` a library is made of. A
*library* bundles compiled units under one name that a program links against. C has two
kinds, and the difference is when the code joins your program. A *static library* is
copied into your executable at link time. A *shared library* stays a separate file that
the loader finds when the program starts. This lesson builds both by hand, with `gcc` and
`ar`, so you see exactly what each one is.

The library is a small statistics unit behind a header, `stats.h`:

```c
#ifndef STATS_H
#define STATS_H
#include <stddef.h>

double stats_mean(const int *data, size_t n);
int    stats_max(const int *data, size_t n);

#endif
```

The unit itself, `stats.c`:

```c
#include "stats.h"

double stats_mean(const int *data, size_t n) {
    long sum = 0;
    for (size_t i = 0; i < n; i++) sum += data[i];
    return n ? (double)sum / (double)n : 0.0;
}

int stats_max(const int *data, size_t n) {
    int m = data[0];
    for (size_t i = 1; i < n; i++) if (data[i] > m) m = data[i];
    return m;
}
```

And a `main.c` that uses it to summarise a list of latencies:

```c
#include <stdio.h>
#include "stats.h"

int main(void) {
    int latency[] = { 12, 45, 9, 30, 18 };
    size_t n = sizeof latency / sizeof latency[0];
    printf("mean %.1f\n", stats_mean(latency, n));
    printf("max %d\n", stats_max(latency, n));
    return 0;
}
```

## A static library: ar

A static library is an *archive*, a bundle of object files built with the `ar` tool.
Compile the unit to an object, then pack it:

```console
$ gcc -std=c23 -Wall -Wextra -c stats.c -o stats.o
$ ar rcs libstats.a stats.o
$ ls -l libstats.a
-rw-r--r-- 1 learner learner 1722 Nov 16 14:26 libstats.a
```

`ar rcs` means replace members (`r`), create the archive without a message (`c`), and
write a symbol index so the linker can find names inside it (`s`). The name matters. A
library the linker finds with `-l` must be called `lib<name>.a`, here `libstats.a` for
`-lstats`. `nm` shows that the archive is its members with their symbols:

```console
$ nm libstats.a

stats.o:
000000000000009a T stats_max
0000000000000000 T stats_mean
```

Now link `main.c` against it. `-L.` adds the current directory to the library search path,
and `-lstats` asks for `libstats.a`:

```console
$ gcc -std=c23 -Wall -Wextra main.c -L. -lstats -o app
$ ./app
mean 22.8
max 45
```

The linker pulled `stats.o` out of the archive and copied it into `app`, exactly as if you
had named `stats.o` on the command line. The archive is a convenience for the build. Once
linked, `app` carries its own copy of the code and does not need `libstats.a` to run.
Delete the archive, and `app` still works.

## A shared library: -fPIC and -shared

A shared library is a different bargain. The code stays in a separate `.so` file, and many
programs share the one copy on disk and in memory. Because the loader may place that file
at a different address in each program, its code must be *position-independent*, working
wherever it lands. You ask for that with `-fPIC`, for position-independent code, when
compiling, and with `-shared` when building the library:

```console
$ gcc -std=c23 -Wall -Wextra -fPIC -c stats.c -o stats.pic.o
$ gcc -shared -o libstats.so stats.pic.o
$ file libstats.so
libstats.so: ELF 64-bit LSB shared object, x86-64, version 1 (SYSV), dynamically linked, BuildID[sha1]=…, not stripped
```

Linking against it looks the same as the static case, `-L.` and `-lstats`, but when both a
`.so` and a `.a` are present the linker prefers the shared one:

```console
$ gcc -std=c23 -Wall -Wextra main.c -L. -lstats -o app_dyn
```

This time `app_dyn` does not contain the code. It holds a note saying that it needs
`libstats.so`, to be resolved when the program runs.

## Finding the shared library at run time

Run `app_dyn` and it fails, because the loader does not look in the current directory:

```console
$ ./app_dyn
./app_dyn: error while loading shared libraries: libstats.so: cannot open shared object file: No such file or directory
```

`ldd` lists what a program needs and whether each was found, and it shows the hole:

```console
$ ldd app_dyn | grep stats
	libstats.so => not found
```

The `-L.` you compiled with told the linker where to look, but it said nothing to the
loader that runs later. There are two usual fixes. The first is the environment variable
`LD_LIBRARY_PATH`, a search path for run time:

```console
$ LD_LIBRARY_PATH=. ./app_dyn
mean 22.8
max 45
```

That works but is fragile, because every user and every launch has to set it. The better
fix builds the search path into the executable itself, as an *rpath*, with `-Wl,-rpath`.
The token `$ORIGIN` means the directory the executable is in, so the program finds a `.so`
next to it no matter where it is run from. The single quotes keep the shell from expanding
`$ORIGIN` itself:

```console
$ gcc -std=c23 -Wall -Wextra main.c -L. -lstats -Wl,-rpath,'$ORIGIN' -o app_rpath
$ ./app_rpath
mean 22.8
max 45
```

`-Wl,` passes the comma-separated option through `gcc` to the linker, so
`-Wl,-rpath,$ORIGIN` hands the linker `-rpath $ORIGIN`. Now `ldd` resolves the library with
no environment set:

```console
$ ldd app_rpath | grep stats
	libstats.so => /home/learner/cap/l7/libstats.so (0x00007f98aa2f7000)
```

`ldd` shows the full path it found and the address the library was loaded at, which
changes from run to run. Prefer the rpath, because it travels with the binary, so there is
no export for anyone to forget.

## Which to use

Static linking makes one self-contained executable, simpler to ship and with no lookup at
run time, at the cost of a bigger binary and a rebuild to pick up a library fix. Shared
linking keeps the library separate. Many programs share one copy, and a fixed `.so` updates
them all without relinking, at the cost of the run-time dependency you just managed with an
rpath. Both start from the same object files. The archive copies them in, and the shared
object keeps them out.

```quiz
id: static-vs-shared
question: You build `app` against `libstats.a`, then delete `libstats.a` and run `app`. What happens?
options:
  - text: "It runs normally, because the static archive's code was copied into `app` at link time."
    correct: true
    why: A static library is linked in, so the executable carries its own copy and needs nothing at run time.
  - text: "It fails with `cannot open shared object file`."
    why: That is the shared-library failure. A static archive leaves no run-time dependency.
  - text: "It fails to start, because `app` loads `libstats.a` at run time."
    why: Static archives are used only at link time. They are not loaded when the program runs.
  - text: "It runs but the statistics functions return garbage."
    why: The code is already inside `app`, so deleting the archive cannot change what it does.
explain: "A static library is copied into the executable at link time, so the program is self-contained. Only a shared library leaves a file that must be present at run time."
```

```quiz
id: so-not-found
question: "A program links against `libstats.so` with `-L. -lstats`, but running it prints `cannot open shared object file: libstats.so`. What is wrong, and what is the cleanest fix?"
options:
  - text: "The loader has no path to the `.so`, so relink with `-Wl,-rpath,'$ORIGIN'` and the binary finds the library next to it."
    correct: true
    why: "`-L.` guides the linker, not the loader, and an rpath builds the run-time search path into the executable."
  - text: "The library was built without `-shared`, so rebuild it as an archive."
    why: The error is about the loader finding the `.so` at run time, not about how the library was built.
  - text: "`-lstats` is wrong, and it should be `-llibstats`."
    why: "`-lstats` correctly names `libstats.so`, because the `lib` prefix and extension are implied."
  - text: "The program must be run as root to load shared libraries."
    why: Loading a `.so` needs the loader to find it, not elevated privileges.
explain: "`-L` is a search path for link time and does not help the loader at run time. Set an rpath with `-Wl,-rpath,'$ORIGIN'`, or less cleanly `LD_LIBRARY_PATH`, so the loader can find the `.so`."
```

## Build a static library

```task
id: build-static-lib
title: Archive a unit and link against it
goal: |
  In `~/lab/program-structure-and-linkage/statics`, `stats.h`, `stats.c` and `main.c` are
  written, but nothing is built. Make a static library and link the program against it.

  - Compile `stats.c` to `stats.o` with `-c`.
  - Pack it into `libstats.a` with `ar rcs libstats.a stats.o`.
  - Link `main.c` against the archive with `gcc main.c -L. -lstats -o app`, and run `./app`.

  The program prints exactly:

  ```
  mean 22.8
  max 45
  ```

  One check confirms that `libstats.a` defines the two functions, and the other links a
  program against your archive and runs it.
hints:
  - "The library the linker finds with `-lstats` must be named `libstats.a`."
  - "`-L.` adds the current directory to the linker's search path, and `-lstats` asks for `libstats.a` in it."
  - "`ar rcs` writes the symbol index, the `s`, that the linker needs to find names inside the archive."
folder: /home/learner/lab/program-structure-and-linkage/statics
setup: |
  mkdir -p /home/learner/lab/program-structure-and-linkage/statics
  cd /home/learner/lab/program-structure-and-linkage/statics
  [ -f stats.h ] || cat > stats.h <<'C'
  #ifndef STATS_H
  #define STATS_H
  #include <stddef.h>

  double stats_mean(const int *data, size_t n);
  int    stats_max(const int *data, size_t n);

  #endif
  C
  [ -f stats.c ] || cat > stats.c <<'C'
  #include "stats.h"

  double stats_mean(const int *data, size_t n) {
      long sum = 0;
      for (size_t i = 0; i < n; i++) sum += data[i];
      return n ? (double)sum / (double)n : 0.0;
  }

  int stats_max(const int *data, size_t n) {
      int m = data[0];
      for (size_t i = 1; i < n; i++) if (data[i] > m) m = data[i];
      return m;
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "stats.h"

  int main(void) {
      int latency[] = { 12, 45, 9, 30, 18 };
      size_t n = sizeof latency / sizeof latency[0];
      printf("mean %.1f\n", stats_mean(latency, n));
      printf("max %d\n", stats_max(latency, n));
      return 0;
  }
  C
checks:
  - name: libstats.a defines the two functions
    run: nm /home/learner/lab/program-structure-and-linkage/statics/libstats.a 2>/dev/null | grep -cE ' T stats_(mean|max)'
    expect: "2"
  - name: a program links against the archive and runs
    run: |
      cd /home/learner/lab/program-structure-and-linkage/statics
      d=$(mktemp -d)
      gcc -std=c23 main.c -L. -lstats -o "$d/app" 2>/dev/null && "$d/app"
      rm -rf "$d"
    expect: |-
      mean 22.8
      max 45
solution: |
  cd /home/learner/lab/program-structure-and-linkage/statics
  gcc -std=c23 -Wall -Wextra -c stats.c -o stats.o
  ar rcs libstats.a stats.o
  gcc -std=c23 -Wall -Wextra main.c -L. -lstats -o app
  ./app
```

## Build a shared library

```task
id: build-shared-lib
title: Build a shared object and make it loadable
goal: |
  In `~/lab/program-structure-and-linkage/shared`, the same `stats.h`, `stats.c` and
  `main.c` are written. Build a shared library and an executable that finds it at run time.

  - Compile with `-fPIC`, as in `gcc -fPIC -c stats.c -o stats.o`.
  - Build the shared object with `gcc -shared -o libstats.so stats.o`.
  - Link `main.c` against it and bake in an rpath so it runs without `LD_LIBRARY_PATH`:
    `gcc main.c -L. -lstats -Wl,-rpath,'$ORIGIN' -o app`. Then run `./app`.

  The program prints exactly:

  ```
  mean 22.8
  max 45
  ```

  One check confirms that `libstats.so` is a shared object, and the other links a program
  against it and loads it at run time.
hints:
  - "Shared-library code must be position-independent, so compile the object with `-fPIC`."
  - "`-Wl,-rpath,'$ORIGIN'` builds a run-time search path into the executable, and `$ORIGIN` means the executable's own directory. Keep the single quotes so the shell does not expand it."
  - "The library must be named `libstats.so` for `-lstats` to find it."
folder: /home/learner/lab/program-structure-and-linkage/shared
setup: |
  mkdir -p /home/learner/lab/program-structure-and-linkage/shared
  cd /home/learner/lab/program-structure-and-linkage/shared
  [ -f stats.h ] || cat > stats.h <<'C'
  #ifndef STATS_H
  #define STATS_H
  #include <stddef.h>

  double stats_mean(const int *data, size_t n);
  int    stats_max(const int *data, size_t n);

  #endif
  C
  [ -f stats.c ] || cat > stats.c <<'C'
  #include "stats.h"

  double stats_mean(const int *data, size_t n) {
      long sum = 0;
      for (size_t i = 0; i < n; i++) sum += data[i];
      return n ? (double)sum / (double)n : 0.0;
  }

  int stats_max(const int *data, size_t n) {
      int m = data[0];
      for (size_t i = 1; i < n; i++) if (data[i] > m) m = data[i];
      return m;
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "stats.h"

  int main(void) {
      int latency[] = { 12, 45, 9, 30, 18 };
      size_t n = sizeof latency / sizeof latency[0];
      printf("mean %.1f\n", stats_mean(latency, n));
      printf("max %d\n", stats_max(latency, n));
      return 0;
  }
  C
checks:
  - name: libstats.so is a shared object
    run: file /home/learner/lab/program-structure-and-linkage/shared/libstats.so 2>/dev/null | grep -c 'shared object'
    expect: "1"
  - name: a program links against the shared library and loads it
    run: |
      cd /home/learner/lab/program-structure-and-linkage/shared
      d=$(mktemp -d)
      gcc -std=c23 main.c -L. -lstats -o "$d/app" 2>/dev/null \
        && LD_LIBRARY_PATH=/home/learner/lab/program-structure-and-linkage/shared "$d/app"
      rm -rf "$d"
    expect: |-
      mean 22.8
      max 45
solution: |
  cd /home/learner/lab/program-structure-and-linkage/shared
  gcc -std=c23 -Wall -Wextra -fPIC -c stats.c -o stats.o
  gcc -shared -o libstats.so stats.o
  gcc -std=c23 -Wall -Wextra main.c -L. -lstats -Wl,-rpath,'$ORIGIN' -o app
  ./app
```

````mistakes
The commonest shared-library mistake is a clean build that will not run:

```console
$ ./app_dyn
./app_dyn: error while loading shared libraries: libstats.so: cannot open shared object file: No such file or directory
```

Nothing is wrong with the link. The program cannot find its library when it starts. The
`-L.` you built with is a search path for link time and says nothing to the loader. Use
`ldd app_dyn` to confirm the missing library, then fix it at build time with an rpath,
`-Wl,-rpath,'$ORIGIN'` for a `.so` next to the program, which travels inside the binary,
instead of relying on an `LD_LIBRARY_PATH` that every launch has to set.

The other half of the same mistake is forgetting `-fPIC` when compiling the object the
`.so` is built from. Ubuntu's GCC builds position-independent executable code, `-fPIE`, by
default, so `stats.c` happens to link into a `.so` without `-fPIC`. That code assumes it
ends up in the executable, though, and a unit that uses a global variable fails. Here is
`counter.c`:

```c
int counter;
int bump(void) { return ++counter; }
```

On x86-64 the linker says:

```console
$ gcc -c counter.c -o counter.o
$ gcc -shared -o libcounter.so counter.o
/usr/bin/x86_64-linux-gnu-ld.bfd: counter.o: warning: relocation against `counter' in read-only section `.text'
/usr/bin/x86_64-linux-gnu-ld.bfd: counter.o: relocation R_X86_64_PC32 against symbol `counter' can not be used when making a shared object; recompile with -fPIC
/usr/bin/x86_64-linux-gnu-ld.bfd: final link failed: bad value
collect2: error: ld returned 1 exit status
```

On Arm the relocation has a different name, `R_AARCH64_ADR_PREL_PG_HI21`, and the linker
reports each use, but the advice is the same, recompile with `-fPIC`. Make `-fPIC` a habit
for anything headed into a shared library.
````
