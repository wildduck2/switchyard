---
id: streams-and-buffering
title: Streams and buffering
summary: "A stdio stream collects your writes in a buffer and flushes them in bulk. Which events trigger a flush depends on the buffering mode, and getting it wrong reorders or loses output."
minutes: 14
objectives:
  - Name the three standard streams and say which one is unbuffered
  - Explain the three buffering modes and what each one flushes on
  - Flush deliberately with fflush, and set the mode with setvbuf
sources:
  - title: "Modern C, 3rd edition: Input, output, and file manipulation"
    url: https://gustedt.gitlabpages.inria.fr/modern-c/
  - title: "cppreference: setvbuf"
    url: https://en.cppreference.com/w/c/io/setvbuf
  - title: "cppreference: fflush"
    url: https://en.cppreference.com/w/c/io/fflush
resources:
  - title: "setvbuf(3) manual page"
    url: https://man7.org/linux/man-pages/man3/setvbuf.3.html
    kind: reference
    note: The exact rules for when each mode is the default, and the pitfalls of changing a stream's buffer.
---

When your program calls `printf`, the characters do not usually reach the terminal or the
file right away. They go into a *buffer*, a block of memory the library fills and then hands
to the operating system in one go, because one big write costs far less than a thousand tiny
ones. A *stream* is the library's name for an open output or input channel, a `FILE *`,
together with that buffer. The buffer is invisible when everything works, and very visible
the first time your log line and your error message come out in the wrong order. This lesson
is about when the buffer empties, and how to take control of it.

## Three streams, two of them buffered

Every C program starts with three streams open, declared in `<stdio.h>`:

- `stdout`, standard output, where `printf` writes.
- `stderr`, standard error, for diagnostics and progress.
- `stdin`, standard input, where `scanf` and `fgets` read.

`stderr` is *unbuffered*, so each write goes out immediately, because an error message you
never see is worse than a slow one. `stdout` is buffered, and how it is buffered depends on
where it points, which is the surprise.

## The three buffering modes

A stream is in one of three modes:

```text
unbuffered      every write goes straight out               (stderr)
line-buffered   the buffer flushes on each '\n'             (stdout to a terminal)
fully buffered  the buffer flushes only when it fills up    (stdout to a pipe or file)
```

The twist is in the last two. `stdout` is *line-buffered* when it points at a terminal, and
*fully buffered* when it points at a pipe or a file. The same program behaves differently
depending on what you connect it to, and that is exactly what catches people out when a
program that looked fine at the terminal is run from a script.

This program, `order.c`, writes two lines to `stdout` with a `stderr` line in between:

```c
#include <stdio.h>

int main(void) {
    printf("1: parsed request line\n");
    fprintf(stderr, "2: warning on stderr\n");
    printf("3: sent response\n");
    return 0;
}
```

Run it at the terminal, where `stdout` is line-buffered. Each `\n` flushes, so the three
lines come out in the order they were written:

```console
$ gcc -std=c23 -Wall -Wextra order.c -o order
$ ./order
1: parsed request line
2: warning on stderr
3: sent response
```

Now send `stdout` through a pipe, which makes it fully buffered. The two `printf` lines now
sit in the buffer until the program exits, while the `stderr` line, being unbuffered, leaves
at once. The `2>&1` sends `stderr` into the same pipe, and the result is reordered:

```console
$ ./order 2>&1 | cat
2: warning on stderr
1: parsed request line
3: sent response
```

Nothing was lost, but the warning jumped ahead of the request it was warning about.
The program did not change, only the destination did.

## Flushing on purpose

`fflush(stream)` empties a stream's buffer now, without waiting for a newline, a full buffer
or exit. Call it at the point where order matters, here in `flushed.c`, right before the
`stderr` write:

```c
#include <stdio.h>

int main(void) {
    printf("1: parsed request line\n");
    fflush(stdout);                       /* force the buffer out before we log */
    fprintf(stderr, "2: warning on stderr\n");
    printf("3: sent response\n");
    return 0;
}
```

Even through a pipe, the order is restored, because the first line is gone before the
warning is written:

```console
$ gcc -std=c23 -Wall -Wextra flushed.c -o flushed
$ ./flushed 2>&1 | cat
1: parsed request line
2: warning on stderr
3: sent response
```

## Setting the mode yourself

`setvbuf` changes a stream's buffering mode, and must be called before any data is written
to the stream. The mode is one of `_IONBF`, unbuffered, `_IOLBF`, line-buffered, or `_IOFBF`,
fully buffered. Forcing `stdout` to be line-buffered makes it flush on every newline no
matter where it points, as in `linebuf.c`:

```c
#include <stdio.h>

int main(void) {
    setvbuf(stdout, NULL, _IOLBF, 0);     /* force line buffering, even to a pipe */
    printf("1: parsed request line\n");
    fprintf(stderr, "2: warning on stderr\n");
    printf("3: sent response\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra linebuf.c -o linebuf
$ ./linebuf 2>&1 | cat
1: parsed request line
2: warning on stderr
3: sent response
```

