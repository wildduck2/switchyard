---
id: building-and-shipping
title: "Building and shipping"
summary: "Package the finished library as a static archive and a shared object, give it a Makefile that builds both and a README that documents it, and run the whole test suite against the result."
minutes: 18
objectives:
  - Build the library as a static archive with ar and a shared object with -fPIC and -shared
  - Write a Makefile that builds both libraries and a demo linked against the archive
  - Ship a README and confirm the packaged library passes the full suite
sources:
  - title: "ar(1)"
    url: https://man7.org/linux/man-pages/man1/ar.1.html
  - title: "GCC: Options for linking"
    url: https://gcc.gnu.org/onlinedocs/gcc/Link-Options.html
  - title: "GNU make: an introduction"
    url: https://www.gnu.org/software/make/manual/make.html
resources:
  - title: "ld.so(8): the dynamic loader"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
    kind: reference
    note: How a shared library is found at run time, and why a fresh build cannot find a sibling .so.
---

The five containers are written, tested and clean under the sanitizers. What is left is the
difference between a folder of source files and a *library* another program can use, a single
file to link against, a build that produces it, and a page that says what it is. This lesson
packages the project both ways C offers, a static archive and a shared object, writes a
`Makefile` so that a build is one command, adds a `README`, and runs the whole suite one last
time against the packaged result.

## Two ways to ship the same code

A library bundles the compiled units under one name. C has two kinds, and the difference is
when the code joins the program that uses it. A *static library* is an archive of object files,
built with `ar`. The linker copies the parts a program needs straight into its executable, so
the program carries its own copy and depends on nothing at run time. A *shared library* stays a
separate `.so` file that the loader finds when the program starts, so one copy on disk serves
many programs, at the cost of having to be found at run time. By hand, in the project folder,
each needs its own set of objects:

```console
$ cd ~/lab/project-containers/containers
$ for f in containers vec sb map arena list; do gcc -std=c23 -Wall -Wextra -O2 -c $f.c -o $f.o; done
$ ar rcs libcontainers.a containers.o vec.o sb.o map.o arena.o list.o
$ for f in containers vec sb map arena list; do gcc -std=c23 -Wall -Wextra -O2 -fPIC -c $f.c -o $f.pic.o; done
$ gcc -shared -o libcontainers.so containers.pic.o vec.pic.o sb.pic.o map.pic.o arena.pic.o list.pic.o
$ file libcontainers.so
libcontainers.so: ELF 64-bit LSB shared object, ARM aarch64, version 1 (SYSV), dynamically linked, BuildID[sha1]=f199d8379f8dfd2dc3f0d79f246a8a79cf4d3061, not stripped
```

This run is from an Arm64 machine, and on x86-64 the line says `x86-64` instead. The shared
object's units are compiled with `-fPIC`, *position-independent code*, machine code that works
wherever the loader places it in memory, and that lets a symbol be replaced by another module's
definition at load time. A shared library needs both, because it has no fixed address and
lives among other modules. The archive's objects end up inside one executable, and Ubuntu's GCC
already compiles them with `-fPIE`, its default, which is position independence for code that
stays in the program it was linked into. Both libraries expose exactly the public names and no
more, because every helper inside the sources, such as `fnv1a`, `vec_grow` and
`arena_add_block`, is `static` and never leaves its own file:

```console
$ nm -D --defined-only libcontainers.so | grep ' T ' | wc -l
28
```

`nm -D` lists the dynamic symbol table, and `T` marks a function defined in the library's code.
That is twenty-eight exported functions, one per function declared in the header, and not one
internal helper among them. That clean surface comes from the design choices of the first
lesson, prefix the public names and hide everything else.

## A Makefile, so the build is one command

Typing those commands by hand does not scale. A *Makefile* records how each file is built and
what it depends on, so `make` rebuilds only what changed. This one builds the archive, the
shared object and a `demo` program linked against the archive, and its `clean` target removes
everything it builds:

```makefile
CC = gcc
CFLAGS = -std=c23 -Wall -Wextra -O2
SRC = containers.c vec.c sb.c map.c arena.c list.c
OBJ = $(SRC:.c=.o)
PIC = $(SRC:.c=.pic.o)

all: libcontainers.a libcontainers.so demo

libcontainers.a: $(OBJ)
	ar rcs $@ $(OBJ)

libcontainers.so: $(PIC)
	$(CC) -shared -o $@ $(PIC)

%.o: %.c containers.h
	$(CC) $(CFLAGS) -c $< -o $@

%.pic.o: %.c containers.h
	$(CC) $(CFLAGS) -fPIC -c $< -o $@

demo: main.c libcontainers.a
	$(CC) $(CFLAGS) main.c libcontainers.a -o $@

clean:
	rm -f $(OBJ) $(PIC) libcontainers.a libcontainers.so demo

.PHONY: all clean
```

