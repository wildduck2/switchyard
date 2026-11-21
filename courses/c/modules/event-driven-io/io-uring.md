---
id: io-uring
title: "io_uring"
summary: "Move from readiness to completion: submit real operations to the kernel through a shared ring and reap their results, with liburing doing the hard parts. Fewer syscalls than epoll, a different model to think in."
minutes: 22
objectives:
  - Submit an operation and reap its completion with liburing
  - Read the completion's res field as a return value or a negative errno
  - Contrast io_uring's completion model with epoll's readiness model
sources:
  - title: "io_uring(7) manual page"
    url: https://man7.org/linux/man-pages/man7/io_uring.7.html
  - title: "Efficient IO with io_uring (kernel.dk)"
    url: https://kernel.dk/io_uring.pdf
  - title: "Lord of the io_uring"
    url: https://unixism.net/loti/
resources:
  - title: "io_uring_prep_read(3) manual page"
    url: https://man7.org/linux/man-pages/man3/io_uring_prep_read.3.html
    kind: reference
    note: One of the many prep helpers. The pattern is the same for read, write, accept and more.
---

`epoll` tells you a descriptor is ready, and then you do the I/O yourself with a syscall.
Ready, read, ready, read, two syscalls per readable event, and under load the syscalls can
cost more than the work itself. *io_uring* changes the model. Instead of asking "is this
ready?" you submit the operation itself, "read these bytes from this descriptor", into a
queue the kernel shares with you, the kernel performs it, and you reap a *completion*
carrying the result. This is *completion-based* I/O, against epoll's *readiness-based* I/O.
The payoff is far fewer syscalls, often less than one per operation in the busy case, because
submissions and completions pass through memory both sides can see. The cost is a new model
and more moving parts, which is why nearly everyone uses *liburing*, the helper library that
hides the rings behind a handful of functions.

## Submit and reap

The flow is always the same four steps. Get a *submission queue entry*, an SQE, fill it in
with a prep helper, submit, then wait for a *completion queue entry*, a CQE, and read its
result. The simplest operation is a `nop`, which does nothing but travel through the rings,
so it shows the mechanism with no I/O in the way. This is `main.c`:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <liburing.h>

int main(void) {
    struct io_uring ring;
    if (io_uring_queue_init(8, &ring, 0) < 0) { perror("queue_init"); return 1; }

    struct io_uring_sqe *sqe = io_uring_get_sqe(&ring);
    io_uring_prep_nop(sqe);               // the simplest operation: do nothing
    io_uring_sqe_set_data(sqe, (void *)42);
    io_uring_submit(&ring);               // hand the submission queue to the kernel

    struct io_uring_cqe *cqe;
    io_uring_wait_cqe(&ring, &cqe);       // reap one completion
    printf("completion: res=%d user_data=%ld\n",
           cqe->res, (long)io_uring_cqe_get_data(cqe));
    io_uring_cqe_seen(&ring, cqe);        // return the CQE slot to the kernel

    io_uring_queue_exit(&ring);
    return 0;
}
```

liburing is a separate library, so the build links it with `-luring`. In the sandbox a task
carries that in a one-line `ldflags` file, and by hand you add it to the compile command:

```console
$ gcc -std=c23 -Wall -Wextra main.c -luring -o prog
$ ./prog
completion: res=0 user_data=42
```

`res=0` is the nop's result, success with nothing to report, and `user_data=42` is the value
you attached to the SQE and got back on the CQE, untouched. That `user_data` is io_uring's
answer to the same problem epoll's `data` field solves. It is how you match a completion to
the request that produced it, since completions can come back in any order.
`io_uring_cqe_seen` tells the kernel you are done with that CQE so its slot can be reused,
and if you skip it the completion queue fills.

## A real operation, and what res means

Swap the nop for a `read` and `res` becomes the number of bytes read, exactly what the `read`
syscall would have returned, but delivered as a completion. This `main.c` reads a pipe:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <liburing.h>

int main(void) {
    int pfd[2];
    pipe(pfd);
    write(pfd[1], "hello uring", 11);

    struct io_uring ring;
    io_uring_queue_init(8, &ring, 0);

    char buf[64] = {0};
    struct io_uring_sqe *sqe = io_uring_get_sqe(&ring);
    io_uring_prep_read(sqe, pfd[0], buf, sizeof buf, 0);   // async read of the pipe
    io_uring_submit(&ring);

    struct io_uring_cqe *cqe;
    io_uring_wait_cqe(&ring, &cqe);
    printf("read completion: res=%d bytes, got \"%.*s\"\n", cqe->res, cqe->res, buf);
    io_uring_cqe_seen(&ring, cqe);
    io_uring_queue_exit(&ring);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -luring -o prog
$ ./prog
read completion: res=11 bytes, got "hello uring"
```

