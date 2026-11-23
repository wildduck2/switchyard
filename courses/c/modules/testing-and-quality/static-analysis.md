---
id: static-analysis
title: Static analysis
summary: "Find bugs without running the code: GCC's `-fanalyzer` traces a double free and a leak at compile time, and clang-tidy, cppcheck and scan-build each flag a class of defect from the source alone."
minutes: 18
objectives:
  - Read a `-fanalyzer` diagnostic and follow the numbered path it traces to the bug
  - Run clang-tidy and cppcheck and tell the kind of defect each is reporting
  - Run the Clang static analyzer through scan-build over a build
sources:
  - title: "GCC: static analyzer options"
    url: https://gcc.gnu.org/onlinedocs/gcc/Static-Analyzer-Options.html
  - title: "clang-tidy"
    url: https://clang.llvm.org/extra/clang-tidy/
  - title: "Cppcheck manual"
    url: https://cppcheck.sourceforge.io/
resources:
  - title: "Clang static analyzer: command-line usage"
    url: https://clang.llvm.org/docs/analyzer/user-docs/CommandLineUsage.html
    kind: reference
    note: How to run the analyzer directly and through scan-build, and how to read its reports.
---

Testing finds bugs by running the code on inputs you thought of. *Static analysis* finds them
without running anything. The tool reads the source, models the paths the program could take,
and reports the ones that go wrong. It catches bugs on paths your tests never take, such as the
error branch nobody exercised or the early return that forgot to free. It also reports things
that can never happen, so its output is a list to sort through, not a final judgment. This
lesson runs the four analyzers the course ships, each on a bug it is good at. The examples sit
in a directory called `analyze`.

## The compiler as analyzer: -fanalyzer

GCC has a static analyzer built in, turned on with `-fanalyzer`. It runs during compilation and
models memory across paths, so it finds the ownership bugs from [[memory-and-lifetimes]] before
the program ever runs. In `frames.c` a frame is freed twice on the path for a short frame:

```c
#include <stdlib.h>

/* release a frame; on a short frame it frees the payload, which the caller frees again */
void drop_frame(unsigned char *payload, int len) {
    if (len < 4)
        free(payload);     /* error path frees early */
    free(payload);         /* always frees: double free when len < 4 */
}
```

`-fanalyzer` traces the exact path and numbers each step from the branch to the second free:

```console
$ gcc -std=c23 -Wall -Wextra -fanalyzer -fdiagnostics-path-format=separate-events -c frames.c
frames.c: In function 'drop_frame':
frames.c:7:5: warning: double-'free' of 'payload' [CWE-415] [-Wanalyzer-double-free]
    7 |     free(payload);         /* always frees: double free when len < 4 */
      |     ^~~~~~~~~~~~~
frames.c:5:8: note: (1) following 'true' branch (when 'len <= 3')...
    5 |     if (len < 4)
      |        ^
frames.c:6:9: note: (2) ...to here
    6 |         free(payload);     /* error path frees early */
      |         ^~~~~~~~~~~~~
frames.c:6:9: note: (3) first 'free' here
frames.c:7:5: note: (4) second 'free' here; first 'free' was at (3)
    7 |     free(payload);         /* always frees: double free when len < 4 */
      |     ^~~~~~~~~~~~~
```

The numbered notes are what matters. `(1)` takes the `len < 4` branch, `(3)` frees, and `(4)`
frees the same block again. The warning name in brackets, `-Wanalyzer-double-free`, is the flag,
so you can turn a whole class of warning on or off. The default path format draws the path with
connecting arrows, and `-fdiagnostics-path-format=separate-events`, used here, lists the events
plainly. The analyzer finds leaks the same way, pointing at the allocation and the path that
drops the pointer, as in `dup.c`:

```c
#include <stdlib.h>
#include <string.h>

/* copy the first n bytes of s into a fresh NUL-terminated buffer */
char *dup_prefix(const char *s, size_t n) {
    char *buf = malloc(n + 1);
    if (s == nullptr)
        return nullptr;       /* leaks buf on this path */
    memcpy(buf, s, n);
    buf[n] = '\0';
    return buf;
}
```

