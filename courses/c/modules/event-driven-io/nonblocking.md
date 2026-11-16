---
id: nonblocking
title: "Non-blocking I/O"
summary: "Set a descriptor non-blocking so a read or write never puts the thread to sleep, and learn the one error that then means \"nothing right now\": EAGAIN."
minutes: 16
objectives:
  - Make a descriptor non-blocking with O_NONBLOCK and fcntl
  - Treat EAGAIN as "try later", not as a failure
  - Drain a readable descriptor in a loop until it would block
sources:
  - title: "fcntl(2) manual page"
    url: https://man7.org/linux/man-pages/man2/fcntl.2.html
  - title: "read(2) manual page"
    url: https://man7.org/linux/man-pages/man2/read.2.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
resources:
  - title: "open(2) manual page"
    url: https://man7.org/linux/man-pages/man2/open.2.html
    kind: reference
    note: The full list of open flags, including O_NONBLOCK and what it means per file type.
  - title: "errno(3) manual page"
    url: https://man7.org/linux/man-pages/man3/errno.3.html
    kind: reference
    note: Where EAGAIN and EWOULDBLOCK are defined, and the note that they may be equal.
---

Every `read` and `write` you have written so far **blocks**: if a `read` has no data yet,
the kernel puts your thread to sleep until some arrives. That is exactly right when a
thread has one job and nothing to do until the bytes come. It is exactly wrong when one
thread must watch a hundred connections at once, because a blocking `read` on the quiet
connection stops you from serving the ninety-nine that are ready. The whole of this
module is about serving many descriptors in one thread, and it rests on one change: make
the descriptors **non-blocking**, so a call that would have slept returns immediately
instead and says "nothing right now."

## Turning blocking off

A descriptor's blocking behaviour is one of its **file status flags**, the mutable flags
the kernel keeps per open file. You set `O_NONBLOCK` with `fcntl` and the `F_SETFL`
command. From then on, a `read` with no data ready and a `write` that would have to wait
for buffer space both return `-1` at once and set `errno` to `EAGAIN` instead of
sleeping.

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>
#include <string.h>

