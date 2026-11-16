---
id: compile-commands
title: compile_commands.json
summary: "Your editor's language server needs each file's real compile flags to analyze it the way the build does. A compilation database records them; generate one with Bear over Make, or straight from CMake."
minutes: 13
objectives:
  - Explain why clangd needs a compilation database to match the build
  - Generate compile_commands.json with bear over a Make build
  - Export the same database from CMake with CMAKE_EXPORT_COMPILE_COMMANDS
sources:
  - title: "clangd: Compile commands"
    url: https://clangd.llvm.org/design/compile-commands
  - title: "Clang: JSON Compilation Database Format Specification"
    url: https://clang.llvm.org/docs/JSONCompilationDatabase.html
  - title: "CMake variable: CMAKE_EXPORT_COMPILE_COMMANDS"
    url: https://cmake.org/cmake/help/latest/variable/CMAKE_EXPORT_COMPILE_COMMANDS.html
resources:
  - title: "Bear"
    url: https://github.com/rizsotto/Bear
    kind: tool
    note: Wraps a build and records every compile command it runs into compile_commands.json.
---

The editor features you rely on, jump to definition, inline errors, accurate completion, come
from **clangd**, a language server built from the same Clang that compiles your code. To
analyze a file the way the build does, clangd must compile it, and to compile it correctly it
needs the file's exact flags: its include paths, its `-std`, its defines. A one-file program
needs none of this, but a real project's flags differ per file and live in a Makefile or
CMake, where clangd cannot read them. The agreed solution is a **compilation database**: a
file named `compile_commands.json` listing, for every source, the command the build used to
compile it. clangd reads it and analyzes each file with the build's own flags.

## What clangd does without one

In a project with no database, clangd cannot know your flags, so it guesses. Ask it to check a
file and it says so:

```console
$ clangd --check=main.c
I[14:55:55.829] Failed to find compilation database for /home/learner/cap/mk1/main.c
I[14:55:55.829] Generic fallback command is: [/home/learner/cap/mk1] /usr/lib/llvm-21/bin/clang -resource-dir=/usr/lib/llvm-21/lib/clang/21 -- /home/learner/cap/mk1/main.c
```

The **fallback command** is a bare `clang` with none of your flags: no `-std=c23`, no library
include paths, no defines. Analysis under those flags can flag code the real build accepts, or
miss an error the real flags would surface, which is why "clangd shows a red squiggle the
compiler never complains about" almost always means a missing database.

## Generate one with Bear over Make

**Bear** (short for Build EAR) runs your build and records every compile command it sees,
without you changing the Makefile. You prefix the normal build with `bear --`:

```console
$ bear -- make
gcc -std=c23 -Wall -Wextra -c main.c -o main.o
gcc -std=c23 -Wall -Wextra -c metrics.c -o metrics.o
gcc main.o metrics.o -o app
```

Make built as usual; Bear watched and wrote `compile_commands.json`. Each entry is one
compile, with the exact arguments, the directory it ran in, and the file:

```console
$ cat compile_commands.json
[
  {
    "arguments": [
      "/usr/bin/gcc",
      "-std=c23",
      "-Wall",
      "-Wextra",
      "-c",
      "-o",
      "main.o",
      "main.c"
    ],
    "directory": "/home/learner/cap/mk1",
    "file": "/home/learner/cap/mk1/main.c",
    "output": "/home/learner/cap/mk1/main.o"
  },
  ...
]
```

There is one object-producing command per source; the link step is not a compile, so it is not
listed. With this file beside the sources, clangd loads it instead of guessing:

```console
$ clangd --check=main.c
I[14:55:56.026] Loaded compilation database from /home/learner/cap/mk1/compile_commands.json
```

Now every file is analyzed with the flags it is actually built with.

## Export one from CMake

CMake can write the database itself, no wrapper needed: set
`CMAKE_EXPORT_COMPILE_COMMANDS` at configure time and it drops `compile_commands.json` into the
build directory:

```console
$ cmake -S . -B build -DCMAKE_EXPORT_COMPILE_COMMANDS=ON
$ head -8 build/compile_commands.json
[
{
  "directory": "/home/learner/cap/cm/build",
  "command": "/usr/bin/cc  -I/home/learner/cap/cm -std=gnu2x -o CMakeFiles/metrics.dir/metrics.c.o -c /home/learner/cap/cm/metrics.c",
  "file": "/home/learner/cap/cm/metrics.c",
  "output": "CMakeFiles/metrics.dir/metrics.c.o"
}
```