```console
$ gcc -std=c23 -Wall -Wextra -fanalyzer -fdiagnostics-path-format=separate-events -c dup.c
dup.c: In function 'dup_prefix':
dup.c:8:16: warning: leak of 'buf' [CWE-401] [-Wanalyzer-malloc-leak]
    8 |         return nullptr;       /* leaks buf on this path */
      |                ^~~~~~~
dup.c:6:17: note: (1) allocated here
    6 |     char *buf = malloc(n + 1);
      |                 ^~~~~~~~~~~~~
dup.c:7:8: note: (2) following 'true' branch (when 's' is NULL)...
    7 |     if (s == nullptr)
      |        ^
dup.c:8:16: note: (3) ...to here
    8 |         return nullptr;       /* leaks buf on this path */
      |                ^~~~~~~
dup.c:8:16: note: (4) 'buf' leaks here; was allocated at (1)
```

It allocated at `(1)`, took the early return at `(2)`, and `buf` leaks at `(4)`. The fix is to
check `s` before allocating. Because `-fanalyzer` is part of the compiler, you can make it part
of the build, which is how this module's task grades it.

## Linters: clang-tidy and cppcheck

Two standalone linters cover ground the compiler does not. *clang-tidy* runs Clang's analyzer
plus hundreds of named checks. Point it at a file and pass the compiler flags after `--`, here
for `decode.c`:

```c
#include <stdlib.h>

/* copy n bytes into a heap buffer, sum them, then read after free (a bug) */
int decode(const unsigned char *in, int n) {
    int *out = malloc((size_t)n * sizeof(int));
    int total = 0;
    for (int i = 0; i < n; i++)
        out[i] = in[i];
    free(out);
    total = out[0];          /* use after free */
    return total;
}
```

```console
$ clang-tidy decode.c -- -std=c23
1 warning generated.
/home/learner/analyze/decode.c:10:13: warning: Use of memory after it is freed [clang-analyzer-unix.Malloc]
   10 |     total = out[0];          /* use after free */
      |             ^~~~~~
/home/learner/analyze/decode.c:5:16: note: Memory is allocated
    5 |     int *out = malloc((size_t)n * sizeof(int));
      |                ^~~~~~~~~~~~~~~~~~~~~~~~~~~~~~~
/home/learner/analyze/decode.c:7:21: note: Assuming 'i' is >= 'n'
    7 |     for (int i = 0; i < n; i++)
      |                     ^~~~~
/home/learner/analyze/decode.c:7:5: note: Loop condition is false. Execution continues on line 9
    7 |     for (int i = 0; i < n; i++)
      |     ^
/home/learner/analyze/decode.c:9:5: note: Memory is released
    9 |     free(out);
      |     ^~~~~~~~~
/home/learner/analyze/decode.c:10:13: note: Use of memory after it is freed
   10 |     total = out[0];          /* use after free */
      |             ^~~~~~
```

The check name, `clang-analyzer-unix.Malloc`, tells you which check fired, and the notes trace
the allocation, the release and the use. The two notes about the loop show the path the
analyzer chose, one where `n` is 0 or less so the loop never runs. On that path `out[0]` was
never written either, but the use after free is the bug it reports. clang-tidy prints the full
path of the file it analyzed, and yours shows your own path. The `1 warning generated.` line is
clang-tidy's count, written to standard error, so it can land before or after the report. *cppcheck* is a separate analyzer
with its own engine, strong on the cases a compiler ignores. Give it a file and an enable
level, here for `ring.c`:

```c
#include <stdlib.h>

/* mean of a ring of samples; buggy: it never checks malloc for null */
int ring_mean(const int *samples, int n) {
    int *copy = malloc((size_t)n * sizeof(int));
    int sum = 0;
    for (int i = 0; i < n; i++) {
        copy[i] = samples[i];
        sum += copy[i];
    }
    free(copy);
    return sum / n;
}
```

