---
id: make-in-depth
title: Make in depth
summary: "One pattern rule replaces every per-file compile rule, automatic variables stop you repeating names, the compiler writes your header dependencies, and -j builds independent targets at once."
minutes: 16
objectives:
  - Replace per-file rules with one pattern rule and automatic variables
  - Have the compiler generate header dependencies with -MMD and include them
  - Build independent targets in parallel with -jN
sources:
  - title: "GNU Make manual: Pattern Rules"
    url: https://www.gnu.org/software/make/manual/html_node/Pattern-Rules.html
  - title: "GNU Make manual: Automatic Variables"
    url: https://www.gnu.org/software/make/manual/html_node/Automatic-Variables.html
  - title: "GNU Make manual: Parallel Execution"
    url: https://www.gnu.org/software/make/manual/html_node/Parallel.html
resources:
  - title: "GCC: Preprocessor Options (-MMD, -MP)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Preprocessor-Options.html
    kind: reference
    note: What the dependency-generation flags write, and why -MP guards against a deleted header.
---

The last lesson's Makefile had a rule for every object, and each one repeated the same
shape, compiling this `.c`, with these flags, into that `.o`. Twenty files means twenty
nearly identical rules, and the header prerequisites were typed by hand, so a forgotten one
leaves stale objects linked into your program. This lesson removes both chores. One rule
compiles any object, the compiler writes the header dependencies itself, and a flag runs
independent compiles at the same time.

## One pattern rule for every object

A *pattern rule* has a `%` in its target and prerequisites, a wildcard that stands for the
same stem in both. The rule `%.o: %.c` says that to build any `.o`, Make starts from the
`.c` with the same name. Inside the recipe you cannot write the filenames, because the rule
does not know them until it fires, so you use *automatic variables*, short names Make sets
for each use of a rule. These three are the ones that matter:

```text
$@   the target being built        (metrics.o)
$<   the first prerequisite         (metrics.c)
$^   all prerequisites, deduplicated (metrics.c metrics.h)
```

With those, the whole compile step is one rule:

```makefile
%.o: %.c
	$(CC) $(CFLAGS) -c $< -o $@
```

`$<` is the source to compile, and `$@` is the object to write. The same two lines build
`main.o` from `main.c` and `metrics.o` from `metrics.c`. The link rule uses `$^` to pass
every object without naming them:

```makefile
app: main.o metrics.o
	$(CC) $^ -o $@
```

## Let the compiler write the header dependencies

A pattern rule `%.o: %.c` lists only the source and no headers. So how does Make know to
rebuild `main.o` when `metrics.h` changes? You could add the headers back by hand, but the
compiler already knows exactly which headers a file included. The flag `-MMD` tells GCC to
write them, during the normal compile, into a `.d` file next to the object. It leaves out
system headers such as `<stdio.h>`, which `-MD` would include:

```makefile
CFLAGS = -std=c23 -Wall -Wextra -MMD -MP
```

After a build, `main.d` holds a Make rule the compiler generated:

```console
$ cat main.d
main.o: main.c metrics.h
metrics.h:
```

That first line is exactly the prerequisite list you wrote by hand last lesson, except that
the compiler found it. The second line, an empty rule for `metrics.h`, comes from `-MP`. It
keeps the build working after you delete a header, instead of failing with "No rule to make
target 'metrics.h'". To make Make read these files, include them:

```makefile
-include $(OBJ:.o=.d)
```

`$(OBJ:.o=.d)` is a *substitution reference*. It takes the object list and swaps each `.o`
for `.d`, giving the dependency files. The leading `-` on `-include` means include these if
they exist and say nothing if they do not, which is right on the first build, before any
`.d` has been written.

Here is the whole `Makefile`, shorter than the version with a rule per file and with no
header prerequisites typed by hand:

```makefile
CC = gcc
CFLAGS = -std=c23 -Wall -Wextra -MMD -MP
OBJ = main.o metrics.o

app: $(OBJ)
	$(CC) $^ -o $@

%.o: %.c
	$(CC) $(CFLAGS) -c $< -o $@

clean:
	rm -f app $(OBJ) $(OBJ:.o=.d)

-include $(OBJ:.o=.d)
```

Build it once, then edit the shared header. Make reads the generated `.d` files and rebuilds
both objects, because both included `metrics.h`:

```console
$ make
gcc -std=c23 -Wall -Wextra -MMD -MP -c main.c -o main.o
gcc -std=c23 -Wall -Wextra -MMD -MP -c metrics.c -o metrics.o
gcc main.o metrics.o -o app
$ touch metrics.h
$ make
gcc -std=c23 -Wall -Wextra -MMD -MP -c main.c -o main.o
gcc -std=c23 -Wall -Wextra -MMD -MP -c metrics.c -o metrics.o
gcc main.o metrics.o -o app
```

The header dependency works, and you never wrote it. This is the standard way a C Makefile
tracks headers. The compiler is the one thing that really knows what a file includes, so
you let it tell Make.

## Build in parallel

Compiling `main.c` and compiling `metrics.c` are independent, because neither needs the
other's output, so they can run at the same time. The flag `-jN` lets Make run up to `N`
recipes at once, as long as their dependencies allow it. Clean out the objects and build
four at a time:

```console
$ make clean
rm -f app main.o metrics.o main.d metrics.d
$ make -j4
gcc -std=c23 -Wall -Wextra -MMD -MP -c main.c -o main.o
gcc -std=c23 -Wall -Wextra -MMD -MP -c metrics.c -o metrics.o
gcc main.o metrics.o -o app
```

