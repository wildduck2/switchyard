---
id: static-linking
title: Static linking
summary: "A static archive is a bag of object files, and the linker pulls in only the members it needs, in the order you name them. See per-member granularity, the link-order trap, and a tiny linker script that gathers a custom section."
minutes: 17
objectives:
  - Build a static archive with ar and link against it with -L and -l
  - Explain that the linker pulls in whole object members, only those referenced, left to right
  - Read a tiny linker script that places a custom section and defines boundary symbols
sources:
  - title: "ar(1)"
    url: https://man7.org/linux/man-pages/man1/ar.1.html
  - title: "ld(1): the GNU linker"
    url: https://man7.org/linux/man-pages/man1/ld.1.html
  - title: "GCC: Options for Linking"
    url: https://gcc.gnu.org/onlinedocs/gcc/Link-Options.html
resources:
  - title: "LD: Linker Scripts"
    url: https://sourceware.org/binutils/docs/ld/Scripts.html
    kind: reference
    note: The full grammar behind the small SECTIONS script at the end of this lesson.
---

[[program-structure-and-linkage]] built a static library with `ar` and linked against
it. Here we look at what the linker does with an archive, because its rules surprise
people. It pulls in object files whole, it takes only the ones referenced, and it reads
the command line once, left to right. Those three facts explain both a useful property,
unused code stays out, and a classic failure, the right library in the wrong place.

The library is a statistics unit, deliberately split so each function is its own
object file. `stats.h` declares both:

```c
double stats_mean(const int *data, int n);
int stats_max(const int *data, int n);
```

`mean.c` defines one:

```c
#include "stats.h"
double stats_mean(const int *data, int n) {
    long sum = 0;
    for (int i = 0; i < n; i++) sum += data[i];
    return n ? (double)sum / n : 0.0;
}
```

`max.c` defines the other:

```c
#include "stats.h"
int stats_max(const int *data, int n) {
    int m = data[0];
    for (int i = 1; i < n; i++) if (data[i] > m) m = data[i];
    return m;
}
```

And `app.c` uses only the mean:

```c
#include <stdio.h>
#include "stats.h"
int main(void) {
    int latency[] = { 12, 45, 9, 30, 18 };
    printf("mean %.1f\n", stats_mean(latency, 5));
    return 0;
}
```

## An archive is its members

Compile each unit and pack both into an archive. An *archive*, a `.a` file, is a
container of object files with an index of the symbols inside:

```console
$ gcc -std=c23 -Wall -Wextra -c mean.c max.c
$ ar rcs libstats.a mean.o max.o
$ ar t libstats.a
mean.o
max.o
$ nm libstats.a

mean.o:
0000000000000000 T stats_mean

max.o:
0000000000000000 T stats_max
```

`ar rcs` replaces members, the `r`, creates the archive quietly, the `c`, and writes
the symbol index, the `s`, which the linker reads to know which member defines which
name. `ar t` lists the members, and `nm` shows each member still carries its own
symbols.

## The linker takes only what is referenced

Link `app.c`, which calls `stats_mean` but never `stats_max`:

```console
$ gcc -std=c23 -Wall -Wextra app.c -L. -lstats -o app
$ ./app
mean 22.8
```

Now ask which of the two functions ended up in the binary:

```console
$ nm app | grep -c stats_max
0
$ nm app | grep -c stats_mean
1
```

`stats_mean` is in, and `stats_max` is not. This is the rule. From an archive, the
linker pulls in only the members that resolve an undefined symbol, and it pulls each
one in whole. `app` referenced `stats_mean`, so `mean.o` came in, and nothing referenced
`stats_max`, so `max.o` was left on the shelf. That is why a program that links `libc.a`
statically does not carry all of libc, only the object files it reached. The
granularity is the object file: split your library into small units and unused ones
cost nothing.

## Order is left to right

The linker reads the command line once, in order, keeping a list of symbols still
undefined. When it meets an archive, it takes the members that satisfy symbols
outstanding at that moment. So a library has to come after the object that needs it.
Put it first and, when the linker sees it, nothing is undefined yet, so it takes
nothing, and the symbol goes unresolved:

