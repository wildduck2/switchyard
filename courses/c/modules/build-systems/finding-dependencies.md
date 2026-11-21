---
id: finding-dependencies
title: Finding dependencies
summary: "An installed library ships a pkg-config file that reports the exact flags to compile and link against it. Ask pkg-config on the command line, in a Makefile, and from CMake through find_package."
minutes: 15
objectives:
  - Query a library's compile and link flags with pkg-config
  - Feed those flags into a build so a program links against an installed library
  - Find the same library from CMake with find_package and pkg_check_modules
sources:
  - title: "pkg-config(1)"
    url: https://man7.org/linux/man-pages/man1/pkg-config.1.html
  - title: "crypt_r(3)"
    url: https://man7.org/linux/man-pages/man3/crypt_r.3.html
  - title: "CMake module: FindPkgConfig"
    url: https://cmake.org/cmake/help/latest/module/FindPkgConfig.html
resources:
  - title: "CMake command: find_package"
    url: https://cmake.org/cmake/help/latest/command/find_package.html
    kind: reference
    note: The two modes of find_package, and how it reports what it found to your targets.
---

Your metrics library was yours to build, so you knew its header path and its archive name.
A system library is different. Its headers and its `.so` can be anywhere a distribution
chose to put them, and the flags to link it vary by platform. Hardcoding `-I/usr/include`
and `-lsomething` works on your machine and breaks on the next. The fix is that a properly
installed library ships a small file describing how to use it, and *pkg-config* reads those
files and prints the exact flags. You ask it, instead of guessing.

This lesson links against `libcrypt`, the system library for hashing passwords. The
program, `hash.c`, hashes a passphrase with `crypt_r`, the reentrant hashing function,
using the SHA-256 method, which the `$5$` prefix of the salt selects:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <crypt.h>

int main(void) {
    struct crypt_data data = {0};
    const char *hash = crypt_r("correct horse", "$5$switchyard", &data);
    printf("%s\n", hash);
    return 0;
}
```

## Ask pkg-config for the flags

pkg-config answers two questions, which flags the compiler needs, with `--cflags`, and
which flags the linker needs, with `--libs`. For `libcrypt`:

```console
$ pkg-config --cflags libcrypt
$ pkg-config --libs libcrypt
-lcrypt
$ pkg-config --modversion libcrypt
4.5.1
```

Here `--cflags` prints nothing, because this library's header is already on the default
include path, and `--libs` prints `-lcrypt`. For a library installed under `/opt`, or one
that needs several libraries at once, these would be longer, and that is the point. You
never have to know. Without the right `-lcrypt`, the compile succeeds but the link fails,
because `crypt_r`'s definition is in a library nothing asked for:

```console
$ gcc -std=c23 -Wall -Wextra hash.c -o hash
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/cckecM9x.o: in function `main':
hash.c:(.text+0x69): undefined reference to `crypt_r'
collect2: error: ld returned 1 exit status
```

Put pkg-config's answer on the command line, and it links. The shell substitutes the
command's output into the `gcc` line:

```console
$ gcc -std=c23 -Wall -Wextra hash.c $(pkg-config --cflags --libs libcrypt) -o hash
$ ./hash
$5$switchyard$YM/81QvGfpSVIE68H0ZpkxxJtR4YSsPRyN0z3bf91bD
```

## pkg-config in a Makefile

A `Makefile` uses the same answers, captured into variables with Make's `$(shell ...)`,
which runs a command and substitutes its output:

```makefile
CC = gcc
CFLAGS = -std=c23 -Wall -Wextra $(shell pkg-config --cflags libcrypt)
LDLIBS = $(shell pkg-config --libs libcrypt)

hash: hash.c
	$(CC) $(CFLAGS) hash.c -o hash $(LDLIBS)