The two compiles ran together, and their lines can print in either order. Then the link
waited for both, because `app` depends on both objects. Make still obeys the graph of
prerequisites, and `-j` only lets it work on independent parts at once. On a project with
many sources and a machine with several cores, `make -j$(nproc)` is often several times
faster than a serial build, with no change to the Makefile, because the dependency graph
already says what may overlap. The one rule is that a correct parallel build needs correct
prerequisites. If two recipes share a file you did not declare, `-j` can run them in the
wrong order, and the bug appears only sometimes.

```quiz
id: automatic-vars
question: "In the rule `%.o: %.c` with recipe `$(CC) $(CFLAGS) -c $< -o $@`, building `metrics.o`, what are `$<` and `$@`?"
options:
  - text: "`$<` is `metrics.c`, the first prerequisite, and `$@` is `metrics.o`, the target."
    correct: true
    why: "`$<` is the first prerequisite and `$@` is the target of the rule being fired."
  - text: "`$<` is `metrics.o` and `$@` is `metrics.c`."
    why: "It is the other way round. `$@` is the target, and `$<` is the first prerequisite."
  - text: "`$<` is every prerequisite and `$@` is the first one."
    why: "`$^` is every prerequisite, and `$<` is only the first."
  - text: "Both expand to the stem `metrics`, without an extension."
    why: "The stem is `$*`, and `$<` and `$@` are full filenames with extensions."
explain: "`$@` names the target to write and `$<` names the source to compile, so one rule serves every object."
```

```quiz
id: mmd-header
question: "Your Makefile uses `-MMD -MP` and ends with `-include $(OBJ:.o=.d)`. You edit `metrics.h` and run `make`. What happens, and why?"
options:
  - text: "Every object that included `metrics.h` is recompiled, because the generated `.d` files list it as a prerequisite."
    correct: true
    why: "-MMD wrote `main.o: main.c metrics.h` into `main.d`, which the `-include` line pulls in."
  - text: "Nothing rebuilds, because a pattern rule `%.o: %.c` lists no header."
    why: "The header prerequisite comes from the included `.d` files, not from the pattern rule."
  - text: "The build fails, because `metrics.h` has no rule of its own."
    why: "-MP writes an empty rule for each header exactly so a changed or deleted header does not break the build."
  - text: "Only `metrics.c` is recompiled, never `main.c`."
    why: "Both files include `metrics.h`, so both `.d` files list it and both objects rebuild."
explain: "The compiler records each file's headers in a `.d`, and including those files gives Make the header dependencies automatically."
```

## Write the short Makefile

```task
id: pattern-makefile
title: A pattern rule with generated header dependencies
goal: |
  In `~/lab/build-systems/make-in-depth`, the three source files are written. Write a
  Makefile that builds `app` with the following.

  - One pattern rule `%.o: %.c` using the automatic variables `$<` and `$@`.
  - `-MMD -MP` in `CFLAGS` and an `-include` of the generated `.d` files, so that editing a
    header rebuilds the objects that include it.

  Running `make` then `./app` must print exactly:

  ```
  mean 22.8
  max 45
  ```

  One check builds and runs the program, and the other edits `metrics.h` and confirms that
  both objects recompile, which works only if the header dependencies are generated and
  included.
hints:
  - "Put `-MMD -MP` in `CFLAGS`, and the compiler then writes a `.d` beside each `.o`."
  - "Read the dependency files back with `-include $(OBJ:.o=.d)` on its own line."
  - "The pattern recipe is `$(CC) $(CFLAGS) -c $< -o $@`, with a leading tab."
folder: /home/learner/lab/build-systems/make-in-depth
setup: |
  @include shared/metrics.sh
  metrics_src /home/learner/lab/build-systems/make-in-depth
checks:
  - name: make builds app and it prints the metrics
    run: |
      cd /home/learner/lab/build-systems/make-in-depth || exit 1
      make -s >/dev/null 2>&1 || exit 1
      ./app
    expect: |-
      mean 22.8
      max 45
  - name: editing metrics.h recompiles both objects via generated deps
    run: |
      cd /home/learner/lab/build-systems/make-in-depth || exit 1
      make -s >/dev/null 2>&1 || exit 1
      touch metrics.h
      out=$(make 2>&1) || exit 1
      printf '%s\n' "$out" | grep -c -- '-c '
    expect: "2"
solution: |
  cd /home/learner/lab/build-systems/make-in-depth
  cat > Makefile <<'MK'
  CC = gcc
  CFLAGS = -std=c23 -Wall -Wextra -MMD -MP
  OBJ = main.o metrics.o

  app: $(OBJ)
  	$(CC) $^ -o $@

  %.o: %.c
  	$(CC) $(CFLAGS) -c $< -o $@

  clean:
  	rm -f app $(OBJ) $(OBJ:.o=.d)

  -include $(OBJ:.o=.d)
  MK
  make
  ./app
```

````mistakes
The subtle failure of a hand-written Makefile is a header dependency you forgot. Suppose you
wrote `%.o: %.c` with no `-MMD`, built the program, then changed a type in `metrics.h`. Make
sees no header in any prerequisite list, so it rebuilds nothing:

```console
$ touch metrics.h
$ make
make: 'app' is up to date.
```

The build is up to date and wrong. `app` still holds objects compiled against the old
header, and the next run may crash or print garbage. Nothing warns you, because from Make's
point of view every prerequisite is current. This is exactly the gap `-MMD` closes, and why
generated dependencies, not typed ones, are the norm. If a build ever behaves as though an
edit did not take effect, suspect a missing dependency before you suspect your code.
````
