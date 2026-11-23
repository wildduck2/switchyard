---
id: timers-and-events
title: "timerfd and eventfd"
summary: "Turn a timer and a cross-thread wakeup into ordinary readable descriptors, so an event loop can wait on time and on signals from other threads the same way it waits on sockets."
minutes: 18
objectives:
  - Create a periodic timer as a descriptor with timerfd and read its expirations
  - Create a counting wakeup descriptor with eventfd and post to it
  - Explain why an event loop wants timers and wakeups as descriptors
sources:
  - title: "timerfd_create(2) manual page"
    url: https://man7.org/linux/man-pages/man2/timerfd_create.2.html
  - title: "eventfd(2) manual page"
    url: https://man7.org/linux/man-pages/man2/eventfd.2.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
resources:
  - title: "epoll(7) manual page"
    url: https://man7.org/linux/man-pages/man7/epoll.7.html
    kind: reference
    note: The loop these descriptors plug into, so timeouts and wakeups wait alongside sockets.
---

An event loop built on `epoll` can wait on anything that is a descriptor. The trouble is that
two things a real server constantly needs are not descriptors in their natural form. The
first is time, "wake me in 200 ms to retry" or "fire every second to flush stats". The second
is a wakeup from elsewhere. A worker thread finished a job and wants the loop to notice, or
you want to break the loop out of `epoll_wait` cleanly from a signal handler. Linux gives
both a descriptor face. `timerfd` makes a timer you can `read`, and `eventfd` makes a counter
you can `read` and `write`. Once they are descriptors, the loop waits on them exactly as it
waits on a socket, and the special cases disappear.

## timerfd: a timer you read

`timerfd_create` returns a descriptor tied to a clock. You arm it with `timerfd_settime`,
giving an initial delay and an optional repeat interval. When the timer fires, the descriptor
becomes readable, and reading it yields a `uint64_t`, the number of times it has expired
since you last read, which is normally `1` but can be more if you were slow to read a fast
timer. This `main.c` reads three ticks of a 10 ms timer:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <stdint.h>
#include <sys/timerfd.h>