`$@` in a recipe is the target's name, and `$<` is the first prerequisite, the `.c` file. The
`demo` target names `libcontainers.a` directly on the link line, so the demo links statically.
The library's code is copied in, and the program needs no `.so` at run time. `.PHONY` tells
`make` that `all` and `clean` are not files. Clear away the hand-built files, then build it and
run the packaged library end to end:

```console
$ make clean
rm -f containers.o vec.o sb.o map.o arena.o list.o containers.pic.o vec.pic.o sb.pic.o map.pic.o arena.pic.o list.pic.o libcontainers.a libcontainers.so demo
$ make
gcc -std=c23 -Wall -Wextra -O2 -c containers.c -o containers.o
gcc -std=c23 -Wall -Wextra -O2 -c vec.c -o vec.o
gcc -std=c23 -Wall -Wextra -O2 -c sb.c -o sb.o
gcc -std=c23 -Wall -Wextra -O2 -c map.c -o map.o
gcc -std=c23 -Wall -Wextra -O2 -c arena.c -o arena.o
gcc -std=c23 -Wall -Wextra -O2 -c list.c -o list.o
ar rcs libcontainers.a containers.o vec.o sb.o map.o arena.o list.o
gcc -std=c23 -Wall -Wextra -O2 -fPIC -c containers.c -o containers.pic.o
gcc -std=c23 -Wall -Wextra -O2 -fPIC -c vec.c -o vec.pic.o
gcc -std=c23 -Wall -Wextra -O2 -fPIC -c sb.c -o sb.pic.o
gcc -std=c23 -Wall -Wextra -O2 -fPIC -c map.c -o map.pic.o
gcc -std=c23 -Wall -Wextra -O2 -fPIC -c arena.c -o arena.pic.o
gcc -std=c23 -Wall -Wextra -O2 -fPIC -c list.c -o list.pic.o
gcc -shared -o libcontainers.so containers.pic.o vec.pic.o sb.pic.o map.pic.o arena.pic.o list.pic.o
gcc -std=c23 -Wall -Wextra -O2 main.c libcontainers.a -o demo
$ ./demo
containers 0.1
vec: len=5 sum=15
sb: [GET /index.html] len=15
map: len=2 get=4
arena: hi 99
list: build test ship
```

`make` prints each command before it runs it, in the order the `all` target's prerequisites
need them. The demo is the `main.c` from the first lesson, and every container ran, from a
single archive linked into one program. The same `make` built `libcontainers.so` alongside it,
ready for a program that prefers to link dynamically. Run `make` again, and it finds nothing
newer than its targets and builds nothing.

```quiz
id: static-vs-shared
question: What is the difference between linking against the static archive and the shared object?
options:
  - text: The static archive's code is copied into the executable at link time, and the shared object stays a separate file the loader finds at run time.
    correct: true
    why: That is the defining difference. A static library joins the program when it is linked, and a shared one when it is loaded.
  - text: The static archive runs faster because it is compiled with more optimization.
    why: Both are built from the same sources at the same optimization. The difference is when the code joins the program.
  - text: The shared object contains source code and the archive contains machine code.
    why: Both contain compiled machine code, and neither ships source.
  - text: Only the shared object can be linked into a program.
    why: Both can be linked. The archive is copied in, and the shared object is referenced and loaded at run time.
explain: "A static archive is copied into the executable at link time, so the program is self-contained. A shared object stays separate and is found by the loader at run time."
```

```quiz
id: why-fpic
question: Why are the objects for `libcontainers.so` compiled with `-fPIC`, while the archive's objects are not?
options:
  - text: A shared library is loaded at an address chosen at run time among other modules, so its code must be fully position-independent, while archive objects end up inside one executable, where the default `-fPIE` is enough.
    correct: true
    why: "`-fPIC` code works at any load address and lets other modules override its symbols. An archive's code stays in the program it is linked into."
  - text: "`-fPIC` makes the code smaller, which only matters for shared libraries."
    why: Position independence is about where the code can be loaded, not its size.
  - text: Without `-fPIC` the archive would fail to build.
    why: The archive builds fine without it. `-fPIC` is what the shared object needs.
  - text: "`-fPIC` enables the `-shared` flag."
    why: "`-shared` builds the library regardless, and `-fPIC` is what makes the resulting code fit a shared library."
explain: "A shared object can be mapped at any address next to other modules, so its code is compiled `-fPIC`. Archive objects end up inside one executable, which Ubuntu's GCC already builds position-independent with its default `-fPIE`."
```

## Ship it

