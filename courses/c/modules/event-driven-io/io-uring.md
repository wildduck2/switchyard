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
    note: One of the many prep helpers; the pattern is the same for read, write, accept and more.
---

`epoll` tells you a descriptor is *ready*, and then you do the I/O yourself with a
syscall: ready, read, ready, read, two syscalls per readable event, more under load than
the work itself. **io_uring** changes the model. Instead of asking "is this ready?" you
submit the operation itself ("read these bytes from this descriptor") into a queue the
kernel shares with you, the kernel performs it, and you reap a **completion** carrying the
result. This is **completion-based** I/O, against epoll's **readiness-based** I/O. The
payoff is far fewer syscalls, often zero per operation in the busy case, because
submissions and completions pass through memory both sides can see. The cost is a new model
and more moving parts, which is why nearly everyone uses **liburing**, the helper library
that hides the rings behind a handful of functions.

## Submit and reap

The flow is always the same four steps: get a **submission queue entry** (SQE), fill it in
with a prep helper, submit, then wait for a **completion queue entry** (CQE) and read its
result. The simplest operation is a `nop`, which does nothing but travel through the rings,
so it shows the mechanism with no I/O in the way.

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
carries that in a one-line `ldflags` file; by hand you add it to the compile command:

```console
$ gcc -std=c23 -Wall -Wextra main.c -luring -o prog
$ ./prog
completion: res=0 user_data=42
```

`res=0` is the nop's result (success, nothing to report), and `user_data=42` is the value
you attached to the SQE and got back on the CQE, untouched. That `user_data` is io_uring's
answer to the same problem epoll's `data` field solves: it is how you match a completion to
the request that produced it, since completions can come back in any order. `io_uring_cqe_seen`
tells the kernel you are done with that CQE so its slot can be reused; skip it and the
completion queue fills.

## A real operation, and what res means

Swap the nop for a `read` and `res` becomes the number of bytes read, exactly what the
`read` syscall would have returned, but delivered as a completion.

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

The kernel did the read and handed back `res=11`. One rule about `res` matters more than
any other: on failure it is a **negative errno**, not `-1` with a separate `errno`. A read
that would have failed with `EAGAIN` reports `res == -EAGAIN` (that is, `-11` on Linux);
a closed descriptor gives `res == -EBADF`. You check `if (cqe->res < 0)` and the magnitude
is the error code. This is a real break from every syscall you have written, where the
return was `-1` and `errno` held the reason; here the reason rides in the result itself.

The quiet advantage shows when you submit many operations at once. You can fill the
submission queue with a batch and hand all of them to the kernel in a single
`io_uring_submit`, then reap their completions as they finish.

```c
    for (long i = 0; i < 4; i++) {           // queue four operations
        struct io_uring_sqe *sqe = io_uring_get_sqe(&ring);
        io_uring_prep_nop(sqe);
        io_uring_sqe_set_data(sqe, (void *)i);
    }
    int submitted = io_uring_submit(&ring);   // one syscall for all four
```

```console
$ ./batch
submitted 4 in one syscall, reaped 4 completions
```

Four operations, one submission syscall. Under epoll each of those would have been its own
syscall after its own readiness notification; here the syscall count is amortised across the
batch, and with further features (polled queues) it can reach zero on the hot path. That is
the reason io_uring exists: not that it does what epoll cannot, but that it does it with far
less time spent crossing into the kernel.

```quiz
id: uring-res-errno
question: "An io_uring read fails because the descriptor is bad. How does the completion report it, or is it undefined?"
options:
  - text: "`cqe->res` is a negative errno, `-EBADF`; you test `res < 0` and negate it for the code."
    correct: true
    why: io_uring puts the error in the result itself as a negated errno, unlike syscalls that return -1 and set errno.
  - text: "`cqe->res` is -1 and the global `errno` is set to EBADF."
    why: That is the classic syscall convention; io_uring instead carries the negated errno in res, with no errno involved.
  - text: "`io_uring_wait_cqe` returns -1 and no completion is produced."
    why: wait_cqe succeeds and hands you a completion; the failure is inside that completion's res, not in wait_cqe.
  - text: It is undefined behaviour to submit an operation that will fail.
    why: Submitting an operation that fails is normal; the kernel completes it with a negative res describing the error.
explain: "A completion's `res` is the operation's result: a count or 0 on success, a negative errno on failure. There is no separate errno; `-res` is the error code."
```

```quiz
id: uring-vs-epoll
question: What is the core difference between io_uring and epoll?
options:
  - text: epoll reports that a descriptor is ready and you do the I/O; io_uring performs the I/O itself and reports the completed result.
    correct: true
    why: "That is readiness-based versus completion-based: the fundamental model difference, and why io_uring needs fewer syscalls."
  - text: io_uring works only on sockets, while epoll works on any descriptor.
    why: io_uring handles reads, writes, accepts, timeouts and more across descriptor types; the difference is the model, not the scope.
  - text: epoll is asynchronous and io_uring is synchronous.
    why: "It is the other way around in spirit: io_uring submits work to run asynchronously, while epoll only signals readiness."
  - text: They are the same mechanism with different function names.
    why: "They are different models: readiness notification versus submitted-and-completed operations."
explain: epoll is readiness-based (it says "ready", you act); io_uring is completion-based (you submit the operation, the kernel does it and returns the result). The completion model is what lets io_uring batch work and cut syscalls.
```

## Reap a completion yourself

```task
id: uring-read
title: Read a pipe through io_uring
goal: |
  In `~/lab/event-driven-io/uring`, write `main.c` that makes a pipe, writes
  `"hello uring"` (11 bytes) into it, then uses liburing to submit a `read` of the read end
  and reap its completion. Print exactly:

  ```
  io_uring read: 11 bytes
  ```

  The folder already has an `ldflags` file with `-luring`, so the graders link liburing for
  you.
hints:
  - "Four steps: `io_uring_get_sqe`, `io_uring_prep_read(sqe, fd, buf, len, 0)`, `io_uring_submit`, `io_uring_wait_cqe`."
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
`liburing.h` pulls in types like `sigset_t` that the standard headers only expose with the
GNU feature macro defined. Leave off `#define _GNU_SOURCE` and the header will not compile:

```c
#include <liburing.h>   // no _GNU_SOURCE above it
```

GCC points at the first type it cannot name and guesses a lookalike:

```console
$ gcc -std=c23 -Wall -Wextra main.c -luring -o prog
In file included from main.c:2:
/usr/include/liburing.h:235:24: error: unknown type name 'sigset_t'; did you mean 'size_t'?
  235 |                        sigset_t *sigmask) LIBURING_NOEXCEPT;
      |                        ^~~~~~~~
      |                        size_t
```

Clang reports the same cause with its own wording and no suggestion:

```console
$ clang -std=c23 -Wall -Wextra main.c -luring -o prog
In file included from main.c:2:
/usr/include/liburing.h:235:10: error: unknown type name 'sigset_t'
  235 |                        sigset_t *sigmask) LIBURING_NOEXCEPT;
      |                        ^
```

The fix is the first line of the file: `#define _GNU_SOURCE` before any include, so the
system headers expose `sigset_t`, `AT_FDCWD` and the rest that liburing's inline helpers
need. A wall of "unknown type name" errors from inside a system header is almost always a
missing feature-test macro, not a broken header.
````
