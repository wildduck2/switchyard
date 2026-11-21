---
id: error-patterns
title: Error-handling patterns
summary: "C has no exceptions, so a function reports failure in its signature. The three common shapes are a status return with an out-parameter, a goto-cleanup unwind and a richer error struct, each with a job it fits."
minutes: 17
objectives:
  - Separate the result from the status with an out-parameter and a status return
  - Unwind several acquired resources in reverse with a goto-cleanup chain
  - Carry more than a code with an error struct, and pick the pattern an API needs
sources:
  - title: "Modern C, 3rd edition: Error handling and cleanup"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "Effective C, 2nd edition: Error handling"
    url: https://nostarch.com/effective-c-2nd-edition
  - title: "cppreference: goto statement"
    url: https://en.cppreference.com/w/c/language/goto
resources:
  - title: "SEI CERT C: MEM12-C, Consider using a goto chain for cleanup"
    url: https://wiki.sei.cmu.edu/confluence/display/c/MEM12-C.+Consider+using+a+goto+chain+when+leaving+a+function+on+error+when+using+and+releasing+resources
    kind: reference
    note: Why the goto-cleanup pattern is the recommended way to release resources on an error path.
---

C has no exceptions. A function cannot throw past its caller. It must say it failed in a way
the caller can see, and the caller must check. That makes error handling a design choice you
make per function, and there are three shapes worth knowing by name. None is best everywhere,
each fits a different situation, and good C mixes them deliberately.

## Status return, result through an out-parameter

The problem with returning a result directly is that the failure has to hide somewhere in
the result's range. `atoi` returns `0` for both `"0"` and `"oops"`, which is useless. The fix
is to split them. Return a *status* that says success or failure, and write the result
through an *out-parameter*, a pointer the caller gives you to fill in. The caller checks the
status before touching the result, as in `status.c`:

```c
#include <stdio.h>
#include <stdint.h>

/* return 0 on success and fill *out; return -1 and leave *out untouched on failure */
int parse_port(const char *s, uint16_t *out) {
    long v = 0;
    if (s == nullptr || *s == '\0') return -1;
    for (const char *p = s; *p; p++) {
        if (*p < '0' || *p > '9') return -1;
        v = v * 10 + (*p - '0');
        if (v > 65535) return -1;
    }
    *out = (uint16_t)v;
    return 0;
}

int main(void) {
    uint16_t port;
    const char *inputs[] = { "8080", "99999", "80x" };
    for (int i = 0; i < 3; i++) {
        if (parse_port(inputs[i], &port) == 0)
            printf("\"%s\" -> port %u\n", inputs[i], port);
        else
            printf("\"%s\" -> rejected\n", inputs[i]);
    }
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra status.c -o status
$ ./status
"8080" -> port 8080
"99999" -> rejected
"80x" -> rejected
```

Every value in `uint16_t`'s range is now a legal port, and the `-1` return carries the
failure with no value left to confuse it. This is the workhorse pattern. POSIX interfaces
such as `pthread_create` and `posix_memalign` work the same way, returning an error code and
filling the result through a pointer.

## goto cleanup: unwind in reverse

A function that acquires several resources, a file, then a buffer, then another file, has a
harder job when step three fails. It must release steps two and one, in reverse, and only the
ones it acquired. Repeating the cleanup at every `return` is how leaks and double frees creep
in. The idiom is a single cleanup section reached by `goto`, with one label per resource, so
that each failure jumps to exactly the right point. Here it is in `slurp.c`:

```c
#include <stdio.h>
#include <stdlib.h>
#include <errno.h>
#include <string.h>

/* read a whole file into a malloc'd, NUL-terminated buffer.
   returns the buffer (caller frees) or nullptr, with *err set to an errno-style code. */
char *slurp(const char *path, int *err) {
    char *buf = nullptr;
    FILE *f = fopen(path, "rb");
    if (!f) { *err = errno; goto done; }

    if (fseek(f, 0, SEEK_END) != 0) { *err = errno; goto close; }
    long n = ftell(f);
    if (n < 0) { *err = errno; goto close; }
    rewind(f);

    buf = malloc((size_t)n + 1);
    if (!buf) { *err = ENOMEM; goto close; }

    if (fread(buf, 1, (size_t)n, f) != (size_t)n) {
        *err = EIO;
        free(buf);
        buf = nullptr;
        goto close;
    }
    buf[n] = '\0';
    *err = 0;

close:
    fclose(f);
done:
    return buf;
}
```

`main.c` calls it on a real file and on a missing one, with a prototype for `slurp` at the
top:

```c
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

char *slurp(const char *path, int *err);

int main(int argc, char **argv) {
    if (argc != 2) return 2;
    int err;
    char *text = slurp(argv[1], &err);
    if (text == nullptr) {
        fprintf(stderr, "slurp(%s) failed: %s\n", argv[1], strerror(err));
        return 1;
    }
    printf("read %zu bytes from %s\n", strlen(text), argv[1]);
    free(text);
    return 0;
}
```

```console
$ printf 'port=8080\nhost=0.0.0.0\nlog=on\n' > server.conf
$ gcc -std=c23 -Wall -Wextra slurp.c main.c -o cleanup
$ ./cleanup server.conf
read 30 bytes from server.conf
$ ./cleanup missing.conf
slurp(missing.conf) failed: No such file or directory
```

The three lines of `server.conf` are 30 bytes with their newlines. The labels are ordered so
that a failure jumps into the cleanup at the step matching what it had done so far. A failed
`fopen` jumps to `done`, past the `fclose`, because there is no file to close. Everything
after a successful `fopen` jumps to `close`, which closes the file and falls through to
`done`. The cleanup is written once, runs in reverse acquisition order, and each path releases
exactly what it holds. This is why the Linux kernel and most careful C code use `goto` for
cleanup, even though `goto` is otherwise avoided.

## An error struct: more than a code

When a single integer cannot say enough, a function can return an *error struct* that
carries a code plus context, such as a message, a column or a field name. A parser that wants
to point at where the input went wrong is the natural case, as in `errstruct.c`:

```c
#include <stdio.h>
#include <ctype.h>

typedef struct {
    int  code;          /* 0 means success */
    int  column;        /* where in the input it went wrong */
    char what[64];      /* a ready-to-print explanation */
} Error;

static Error parse_dims(const char *s, int *w, int *h) {
    int i = 0, width = 0, height = 0;
    if (!isdigit((unsigned char)s[i]))
        return (Error){ 1, i, "width is not a number" };
    while (isdigit((unsigned char)s[i])) width = width * 10 + (s[i++] - '0');
    if (s[i] != 'x')
        return (Error){ 2, i, "expected 'x' between width and height" };
    i++;
    if (!isdigit((unsigned char)s[i]))
        return (Error){ 3, i, "height is not a number" };
    while (isdigit((unsigned char)s[i])) height = height * 10 + (s[i++] - '0');
    *w = width;
    *h = height;
    return (Error){ 0 };
}

int main(void) {
    const char *inputs[] = { "1920x1080", "1920:1080", "x720" };
    for (int k = 0; k < 3; k++) {
        int w, h;
        Error e = parse_dims(inputs[k], &w, &h);
        if (e.code == 0)
            printf("\"%s\" -> %d by %d\n", inputs[k], w, h);
        else
            printf("\"%s\" -> error %d at column %d: %s\n", inputs[k], e.code, e.column, e.what);
    }
    return 0;
}
```

Each failure builds its `Error` with a compound literal, and `(Error){ 0 }` sets every field
to zero, which means success:

```console
$ gcc -std=c23 -Wall -Wextra errstruct.c -o errstruct
$ ./errstruct
"1920x1080" -> 1920 by 1080
"1920:1080" -> error 2 at column 4: expected 'x' between width and height
"x720" -> error 1 at column 0: width is not a number
```

In `"1920:1080"` the digits stop at column 4, where the `:` sits, so that is the column the
error names. The caller gets the code to branch on and the column and message to show a
person, in one return. The cost is that the struct, here 72 bytes, is copied on every return,
so this pattern earns its keep at API boundaries, where a good diagnostic matters, more than
in a hot inner loop.

## Picking one

```text
one result, pass/fail        -> status return + out-parameter
several resources acquired   -> goto cleanup, released in reverse
a human reads the failure    -> error struct (code + message + context)
```

As a rule of thumb, a function with one result and a simple pass or fail wants a status
return with an out-parameter. A function that acquires resources wants goto cleanup. A
function whose failures a person will read wants an error struct. Keep one convention across
an API so that callers learn it once. Do not have `parse_port` return `-1` while its neighbour
sets a global and its other neighbour returns a struct.

## Check yourself

```quiz
id: out-param-why
question: Why return a status and fill a result through an out-parameter, instead of just returning the result?
options:
  - text: So that no legal result value has to double as the error signal.
    correct: true
    why: Splitting status from result frees the whole result range for real values, the way a -1 return and a uint16_t out-parameter make every port legal.
  - text: Because C functions cannot return a value and take arguments at once.
    why: They can. The reason to split is that otherwise some result value must be taken to mean failure.
  - text: Because out-parameters are faster than return values.
    why: Performance is not the point, correctness is. A single return often cannot distinguish a valid result from an error.
  - text: Because the compiler requires a pointer argument for error handling.
    why: Nothing in the language requires it. It is a design pattern, chosen to keep the result space unambiguous.
explain: "When failure must hide inside the result's range, as 0 does for both \"0\" and \"bad\", the caller cannot tell them apart. A separate status return keeps every result value meaningful."
```

