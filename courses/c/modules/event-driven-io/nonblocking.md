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

Every `read` and `write` you have written so far *blocks*. If a `read` has no data yet, the
kernel puts your thread to sleep until some arrives. That is exactly right when a thread has
one job and nothing to do until the bytes come. It is exactly wrong when one thread must watch
a hundred connections at once, because a blocking `read` on the quiet connection stops you
from serving the ninety-nine that are ready. This module is about serving many descriptors in
one thread, and it rests on one change. Make the descriptors *non-blocking*, so a call that
would have slept returns immediately instead and says "nothing right now".

## Turning blocking off

A descriptor's blocking behaviour is one of its *file status flags*, the mutable flags the
kernel keeps per open file. You set `O_NONBLOCK` with `fcntl` and the `F_SETFL` command. From
then on, a `read` with no data ready and a `write` that would have to wait for buffer space
both return `-1` at once and set `errno` to `EAGAIN` instead of sleeping. This `main.c` tries
it on a pipe:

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

The first `read` found the pipe empty. A blocking read would have slept there until a writer
appeared, but the non-blocking read returned `-1` with `errno == EAGAIN` and the program kept
going. After the program itself wrote six bytes in, the second `read` returned them normally.
`EAGAIN`, "resource temporarily unavailable", is the signal at the centre of non-blocking I/O.
It does not mean the descriptor is broken. It means it is not ready yet, and you should come
back when something tells you it is. Finding out when is the job of `poll` and `epoll` in the
next two lessons.

```note
Some code tests `errno == EWOULDBLOCK` instead. POSIX allows the two names to be the same
number or different ones. On Linux they are identical, so `EAGAIN` alone is enough here.
Portable code that must run on the rare system where they differ writes
`errno == EAGAIN || errno == EWOULDBLOCK`.
```

To set the flag without clobbering the others an open descriptor already carries, such as
`O_APPEND`, the careful idiom reads the flags first and adds to them:

```c
int flags = fcntl(fd, F_GETFL);
fcntl(fd, F_SETFL, flags | O_NONBLOCK);
```

A freshly made pipe has no other flags worth keeping, so the examples set `O_NONBLOCK`
directly. On a descriptor that came from somewhere else, such as one inherited from a parent
process, prefer the read-modify-write form.

## Draining to EAGAIN

Because a non-blocking `read` returns whatever is ready right now and no more, a single call
may not give you everything that has arrived. The pattern that empties a descriptor is a loop
that reads until it would block. Each `read` that returns bytes is real data, and the `read`
that returns `-1` with `EAGAIN` is the signal that the buffer is empty and you should stop.
This `main.c` drains a pipe that holds three records:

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
        if (n < 0) { perror("read"); return 1; }  // a real error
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

Nine bytes went in across three writes, and since the pipe is a byte stream, they arrived as
one run of nine bytes. The loop pulled eight into the first `read`, the last one into the
second, and the third `read` returned `EAGAIN`, which ended the loop without blocking. The two
cases that end a drain are different, and both matter. `EAGAIN` means "empty for now, come
back later", while a `read` of `0` means *end of file*, the writer closed its end and this
descriptor is finished. Confuse them and you spin forever either way. Treat `0` as "try
later" and you keep reading a descriptor whose writer is gone. Wait for `0` alone and you keep
reading an open, empty pipe that answers `EAGAIN` and never reports end of file.

```quiz
id: eagain-meaning
question: A non-blocking `read` returns -1 with `errno == EAGAIN`. What does that tell you?
options:
  - text: No data is ready right now. The descriptor is fine, so try again when it signals readable.
    correct: true
    why: EAGAIN is the non-blocking "nothing yet". The call would have blocked, so it returned instead.
  - text: The descriptor is broken and must be closed.
    why: EAGAIN says nothing is wrong with the descriptor, and a readiness mechanism will tell you when to retry.
  - text: The connection reached end of file.
    why: End of file is a read of 0 bytes, not -1 with EAGAIN.
  - text: The read partially succeeded and must be repeated for the rest.
    why: -1 means no bytes were read at all, and a short read returns a positive count smaller than asked.
explain: On a non-blocking descriptor, EAGAIN, which equals EWOULDBLOCK on Linux, means the call would have blocked and so returned at once. It means "come back later", and nothing has failed.
```

```quiz
id: drain-trace
question: "A non-blocking pipe holds 9 bytes, and its write end is still open. A loop calls `read(fd, buf, 8)` and stops only when `read` returns 0. What happens?"
options:
  - text: It spins forever. After 8 and then 1 byte, every further read returns -1 with EAGAIN, never 0, because the writer has not closed.
    correct: true
    why: An open, empty pipe answers EAGAIN, and only a closed write end produces the 0 the loop waits for.
  - text: It reads 8 bytes, then 1, then gets 0 and exits cleanly.
    why: A read of 0 needs the write end closed. With the writer open, the empty pipe returns -1 with EAGAIN.
  - text: It is undefined behaviour to read a pipe in a loop.
    why: Looping reads on a pipe are well defined. The bug is the stop condition.
  - text: The third read blocks until more data arrives.
    why: The descriptor is non-blocking, so the empty read returns EAGAIN instead of blocking.
explain: A drain loop must stop on EAGAIN as well as on a 0-byte EOF. While the writer is open, an empty non-blocking pipe answers EAGAIN, never 0, so a loop that waits for 0 spins at full speed.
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
  - "In the loop, a positive return adds to the total, and `-1` with `errno == EAGAIN` ends the loop."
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
The most common non-blocking bug is treating `EAGAIN` as a fatal error, usually by reusing
the blocking-code habit of "any `-1` from `read` is the end". `fatal.c` does that:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <stdlib.h>
#include <unistd.h>
#include <fcntl.h>

int main(void) {
    int pfd[2];
    pipe(pfd);
    fcntl(pfd[0], F_SETFL, O_NONBLOCK);

    char buf[64];
    ssize_t n = read(pfd[0], buf, sizeof buf);
    if (n < 0) { perror("read"); exit(1); }   // wrong: EAGAIN is not fatal
    printf("read %zd bytes\n", n);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra fatal.c -o fatal
$ ./fatal
read: Resource temporarily unavailable
$ echo "exit=$?"
exit=1
```

The program gave up over an empty buffer. `EAGAIN` is the expected answer when a
non-blocking descriptor has nothing ready, and it belongs in the loop condition, not in the
error path. Check for it by name before you treat a `-1` as a real failure.
````