```console
$ cppcheck --enable=warning,style --std=c23 ring.c
Checking ring.c ...
ring.c:8:9: warning: If memory allocation fails, then there is a possible null pointer dereference: copy [nullPointerOutOfMemory]
        copy[i] = samples[i];
        ^
ring.c:5:23: note: Assuming allocation function fails
    int *copy = malloc((size_t)n * sizeof(int));
                      ^
ring.c:5:23: note: Assignment 'copy=malloc((unsigned long)n*sizeof(int))', assigned value is 0
    int *copy = malloc((size_t)n * sizeof(int));
                      ^
ring.c:8:9: note: Null pointer dereference
        copy[i] = samples[i];
        ^
ring.c:9:16: warning: If memory allocation fails, then there is a possible null pointer dereference: copy [nullPointerOutOfMemory]
        sum += copy[i];
               ^
ring.c:5:23: note: Assuming allocation function fails
    int *copy = malloc((size_t)n * sizeof(int));
                      ^
ring.c:5:23: note: Assignment 'copy=malloc((unsigned long)n*sizeof(int))', assigned value is 0
    int *copy = malloc((size_t)n * sizeof(int));
                      ^
ring.c:9:16: note: Null pointer dereference
        sum += copy[i];
               ^
```

cppcheck caught the unchecked `malloc`. If it returns null, `copy[i]` dereferences a null
pointer, and cppcheck reports both uses, the write on line 8 and the read on line 9. Running
more than one analyzer is normal, because each models the program a little differently and so
catches a different set of bugs.

## scan-build: the analyzer over a whole build

Running clang-tidy file by file is fine for one file. For a real project you want the analyzer
to follow the actual build, seeing every file with its real flags. *scan-build* wraps your build
command, swapping in the analyzer as it compiles. The analyzer also runs on a single file as
`clang --analyze`, which prints the report and produces no object:

```console
$ clang --analyze -std=c23 decode.c
decode.c:10:13: warning: Use of memory after it is freed [unix.Malloc]
   10 |     total = out[0];          /* use after free */
      |             ^~~~~~
1 warning generated.
```

```console
$ scan-build --status-bugs gcc -std=c23 -c decode.c
scan-build: Using '/usr/lib/llvm-21/bin/clang' for static analysis
decode.c:10:13: warning: Use of memory after it is freed [unix.Malloc]
   10 |     total = out[0];          /* use after free */
      |             ^~~~~~
1 warning generated.
scan-build: Analysis run complete.
scan-build: 1 bug found.
scan-build: Run 'scan-view /tmp/scan-build-2026-11-21-142256-23308-1' to examine bug reports.
$ echo $?
1
```

scan-build also saved an HTML report, which `scan-view` opens. `scan-build make` would analyze
an entire project the same way. The `--status-bugs` flag makes it return a non-zero status when
it finds anything, which is how a CI job can fail the build on a new defect, the same policy
idea as the next lesson's warnings.

```quiz
id: analyzer-vs-test
question: Why can `-fanalyzer` find a double free that your passing test suite missed?
options:
  - text: It models every path through the function, including error branches no test input happened to take.
    correct: true
    why: Static analysis reasons about all paths without running them, so it reaches the `len < 4` branch even if no test ran it.
  - text: It runs the program faster, so it explores more inputs.
    why: The analyzer does not run the program at all. It reasons about the source.
  - text: It instruments memory at run time like a sanitizer.
    why: That is ASan's approach, which needs the buggy path to actually execute. `-fanalyzer` works at compile time.
  - text: Tests cannot find double frees at all.
    why: A test can, but only if its input drives the buggy path, and the analyzer does not need that input.
explain: A static analyzer explores all paths without running them, so it reports bugs on branches your test inputs never exercised.
```

```quiz
id: trace-analyzer-flag
question: "`gcc -fanalyzer` prints `warning: leak of 'buf' [CWE-401] [-Wanalyzer-malloc-leak]` with a note `(1) allocated here` and `(4) 'buf' leaks here`. What is it telling you?"
options:
  - text: "On the path from the allocation at (1) to the return at (4), `buf` is never freed, so that path leaks it."
    correct: true
    why: The numbered events trace a path where the allocated block is dropped without a free, so that path leaks.
  - text: "`buf` is freed twice between (1) and (4)."
    why: That would be `-Wanalyzer-double-free`, and a `malloc-leak` is a block never freed on some path.
  - text: "The allocation at (1) failed and returned null."
    why: The leak is about losing the pointer, not about `malloc` failing, and the diagnostic traces a block that was never freed.
  - text: "`buf` is used after being freed on that path."
    why: That is a use-after-free. `malloc-leak` means the block is still allocated with no pointer left to free it.
explain: "`-Wanalyzer-malloc-leak` traces a path from allocation to a return that drops the only pointer, leaking the block."
```