```console
$ gcc -std=c23 -L. -lstats app.c -o app_bad
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccXeDNeo.o: in function `main':
app.c:(.text+0x4b): undefined reference to `stats_mean'
collect2: error: ld returned 1 exit status
```

Same files, same archive, and the only difference is that `-lstats` came before
`app.c`. The fix is to put libraries last, after the code that uses them, which is why
build systems place `-l` flags at the end of the link line.

## A tiny linker script

The linker runs a *linker script*, a text file that says which input sections go into
which output sections and where. Normally it uses a built-in default, which
`ld --verbose` prints, but you can add your own commands. Here is a small, real use, to
gather a custom section and mark its bounds, the trick a program uses to build a table
of plugins or commands at link time.

In `reg2.c`, each command drops a record into a section named `cmd_table`:

```c
#include <stdio.h>

struct cmd { const char *name; };
#define COMMAND(n) \
    static const struct cmd n##_cmd __attribute__((used, section("cmd_table"))) = { #n }

COMMAND(ping);
COMMAND(quit);

extern const struct cmd cmd_start[];   /* defined by the linker script */
extern const struct cmd cmd_stop[];

int main(void) {
    for (const struct cmd *c = cmd_start; c < cmd_stop; c++)
        printf("command: %s\n", c->name);
    return 0;
}
```

The script, `gather.ld`, collects every `cmd_table` input and wraps it with two symbols,
then splices itself into the default layout with `INSERT AFTER`:

```text
SECTIONS {
  cmd_table : {
    PROVIDE(cmd_start = .);   /* '.' is the current address */
    *(cmd_table)              /* all input cmd_table sections */
    PROVIDE(cmd_stop = .);
  }
} INSERT AFTER .rodata;
```

```console
$ gcc -std=c23 -Wall -Wextra reg2.c -Wl,-T,gather.ld -o reg2
$ ./reg2
command: ping
command: quit
$ readelf -S reg2 | grep cmd_table
  [17] cmd_table         PROGBITS         0000000000002020  00002020
$ nm reg2 | grep -E 'cmd_start|cmd_stop'
0000000000002020 D cmd_start
0000000000002030 D cmd_stop
```

The linker created the `cmd_table` section, gathered both records, and defined
`cmd_start` and `cmd_stop` at its edges, 16 bytes apart, two 8-byte pointers. `main`
walks between them without ever naming `ping` or `quit` directly, so new commands
register themselves by being linked in. This is how a lot of C software, test
registries and kernel init tables among it, wires itself together.

```quiz
id: archive-granularity
question: "`libstats.a` contains `mean.o` and `max.o`. A program calls only `stats_mean`. After linking, is `stats_max` in the executable?"
options:
  - text: No, because the linker pulls in only archive members that resolve a referenced symbol, and nothing referenced `stats_max`.
    correct: true
    why: Archive members come in whole and only on demand, so unreferenced ones are left out.
  - text: Yes, because linking an archive copies all of its members in.
    why: That is true of naming `.o` files directly, not of an archive, which is pulled from on demand.
  - text: Yes, but only its symbol table, not its code.
    why: A member is either pulled in whole or not at all, with no half state.
  - text: Only if the program is built with optimization.
    why: This is the linker's archive rule, independent of the optimizer.
explain: "The unit of static linking is the object file. Keep library functions in separate units and unused ones never enter the binary."
```

```quiz
id: link-order
question: "`gcc -L. -lstats app.c -o app` fails with `undefined reference to 'stats_mean'`, but `gcc app.c -L. -lstats -o app` works. Why does order matter?"
options:
  - text: The linker reads left to right and takes archive members only for symbols undefined so far, so with `-lstats` first, nothing is undefined yet and it takes nothing.
    correct: true
    why: "`app.c` must appear before the archive so that `stats_mean` is outstanding when the linker reaches `-lstats`."
  - text: "`-L.` must come after `-lstats`."
    why: "`-L.` only adds a search directory. The problem is the position of `app.c` relative to `-lstats`."
  - text: The archive was built in the wrong order.
    why: Member order inside the archive does not matter here, but the command-line order does.
  - text: "`gcc` needs the source file first for every build."
    why: It is specifically the library-after-user rule, and two object files can appear in either order.
explain: "Put libraries last. The linker scans once, so a library has to follow the code that creates the undefined references it satisfies."
```

