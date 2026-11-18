---
id: make-basics
title: Make
summary: "A Makefile records which files a build output depends on, so Make rebuilds only what a change can affect. Write targets, prerequisites and recipes, and watch a second build do nothing."
minutes: 14
objectives:
  - Write a Makefile with targets, prerequisites and tab-indented recipes
  - Explain when Make rebuilds a target and when it leaves it alone
  - Split compilation into per-object rules so an edit rebuilds only what it touches
sources:
  - title: "GNU Make manual: An Introduction to Makefiles"
    url: https://www.gnu.org/software/make/manual/html_node/Introduction.html
  - title: "GNU Make manual: Rule Syntax"
    url: https://www.gnu.org/software/make/manual/html_node/Rule-Syntax.html
  - title: "GNU Make manual: How Make Processes a Makefile"
    url: https://www.gnu.org/software/make/manual/html_node/How-Make-Works.html
resources:
  - title: "make(1)"
    url: https://man7.org/linux/man-pages/man1/make.1.html
    kind: reference
    note: The command-line flags, including -n to see what Make would do without doing it.
---

By now you have been typing the compile command by hand: `gcc -std=c23 -Wall -Wextra
main.c metrics.c -o app`. For two files that is fine. For twenty it is slow, and worse,
it recompiles every file every time even when you changed one line in one of them. A C
project of any size needs a tool that knows what depends on what and does the least work
that a change requires. That tool is **Make**: it reads a file of rules and rebuilds a
target only when something it is built from is newer than it.

The project for this module is a small metrics library: `metrics.c` computes the mean and
max of a list of latencies, behind `metrics.h`, and `main.c` prints them.

```c
#include <stdio.h>
#include "metrics.h"

int main(void) {
    int latency[] = { 12, 45, 9, 30, 18 };
    size_t n = sizeof latency / sizeof latency[0];
    printf("mean %.1f\n", metrics_mean(latency, n));
    printf("max %d\n", metrics_max(latency, n));
    return 0;
}
```

## A rule is a target, its prerequisites and a recipe

Make reads a file called `Makefile` in the current directory. Its unit is a **rule**: a
target, the prerequisites it is built from, and a recipe to build it.

```text
target: prerequisite1 prerequisite2
<TAB>recipe line
<TAB>recipe line
```

The first line names the **target** (the file the rule produces) and, after the colon, its
**prerequisites** (the files it is built from). Each **recipe** line, which must begin with
a real tab character, is a shell command Make runs to make the target from its
prerequisites. Make rebuilds a target when it does not exist, or when any prerequisite is
newer than it. That one timestamp rule is the whole idea.

Here is a Makefile for the metrics project. It builds `app` from two object files, and each
object from its source:

```makefile
CC = gcc
CFLAGS = -std=c23 -Wall -Wextra

app: main.o metrics.o
	$(CC) main.o metrics.o -o app

main.o: main.c metrics.h
	$(CC) $(CFLAGS) -c main.c -o main.o

metrics.o: metrics.c metrics.h
	$(CC) $(CFLAGS) -c metrics.c -o metrics.o

clean:
	rm -f app main.o metrics.o
```

`CC` and `CFLAGS` are **variables**: `$(CC)` expands to `gcc` wherever it appears, so the
compiler and its flags are written once. The rest is three real rules and one, `clean`,
that builds no file and just runs a command.

## The first build

Run `make` with no argument and it builds the first target in the file, `app`. To build it,
Make sees that `app` needs `main.o` and `metrics.o`, neither of which exists, so it runs
their rules first, then the recipe for `app`:

```console
$ make
gcc -std=c23 -Wall -Wextra -c main.c -o main.o
gcc -std=c23 -Wall -Wextra -c metrics.c -o metrics.o
gcc main.o metrics.o -o app
$ ./app
mean 22.8
max 45
```

Make printed each recipe line as it ran it, in dependency order: the two objects, then the
link. You did not list the order; Make worked it out from the prerequisites.

## The second build does nothing

Run `make` again, without changing a file, and it does nothing at all:

```console
$ make
make: 'app' is up to date.
```

`app` exists and is newer than `main.o` and `metrics.o`, which are newer than their sources,
so no rule has work to do. This is the payoff: Make did the whole dependency check and
decided every target was current. On a large project that check is near instant, and a
no-op build stays a no-op.

## Change one file, rebuild one object

Now edit a single source. `touch` updates a file's modification time without changing its
contents, which is enough to make Make think it changed:

```console
$ touch metrics.c
$ make
gcc -std=c23 -Wall -Wextra -c metrics.c -o metrics.o
gcc main.o metrics.o -o app
```

Only `metrics.o` was rebuilt, because only `metrics.c` is newer than it. `main.o` was left
exactly as it was: nothing it depends on changed. Then `app` was relinked, because one of
its prerequisites, `metrics.o`, is now newer. `main.c` was never recompiled. That is why the
build is split into per-object rules: the smaller the pieces, the less a one-line edit forces
Make to redo.

The header is a prerequisite of both objects for a reason. Edit `metrics.h`, the shared
interface, and both objects must be recompiled, because both include it:

```console
$ touch metrics.h
$ make
gcc -std=c23 -Wall -Wextra -c main.c -o main.o
gcc -std=c23 -Wall -Wextra -c metrics.c -o metrics.o
gcc main.o metrics.o -o app
```

