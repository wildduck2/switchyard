---
id: error-handling-at-scale
title: "Error handling at scale"
summary: "Pick one way to report failure and use it everywhere: a result enum with out-parameters, errno only where the standard library already uses it, and a single goto cleanup path so no error leaks."
minutes: 18
objectives:
  - "Choose between a returned error code, errno and an out-parameter, and keep the choice consistent across an API"
  - "Write a function with several resources so every failure path releases exactly what was acquired"
  - "Use the nodiscard attribute so a caller cannot silently ignore an error"
sources:
  - title: "Modern C, 3rd edition: Error handling and cleanup"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: errno"
    url: https://en.cppreference.com/w/c/error/errno
  - title: "cppreference: nodiscard attribute"
    url: https://en.cppreference.com/w/c/language/attributes/nodiscard
  - title: "errno(3)"
    url: https://man7.org/linux/man-pages/man3/errno.3.html
resources:
  - title: "Valgrind quick start"
    url: https://valgrind.org/docs/manual/quick-start.html
    kind: docs
    note: How to read the leak report this lesson uses to prove every error path is clean.
  - title: "Linux kernel coding style: centralized exiting of functions"
    url: https://www.kernel.org/doc/html/latest/process/coding-style.html#centralized-exiting-of-functions
    kind: reference
    note: The kernel's own argument for the goto cleanup pattern this lesson builds.
---

In a language with exceptions, a failure unwinds the stack and runs cleanup for you. C
has no unwinding. A function that opens a file, allocates two buffers and parses a line
has four ways to fail, and every one of them is an ordinary `return` that must remember
what has been acquired so far. Across a library of hundreds of functions, the only way
that stays correct is a *convention*, applied the same way everywhere. This lesson picks
one and shows why.

## Three ways to say "it failed"

C code reports failure in three common styles, and large codebases mix them badly.

- **A sentinel return value**: `NULL` from `fopen`, `-1` from `read`. It carries no
  reason, and it works only when one value of the return type is spare.
- **`errno`**: a thread-local integer the *standard library and POSIX* set on failure.
  The caller reads it right after a failed call to learn why. It is the right way to
  read what `fopen` or `open` reported, and the wrong way to design your own API:
  any later call, even `fclose` or `printf`, may overwrite it.
- **A returned status code with results in out-parameters**: the function returns an
  `enum` and writes the real result through a pointer. This is what you design for
  your own library, because the error is impossible to lose by accident and costs
  nothing to carry.

The third is the style used by SQLite (`sqlite3_open` returns an `int` code and writes
the connection through `sqlite3 **`), by libcurl, by OpenSSL and by Redis's internals. A
loader for a one-line config file shows it all:

```c
typedef enum {
    CFG_OK = 0,
    CFG_ERR_IO,        /* could not open the file: errno says why */
    CFG_ERR_NOMEM,
    CFG_ERR_PARSE,     /* the file is not "<name> <port>" */
    CFG_ERR_RANGE,     /* the port is not 1..65535 */
} cfg_err;

[[nodiscard]] cfg_err cfg_load(const char *path, cfg **out);
const char *cfg_strerror(cfg_err e);
```

`CFG_OK` is zero, so `if (cfg_load(...))` means "it failed", the same convention the
whole POSIX world follows. The **success value** goes through `cfg **out`, a pointer to
a pointer the function fills in. `cfg_strerror` turns a code into text, so callers never
carry the table. And where the error is exactly what the OS reported, `CFG_ERR_IO` says
"look at `errno`", which documents the one place `errno` is still the source of truth.

## The leak that hides in the error path

Here is the loader written the way it first comes out, with an early `return` at each
failure:

```c
cfg_err cfg_load(const char *path, cfg **out) {
    FILE *f = fopen(path, "r");
    if (!f) return CFG_ERR_IO;
    cfg *c = calloc(1, sizeof *c);
    if (!c) return CFG_ERR_NOMEM;              /* leaks f */
    c->name = malloc(32);
    if (!c->name) return CFG_ERR_NOMEM;        /* leaks f and c */
    if (fscanf(f, "%31s %d", c->name, &c->port) != 2)
        return CFG_ERR_PARSE;                  /* leaks f, c and c->name */
    if (c->port < 1 || c->port > 65535)
        return CFG_ERR_RANGE;                  /* leaks all three */
    fclose(f);
    *out = c;
    return CFG_OK;
}
```