## Build and query an archive

```task
id: archive-only-what-is-used
title: Prove the linker leaves unused members out
goal: |
  In `~/lab/linkers-loaders-and-elf/static`, `mean.c`, `max.c`, `stats.h` and
  `app.c` are written. `app.c` uses only `stats_mean`. Build an archive from both
  units and link `app` against it:

  - compile the units with `gcc -std=c23 -c mean.c max.c`
  - pack them with `ar rcs libstats.a mean.o max.o`
  - link with the library last, `gcc -std=c23 app.c -L. -lstats -o app`, then run
    `./app`

  One check runs `app`, which prints `mean 22.8`, and the others confirm the archive
  holds both functions but the executable holds only `stats_mean`, never `stats_max`.
  The checks run `./app` directly, so build it with plain `gcc` for your own host.
hints:
  - "Name the library `libstats.a` so `-lstats` finds it."
  - "Put `app.c` before `-lstats` on the link line, or the symbol goes unresolved."
  - "`nm app` lists the symbols that actually landed in the executable."
folder: /home/learner/lab/linkers-loaders-and-elf/static
setup: |
  mkdir -p /home/learner/lab/linkers-loaders-and-elf/static
  cd /home/learner/lab/linkers-loaders-and-elf/static
  [ -f stats.h ] || cat > stats.h <<'C'
  double stats_mean(const int *data, int n);
  int stats_max(const int *data, int n);
  C
  [ -f mean.c ] || cat > mean.c <<'C'
  #include "stats.h"
  double stats_mean(const int *data, int n) {
      long sum = 0;
      for (int i = 0; i < n; i++) sum += data[i];
      return n ? (double)sum / n : 0.0;
  }
  C
  [ -f max.c ] || cat > max.c <<'C'
  #include "stats.h"
  int stats_max(const int *data, int n) {
      int m = data[0];
      for (int i = 1; i < n; i++) if (data[i] > m) m = data[i];
      return m;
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
  - name: the program prints the mean
    run: |
      cd /home/learner/lab/linkers-loaders-and-elf/static
      ./app
    expect: "mean 22.8"
  - name: the archive defines both functions
    run: nm /home/learner/lab/linkers-loaders-and-elf/static/libstats.a 2>/dev/null | grep -cE ' T stats_(mean|max)'
    expect: "2"
  - name: the executable pulled in mean but not max
    run: |
      cd /home/learner/lab/linkers-loaders-and-elf/static
      echo "mean $(nm app | grep -c ' T stats_mean')"
      echo "max $(nm app | grep -c ' T stats_max')"
    expect: |-
      mean 1
      max 0
solution: |
  cd /home/learner/lab/linkers-loaders-and-elf/static
  gcc -std=c23 -Wall -Wextra -c mean.c max.c
  ar rcs libstats.a mean.o max.o
  gcc -std=c23 -Wall -Wextra app.c -L. -lstats -o app
  ./app
```

````mistakes
The link-order trap looks like a missing library when the library is right there:

```console
$ gcc -L. -lstats app.c -o app
/usr/bin/x86_64-linux-gnu-ld.bfd: /tmp/ccXeDNeo.o: in function `main':
app.c:(.text+0x4b): undefined reference to `stats_mean'
collect2: error: ld returned 1 exit status
```

The `/tmp/cc....o` name is the object gcc compiled `app.c` into, and it changes on every
run. The archive is fine and `-lstats` is spelled right. It is named before the code
that needs it, so the linker had no outstanding symbol to pull `mean.o` in for. Move
every `-l` to the end of the command, after the objects and sources. The same rule
chains between libraries. If `libA` needs `libB`, write `-lA -lB`.
````