If you had left `metrics.h` out of the prerequisite lists, Make would not have rebuilt
anything after that edit, and `app` would run with stale object code compiled against the old
header. Listing header prerequisites by hand is error-prone, and the next lesson has the
compiler generate them for you. For now the lesson is the mechanism: Make compares
timestamps against the prerequisites you declare.

```quiz
id: when-rebuild
question: "A target `app` was built from `main.o` and `metrics.o`. You run `make` twice with no edits in between. What does the second run do?"
options:
  - text: "Nothing; it prints `'app' is up to date` because no prerequisite is newer than `app`."
    correct: true
    why: Make rebuilds a target only when it is missing or a prerequisite is newer; neither holds here.
  - text: It relinks `app` but recompiles nothing, since the objects are current.
    why: "`app` is newer than both objects, so its recipe does not run either."
  - text: It recompiles everything, because `make` always runs every recipe.
    why: Make runs a recipe only when the timestamp check says the target is out of date.
  - text: It fails, because the targets already exist.
    why: An existing, up-to-date target is the normal case; Make reports it is current and stops.
explain: "Make is driven by timestamps. With nothing newer than `app`, every rule is up to date and no recipe runs."
```

```quiz
id: touch-one-source
question: "With the per-object Makefile above, you `touch metrics.c` and run `make`. Which recipes run?"
options:
  - text: "`metrics.c` is recompiled to `metrics.o`, then `app` is relinked; `main.c` is not touched."
    correct: true
    why: Only `metrics.o` has a newer prerequisite, and relinking `app` follows from `metrics.o` changing.
  - text: Both `main.c` and `metrics.c` are recompiled, then `app` is relinked.
    why: "`main.o` has no newer prerequisite, so its rule does not run."
  - text: Only `metrics.o` is rebuilt; `app` keeps its old code.
    why: "`metrics.o` is now newer than `app`, so `app` is relinked too."
  - text: Nothing, because `metrics.o` already exists.
    why: "`metrics.c` is now newer than `metrics.o`, so the object is out of date and rebuilds."
explain: "A change flows only as far as its prerequisites reach: `metrics.c` to `metrics.o` to `app`, and no further."
```

## Write a Makefile

```task
id: write-makefile
title: Build the metrics project with Make
goal: |
  In `~/lab/build-systems/make-basics`, the three source files `metrics.h`, `metrics.c`
  and `main.c` are written, but there is no Makefile. Write one that builds an executable
  called `app`:

  - Compile `main.c` to `main.o` and `metrics.c` to `metrics.o`, each with its own rule
    that lists `metrics.h` as a prerequisite.
  - Link the two objects into `app`.

  Running `make` then `./app` must print exactly:

  ```
  mean 22.8
  max 45
  ```

  One check builds with `make` and runs the program; the other edits `metrics.c` and
  confirms your build recompiles only `metrics.o`, not `main.o`.
hints:
  - "Each recipe line must start with a real tab, not spaces, or Make says `missing separator`."
  - "A rule is `target: prerequisites`, then a tab and the command: `main.o: main.c metrics.h`."
  - "Compile without linking using `-c`, and link the objects in a separate rule for `app`."
folder: /home/learner/lab/build-systems/make-basics
setup: |
  @include shared/metrics.sh
  metrics_src /home/learner/lab/build-systems/make-basics
checks:
  - name: make builds app and it prints the metrics
    run: |
      cd /home/learner/lab/build-systems/make-basics || exit 1
      make -s >/dev/null 2>&1 || exit 1
      ./app
    expect: |-
      mean 22.8
      max 45
  - name: editing metrics.c recompiles metrics.o but not main.c
    run: |
      cd /home/learner/lab/build-systems/make-basics || exit 1
      make -s >/dev/null 2>&1 || exit 1
      touch metrics.c
      out=$(make 2>&1) || exit 1
      printf '%s\n' "$out" | grep -c 'main\.c'
    expect: "0"
solution: |
  cd /home/learner/lab/build-systems/make-basics
  cat > Makefile <<'MK'
  CC = gcc
  CFLAGS = -std=c23 -Wall -Wextra

  app: main.o metrics.o
  	$(CC) main.o metrics.o -o app

  main.o: main.c metrics.h
  	$(CC) $(CFLAGS) -c main.c -o main.o

  metrics.o: metrics.c metrics.h
  	$(CC) $(CFLAGS) -c metrics.c -o metrics.o

  clean:
  	rm -f app main.o metrics.o
  MK
  make
  ./app
```

````mistakes
Make's own first error is almost always about whitespace. Every recipe line must start with
a real tab. Indent one with spaces and you get:

```console
$ make
Makefile:2: *** missing separator.  Stop.
```

Your editor may insert spaces when you press Tab; configure it to keep a literal tab in
Makefiles, or the build will not run. The other common message names a prerequisite Make
cannot build:

```console
$ make
make: *** No rule to make target 'widget.o', needed by 'app'.  Stop.
```

A target lists `widget.o` as a prerequisite, but no rule and no file provides it: a typo in a
name, or a source you forgot to add. Make tells you both the missing piece and the target
that needed it.
````
