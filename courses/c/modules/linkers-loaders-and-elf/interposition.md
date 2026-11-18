---
id: interposition
title: Interposition and visibility
summary: "LD_PRELOAD inserts a library ahead of the others so its symbols win, letting you replace a function without touching the program. The other side of the coin is visibility: -fvisibility=hidden keeps a library's internals from being exported at all."
minutes: 17
objectives:
  - Override a function at run time with LD_PRELOAD and confirm the replacement was called
  - Explain why a preloaded symbol wins, and when interposition is and is not possible
  - Control which symbols a shared library exports with -fvisibility=hidden and a default-visibility marker
sources:
  - title: "ld.so(8): LD_PRELOAD"
    url: https://man7.org/linux/man-pages/man8/ld.so.8.html
  - title: "GCC: Code Generation Options (-fvisibility)"
    url: https://gcc.gnu.org/onlinedocs/gcc/Code-Gen-Options.html
  - title: "GCC: Common Function Attributes"
    url: https://gcc.gnu.org/onlinedocs/gcc/Common-Function-Attributes.html
resources:
  - title: "Visibility (GCC wiki)"
    url: https://gcc.gnu.org/wiki/Visibility
    kind: article
    note: Why hiding symbols speeds loading and shrinks the exported ABI, with the idioms.
---

Dynamic linking resolves each imported symbol by searching the loaded libraries in a
fixed order. That order is a lever. **Interposition** means inserting a definition
earlier in the search so it wins over the real one, and the tool for it is the
environment variable **`LD_PRELOAD`**, which loads a library of your choosing *before*
all the others. The program is not recompiled or even aware; the loader simply finds
your symbol first. This is how memory profilers, fault injectors and tracing shims
attach to programs they do not own. The flip side is a library author's concern: if any
exported symbol can be interposed, you want to export as few as possible. That is
**visibility**.

A small program that asks a library for a rate limit:

```c
/* rate.c */           /* app.c */
int rate_limit(void)   printf("limit is %d\n", rate_limit());
{ return 100; }
```

## Interposing a function with LD_PRELOAD

Build the library and the program normally; it prints the library's answer:

```console
$ gcc -std=c23 -Wall -Wextra -fPIC -shared rate.c -o librate.so
$ gcc -std=c23 -Wall -Wextra app.c -L. -lrate -Wl,-rpath,'$ORIGIN' -o app
$ ./app
limit is 100
```

Now write a replacement with the same signature, build it as its own `.so`, and
preload it:

```c
/* fake.c */
#include <stdio.h>
int rate_limit(void) {
    fprintf(stderr, "[interposed]\n");
    return 5;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -fPIC -shared fake.c -o fake.so
$ LD_PRELOAD=./fake.so ./app
[interposed]
limit is 5
```

The program is the same binary. When it called `rate_limit`, the loader searched the
preloaded `fake.so` first, found a `rate_limit` there, and bound the call to it. The
real `rate_limit` in `librate.so` is still loaded, just shadowed. The `[interposed]`
line on stderr proves your version ran, not the library's. Unset `LD_PRELOAD` and the
original answer returns.

Interposition works because `rate_limit` is a dynamic symbol resolved through the
PLT and GOT (the previous lesson). Two things can defeat it: a call the compiler resolved
internally (a `static` function, or one inlined within the same object), and a symbol
the target library never exported. The second is exactly what a careful library
controls on purpose.

## Visibility: export less

By default every non-`static` function in a shared library is exported, visible to the
dynamic linker and therefore interposable and part of your ABI. `nm -D` lists a
library's **dynamic** (exported) symbols. Here a library has a public entry point and
an internal helper, both global:

```c
/* vis.c */
static int base = 50;
int scale_factor(void) { return base + 10; }   /* meant to be internal */

#define PUBLIC __attribute__((visibility("default")))
PUBLIC int rate_limit2(void) { return scale_factor() * 2; }
```

Built the ordinary way, both are exported:

```console
$ gcc -std=c23 -Wall -Wextra -fPIC -shared vis.c -o libvis_all.so
$ nm -D libvis_all.so | grep -E 'rate_limit2|scale_factor'
000000000000112c T rate_limit2
0000000000001119 T scale_factor
```

Compile with **`-fvisibility=hidden`** and the default flips: nothing is exported
unless it is explicitly marked `visibility("default")`. Only `rate_limit2`, which
carries the `PUBLIC` marker, survives in the dynamic table:

```console
$ gcc -std=c23 -Wall -Wextra -fPIC -fvisibility=hidden -shared vis.c -o libvis_hidden.so
$ nm -D libvis_hidden.so | grep -E 'rate_limit2|scale_factor'
000000000000110c T rate_limit2
```

`scale_factor` is gone from the exported set. It still exists and `rate_limit2` still
calls it internally; it is simply no longer part of the library's public surface. That
is the right default for a library: it shrinks the ABI you have to keep stable, speeds
up load-time symbol resolution, lets the optimizer be bolder about internal calls, and
removes a symbol an attacker or an accident could interpose.

```text
  default visibility            -fvisibility=hidden
  ------------------            -------------------
  rate_limit2  (exported)       rate_limit2  (exported, marked default)
  scale_factor (exported)       scale_factor (hidden, internal only)
       every global leaks           you opt symbols in, one marker each
```