## Make the analyzer clean

```task
id: analyzer-clean
title: Fix the code until the analyzer is clean
goal: |
  `~/lab/testing-and-quality/analyzer` has a `main.c` whose `load` helper allocates a buffer and
  then, on the `n <= 0` path, returns without freeing it, and also dereferences the buffer without
  checking `malloc` for null. A `cflags` file turns on `-fanalyzer`, so `cy-build` compiles with
  the analyzer and reports the warnings it fires.

  Rewrite `load` so that no path leaks and no path dereferences a possibly null pointer. Check
  `n <= 0` before allocating, and check the allocation before using it. `cy-build` must print `ok`, and the
  program must still print:

  ```
  16
  ```
hints:
  - "Move the `n <= 0` guard above the `malloc`, so the early return happens before anything is allocated."
  - "After `malloc`, return early if it returned `nullptr`, before the loop touches the buffer."
folder: /home/learner/lab/testing-and-quality/analyzer
setup: |
  mkdir -p /home/learner/lab/testing-and-quality/analyzer
  cd /home/learner/lab/testing-and-quality/analyzer
  [ -f cflags ] || printf -- '-fanalyzer\n' > cflags
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>

  /* fill a buffer with squares; buggy: leaks on the short path and may deref null */
  static int *load(int n) {
      int *buf = malloc((size_t)n * sizeof *buf);
      if (n <= 0)
          return nullptr;        /* leaks buf */
      for (int i = 0; i < n; i++)
          buf[i] = i * i;
      return buf;
  }

  int main(void) {
      int *sq = load(5);
      if (sq == nullptr)
          return 1;
      printf("%d\n", sq[4]);
      free(sq);
      return 0;
  }
  C
checks:
  - name: the analyzer build is clean
    run: cy-build /home/learner/lab/testing-and-quality/analyzer
    expect: ok
solution: |
  cd /home/learner/lab/testing-and-quality/analyzer
  cat > main.c <<'C'
  #include <stdio.h>
  #include <stdlib.h>

  static int *load(int n) {
      if (n <= 0)
          return nullptr;
      int *buf = malloc((size_t)n * sizeof *buf);
      if (buf == nullptr)
          return nullptr;
      for (int i = 0; i < n; i++)
          buf[i] = i * i;
      return buf;
  }

  int main(void) {
      int *sq = load(5);
      if (sq == nullptr)
          return 1;
      printf("%d\n", sq[4]);
      free(sq);
      return 0;
  }
  C
  cy-build .
  cy-run .
```

````mistakes
A static analyzer reports what could happen on some path, so it has false positives, and
silencing one by reflex is a mistake. When a report really is impossible, suppress that one line
with a comment the tool understands instead of weakening the whole check. cppcheck takes an
inline suppression on the line above the finding, but only honours it when you also pass
`--inline-suppr`:

```c
// cppcheck-suppress nullPointerOutOfMemory
copy[i] = samples[i];
```

```console
$ cppcheck --inline-suppr --enable=warning,style --std=c23 ring.c
Checking ring.c ...
ring.c:10:16: warning: If memory allocation fails, then there is a possible null pointer dereference: copy [nullPointerOutOfMemory]
        sum += copy[i];
               ^
ring.c:5:23: note: Assuming allocation function fails
    int *copy = malloc((size_t)n * sizeof(int));
                      ^
ring.c:5:23: note: Assignment 'copy=malloc((unsigned long)n*sizeof(int))', assigned value is 0
    int *copy = malloc((size_t)n * sizeof(int));
                      ^
ring.c:10:16: note: Null pointer dereference
        sum += copy[i];
               ^
```

The report for `copy[i] = samples[i]` is gone, and the one for `sum += copy[i]`, which you did
not suppress, remains, now on line 10 because the comment added a line. Use suppression last.
Most of the time the analyzer is right, and the impossible path is one you had not considered. A
report you cannot immediately explain is a bug until you have proven otherwise, not noise to be
silenced.
````