```quiz
id: goto-order
question: "In the `slurp` goto chain, a failed `fopen` does `goto done` while a failed `malloc`, after the fopen, does `goto close`. Why the different labels?"
options:
  - text: "A failed `fopen` holds no open file, so it must skip `fclose`, and after a successful `fopen`, every failure must close the file."
    correct: true
    why: Each failure jumps to the point that releases exactly what it has acquired. Jumping to close after a failed fopen would fclose a NULL.
  - text: "`goto` can only jump forward, so the labels must differ."
    why: Both are forward jumps. The labels differ to release the right set of resources, not because of a direction rule.
  - text: "`done` and `close` do the same thing, so the two labels are interchangeable."
    why: They differ. close runs fclose and then falls through to done, while done skips fclose, which matters when no file was opened.
  - text: Because `malloc` failures cannot reach `done`.
    why: They reach done by falling through close. The point is that a failed fopen must not run fclose on a file it never opened.
explain: "The labels are ordered by acquisition. A failure jumps to the label that releases only what it already holds, so a failed `fopen` skips `fclose` by going straight to `done`."
```

```quiz
id: pattern-choice
question: A function opens a socket, allocates a buffer, and opens a log file, and any step can fail. Which error-handling shape fits best?
options:
  - text: A goto-cleanup chain that releases each acquired resource in reverse.
    correct: true
    why: Multiple resources acquired in sequence are exactly what the goto chain handles, releasing only what was obtained before the failure.
  - text: A single status return with no cleanup.
    why: That leaks the socket and buffer when a later step fails. Acquired resources must be released on the error path.
  - text: An error struct returned by value from each helper.
    why: A struct can carry the reason, but it does not release three resources in reverse. The cleanup chain does.
  - text: Set a global flag and let the caller clean up.
    why: The caller cannot release resources it never received handles to. The function that acquired them must unwind them.
explain: "Several resources acquired in order, any of which can fail, is the textbook case for a goto-cleanup chain that unwinds in reverse."
```

## Build it yourself

```task
id: parse-kv
title: Parse a key and value with a status return
goal: |
  In `~/lab/io-and-errors/kv`, implement `int parse_kv(const char *s, char *key, size_t
  keycap, long *value)` in `kv.c`, declared in `kv.h`. The input is `key=number`, such
  as `port=8080`. On success, copy the key, without the `=`, into `key` without
  overflowing `keycap`, store the parsed number in `*value`, and return 0. Return -1 for
  any malformed input: no `=`, an empty key, a key that does not fit, or a value that is
  not a run of digits. Leave `*value` and `key` untouched when you return -1.

  The hidden test checks `port=8080`, a missing `=`, an over-long key, and a non-numeric
  value.
hints:
  - "Find the `=` with `strchr`, and return -1 if it is absent or at the very start, which means an empty key."
  - "The key length is the number of bytes before `=`. Return -1 if it is `>= keycap`, then copy and NUL-terminate."
  - "Walk the characters after `=`. All must be digits, there must be at least one, and you build the value as you go."
folder: /home/learner/lab/io-and-errors/kv
setup: |
  mkdir -p /home/learner/lab/io-and-errors/kv
  cd /home/learner/lab/io-and-errors/kv
  [ -f kv.h ] || cat > kv.h <<'H'
  #ifndef KV_H
  #define KV_H
  #include <stddef.h>
  int parse_kv(const char *s, char *key, size_t keycap, long *value);
  #endif
  H
  [ -f kv.c ] || cat > kv.c <<'C'
  #include "kv.h"

  int parse_kv(const char *s, char *key, size_t keycap, long *value) {
      (void)s; (void)key; (void)keycap; (void)value;
      return 0;   /* TODO: parse "key=number", or return -1 on bad input */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "kv.h"

  int main(void) {
      char k[16];
      long v;
      if (parse_kv("port=8080", k, sizeof k, &v) == 0)
          printf("%s = %ld\n", k, v);
      else
          printf("bad\n");
      return 0;
  }
  C
checks:
  - name: it parses a good pair and rejects the malformed ones
    run: |
      cy-test /home/learner/lab/io-and-errors/kv <<'T'
      #include <cy/assert.h>
      #include <string.h>
      #include "kv.h"
      CY_TEST(good) {
          char k[16]; long v = -7;
          CY_ASSERT_EQ(parse_kv("port=8080", k, sizeof k, &v), 0);
          CY_ASSERT_STR(k, "port");
          CY_ASSERT_EQ(v, 8080);
      }
      CY_TEST(no_equals) {
          char k[16]; long v = 5;
          CY_ASSERT_EQ(parse_kv("port8080", k, sizeof k, &v), -1);
          CY_ASSERT_EQ(v, 5);
      }
      CY_TEST(key_too_long) {
          char k[4]; long v;
          CY_ASSERT_EQ(parse_kv("toolong=1", k, sizeof k, &v), -1);
      }
      CY_TEST(bad_value) {
          char k[16]; long v;
          CY_ASSERT_EQ(parse_kv("port=80x", k, sizeof k, &v), -1);
          CY_ASSERT_EQ(parse_kv("port=", k, sizeof k, &v), -1);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/io-and-errors/kv
  cat > kv.c <<'C'
  #include <string.h>
  #include "kv.h"

  int parse_kv(const char *s, char *key, size_t keycap, long *value) {
      const char *eq = strchr(s, '=');
      if (eq == nullptr || eq == s) return -1;
      size_t klen = (size_t)(eq - s);
      if (klen >= keycap) return -1;
      const char *p = eq + 1;
      if (*p == '\0') return -1;
      long v = 0;
      for (; *p; p++) {
          if (*p < '0' || *p > '9') return -1;
          v = v * 10 + (*p - '0');
      }
      memcpy(key, s, klen);
      key[klen] = '\0';
      *value = v;
      return 0;
  }
  C
  cy-build .
```