That single line at the top of `main` is the usual fix for a long-running program whose
output is piped into a log. Line buffering gives you each line as it is produced, without an
explicit `fflush` after every `printf`.

```note
A normal `return` from `main`, or a call to `exit`, flushes every stream, which is why the
reordered output still arrived in full. The output you lose is the output that was still in
the buffer when the program died some other way, which the Mistakes box shows.
```

## Check yourself

```quiz
id: which-unbuffered
question: Which standard stream is unbuffered, so its writes appear immediately?
options:
  - text: "`stderr`"
    correct: true
    why: stderr is unbuffered so a diagnostic is never trapped in a buffer when the program is about to fail.
  - text: "`stdout`, always"
    why: stdout is buffered, line-buffered to a terminal and fully buffered to a pipe or file.
  - text: "`stdin`"
    why: stdin is an input stream, the question is about output, and the unbuffered output stream is stderr.
  - text: None, because all three are fully buffered.
    why: stderr is unbuffered by default, precisely so error output is not delayed.
explain: "`stderr` is unbuffered. `stdout` is line-buffered at a terminal and fully buffered otherwise, and that difference is what reorders output under a pipe."
```

```quiz
id: trace-buffering
question: "A program does `printf(\"A\\n\"); fprintf(stderr, \"B\\n\"); printf(\"C\\n\");` and is run as `./p 2>&1 | cat`. What is printed, and in what order?"
options:
  - text: "`B`, then `A`, then `C`."
    correct: true
    why: Through a pipe stdout is fully buffered, so A and C wait in the buffer until exit, and stderr's B is unbuffered and leaves first.
  - text: "`A`, `B`, `C`, in that order."
    why: That is the terminal order. Through a pipe stdout is fully buffered, so the stderr line overtakes the buffered stdout lines.
  - text: "`A`, `C`, then `B`."
    why: Close, but B is unbuffered and is written before A and C are flushed at exit, so B comes first, not last.
  - text: Only `B`, because the stdout lines are lost.
    why: Exit flushes stdout, so A and C do appear. They are only delayed, not dropped.
explain: "Piping makes stdout fully buffered. `B`, on unbuffered stderr, prints at once, and `A` and `C` stay buffered until exit flushes them, so the order is B, A, C."
```

## Build it yourself

```task
id: line-logger
title: A line-buffered echo
goal: |
  In `~/lab/io-and-errors/logger`, write `main.c` that reads lines from standard input
  with `fgets` and writes each one to standard output as `N: <line>`, numbering from 1.
  Stop at end of input. Force `stdout` to line buffering with `setvbuf` so each line is
  flushed as it is produced. For the input `get\nput\nhead\n` it must print:

  ```
  1: get
  2: put
  3: head
  ```

  The check pipes input in with `printf '...' | cy-run`, which feeds your program on standard
  input and prints only its standard output.
hints:
  - "`setvbuf(stdout, NULL, _IOLBF, 0);` as the first statement forces line buffering."
  - "`fgets(buf, sizeof buf, stdin)` returns `NULL` at end of input, so loop until then."
  - "`fgets` keeps the trailing newline, so `printf(\"%d: %s\", n, buf)` already ends the line."
folder: /home/learner/lab/io-and-errors/logger
setup: |
  mkdir -p /home/learner/lab/io-and-errors/logger
  cd /home/learner/lab/io-and-errors/logger
  [ -f main.c ] || cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      printf("TODO: number each input line\n");   /* replace with the real loop */
      return 0;
  }
  C
checks:
  - name: it numbers three piped lines
    run: printf 'get\nput\nhead\n' | cy-run /home/learner/lab/io-and-errors/logger
    expect: |-
      1: get
      2: put
      3: head
  - name: no input prints nothing
    run: printf '' | cy-run /home/learner/lab/io-and-errors/logger
    expect: ""
solution: |
  cd /home/learner/lab/io-and-errors/logger
  cat > main.c <<'C'
  #include <stdio.h>

  int main(void) {
      setvbuf(stdout, NULL, _IOLBF, 0);
      char line[256];
      int n = 0;
      while (fgets(line, sizeof line, stdin) != NULL)
          printf("%d: %s", ++n, line);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The output a buffer still holds when the program dies without a clean exit is lost. This
`lost.c` prints a progress line with no newline, so line buffering would not flush it
either, and crashes before it can exit:

```c
#include <stdio.h>

int main(void) {
    printf("progress: step 1 done");      /* no newline, no flush */
    int *p = nullptr;
    return *p;                            /* crash before exit flushes the buffer */
}
```

```console
$ gcc -std=c23 -Wall -Wextra lost.c -o lost
$ ./lost 2>&1 | cat
zsh: segmentation fault  ./lost 2>&1 |
zsh: done                cat
```

The two lines come from zsh, reporting each side of the pipeline, and the progress line never
appears. It was sitting in the fully buffered `stdout` when the segmentation fault killed the
process, and a crash does not flush. Diagnostics that must survive a crash belong on
`stderr`, which is unbuffered, or must follow an `fflush(stdout)`. This is also why debugging
output added with `printf` can seem to stop one line before the real crash.
````
