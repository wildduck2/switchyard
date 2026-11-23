---
id: errno
title: errno and perror
summary: "When a library call fails, it sets errno to a code explaining why. errno is meaningful only right after a failure, and strerror and perror turn the code into a message."
minutes: 14
objectives:
  - Detect a failure from the call's own return value, then read errno for the reason
  - Turn an errno code into text with strerror, and print it with perror
  - Save errno immediately, because the next library call may overwrite it
sources:
  - title: "cppreference: errno"
    url: https://en.cppreference.com/w/c/error/errno
  - title: "cppreference: perror"
    url: https://en.cppreference.com/w/c/io/perror
  - title: "Effective C, 2nd edition: Error handling"
    url: https://nostarch.com/effective-c-2nd-edition
resources:
  - title: "errno(3) manual page"
    url: https://man7.org/linux/man-pages/man3/errno.3.html
    kind: reference
    note: The list of standard error codes and the rules for reading errno without being misled.
---

When `fopen` returns `NULL`, you know it failed, but not why. The file might be missing or
unreadable, or the path might cross something that is not a directory. C reports the reason
through *errno*, a modifiable value from `<errno.h>` that a failing library call sets to an
integer code, such as `ENOENT` or `EACCES`. `errno` is the C library's one channel for what
went wrong, and using it correctly comes down to two habits. Read it at the right moment, and
save it before it changes.

## The two-step: return value, then errno

The return value tells you that it failed, and `errno` tells you why. You always check the
return first. A failed `fopen` sets `errno`, and `<string.h>`'s `strerror` turns the code into
a readable string, as `report.c` shows:

```c
#include <stdio.h>
#include <errno.h>
#include <string.h>

int main(void) {
    const char *path = "/etc/switchyard/ports.conf";
    FILE *f = fopen(path, "r");
    if (f == nullptr) {
        int err = errno;                              /* save it before any other call */
        perror("opening the config");                 /* prefix, then the message, to stderr */
        fprintf(stderr, "could not read %s: %s\n", path, strerror(err));
        return 1;
    }
    fclose(f);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra report.c -o report
$ ./report
opening the config: No such file or directory
could not read /etc/switchyard/ports.conf: No such file or directory
```

`perror(prefix)` is the quick reporter. It writes your prefix, a colon and a space, then the
message for the current `errno`, to `stderr`. `strerror(code)` returns that same message as a
string, so you can put it in a message of your own, as the second line does. Both turned
`errno`'s code 2, `ENOENT`, into "No such file or directory".

## errno is only valid after a failure

Nothing resets `errno` to zero when a call succeeds. It holds whatever the last failing call
left there, maybe from long ago. So checking `errno` instead of the return value is a bug,
because a call can succeed while `errno` is still nonzero from an earlier failure. This
`stale.c` makes that mistake:

```c
#include <stdio.h>
#include <errno.h>
#include <string.h>

int main(void) {
    fopen("/no/such/file", "r");          /* fails, sets errno = 2 */

    FILE *f = fopen("/etc/hostname", "r"); /* this one SUCCEEDS */
    if (errno != 0)                        /* wrong test: errno is still 2 from before */
        printf("thought it failed: %s\n", strerror(errno));
    else
        printf("opened fine\n");
    if (f) fclose(f);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra stale.c -o stale
$ ./stale
thought it failed: No such file or directory
```

The second `fopen` worked, yet the program reported a failure, because it trusted a stale
`errno` instead of the return value. The standard states the rule plainly. A successful call
may leave `errno` unchanged, and a successful call is even allowed to set it to nonzero. Read
`errno` only on the path where the return value already told you there was an error.

## Save it before it changes

Because many library functions set `errno`, the value is fresh only for an instant. Any call
you make between the failure and your use of `errno`, even one that is itself part of
reporting the error, can overwrite it. That is why the first example copied it into `err` on
the very next line. Skip that, as `open2.c` does, and you can watch the value change under
you:

```c
#include <stdio.h>
#include <errno.h>
#include <string.h>

int main(void) {
    FILE *f = fopen("/etc/nonesuch.conf", "r");
    if (f != nullptr) return 0;
    printf("A errno=%d\n", errno);        /* 2, the real error */
    perror("fopen /etc/nonesuch.conf");   /* reports correctly, but may touch errno */
    printf("B errno=%d\n", errno);        /* not necessarily 2 any more */
    printf("strerror says: %s\n", strerror(errno));
    return 0;
}
```

At the terminal, `errno` happens to survive. Send the output through a pipe, and it does not:

```console
$ gcc -std=c23 -Wall -Wextra open2.c -o open2
$ ./open2
A errno=2
fopen /etc/nonesuch.conf: No such file or directory
B errno=2
strerror says: No such file or directory
$ ./open2 2>&1 | cat
fopen /etc/nonesuch.conf: No such file or directory
A errno=2
B errno=22
strerror says: Invalid argument
```

Through the pipe, the `perror` between `A` and `B` left `errno` at 22, `EINVAL`, so the final
`strerror` described the wrong error entirely. glibc's `perror` first tries to open a second
stream on the same descriptor for reading and writing, and on the write-only end of a pipe
that attempt fails with `EINVAL`. It then prints through `stderr` as usual, but the failed
attempt has already set `errno`. A terminal is open for both reading and writing, so there the
attempt succeeds. The `perror` line also comes first through the pipe, for the buffering
reason from the first lesson. The same program behaving differently depending on where its
output goes is exactly why you cannot rely on `errno` surviving a call. Save `errno` into a
local the moment you see the failure, and use the saved copy from then on.

