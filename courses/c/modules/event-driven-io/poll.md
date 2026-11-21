---
id: poll
title: "poll"
summary: "Wait on many descriptors with one call: poll takes an array of pollfd, sleeps until one is ready, and marks which, so a single thread can serve them all."
minutes: 16
objectives:
  - Build a pollfd array and wait on it with poll
  - Read readiness from revents, not events, and dispatch the ready descriptors
  - Recognise POLLHUP and POLLNVAL alongside POLLIN
sources:
  - title: "poll(2) manual page"
    url: https://man7.org/linux/man-pages/man2/poll.2.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
resources:
  - title: "select(2) manual page"
    url: https://man7.org/linux/man-pages/man2/select.2.html
    kind: reference
    note: The older interface poll replaces, and why its fixed-size fd_set and FD_SETSIZE limit hurt.
  - title: "poll(2) notes on POLLHUP and POLLNVAL"
    url: https://man7.org/linux/man-pages/man3/poll.3p.html
    kind: reference
    note: The POSIX page listing every poll event bit and when the kernel sets each one.
---

Non-blocking descriptors solved half the problem, because a `read` no longer traps the
thread. But you do not want to spin in a loop asking every descriptor "anything yet?" a
million times a second, burning a core to find out the answer is almost always "no". You want
to hand the kernel the whole set of descriptors and say "wake me when any of them is ready,
and tell me which". That call is `poll`. It is the first real building block of an event
loop, one thread, many descriptors, asleep until there is work.

## One call, many descriptors

`poll` takes an array of `struct pollfd`, one per descriptor you care about. In each entry
you set `fd` and `events`, a bitmask of what you are waiting for, `POLLIN` for "readable" and
`POLLOUT` for "writable". `poll` sleeps until at least one descriptor is ready or the timeout
runs out, then fills in each entry's `revents`, the returned events, with what happened, and
returns how many descriptors are ready. This `main.c` polls two pipes, only one of which has
data:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <poll.h>
#include <unistd.h>