int main(void) {
    int pfd[2];
    pipe(pfd);
    fcntl(pfd[0], F_SETFL, O_NONBLOCK);   // read end non-blocking

    char buf[64];
    ssize_t n = read(pfd[0], buf, sizeof buf);
    if (n < 0 && errno == EAGAIN)
        printf("empty: read() = -1, errno = EAGAIN (%s)\n", strerror(errno));

    write(pfd[1], "packet", 6);

    n = read(pfd[0], buf, sizeof buf);
    if (n > 0)
        printf("ready: read() = %zd, got \"%.*s\"\n", n, (int)n, buf);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
empty: read() = -1, errno = EAGAIN (Resource temporarily unavailable)
ready: read() = 6, got "packet"
```

The first `read` found the pipe empty. A blocking read would have slept there until a
writer appeared; the non-blocking read returned `-1` with `errno == EAGAIN` and let the
program keep going. After a writer put six bytes in, the second `read` returned them
normally. **`EAGAIN`** ("resource temporarily unavailable") is the signal at the centre of
non-blocking I/O: it does not mean the descriptor is broken, it means it is not ready yet,
and you should come back when something tells you it is. Finding out when is the job of
`poll` and `epoll` in the next two lessons.

```note
Some code tests `errno == EWOULDBLOCK` instead. POSIX allows the two names to be the same
number or different ones; on Linux they are identical, so `EAGAIN` alone is enough here.
Portable code that must run on the rare system where they differ writes
`errno == EAGAIN || errno == EWOULDBLOCK`.
```

To set the flag without clobbering the others an open descriptor already carries (such as
`O_APPEND`), the careful idiom reads the flags first and adds to them:

```c
int flags = fcntl(fd, F_GETFL);
fcntl(fd, F_SETFL, flags | O_NONBLOCK);
```

A freshly made pipe has no other flags worth keeping, so the examples set `O_NONBLOCK`
directly; on a socket you inherited from `accept`, prefer the read-modify-write form.

## Draining to EAGAIN

Because a non-blocking `read` returns whatever is ready right now and no more, a single
call may not give you everything that has arrived. The pattern that empties a descriptor
is a loop that reads until it would block: each `read` that returns bytes is real data,
and the `read` that returns `-1` with `EAGAIN` is the signal that the buffer is empty and
you should stop.

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <fcntl.h>
#include <errno.h>

int main(void) {
    int pfd[2];
    pipe(pfd);
    fcntl(pfd[0], F_SETFL, O_NONBLOCK);

    // a sender dropped three records into the pipe at once
    write(pfd[1], "aa", 2);
    write(pfd[1], "bbb", 3);
    write(pfd[1], "cccc", 4);

    long total = 0;
    int reads = 0;
    char buf[8];
    for (;;) {
        ssize_t n = read(pfd[0], buf, sizeof buf);
        if (n > 0) { total += n; reads++; continue; }
        if (n < 0 && errno == EAGAIN) break;   // drained: stop, do not block
        if (n == 0) break;                     // EOF: writer closed
    }
    printf("drained %ld bytes in %d reads, then EAGAIN\n", total, reads);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
drained 9 bytes in 2 reads, then EAGAIN
```

Nine bytes went in across three writes; the pipe is a byte stream, so they arrived as one
run of nine bytes. The loop pulled eight into the first `read`, the last one into the
second, and the third `read` returned `EAGAIN`, which ended the loop without blocking. The
two cases that end a drain are different and both matter: `EAGAIN` means "empty for now,
come back later", while a `read` of `0` means **end of file**, the writer closed its end
and this descriptor is finished. Confuse them and you either spin forever on a closed
descriptor or hang waiting on an empty one.

```quiz
id: eagain-meaning
question: A non-blocking `read` returns -1 with `errno == EAGAIN`. What does that tell you?
options:
  - text: No data is ready right now; the descriptor is fine, try again when it signals readable.
    correct: true
    why: EAGAIN is the non-blocking "nothing yet"; the call would have blocked, so it returned instead.
  - text: The descriptor is broken and must be closed.
    why: EAGAIN is not an error about the descriptor; a readiness mechanism will tell you when to retry.
  - text: The connection reached end of file.
    why: End of file is a read of 0 bytes, not -1 with EAGAIN.
  - text: The read partially succeeded and must be repeated for the rest.
    why: -1 means no bytes were read at all; a short read returns a positive count smaller than asked.
explain: On a non-blocking descriptor, EAGAIN (equal to EWOULDBLOCK on Linux) means the call would have blocked and so returned at once. It is a "come back later", not a failure.
```

```quiz
id: drain-trace
question: "A non-blocking pipe holds 9 bytes. The loop does `read(fd, buf, 8)` repeatedly, counting a read as done only when it returns 8. What happens, or is it undefined?"
options:
  - text: It loops forever, because after reading 8 then 1 bytes the next read returns -1/EAGAIN, which the code never treats as done.
    correct: true
    why: The last read returns 1, not 8, and then EAGAIN; code that only stops on a return of exactly 8 never stops.
  - text: It reads 8 bytes once and exits cleanly.
    why: A second read returns the remaining 1 byte, and a third returns EAGAIN; the loop keeps going.
  - text: It is undefined behaviour to read a pipe in a loop.
    why: Looping reads on a pipe are well defined; the bug is the stop condition, not undefined behaviour.
  - text: The second read blocks until more data arrives.
    why: The descriptor is non-blocking, so the empty read returns EAGAIN rather than blocking.
explain: A drain loop must stop on EAGAIN (and on a 0-byte EOF), not on reading a fixed count. Bytes arrive in whatever sizes the stream delivers, so the final useful read is usually short.
```

## Drain a non-blocking pipe yourself

```task
id: drain-pipe
title: Drain a non-blocking pipe to EAGAIN
goal: |
  In `~/lab/event-driven-io/drain`, write `main.c` that makes a pipe, sets its read end
  non-blocking, writes the three records `"aa"`, `"bbb"` and `"cccc"` into the write end,
  then drains the read end in a loop until `read` returns `-1` with `errno == EAGAIN`,
  counting the bytes. Print exactly:

  ```
  drained 9 bytes, then EAGAIN
  ```
hints:
  - "`fcntl(pfd[0], F_SETFL, O_NONBLOCK)` makes the read end non-blocking."
  - "Loop: a positive return adds to the total; `-1` with `errno == EAGAIN` ends the loop."
  - "Include `<errno.h>` and read into a small buffer so the stream is read in more than one call."
folder: /home/learner/lab/event-driven-io/drain
setup: |
  mkdir -p /home/learner/lab/event-driven-io/drain
  cd /home/learner/lab/event-driven-io/drain
  [ -f main.c ] || cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <unistd.h>
  #include <fcntl.h>
  #include <errno.h>

  int main(void) {
      int pfd[2];
      pipe(pfd);
      /* TODO: set the read end non-blocking, write the three records,
         drain to EAGAIN counting bytes, then print the total */
      printf("drained 0 bytes, then EAGAIN\n");
      return 0;
  }
  C
checks:
  - name: all nine bytes are drained
    run: cy-run /home/learner/lab/event-driven-io/drain
    expect: "drained 9 bytes, then EAGAIN"
solution: |
  cd /home/learner/lab/event-driven-io/drain
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <unistd.h>
  #include <fcntl.h>
  #include <errno.h>

  int main(void) {
      int pfd[2];
      pipe(pfd);
      fcntl(pfd[0], F_SETFL, O_NONBLOCK);

      write(pfd[1], "aa", 2);
      write(pfd[1], "bbb", 3);
      write(pfd[1], "cccc", 4);

      long total = 0;
      char buf[8];
      for (;;) {
          ssize_t n = read(pfd[0], buf, sizeof buf);
          if (n > 0) { total += n; continue; }
          break;
      }
      printf("drained %ld bytes, then EAGAIN\n", total);
      return 0;
  }
  C
  cy-build .
```

````mistakes
The most common non-blocking bug is treating `EAGAIN` as a fatal error, usually by
reusing the blocking-code habit of "any `-1` from `read` is the end":

```c
    ssize_t n = read(pfd[0], buf, sizeof buf);
    if (n < 0) { perror("read"); exit(1); }   // wrong: EAGAIN is not fatal
```

```console
$ ./prog
read: Resource temporarily unavailable
$ echo "exit=$?"
exit=1
```

The program killed itself over an empty buffer. `EAGAIN` is the expected answer when a
non-blocking descriptor has nothing ready; it belongs in the loop condition, not in the
error path. Check for it by name before you treat a `-1` as a real failure.
````