Every `return` below the first one is correct as far as the caller can see and wrong as
far as memory goes. The happy path works, which is why nobody notices. Valgrind notices,
if you feed it a file that fails to parse:

```console
$ gcc -std=c23 -Wall -Wextra -g main.c cfg_leaky.c -o leaky
$ valgrind -q --leak-check=full ./leaky bad.cfg
bad.cfg: malformed line
==104058== 48 (16 direct, 32 indirect) bytes in 1 blocks are definitely lost in loss record 2 of 3
==104058==    at 0x4857E43: calloc (vg_replace_malloc.c:1678)
```

The program printed the right error, and still lost the struct and its name buffer. The
fix is not "remember to free on every path", which does not scale. It is to make every
path leave through the same door.

## One exit: goto cleanup

**`goto`** jumps to a label in the same function. Most languages' advice is to avoid it,
and in C that advice has one famous exception, the one the Linux kernel's style guide
calls out by name: **centralized exiting**. Initialize every resource to a state that is
safe to release (a null pointer), do the work, and on any failure set the error and jump to
one cleanup block at the bottom that releases whatever is non-null:

```c
cfg_err cfg_load(const char *path, cfg **out) {
    cfg_err err = CFG_OK;
    FILE *f = nullptr;
    cfg *c = nullptr;

    *out = nullptr;
    f = fopen(path, "r");
    if (!f) { err = CFG_ERR_IO; goto done; }
    c = calloc(1, sizeof *c);
    if (!c) { err = CFG_ERR_NOMEM; goto done; }
    c->name = malloc(32);
    if (!c->name) { err = CFG_ERR_NOMEM; goto done; }
    if (fscanf(f, "%31s %d", c->name, &c->port) != 2) { err = CFG_ERR_PARSE; goto done; }
    if (c->port < 1 || c->port > 65535) { err = CFG_ERR_RANGE; goto done; }

    *out = c;
    c = nullptr;                       /* ownership moves to the caller */
done:
    if (f) fclose(f);
    cfg_free(c);                       /* a no-op when c is null */
    return err;
}
```

Three details carry the whole pattern. Every resource starts as `nullptr`, so the
cleanup block never has to know how far the function got. `cfg_free(NULL)` is a no-op,
exactly as `free(NULL)` is, so one call covers "never allocated", "half built" and
"fully built". And on success, `c = nullptr` after handing the pointer to `*out`
cancels the cleanup for the one thing that must survive. This is **ownership transfer**:
the line that moves a resource out is the line that forgets it.

Run it on four inputs under valgrind, each one a different path through the function:

```console
$ gcc -std=c23 -Wall -Wextra -g main.c cfg.c -o prog
$ for f in good.cfg bad.cfg range.cfg missing.cfg; do valgrind -q --leak-check=full --error-exitcode=9 ./prog $f; echo "exit $?"; done
good.cfg: gateway on port 8080
exit 0
bad.cfg: malformed line
exit 3
range.cfg: port out of range
exit 4
missing.cfg: cannot open the file (No such file or directory)
exit 1
```

Nothing from valgrind, and the exit codes are the enum values, so the error codes also
work as a process status. The last line is the one place `errno` is used: `main` called
`strerror(errno)` right after the failing `cfg_load`, before anything else could
overwrite it.

A few rules keep this working at scale:

- **Use a label per function, not a ladder, unless acquisition is strictly ordered.** The
  null-initialized single label above is simpler than `err_close_file:` / `err_free_c:`
  cascades and cannot be gotten out of order.
- **Declare resources before the first `goto`.** A jump that skips a later declaration
  skips its initializer, and the cleanup block would then read an indeterminate pointer.
  Declare everything at the top, as above.
- **Save `errno` if you need it.** If cleanup calls `fclose` and you still want the
  original reason, copy `errno` into a local before the label.