int main(void) {
    int a[2], b[2];
    pipe(a);
    pipe(b);
    write(b[1], "x", 1);    // only b has data waiting

    struct pollfd fds[2] = {
        { .fd = a[0], .events = POLLIN },
        { .fd = b[0], .events = POLLIN },
    };
    int ready = poll(fds, 2, 1000);   // wait up to 1000 ms

    printf("poll returned %d\n", ready);
    for (int i = 0; i < 2; i++)
        printf("fd %d (%s) readable: %s\n",
               fds[i].fd, i == 0 ? "a" : "b",
               (fds[i].revents & POLLIN) ? "yes" : "no");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
poll returned 1
fd 3 (a) readable: no
fd 5 (b) readable: yes
```

Only pipe `b` had a byte waiting, so `poll` returned `1` and set `POLLIN` in `b`'s `revents`
but not `a`'s. The descriptor numbers are 3 and 5 because each pipe takes two, `a` gets 3 and
4, and `b` gets 5 and 6. The timeout was 1000 ms, but `poll` did not wait, because it returns
as soon as something is ready, and `b` already was. That is the shape of every event loop
built on `poll`. Call it, get back the count of ready descriptors, then walk the array and
handle each one whose `revents` shows it is ready. A timeout of `-1` means "wait forever",
and `0` means "check and return immediately without sleeping".

The division of labour between the two masks is the thing to hold onto. `events` is your
request, which you set and `poll` never changes. `revents` is the kernel's answer, which
`poll` writes and you read. Set one, test the other.

## The events the kernel can report on its own

`poll` can set bits in `revents` that you never asked for in `events`. Three are worth
knowing now. `POLLHUP` means the peer hung up. The other end of a pipe or socket closed, so
no more data is coming, though there may be buffered data still to read. `POLLERR` means an
error condition on the descriptor. `POLLNVAL` means the `fd` is not a valid open descriptor
at all, usually because you closed it and forgot to drop it from the array. You do not put
these in `events`, because the kernel reports them regardless, and you check for them in
`revents`. `hup.c` closes a pipe's write end with three bytes still unread:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <poll.h>
#include <unistd.h>

int main(void) {
    int pfd[2];
    pipe(pfd);
    write(pfd[1], "bye", 3);
    close(pfd[1]);                      // the writer leaves, with 3 bytes unread

    struct pollfd p = { .fd = pfd[0], .events = POLLIN };
    int n = poll(&p, 1, 0);
    printf("poll=%d  POLLIN=%d POLLHUP=%d\n", n,
           (p.revents & POLLIN)  ? 1 : 0,
           (p.revents & POLLHUP) ? 1 : 0);

    char buf[8];
    printf("read=%zd\n", read(pfd[0], buf, sizeof buf));   // the 3 buffered bytes
    printf("read=%zd\n", read(pfd[0], buf, sizeof buf));   // then end of file
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra hup.c -o hup
$ ./hup
poll=1  POLLIN=1 POLLHUP=1
read=3
read=0
```

Both bits came back. `POLLIN` says there is still data to read, the three bytes the writer
left behind, and `POLLHUP` says no more will ever come. The first `read` returns those 3
bytes, and the next returns 0, end of file. So a loop that sees `POLLHUP` should read what
is left before it closes the descriptor. This `main.c` polls a descriptor that is already
closed:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <poll.h>
#include <unistd.h>

int main(void) {
    int pfd[2];
    pipe(pfd);
    close(pfd[0]);                      // closed before polling it

    struct pollfd p = { .fd = pfd[0], .events = POLLIN };
    int n = poll(&p, 1, 0);
    printf("poll=%d  POLLIN=%d POLLNVAL=%d\n", n,
           (p.revents & POLLIN)   ? 1 : 0,
           (p.revents & POLLNVAL) ? 1 : 0);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
poll=1  POLLIN=0 POLLNVAL=1
```

The closed descriptor counts as "ready" in the sense that `poll` returned `1` for it, but the
readiness is `POLLNVAL`, not `POLLIN`. A loop that only ever tests `POLLIN` would treat this
entry as "nothing to do" and silently spin, because `poll` keeps returning the same invalid
descriptor every call. Test for the error bits, or remove a descriptor from the array the
moment you close it.

```quiz
id: events-vs-revents
question: Which field do you read to learn that a descriptor is now readable?
options:
  - text: "`revents`, the mask poll fills in with what happened."
    correct: true
    why: You set events as the request, and poll writes the result into revents for you to test.
  - text: "`events`, the mask you set before calling poll."
    why: events is your unchanged request, and poll never writes readiness there.
  - text: The return value of poll alone, without checking any field.
    why: The return value is only the count of ready descriptors, so you still check each one's revents to see which.
  - text: "`errno`, which poll sets to POLLIN."
    why: errno holds error codes, not poll event bits, and readiness is in revents.
explain: "`events` is the request you set, and `revents` is the answer poll writes. Set events, test revents."
```

```quiz
id: pollnval-trace
question: "You `close(fd)` but leave its `{ .fd = fd, .events = POLLIN }` entry in the array, then loop calling `poll` and handling only `POLLIN`. What happens?"
options:
  - text: "`poll` sets POLLNVAL for that entry every call and returns it as ready, and the POLLIN-only loop ignores it and spins."
    correct: true
    why: A closed fd yields POLLNVAL immediately and forever, so poll never blocks and the loop busy-waits.
  - text: "`poll` blocks forever because the closed fd is never readable."
    why: A closed fd is reported POLLNVAL at once, so poll returns immediately instead of blocking.
  - text: It is undefined behaviour to poll a closed descriptor.
    why: Polling a closed fd is well defined, and poll reports POLLNVAL for it. The bug is ignoring that bit.
  - text: "`poll` returns -1 and sets errno to EBADF for the whole call."
    why: One bad fd does not fail the whole call. poll flags it per entry with POLLNVAL and still reports the others.
explain: A closed fd left in the array is reported as POLLNVAL on every call, so poll returns immediately and a loop that only checks POLLIN turns into a busy spin. Drop an fd from the array when you close it, and test the error bits.
```

## Dispatch the ready descriptor

```task
id: poll-two
title: Report which pipe is readable
goal: |
  In `~/lab/event-driven-io/poll`, write `main.c` that makes two pipes `a` and `b`, writes
  one byte into `b`'s write end only, then polls both read ends with a 1000 ms timeout and
  prints the label of the one that `poll` reports readable. Print exactly:

  ```
  readable: b
  ```
hints:
  - "Build a `struct pollfd fds[2]` with `a[0]` and `b[0]`, each with `.events = POLLIN`."
  - "After `poll`, test `fds[i].revents & POLLIN` to find the ready entry."
  - "Only `b` has a byte written, so only its entry comes back with POLLIN set."
folder: /home/learner/lab/event-driven-io/poll
setup: |
  mkdir -p /home/learner/lab/event-driven-io/poll
  cd /home/learner/lab/event-driven-io/poll
  [ -f main.c ] || cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <poll.h>
  #include <unistd.h>

  int main(void) {
      int a[2], b[2];
      pipe(a);
      pipe(b);
      /* TODO: write a byte into b, poll both read ends, print the readable label */
      printf("readable: none\n");
      return 0;
  }
  C
checks:
  - name: poll names pipe b as readable
    run: cy-run /home/learner/lab/event-driven-io/poll
    expect: "readable: b"
solution: |
  cd /home/learner/lab/event-driven-io/poll
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <poll.h>
  #include <unistd.h>

  int main(void) {
      int a[2], b[2];
      pipe(a);
      pipe(b);
      write(b[1], "x", 1);

      struct pollfd fds[2] = {
          { .fd = a[0], .events = POLLIN },
          { .fd = b[0], .events = POLLIN },
      };
      poll(fds, 2, 1000);

      const char *name[2] = { "a", "b" };
      for (int i = 0; i < 2; i++)
          if (fds[i].revents & POLLIN)
              printf("readable: %s\n", name[i]);
      return 0;
  }
  C
  cy-build .
```

````mistakes
A subtle `poll` trap is setting the bit you want to test in the wrong field, writing the
request into `revents`. `wrongfield.c` does it on a pipe that already has a byte waiting:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <poll.h>
#include <unistd.h>

int main(void) {
    int pfd[2];
    pipe(pfd);
    write(pfd[1], "x", 1);              // the read end is readable right now

    struct pollfd p = { .fd = pfd[0] };
    p.revents = POLLIN;                 // wrong field: this is the kernel's output
    int n = poll(&p, 1, -1);
    if (p.events & POLLIN)              // and testing the request, not the answer
        printf("readable\n");
    printf("poll=%d\n", n);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra wrongfield.c -o wrongfield
$ timeout 3 ./wrongfield
$ echo "exit=$?"
exit=124
```

`poll` overwrites `revents` with its own result, so the value stored there is thrown away,
and `p.events` was never set, so it asks for nothing. With `events` at 0, `poll` waits only
for the bits it reports on its own, hangup, error and an invalid descriptor, and a healthy
pipe raises none of them. The program blocked until `timeout` killed it, beside a byte that
was ready the whole time, and even if `poll` had returned, the test of `p.events` could never
be true. Set `events` before the call and read `revents` after it, every time, because the
one you write is not the one you read.
````