int main(void) {
    int tfd = timerfd_create(CLOCK_MONOTONIC, 0);
    // first expiry after 10 ms, then every 10 ms
    struct itimerspec spec = {
        .it_value    = { .tv_sec = 0, .tv_nsec = 10 * 1000 * 1000 },
        .it_interval = { .tv_sec = 0, .tv_nsec = 10 * 1000 * 1000 },
    };
    timerfd_settime(tfd, 0, &spec, nullptr);

    uint64_t total = 0;
    for (int tick = 1; tick <= 3; tick++) {
        uint64_t expirations;
        read(tfd, &expirations, sizeof expirations);   // blocks until the timer fires
        total += expirations;
        printf("tick %d: read reported %llu expiration(s)\n",
               tick, (unsigned long long)expirations);
    }
    printf("handled %llu ticks, exiting\n", (unsigned long long)total);
    close(tfd);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
tick 1: read reported 1 expiration(s)
tick 2: read reported 1 expiration(s)
tick 3: read reported 1 expiration(s)
handled 3 ticks, exiting
```

Each `read` blocked until the next 10 ms expiry and returned `1`. `CLOCK_MONOTONIC` is the
clock that only ever counts forward and is not affected by someone setting the system time.
It is what you want for intervals and timeouts, as against `CLOCK_REALTIME` for wall-clock
deadlines. The `it_value` is the first firing and `it_interval` is the repeat, and an
`it_interval` of zero makes a one-shot timer. `nullptr`, the C23 null pointer constant, is
the last argument because the program does not want the old setting back.

The count matters when you read late. `late.c` arms the same 10 ms timer and then sleeps for
55 ms before its first `read`:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <stdint.h>
#include <time.h>
#include <unistd.h>
#include <sys/timerfd.h>

int main(void) {
    int tfd = timerfd_create(CLOCK_MONOTONIC, 0);
    struct itimerspec spec = {          // every 10 ms, starting in 10 ms
        .it_value    = { .tv_sec = 0, .tv_nsec = 10 * 1000 * 1000 },
        .it_interval = { .tv_sec = 0, .tv_nsec = 10 * 1000 * 1000 },
    };
    timerfd_settime(tfd, 0, &spec, nullptr);

    nanosleep(&(struct timespec){ .tv_nsec = 55 * 1000 * 1000 }, nullptr);   // be 55 ms late

    uint64_t expirations;
    read(tfd, &expirations, sizeof expirations);
    printf("one read after 55 ms reported %llu expirations\n", (unsigned long long)expirations);
    close(tfd);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra late.c -o late
$ ./late
one read after 55 ms reported 5 expirations
$ ./late
one read after 55 ms reported 6 expirations
```

The timer kept firing while nobody read it, and one `read` collected all of the expiries at
once. The sleep overshoots its 55 ms by a little, so on some runs a sixth expiry lands first.
A loop that assumed one expiry per read would fall behind by that many ticks. In an event loop
you would not `read` in a `for` loop like the first program. You would register `tfd` with
`epoll`, and when `epoll_wait` reports it readable, read the expiration count and run
whatever was due, once per expiry if each one matters. The timer has become just another
ready descriptor.

## eventfd: a counter you can post to

`eventfd` creates a descriptor wrapping a 64-bit counter. A `write` of a value `v` adds `v` to
the counter, and a `read` returns the counter and, by default, resets it to zero. That is
exactly the shape of "something happened N times, tell me". One thread or a signal handler
`write`s to post an event, and the loop's `read` collects however many accumulated. This
`main.c` tries both modes:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <stdint.h>
#include <sys/eventfd.h>

int main(void) {
    // default counter mode: a read returns the accumulated total and resets it to 0
    int efd = eventfd(0, 0);
    uint64_t one = 1, five = 5;
    write(efd, &one, 8);
    write(efd, &one, 8);
    write(efd, &five, 8);    // three posts: 1 + 1 + 5

    uint64_t count;
    read(efd, &count, 8);
    printf("counter mode: read returned %llu\n", (unsigned long long)count);
    close(efd);

    // semaphore mode: each read returns 1 and decrements, so N posts need N reads
    int sfd = eventfd(0, EFD_SEMAPHORE);
    uint64_t three = 3;
    write(sfd, &three, 8);
    uint64_t v, total = 0;
    int reads = 0;
    for (int i = 0; i < 3; i++) { read(sfd, &v, 8); total += v; reads++; }
    printf("semaphore mode: %d reads, each returned 1, total %llu\n",
           reads, (unsigned long long)total);
    close(sfd);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
counter mode: read returned 7
semaphore mode: 3 reads, each returned 1, total 3
```

In the default mode the three posts of 1, 1 and 5 collapsed into a single `read` of 7, so the
loop learns the total since it last looked, no matter how many writers contributed. The
`EFD_SEMAPHORE` flag changes that to one event per `read`. A counter of 3 is drained by three
reads of 1 each, which fits a work queue where each event is one unit of work to handle
separately. A read or a write moves exactly eight bytes, the size of the counter, and the
buffer you pass must hold at least eight. That constraint is the first thing people get
wrong, and the Mistakes box below shows what the kernel says when you break it.

```quiz
id: eventfd-counter-trace
question: "An eventfd is created with `eventfd(0, 0)`. A program writes 1, then 1, then 5, then does one `read`. What does the read return?"
options:
  - text: "7, the sum of the three posts, and the counter resets to 0."
    correct: true
    why: In default mode writes add to the counter and one read returns the accumulated total, then clears it.
  - text: "1, the first value written."
    why: Writes accumulate, so the read returns the sum of all three posts.
  - text: "3, the number of writes."
    why: The read returns the sum of the values written, 1 + 1 + 5, which is 7.
  - text: It is undefined because three writes without reads overflow the eventfd.
    why: The counter holds values up to 2^64 - 2, and three small posts are well within range and add up.
explain: A default eventfd is an accumulating counter. Writes add their values, and a read returns the total since the last read and resets it. Here 1 + 1 + 5 = 7.
```

```quiz
id: timerfd-why
question: Why turn a timer into a timerfd instead of using a signal or a sleep?
options:
  - text: A descriptor can be waited on by epoll alongside sockets, so timeouts and I/O share one loop with no signal handler.
    correct: true
    why: The gain is uniformity, because the timer becomes a ready descriptor the existing loop already knows how to wait on.
  - text: A timerfd is more accurate than any other timer on Linux.
    why: Accuracy comes from the clock, not the descriptor, and the benefit is that it plugs into the event loop.
  - text: Signals cannot be used for timing on Linux at all.
    why: Signals can carry timers, through setitimer and timer_create, but they interrupt the program instead of fitting a descriptor-based loop.
  - text: A sleep blocks the thread, but a timerfd runs the handler on a separate kernel thread.
    why: timerfd does not spawn a thread. It makes the timer a descriptor your single loop reads when it fires.
explain: An event loop waits on descriptors. timerfd and eventfd give time and cross-thread wakeups a descriptor face, so they wait in the same epoll call as every socket, with no signal handler and no blocking sleep.
```

## Count timer ticks through a descriptor

```task
id: timer-ticks
title: Wait for five timer expirations
goal: |
  In `~/lab/event-driven-io/ticks`, write `main.c` that creates a `CLOCK_MONOTONIC`
  timerfd firing every 20 ms, then reads it in a loop, summing the expiration counts, until
  it has seen at least five expirations. Then print exactly:

  ```
  ticks: 5
  ```
hints:
  - "Arm it with `it_value` and `it_interval` both set to 20 ms (20000000 ns)."
  - "Each `read` of the timerfd yields a `uint64_t` expiration count, so add it to a running total."
  - "Loop while the total is below 5, then print the line."
folder: /home/learner/lab/event-driven-io/ticks
setup: |
  mkdir -p /home/learner/lab/event-driven-io/ticks
  cd /home/learner/lab/event-driven-io/ticks
  [ -f main.c ] || cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <stdint.h>
  #include <unistd.h>
  #include <sys/timerfd.h>

  int main(void) {
      int tfd = timerfd_create(CLOCK_MONOTONIC, 0);
      /* TODO: arm a 20 ms periodic timer, read until 5 expirations, then print */
      (void)tfd;
      printf("ticks: 0\n");
      return 0;
  }
  C
checks:
  - name: the loop waits for five expirations
    run: cy-run /home/learner/lab/event-driven-io/ticks
    timeout: 10
    expect: "ticks: 5"
solution: |
  cd /home/learner/lab/event-driven-io/ticks
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <stdint.h>
  #include <unistd.h>
  #include <sys/timerfd.h>

  int main(void) {
      int tfd = timerfd_create(CLOCK_MONOTONIC, 0);
      struct itimerspec spec = {
          .it_value    = { .tv_sec = 0, .tv_nsec = 20000000 },
          .it_interval = { .tv_sec = 0, .tv_nsec = 20000000 },
      };
      timerfd_settime(tfd, 0, &spec, nullptr);

      uint64_t total = 0;
      while (total < 5) {
          uint64_t exp;
          read(tfd, &exp, sizeof exp);
          total += exp;
      }
      printf("ticks: 5\n");
      close(tfd);
      return 0;
  }
  C
  cy-build .
```

````mistakes
A read on an `eventfd` or a `timerfd`, and a write on an `eventfd`, must use an 8-byte
`uint64_t`. Hand it a smaller type and the kernel refuses. `small.c` tries a 4-byte read,
then a 16-byte one:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <stdint.h>
#include <unistd.h>
#include <sys/eventfd.h>

int main(void) {
    int efd = eventfd(0, 0);
    uint64_t one = 1;
    write(efd, &one, 8);

    uint32_t small;                     // 4 bytes, not 8
    ssize_t n = read(efd, &small, sizeof small);
    if (n < 0) perror("read");

    uint64_t big[2];                    // 16 bytes is fine: the read takes 8
    n = read(efd, big, sizeof big);
    printf("16-byte buffer: read returned %zd, counter was %llu\n", n, (unsigned long long)big[0]);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra small.c -o small
$ ./small
read: Invalid argument
16-byte buffer: read returned 8, counter was 1
```

`EINVAL`, "Invalid argument", is the kernel rejecting a buffer shorter than eight bytes. The
failed read took nothing, so the counter was still 1 when the larger buffer came along, and
that read returned 8, the counter's size, not the 16 it was offered. Both descriptors speak
one fixed-width counter at a time, so declare the variable `uint64_t` and pass `sizeof` it,
never a 4-byte `int`.
````