```

The `hash` from the last command would make Make report that it is up to date, so remove it
first. Building then shows the flags pkg-config supplied, spliced into the compile line:

```console
$ rm -f hash
$ make
gcc -std=c23 -Wall -Wextra  hash.c -o hash -lcrypt
$ ./hash
$5$switchyard$YM/81QvGfpSVIE68H0ZpkxxJtR4YSsPRyN0z3bf91bD
```

`LDLIBS` became `-lcrypt`, and `CFLAGS` gained nothing, because this library needed no extra
include path, which is why the compile line has two spaces in a row. The Makefile names no
path and no library flag of its own. It asks pkg-config, so the same file builds wherever
the library is installed.

## find_package from CMake

CMake has its own way to find things, `find_package`, and the cleanest bridge to pkg-config
is a module CMake ships. `find_package(PkgConfig)` locates pkg-config itself, and
`pkg_check_modules` then queries a library and hands you a target to link, in this
`CMakeLists.txt`:

```cmake
cmake_minimum_required(VERSION 3.20)
project(hash LANGUAGES C)

set(CMAKE_C_STANDARD 23)
set(CMAKE_C_STANDARD_REQUIRED ON)

find_package(PkgConfig REQUIRED)
pkg_check_modules(CRYPT REQUIRED IMPORTED_TARGET libcrypt)

add_executable(hash hash.c)
target_link_libraries(hash PRIVATE PkgConfig::CRYPT)
```

`REQUIRED` makes configuration fail with a clear message if the library is missing, instead of
failing later at the link. `IMPORTED_TARGET` asks for a ready-made target, `PkgConfig::CRYPT`,
that already carries the include and link flags, so your executable links it like any other
target. Configuring reports what it found:

```console
$ cmake -S . -B build
-- The C compiler identification is GNU 15.2.0
-- Detecting C compiler ABI info
-- Detecting C compiler ABI info - done
-- Check for working C compiler: /usr/bin/cc - skipped
-- Detecting C compile features
-- Detecting C compile features - done
-- Found PkgConfig: /usr/bin/pkg-config (found version "2.5.1")
-- Checking for module 'libcrypt'
--   Found libcrypt, version 4.5.1
-- Configuring done (0.2s)
-- Generating done (0.0s)
-- Build files have been written to: /home/learner/hash/build
$ cmake --build build
[ 50%] Building C object CMakeFiles/hash.dir/hash.c.o
[100%] Linking C executable hash
[100%] Built target hash
$ ./build/hash
$5$switchyard$YM/81QvGfpSVIE68H0ZpkxxJtR4YSsPRyN0z3bf91bD
```

After the usual compiler checks, the three lines in the middle are `find_package` and
`pkg_check_modules` at work, and the last line names your own directory. `find_package`
also has a native mode, where a library ships CMake config files instead of a
pkg-config file, and you write `find_package(SomeLib REQUIRED)` directly. Either way the idea
is the one pkg-config started. The library tells your build how to use it, and you ask
instead of hardcoding.

```quiz
id: pkg-config-role
question: "What does `pkg-config --libs libcrypt` give you, and why query it instead of writing `-lcrypt` yourself?"
options:
  - text: "The exact linker flags for the library on this machine, and querying keeps the build correct wherever the library is installed."
    correct: true
    why: The flags vary by platform and install location, and pkg-config reads them from the library's own file.
  - text: It downloads and installs libcrypt if it is missing.
    why: pkg-config only reports flags for an already-installed library, and it installs nothing.
  - text: It compiles the library from source.
    why: It reads a description file and does not build anything.
  - text: It prints the library's documentation.
    why: It reports compile and link flags, not documentation.
explain: "pkg-config reads the library's installed description and prints the flags, so your build does not hardcode paths that differ across systems."
```

```quiz
id: missing-link-flag
question: "You compile `hash.c`, which calls `crypt_r`, with `gcc hash.c -o hash` and no library flag. What happens?"
options:
  - text: "It compiles but the link fails with `undefined reference to 'crypt_r'`, because nothing linked the library that defines it."
    correct: true
    why: The declaration in `<crypt.h>` satisfies the compiler, but the definition is in libcrypt, which must be linked.
  - text: It fails to compile, because `crypt_r` is undeclared.
    why: "`<crypt.h>` declares it, so compilation succeeds, and the failure comes at link time."
  - text: It builds and runs, since `crypt_r` is part of the C standard library.
    why: "`crypt_r` lives in libcrypt, not the always-linked C library, so it needs `-lcrypt`."
  - text: It builds with a warning and crashes at run time.
    why: A missing library is a hard link error, so the program is never produced.