```quiz
id: preload-wins
question: "`LD_PRELOAD=./fake.so ./app` makes `app` call `fake.so`'s `rate_limit` instead of `librate.so`'s, with no recompile. Why does the preloaded one win?"
options:
  - text: The loader searches preloaded libraries before the others, so the first matching symbol it finds for a dynamic reference is `fake.so`'s.
    correct: true
    why: Interposition is about search order; `LD_PRELOAD` puts your library first.
  - text: "`fake.so` overwrites the code of `librate.so` in memory."
    why: Nothing is overwritten; both are loaded, and the call simply binds to the earlier definition.
  - text: "`app` was relinked against `fake.so` by `LD_PRELOAD`."
    why: "`app` is unchanged; only the run-time search order changed."
  - text: "`fake.so` is larger, so it takes priority."
    why: Size is irrelevant; position in the loader's search order decides.
explain: "`LD_PRELOAD` loads a library ahead of the rest, so its symbols shadow later ones. The reference must be a dynamic symbol (through the PLT) for this to work."
```

```quiz
id: visibility-hidden
question: "A library is built with `-fvisibility=hidden`. A global function `scale_factor` has no visibility marker; `rate_limit2` is marked `visibility(\"default\")`. What does `nm -D` show?"
options:
  - text: Only `rate_limit2`; `scale_factor` is not exported, though it still exists and is callable within the library.
    correct: true
    why: "`-fvisibility=hidden` hides every symbol unless marked default, so only `rate_limit2` is in the dynamic table."
  - text: Both, because `nm -D` always lists every global.
    why: "`nm -D` lists exported (dynamic) symbols; a hidden symbol is not among them."
  - text: Neither, because hidden visibility removes the symbols entirely.
    why: The symbols still exist in the code; hidden only keeps them out of the export table.
  - text: Only `scale_factor`, since the unmarked symbol stays and the marked one is special.
    why: "It is the reverse: the marked `default` symbol is the one that stays exported."
explain: "With `-fvisibility=hidden` you opt symbols into the ABI one at a time. The internal helper is hidden; the public entry point is marked default and exported."
```

## Interpose a function

```task
id: interpose
title: Replace a library function with LD_PRELOAD
goal: |
  In `~/lab/linkers-loaders-and-elf/interpose`, `rate.h`, `rate.c` and `app.c` are
  written. `app` prints `limit is 100` using `librate.so`. Without changing `app` or
  `librate.so`, make a preload library that overrides `rate_limit`:

  - build `librate.so` and `app` (an rpath so `app` runs), then
  - write `fake.c` with a `rate_limit` that prints `[interposed]` to stderr and
    returns `5`, build it as `fake.so`, and run `app` under `LD_PRELOAD`.

  One check runs `app` plainly (still `limit is 100`); another runs it under
  `LD_PRELOAD=./fake.so` and expects `limit is 5`; a third confirms `fake.so` exports
  `rate_limit`.
hints:
  - "The replacement must have the exact signature `int rate_limit(void)`."
  - "Build each `.so` with `-fPIC -shared`; `LD_PRELOAD` takes a path to the library."
  - "`nm -D fake.so` lists what `fake.so` exports."
folder: /home/learner/lab/linkers-loaders-and-elf/interpose
setup: |
  mkdir -p /home/learner/lab/linkers-loaders-and-elf/interpose
  cd /home/learner/lab/linkers-loaders-and-elf/interpose
  [ -f rate.h ] || cat > rate.h <<'C'
  int rate_limit(void);
  C
  [ -f rate.c ] || cat > rate.c <<'C'
  #include "rate.h"
  int rate_limit(void) { return 100; }
  C
  [ -f app.c ] || cat > app.c <<'C'
  #include <stdio.h>
  #include "rate.h"
  int main(void) {
      printf("limit is %d\n", rate_limit());
      return 0;
  }
  C
checks:
  - name: app uses the real library by default
    run: |
      cd /home/learner/lab/linkers-loaders-and-elf/interpose
      ./app
    expect: "limit is 100"
  - name: the preload interposes rate_limit
    run: |
      cd /home/learner/lab/linkers-loaders-and-elf/interpose
      LD_PRELOAD=./fake.so ./app 2>/dev/null
    expect: "limit is 5"
  - name: fake.so exports rate_limit
    run: nm -D /home/learner/lab/linkers-loaders-and-elf/interpose/fake.so 2>/dev/null | grep -c ' T rate_limit'
    expect: "1"
solution: |
  cd /home/learner/lab/linkers-loaders-and-elf/interpose
  gcc -std=c23 -Wall -Wextra -fPIC -shared rate.c -o librate.so
  gcc -std=c23 -Wall -Wextra app.c -L. -lrate -Wl,-rpath,'$ORIGIN' -o app
  cat > fake.c <<'C'
  #include <stdio.h>
  int rate_limit(void) {
      fprintf(stderr, "[interposed]\n");
      return 5;
  }
  C
  gcc -std=c23 -Wall -Wextra -fPIC -shared fake.c -o fake.so
  ./app
  LD_PRELOAD=./fake.so ./app
```

````mistakes
When interposition silently does nothing, the usual cause is that the call was never a
dynamic reference. A `static` function, or one the compiler inlined, is resolved at
compile time and has no PLT entry to redirect:

```console
$ LD_PRELOAD=./fake.so ./app
limit is 100
```

Here `app` was built with the real call inlined (say at `-O2` with the definition
visible), so there is nothing for the loader to rebind. Interposition only reaches
symbols that go through the PLT. The mirror-image mistake is on the library side:
shipping a library without `-fvisibility=hidden`, so every internal helper is exported,
interposable, and frozen into your ABI. Hide by default and mark the few symbols you
mean to publish.
````