```note
The error codes are small positive integers with names that start with `E`, such as
`ENOENT`, `EACCES` and `ERANGE`. Compare against the names, never the numbers, because the
names are standard across systems while the numbers are not. `perror` and `strerror` follow
the current locale, so on a system set to another language the text may be translated, which
is another reason to branch on the code and use the text only for display.
```

## Check yourself

```quiz
id: errno-when
question: You call `fopen` and want to report why it failed. When is `errno` meaningful?
options:
  - text: Only after the return value, `NULL` here, has already shown the call failed.
    correct: true
    why: errno is set on failure but not cleared on success, so it is trustworthy only once the return value confirms an error.
  - text: At any time, because `errno` always reflects the last call's success or failure.
    why: A successful call does not reset errno, so reading it without first checking the return gives a stale value.
  - text: Only if you set `errno = 0` before every call.
    why: Zeroing errno first is a technique for a few functions that signal only through it, but fopen signals through its return, so check that.
  - text: After the program calls `perror`, which computes it.
    why: perror reads errno and does not work out whether the last call failed. The return value does that.
explain: "`errno` is set on failure and left alone on success. Check the call's own return value first, and read `errno` only on the failure path."
```

```quiz
id: trace-errno-save
question: "`fopen` of a missing file fails (errno 2). The code then runs `perror(\"x\");` and only afterward `int e = errno; printf(\"%s\", strerror(e));`. Why might it print the wrong message?"
options:
  - text: "`perror` is a library call that can change `errno`, so `e` may capture a code from `perror`, not from `fopen`."
    correct: true
    why: errno must be saved before any intervening call. perror itself can overwrite it, leaving strerror to describe a later, unrelated code.
  - text: "`strerror` ignores its argument and always reads the global `errno`."
    why: strerror uses the code you pass it. The problem is that e was read too late, after perror may already have changed errno.
  - text: "`perror` clears `errno` to 0, so `strerror(0)` prints success."
    why: perror does not clear errno. When it changes it, as glibc does with stderr on a pipe, the new code is 22, not 0.
  - text: It cannot print the wrong message, because `errno` never changes once set.
    why: Many library calls set errno, including on success, so it very much can change between the failure and a late read.
explain: "Save `errno` on the line after the failure. Any call in between, `perror` included, may overwrite it, so a late capture can describe the wrong error."
```

## Build it yourself

```task
id: open-errno
title: Report why an open failed
goal: |
  In `~/lab/io-and-errors/trywrap`, implement `int try_open(const char *path)` in
  `tryopen.c`, declared in `tryopen.h`. It attempts to open `path` for reading. On
  success it closes the file and returns 0. On failure it returns the saved `errno`
  value. The hidden test opens a file that exists, expecting 0, and one that does not,
  expecting `ENOENT`.
hints:
  - "Call `fopen(path, \"r\")`, and if it returns `NULL`, capture `errno` into a local immediately and return it."
  - "On success, `fclose` the file and return 0."
  - "Include `<errno.h>` for `errno` and the `E` names."
folder: /home/learner/lab/io-and-errors/trywrap
setup: |
  mkdir -p /home/learner/lab/io-and-errors/trywrap
  cd /home/learner/lab/io-and-errors/trywrap
  [ -f tryopen.h ] || cat > tryopen.h <<'H'
  #ifndef TRYOPEN_H
  #define TRYOPEN_H
  int try_open(const char *path);   /* 0 on success, else the errno from the failure */
  #endif
  H
  [ -f tryopen.c ] || cat > tryopen.c <<'C'
  #include <stdio.h>
  #include <errno.h>
  #include "tryopen.h"

  int try_open(const char *path) {
      (void)path;
      return 0;   /* TODO: open path, return 0 on success or the errno on failure */
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>
  #include "tryopen.h"

  int main(void) {
      printf("%d\n", try_open("/no/such/file"));
      return 0;
  }
  C
  printf 'exists\n' > /home/learner/lab/io-and-errors/trywrap/present.txt
checks:
  - name: it returns 0 for a file that exists and ENOENT for one that does not
    run: |
      cy-test /home/learner/lab/io-and-errors/trywrap <<'T'
      #include <cy/assert.h>
      #include <errno.h>
      #include "tryopen.h"
      CY_TEST(exists) {
          CY_ASSERT_EQ(try_open("present.txt"), 0);
      }
      CY_TEST(missing) {
          CY_ASSERT_EQ(try_open("absent.txt"), ENOENT);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/io-and-errors/trywrap
  cat > tryopen.c <<'C'
  #include <stdio.h>
  #include <errno.h>
  #include "tryopen.h"

  int try_open(const char *path) {
      FILE *f = fopen(path, "r");
      if (f == nullptr) {
          int err = errno;
          return err;
      }
      fclose(f);
      return 0;
  }
  C
  cy-build .
```

````mistakes
`perror` prints to `stderr`, and `stderr` is unbuffered, while the context around it is
often on `stdout`. When both are captured together, the error line can appear to jump out of
order, exactly the buffering effect from the first lesson of this module. The output is not
wrong, only early:

```console
$ ./report 2>&1 | cat
opening the config: No such file or directory
could not read /etc/switchyard/ports.conf: No such file or directory
```

Here both messages went to `stderr`, so they stayed in order. Mix a `printf` status line on
`stdout` with a `perror` on `stderr` under a pipe, though, and the `perror` can land ahead of
the `stdout` text that logically came before it, as it did for `open2` above. If a report must
read in order, send every part of it to the same stream, or call `fflush(stdout)` before the
`perror`.
````