explain: "A declaration is enough for the compiler to accept the call, and linking the library is what supplies the function's code. `pkg-config --libs` gives the flag."
```

## Link against an installed library

```task
id: pkg-config-build
title: Build against libcrypt with pkg-config
goal: |
  In `~/lab/build-systems/finding-dependencies`, `hash.c` is written. It hashes a passphrase
  with `crypt_r` from `libcrypt`. There is no build file, and the program will not link
  without the library. Write a Makefile that asks `pkg-config` for the library's flags and
  links against it.

  Running `make` then `./hash` must print exactly:

  ```
  $5$switchyard$YM/81QvGfpSVIE68H0ZpkxxJtR4YSsPRyN0z3bf91bD
  ```

  One check builds with `make` and runs the program, and the other confirms that the
  Makefile asks `pkg-config` for the flags instead of hardcoding them.
hints:
  - "Capture pkg-config's output in Make with `$(shell pkg-config --libs libcrypt)`."
  - "Put the library flags after the source on the link line, as in `... hash.c -o hash $(LDLIBS)`."
  - "`--cflags` gives compile flags and `--libs` gives link flags, and this library needs only the second."
folder: /home/learner/lab/build-systems/finding-dependencies
setup: |
  mkdir -p /home/learner/lab/build-systems/finding-dependencies
  [ -f /home/learner/lab/build-systems/finding-dependencies/hash.c ] || \
    cat > /home/learner/lab/build-systems/finding-dependencies/hash.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <crypt.h>

  int main(void) {
      struct crypt_data data = {0};
      const char *hash = crypt_r("correct horse", "$5$switchyard", &data);
      printf("%s\n", hash);
      return 0;
  }
  C
checks:
  - name: make builds against libcrypt and prints the hash
    run: |
      cd /home/learner/lab/build-systems/finding-dependencies || exit 1
      make -s >/dev/null 2>&1 || exit 1
      ./hash
    expect: "$5$switchyard$YM/81QvGfpSVIE68H0ZpkxxJtR4YSsPRyN0z3bf91bD"
  - name: the Makefile asks pkg-config for the flags
    run: |
      cd /home/learner/lab/build-systems/finding-dependencies || exit 1
      grep -q pkg-config Makefile && echo yes
    expect: yes
solution: |
  cd /home/learner/lab/build-systems/finding-dependencies
  cat > Makefile <<'MK'
  CC = gcc
  CFLAGS = -std=c23 -Wall -Wextra $(shell pkg-config --cflags libcrypt)
  LDLIBS = $(shell pkg-config --libs libcrypt)

  hash: hash.c
  	$(CC) $(CFLAGS) hash.c -o hash $(LDLIBS)
  MK
  make
  ./hash
```

````mistakes
A classic link failure is putting the library flag before the file that needs it:

```console
$ gcc -lcrypt hash.c -o hash
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccTFV5nx.o: in function `main':
hash.c:(.text+0x69): undefined reference to `crypt_r'
collect2: error: ld returned 1 exit status
```

The linker processes its inputs from left to right. From a static archive it takes only the
members that resolve a symbol something earlier already needs. Ubuntu's GCC treats shared
libraries the same way, because it passes the linker `--as-needed`, which drops a `.so`
that nothing has needed yet. With `-lcrypt` first, nothing has referenced `crypt_r`, so the
library is dropped before `hash.c`'s need for it is known. Add `-Wl,--no-as-needed` and the
same order links, which shows where the rule comes from. Put libraries after the objects
and sources that use them, which is why the Makefile here ends the link line with
`$(LDLIBS)`. The error is identical to forgetting the flag entirely, so when a link fails on
a symbol you know lives in a library you did pass, check the order before anything else.
````