- **Propagate, do not translate, without need.** A function that calls another
  error-returning function usually returns its code unchanged. A tiny macro keeps that
  uniform: `#define TRY(e) do { err = (e); if (err) goto done; } while (0)`.

## Make the error impossible to ignore

The oldest C bug is not checking the return value. C23 gives you a standard attribute
for it: **`[[nodiscard]]`** on a function makes ignoring its result a warning. The
prototype above carries it, so this caller is flagged. GCC:

```console
$ gcc -std=c23 -Wall -Wextra ignore.c cfg.c -o ign
ignore.c: In function 'main':
ignore.c:5:5: warning: ignoring return value of 'cfg_load', declared with attribute 'nodiscard' [-Wunused-result]
    5 |     cfg_load("good.cfg", &c);
      |     ^~~~~~~~~~~~~~~~~~~~~~~~
```

Clang:

```console
$ clang -std=c23 -Wall -Wextra ignore.c cfg.c -o ign
ignore.c:5:5: warning: ignoring return value of function declared with 'nodiscard' attribute [-Wunused-result]
    5 |     cfg_load("good.cfg", &c);
      |     ^~~~~~~~ ~~~~~~~~~~~~~~
1 warning generated.
```

Build with `-Werror=unused-result` in CI and the habit enforces itself.

```quiz
id: err-style
question: "You are designing the error reporting for your own library. Which is the safest default?"
options:
  - text: "Return an enum status and give results through out-parameters"
    correct: true
    why: "The status cannot be overwritten by an unrelated call, carries a reason, and the nodiscard attribute can force callers to look at it."
  - text: "Return NULL on failure and set a global `errno` yourself"
    why: "errno belongs to the C library and POSIX. A later call, even a cleanup one, may overwrite it before the caller reads it."
  - text: "Call exit(1) so that failures are never ignored"
    why: "A library that exits takes the decision away from the program that linked it."
  - text: "Return the result and ignore failures, since callers rarely hit them"
    why: "Failures are rare in tests and routine in production; that is what makes them dangerous."
explain: "A returned status with out-parameters is the one style that carries the reason, survives intervening calls, and can be enforced with nodiscard."
```

```quiz
id: err-trace
question: "With the goto version of `cfg_load`, `range.cfg` holds `gateway 70000`. What does the call return, what is `*out`, and does valgrind report a leak?"
options:
  - text: "CFG_ERR_RANGE, `*out` is null, and nothing leaks"
    correct: true
    why: "The range check sets the error and jumps to done. c is still non-null there, so cfg_free releases it and the name, and *out was never assigned."
  - text: "CFG_ERR_RANGE, `*out` points at the half-built struct, and nothing leaks"
    why: "*out is only assigned on the success path, after the range check passes."
  - text: "CFG_OK, because fscanf read both fields"
    why: "Reading the fields is not the same as validating them; the range check fails the call."
  - text: "CFG_ERR_RANGE, and the struct and its name leak, as in the early-return version"
    why: "That is the early-return version. Here every failure jumps to done, which frees what is non-null."
explain: "All failures take the same exit. `*out` is set to null on entry and only assigned at the very end, and the cleanup block frees the partly built struct."
```

## Fix the leaks