The format is the same specification clangd reads, here with a single `command` string rather
than Bear's argument array (both are allowed). Notice the include path CMake added,
`-I/home/learner/cap/cm`: this is exactly the flag clangd would have missed on its own. Because
the file lands in `build/`, point clangd at it with a symlink at the project root, so it finds
it where it looks:

```console
$ ln -sf build/compile_commands.json compile_commands.json
```

Whichever tool you build with, the database is the one file that makes your editor agree with
your compiler. Generate it once per project and regenerate it when the build's flags change;
many setups do it on every configure or build so it never drifts.

```quiz
id: why-database
question: "Why does clangd need compile_commands.json, when it already contains a full Clang?"
options:
  - text: "It has the compiler but not your flags; the database supplies each file's real include paths, `-std` and defines so analysis matches the build."
    correct: true
    why: clangd can compile, but only the database tells it the per-file flags the build uses.
  - text: Because clangd cannot parse C without it.
    why: clangd parses C fine; without the database it just uses guessed fallback flags.
  - text: The database contains the compiled binary clangd runs.
    why: It lists compile commands, not binaries; clangd uses its own Clang.
  - text: It tells clangd which files to ignore.
    why: It records how to compile each file, not which to skip.
explain: "clangd is the compiler watching your file. The one thing it cannot guess is your build flags, and that is what the database provides."
```

```quiz
id: bear-vs-cmake
question: "Your project builds with a Makefile and you want compile_commands.json. What is the direct way, and what does it require you to change?"
options:
  - text: "Run `bear -- make`; it records the commands with no change to the Makefile."
    correct: true
    why: Bear wraps the existing build and observes the compiles, leaving the Makefile untouched.
  - text: "Rewrite the project in CMake, the only tool that can emit the database."
    why: CMake can emit it, but Bear produces the same file from a Make build with no rewrite.
  - text: "Add a rule to the Makefile that prints the database by hand."
    why: Bear generates it automatically by watching the real build; hand-maintaining it is unnecessary and error-prone.
  - text: "Pass `-MJ` to clangd so it writes the file."
    why: clangd reads the database; it does not generate it from the build.
explain: "Bear observes a normal build and writes the database, so a Make project gets one without being changed or ported."
```

## Generate a compilation database

```task
id: gen-compile-commands
title: Produce compile_commands.json for the project
goal: |
  In `~/lab/build-systems/compile-commands`, the metrics project and a working Makefile are
  written, but there is no compilation database, so clangd would analyze the files with
  guessed flags. Generate `compile_commands.json` by running the build under `bear`.

  After you are done, the project directory must hold a `compile_commands.json` that records
  the real compile of each source, including the `-std=c23` flag the Makefile uses.

  One check confirms the database has an entry per source; the other confirms it captured the
  real compiler flags, not a bare guess.
hints:
  - "Prefix the normal build: `bear -- make`. Bear watches it and writes the file."
  - "If a stale build is up to date, `make clean` first so Bear sees the compiles."
  - "The file appears in the current directory; check it with `cat compile_commands.json`."
folder: /home/learner/lab/build-systems/compile-commands
setup: |
  @include shared/metrics.sh
  metrics_src /home/learner/lab/build-systems/compile-commands
  D=/home/learner/lab/build-systems/compile-commands
  [ -f "$D/Makefile" ] || cat > "$D/Makefile" <<'MK'
  CC = gcc
  CFLAGS = -std=c23 -Wall -Wextra
  OBJ = main.o metrics.o

  app: $(OBJ)
  	$(CC) $^ -o $@

  %.o: %.c
  	$(CC) $(CFLAGS) -c $< -o $@

  clean:
  	rm -f app $(OBJ)
  MK
checks:
  - name: the database has one entry per source
    run: |
      cd /home/learner/lab/build-systems/compile-commands || exit 1
      grep -c '"file"' compile_commands.json 2>/dev/null
    expect: "2"
  - name: the database captured the real -std=c23 flag
    run: |
      cd /home/learner/lab/build-systems/compile-commands || exit 1
      grep -q 'std=c23' compile_commands.json && echo yes
    expect: yes
solution: |
  cd /home/learner/lab/build-systems/compile-commands
  make clean
  bear -- make
  cat compile_commands.json
```

````mistakes
Bear records only the compiles it actually sees, so running it over an up-to-date build gives
you an empty or missing database:

```console
$ make
make: 'app' is up to date.
$ bear -- make
make: 'app' is up to date.
$ cat compile_commands.json
[]
```

Make did nothing, so Bear saw no compile commands and wrote an empty list. clangd then falls
back to guessed flags as if there were no database at all. Run `make clean` first, or
`bear -- make -B` to force a full rebuild, so Bear observes every compile. The same trap hits
any wrapper that learns from a running build: it can only record work that is allowed to
happen.
````