```task
id: ship-the-library
title: Build both libraries, add a Makefile and a README
goal: |
  In `~/lab/project-containers/containers`, every container is implemented, but there is no
  build file and no documentation. Package the library.

  - Write a `Makefile` whose `all` target builds `libcontainers.a` with `ar`, `libcontainers.so`
    compiled `-fPIC` and linked `-shared`, and a `demo` program that links `main.c` against the
    static archive.
  - Write a `README.md` that says what the library is and how to build it, mentioning
    `libcontainers` and `make`.

  The checks run `make`, confirm both libraries appear, run the archive-linked `demo`, check the
  shared object exports the public API, and confirm the README is present.
hints:
  - "Write `libcontainers.a: $(OBJ)` and then a recipe line `ar rcs $@ $(OBJ)`, and remember that the recipe must start with a tab."
  - "Compile the shared object's units with `-fPIC` into `.pic.o`, then link them with `gcc -shared`."
  - "The `demo` target names `libcontainers.a` on the link line so that it links statically, as in `$(CC) $(CFLAGS) main.c libcontainers.a -o demo`."
folder: /home/learner/lab/project-containers/containers
setup: |
  @include shared/ship.sh
  prepare_ship
checks:
  - name: make builds both the static and shared libraries
    run: |
      cd /home/learner/lab/project-containers/containers
      make >/dev/null 2>&1
      ls libcontainers.a libcontainers.so 2>/dev/null | wc -l
    expect: "2"
  - name: a demo links against the static archive and runs the whole library
    run: |
      cd /home/learner/lab/project-containers/containers
      make demo >/dev/null 2>&1 && ./demo | sed -n '1p;6p'
    expect: |-
      containers 0.1
      list: build test ship
  - name: the shared object exports exactly the public API
    run: |
      cd /home/learner/lab/project-containers/containers
      make libcontainers.so >/dev/null 2>&1
      nm -D --defined-only libcontainers.so 2>/dev/null | grep -cE ' T (containers|vec|sb|map|arena|list)_'
    expect: "28"
  - name: a README documents the library and its build
    run: |
      cd /home/learner/lab/project-containers/containers
      test -f README.md && grep -qi libcontainers README.md && grep -qi make README.md && echo documented
    expect: documented
solution: |
  cd /home/learner/lab/project-containers/containers
  cat > Makefile <<'MK'
  CC = gcc
  CFLAGS = -std=c23 -Wall -Wextra -O2
  SRC = containers.c vec.c sb.c map.c arena.c list.c
  OBJ = $(SRC:.c=.o)
  PIC = $(SRC:.c=.pic.o)

  all: libcontainers.a libcontainers.so demo

  libcontainers.a: $(OBJ)
  	ar rcs $@ $(OBJ)

  libcontainers.so: $(PIC)
  	$(CC) -shared -o $@ $(PIC)

  %.o: %.c containers.h
  	$(CC) $(CFLAGS) -c $< -o $@

  %.pic.o: %.c containers.h
  	$(CC) $(CFLAGS) -fPIC -c $< -o $@

  demo: main.c libcontainers.a
  	$(CC) $(CFLAGS) main.c libcontainers.a -o $@

  clean:
  	rm -f $(OBJ) $(PIC) libcontainers.a libcontainers.so demo

  .PHONY: all clean
  MK
  cat > README.md <<'MD'
  # containers

  A small, tested, sanitizer-clean container library in C23: a growable vector, a string
  builder, an open-addressing hash map, a growable arena allocator, and an intrusive list.
  Everything is declared in the single public header `containers.h`, and every name is
  prefixed by its container (`vec_`, `sb_`, `map_`, `arena_`, `list_`).

  ## Building

  Run `make` to build both libraries and the demo:

  - `libcontainers.a` -- a static archive to link into a program.
  - `libcontainers.so` -- a shared object to load at run time.
  - `demo` -- the program in `main.c`, linked against the static archive.

  Link your own program against the archive with:

      gcc -std=c23 your.c libcontainers.a -o your

  `make clean` removes the build products.
  MD
  make
  ./demo
```

````mistakes
Link a program against the shared object and run it straight away, and it fails before `main`
even starts. `-L.` tells the linker to search the current directory, and `-lcontainers` asks for
`libcontainers.so`:

```console
$ gcc -std=c23 main.c -L. -lcontainers -o app
$ ./app
./app: error while loading shared libraries: libcontainers.so: cannot open shared object file: No such file or directory
```

This is not a build error, because the build succeeded. It is the *loader* at run time, unable
to find `libcontainers.so`, because a shared library is located by the loader's search path,
not by the directory the program happens to sit in. `ldd ./app` shows the same thing as
`libcontainers.so => not found`. That is exactly the run-time cost a shared library trades for
its one-copy-on-disk benefit, and it is why this project's `demo` links against the static
archive instead. The archive's code is copied in, so the program depends on no `.so` and runs
anywhere. A shared library is made findable with an rpath, `-Wl,-rpath`, or with
`LD_LIBRARY_PATH`, which the libraries lesson in [[program-structure-and-linkage]] covers.
````