```task
id: single-exit
title: One exit for profile_load
goal: |
  In `~/lab/advanced-c-design/profile`, `profile_load` reads `<name> <email> <level>`
  from a file but leaks on every error path. Rewrite it with a single `done:` cleanup
  label: `goto` there on every failure, set the error code before jumping, and move the
  struct to `*out` only on success (clear your local pointer when you do). `*out` must be
  null whenever the call fails.

  The hidden tests run each failure path under the leak checker.
hints:
  - "Declare `FILE *f = nullptr; profile *p = nullptr;` and the error code at the top."
  - "`profile_free(NULL)` is already safe, so call it in the cleanup block."
  - "After `*out = p;`, set `p = nullptr;` so the cleanup does not free what the caller now owns."
folder: /home/learner/lab/advanced-c-design/profile
setup: |
  @include shared/profile.sh
  prepare_profile
checks:
  - name: it builds without warnings
    run: cy-build /home/learner/lab/advanced-c-design/profile
    expect: ok
  - name: every path returns the right code and nothing leaks
    run: |
      cy-test /home/learner/lab/advanced-c-design/profile <<'T'
      #include <cy/assert.h>
      #include <stdio.h>
      #include "profile.h"
      static void write_file(const char *path, const char *text) {
          FILE *f = fopen(path, "w");
          fputs(text, f);
          fclose(f);
      }
      CY_TEST(a_good_file_loads) {
          write_file("/tmp/cy_profile_ok.txt", "ada ada@example.com 3\n");
          profile *p;
          CY_ASSERT_EQ(profile_load("/tmp/cy_profile_ok.txt", &p), PROFILE_OK);
          CY_ASSERT_STR(p->name, "ada");
          CY_ASSERT_STR(p->email, "ada@example.com");
          CY_ASSERT_EQ(p->level, 3);
          profile_free(p);
      }
      CY_TEST(parse_error_cleans_up) {
          write_file("/tmp/cy_profile_bad.txt", "ada ada@example.com three\n");
          profile *p = (profile *)1;
          CY_ASSERT_EQ(profile_load("/tmp/cy_profile_bad.txt", &p), PROFILE_ERR_PARSE);
          CY_ASSERT(p == NULL);
      }
      CY_TEST(range_error_cleans_up) {
          write_file("/tmp/cy_profile_range.txt", "ada ada@example.com 12\n");
          profile *p = (profile *)1;
          CY_ASSERT_EQ(profile_load("/tmp/cy_profile_range.txt", &p), PROFILE_ERR_RANGE);
          CY_ASSERT(p == NULL);
      }
      CY_TEST(a_missing_file_is_an_io_error) {
          profile *p = (profile *)1;
          CY_ASSERT_EQ(profile_load("/tmp/cy_no_such_profile.txt", &p), PROFILE_ERR_IO);
          CY_ASSERT(p == NULL);
      }
      T
    expect: ok
  - name: the function uses goto for its cleanup
    run: grep -c 'goto' /home/learner/lab/advanced-c-design/profile/profile.c
    match: '[2-9]|[1-9][0-9]+'
solution: |
  cd /home/learner/lab/advanced-c-design/profile
  cat > profile.c <<'C'
  #include "profile.h"

  #include <stdio.h>
  #include <stdlib.h>

  profile_err profile_load(const char *path, profile **out) {
      profile_err err = PROFILE_OK;
      FILE *f = nullptr;
      profile *p = nullptr;

      *out = nullptr;
      f = fopen(path, "r");
      if (!f) { err = PROFILE_ERR_IO; goto done; }
      p = calloc(1, sizeof *p);
      if (!p) { err = PROFILE_ERR_NOMEM; goto done; }
      p->name = malloc(32);
      p->email = malloc(64);
      if (!p->name || !p->email) { err = PROFILE_ERR_NOMEM; goto done; }
      if (fscanf(f, "%31s %63s %d", p->name, p->email, &p->level) != 3) {
          err = PROFILE_ERR_PARSE;
          goto done;
      }
      if (p->level < 1 || p->level > 9) { err = PROFILE_ERR_RANGE; goto done; }

      *out = p;
      p = nullptr;
  done:
      if (f) fclose(f);
      profile_free(p);
      return err;
  }

  void profile_free(profile *p) {
      if (!p) return;
      free(p->name);
      free(p->email);
      free(p);
  }
  C
  cy-run . good.txt
```

````mistakes
Two mistakes live in the cleanup block itself. The first is freeing the thing you just
handed to the caller, because the line `c = nullptr;` was forgotten. The success path
then returns a pointer to freed memory. The second is the opposite, a cleanup that frees
something never initialized: `cfg *c;` with no `= nullptr`, and a failure before the
first `calloc`, makes `cfg_free(c)` free an indeterminate pointer. Both are caught the
same way, by running every failure path under a sanitizer or valgrind, not only the
happy one:

```console
$ valgrind -q --leak-check=full ./leaky bad.cfg
bad.cfg: malformed line
==104058== 48 (16 direct, 32 indirect) bytes in 1 blocks are definitely lost in loss record 2 of 3
```

A function that is clean on one path and leaky on another looks identical in review.
The test that finds it must exercise each exit.
````