````mistakes
The classic goto-cleanup bug is a cleanup label that touches a resource the failing path
never acquired. In `uninit.c`, `f` is declared but not initialized, and an early
`goto cleanup` jumps to an `fclose(f)` on an uninitialized file pointer:

```c
#include <stdio.h>
#include <stdlib.h>

char *slurp(const char *path) {
    FILE *f;                         /* not yet opened */
    char *buf = nullptr;
    if (path == nullptr)
        goto cleanup;                /* jumps past the fopen, with f uninitialized */
    f = fopen(path, "rb");
    if (f == nullptr)
        goto cleanup;
    buf = malloc(64);
cleanup:
    if (f)                           /* reads f even when we never opened it */
        fclose(f);
    return buf;
}
```

The file has no `main`, so `-c` compiles it without linking. Clang catches the bug at
`-Wall`, naming the exact condition that reaches the uninitialized use:

```console
$ clang -std=c23 -Wall -Wextra -c uninit.c
uninit.c:7:9: warning: variable 'f' is used uninitialized whenever 'if' condition is true [-Wsometimes-uninitialized]
    7 |     if (path == nullptr)
      |         ^~~~~~~~~~~~~~~
uninit.c:14:9: note: uninitialized use occurs here
   14 |     if (f)                           /* reads f even when we never opened it */
      |         ^
uninit.c:7:5: note: remove the 'if' if its condition is always false
    7 |     if (path == nullptr)
      |     ^~~~~~~~~~~~~~~~~~~~
    8 |         goto cleanup;                /* jumps past the fopen, with f uninitialized */
      |         ~~~~~~~~~~~~
uninit.c:5:12: note: initialize the variable 'f' to silence this warning
    5 |     FILE *f;                         /* not yet opened */
      |            ^
      |             = NULL
1 warning generated.
```

The first note is Clang's generic advice for this warning and does not fit here, because the
`if` is the whole point. The second is the real fix, and its last line shows the text to
insert. GCC does not warn at `-Wall -Wextra` without optimization. It needs `-O2` to follow
the jump, and then reports the bug as `-Wmaybe-uninitialized`:

```console
$ gcc -std=c23 -Wall -Wextra -c uninit.c
$ gcc -std=c23 -Wall -Wextra -O2 -c uninit.c
uninit.c: In function 'slurp':
uninit.c:15:9: warning: 'f' may be used uninitialized [-Wmaybe-uninitialized]
   15 |         fclose(f);
      |         ^~~~~~~~~
uninit.c:5:11: note: 'f' was declared here
    5 |     FILE *f;                         /* not yet opened */
      |           ^
```

The fix is to initialize every resource to a safe "not acquired" value before the first
`goto` that can skip its acquisition, with `FILE *f = nullptr;` and `char *buf = nullptr;`.
Then the cleanup's `if (f)` and a `free(buf)` are always safe, since `free` accepts
`nullptr`.
````