The kernel did the read and handed back `res=11`. One rule about `res` matters more than any
other. On failure it is a *negative errno*, not `-1` with a separate `errno`. `errs.c` makes
two reads fail:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <string.h>
#include <unistd.h>
#include <sys/uio.h>
#include <liburing.h>

static void try_read(struct io_uring *ring, int fd, int flags, const char *what) {
    char buf[16];
    struct io_uring_sqe *sqe = io_uring_get_sqe(ring);
    io_uring_prep_read(sqe, fd, buf, sizeof buf, 0);
    sqe->rw_flags = flags;
    io_uring_submit(ring);

    struct io_uring_cqe *cqe;
    io_uring_wait_cqe(ring, &cqe);
    printf("%s: res=%d (%s)\n", what, cqe->res,
           cqe->res < 0 ? strerror(-cqe->res) : "bytes read");
    io_uring_cqe_seen(ring, cqe);
}

int main(void) {
    struct io_uring ring;
    io_uring_queue_init(8, &ring, 0);

    int pfd[2];
    pipe(pfd);
    try_read(&ring, pfd[0], RWF_NOWAIT, "empty pipe, RWF_NOWAIT");

    close(pfd[0]);
    try_read(&ring, pfd[0], 0, "closed descriptor");

    io_uring_queue_exit(&ring);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra errs.c -luring -o errs
$ ./errs
empty pipe, RWF_NOWAIT: res=-11 (Resource temporarily unavailable)
closed descriptor: res=-9 (Bad file descriptor)
```

A failed read reports `-EAGAIN`, which is `-11` on Linux, or `-EBADF`, which is `-9`, in `res`
itself. You check `if (cqe->res < 0)`, and `-cqe->res` is the error code, ready for
`strerror`. This is a real break from every syscall you have written, where the return was
`-1` and `errno` held the reason. Here the reason rides in the result.

The first read shows a second difference. It sets `RWF_NOWAIT` in the SQE's `rw_flags`,
which tells the kernel to fail at once instead of waiting. Without it, a read of an empty pipe
does not fail with `EAGAIN` at all, even when the pipe is `O_NONBLOCK`. The kernel keeps the
request in flight, waits for data itself, and posts the completion when the read finally
succeeds, so `io_uring_wait_cqe` blocks until then. That waiting is the job the event loop of
the earlier lessons did by hand.

The quiet advantage shows when you submit many operations at once. You can fill the
submission queue with a batch and hand all of them to the kernel in a single
`io_uring_submit`, then reap their completions as they finish. This is `batch.c`:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <liburing.h>

int main(void) {
    struct io_uring ring;
    if (io_uring_queue_init(8, &ring, 0) < 0) { perror("queue_init"); return 1; }

    for (long i = 0; i < 4; i++) {           // queue four operations
        struct io_uring_sqe *sqe = io_uring_get_sqe(&ring);
        io_uring_prep_nop(sqe);
        io_uring_sqe_set_data(sqe, (void *)i);
    }
    int submitted = io_uring_submit(&ring);   // one syscall for all four

    int reaped = 0;
    for (int i = 0; i < submitted; i++) {
        struct io_uring_cqe *cqe;
        io_uring_wait_cqe(&ring, &cqe);
        reaped++;
        io_uring_cqe_seen(&ring, cqe);
    }
    printf("submitted %d in one syscall, reaped %d completions\n", submitted, reaped);
    io_uring_queue_exit(&ring);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra batch.c -luring -o batch
$ ./batch
submitted 4 in one syscall, reaped 4 completions
```

The claim in that output is checkable. `strace` with `-e trace=io_uring_enter` shows only
calls to `io_uring_enter`, the system call that hands the queue to the kernel, and `-f`
follows any threads:

```console
$ strace -f -e trace=io_uring_enter ./batch
io_uring_enter(3, 4, 0, 0, NULL, 8)     = 4
submitted 4 in one syscall, reaped 4 completions
+++ exited with 0 +++
```

In a terminal strace colours its lines, and the last one is its note that the program exited
with status 0. One `io_uring_enter` on the ring's descriptor 3, submitting 4 entries, and it returned 4. The
four completions were then read from shared memory with no system call at all, because they
had already landed by the time the program looked. Under epoll each of those operations would
have been its own syscall after its own readiness notification. Here the syscall count is
spread across the batch, and with a kernel-side polling thread, the `IORING_SETUP_SQPOLL`
flag, it can reach zero on the hot path. That is the reason io_uring exists. It does what
epoll does, with far less time spent crossing into the kernel.

```quiz
id: uring-res-errno
question: "An io_uring read fails because the descriptor is bad. How does the completion report it?"
options:
  - text: "`cqe->res` is a negative errno, `-EBADF`, so you test `res < 0` and negate it for the code."
    correct: true
    why: io_uring puts the error in the result itself as a negated errno, unlike syscalls that return -1 and set errno.
  - text: "`cqe->res` is -1 and the global `errno` is set to EBADF."
    why: That is the classic syscall convention. io_uring carries the negated errno in res, with no errno involved.
  - text: "`io_uring_wait_cqe` returns -1 and no completion is produced."
    why: wait_cqe succeeds and hands you a completion, and the failure is inside that completion's res.
  - text: It is undefined behaviour to submit an operation that will fail.
    why: Submitting an operation that fails is normal, and the kernel completes it with a negative res describing the error.
explain: "A completion's `res` is the operation's result, a count or 0 on success and a negative errno on failure. There is no separate errno, and `-res` is the error code."
```

```quiz
id: uring-vs-epoll
question: What is the core difference between io_uring and epoll?
options:
  - text: epoll reports that a descriptor is ready and you do the I/O, while io_uring performs the I/O itself and reports the completed result.
    correct: true
    why: That is readiness-based versus completion-based, the fundamental model difference, and why io_uring needs fewer syscalls.
  - text: io_uring works only on sockets, while epoll works on any descriptor.
    why: io_uring handles reads, writes, accepts, timeouts and more across descriptor types, so the difference is the model.
  - text: epoll is asynchronous and io_uring is synchronous.
    why: It is the other way around in spirit. io_uring submits work to run asynchronously, while epoll only signals readiness.
  - text: They are the same mechanism with different function names.
    why: They are different models, readiness notification versus submitted-and-completed operations.
explain: epoll is readiness-based, so it says "ready" and you act. io_uring is completion-based, so you submit the operation, and the kernel does it and returns the result. The completion model is what makes it possible for io_uring to batch work and cut syscalls.
```

## Reap a completion yourself

```task
id: uring-read
title: Read a pipe through io_uring
goal: |
  In `~/lab/event-driven-io/uring`, write `main.c` that makes a pipe, writes the 11 bytes
  `"hello uring"` into it, then uses liburing to submit a `read` of the read end
  and reap its completion. Print exactly:

  ```
  io_uring read: 11 bytes
  ```

  The folder already has an `ldflags` file with `-luring`, so the graders link liburing for
  you.
hints:
  - "There are four steps, `io_uring_get_sqe`, `io_uring_prep_read(sqe, fd, buf, len, 0)`, `io_uring_submit` and `io_uring_wait_cqe`."
  - "The completion's `cqe->res` is the number of bytes read."
  - "Start the file with `#define _GNU_SOURCE` and `#include <liburing.h>`."
folder: /home/learner/lab/event-driven-io/uring
setup: |
  mkdir -p /home/learner/lab/event-driven-io/uring
  cd /home/learner/lab/event-driven-io/uring
  printf '%s' '-luring' > ldflags
  [ -f main.c ] || cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <unistd.h>
  #include <liburing.h>

  int main(void) {
      int pfd[2];
      pipe(pfd);
      write(pfd[1], "hello uring", 11);
      /* TODO: submit a read of pfd[0] with liburing and print the completion's res */
      printf("io_uring read: 0 bytes\n");
      return 0;
  }
  C
checks:
  - name: the read completion reports eleven bytes
    run: cy-run /home/learner/lab/event-driven-io/uring
    expect: "io_uring read: 11 bytes"
solution: |
  cd /home/learner/lab/event-driven-io/uring
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <unistd.h>
  #include <liburing.h>

  int main(void) {
      int pfd[2];
      pipe(pfd);
      write(pfd[1], "hello uring", 11);

      struct io_uring ring;
      io_uring_queue_init(8, &ring, 0);

      char buf[64] = {0};
      struct io_uring_sqe *sqe = io_uring_get_sqe(&ring);
      io_uring_prep_read(sqe, pfd[0], buf, sizeof buf, 0);
      io_uring_submit(&ring);

      struct io_uring_cqe *cqe;
      io_uring_wait_cqe(&ring, &cqe);
      printf("io_uring read: %d bytes\n", cqe->res);
      io_uring_cqe_seen(&ring, cqe);
      io_uring_queue_exit(&ring);
      return 0;
  }
  C
  cy-build .
```

````mistakes
`liburing.h` uses types like `sigset_t` that the standard headers only expose under a
strict C23 build when a feature-test macro is defined. Leave off `#define _GNU_SOURCE`, as
`nomacro.c` does, and the header will not compile:

```c
#include <stdio.h>
#include <liburing.h>

int main(void) {
    struct io_uring ring;
    io_uring_queue_init(8, &ring, 0);
    io_uring_queue_exit(&ring);
    return 0;
}
```

GCC points at the first type it cannot name and guesses a lookalike:

```console
$ gcc -std=c23 -Wall -Wextra nomacro.c -luring -o nm
In file included from nomacro.c:2:
/usr/include/liburing.h:235:24: error: unknown type name 'sigset_t'; did you mean 'size_t'?
  235 |                        sigset_t *sigmask) LIBURING_NOEXCEPT;
      |                        ^~~~~~~~
      |                        size_t
/usr/include/liburing.h:241:36: error: unknown type name 'sigset_t'; did you mean 'size_t'?
  241 |                                    sigset_t *sigmask) LIBURING_NOEXCEPT;
      |                                    ^~~~~~~~
      |                                    size_t
…
```

The cut lines are 15 more errors, all from inside `liburing.h`. Four more are `sigset_t`,
seven are `'AT_FDCWD' undeclared`, three are the unknown types `siginfo_t`, `idtype_t` and
`id_t`, and the last is an implicit declaration of `__io_uring_get_cqe`, fallout from the
others. That is 17 errors in all, from a file whose own code is fine. Clang reports the same cause with its own wording and no suggestion:

```console
$ clang -std=c23 -Wall -Wextra nomacro.c -luring -o nm
In file included from nomacro.c:2:
/usr/include/liburing.h:235:10: error: unknown type name 'sigset_t'
  235 |                        sigset_t *sigmask) LIBURING_NOEXCEPT;
      |                        ^
/usr/include/liburing.h:241:8: error: unknown type name 'sigset_t'
  241 |                                    sigset_t *sigmask) LIBURING_NOEXCEPT;
      |                                    ^
…
18 errors generated.
```

The fix is the first line of the file, `#define _GNU_SOURCE` before any include, so the
system headers expose `sigset_t`, `AT_FDCWD` and the rest that liburing's inline helpers
need. A wall of "unknown type name" errors from inside a system header is almost always a
missing feature-test macro. The header itself is fine.
````
