---
id: epoll
title: "epoll"
summary: "Scale readiness notification to thousands of descriptors with epoll's kernel-held interest set, and learn the one distinction that trips everyone: level-triggered against edge-triggered."
minutes: 22
objectives:
  - Build an epoll instance, register descriptors with epoll_ctl, and wait with epoll_wait
  - Explain why epoll scales where poll does not
  - Tell level-triggered from edge-triggered, and drain to EAGAIN under edge triggering
sources:
  - title: "epoll(7) manual page"
    url: https://man7.org/linux/man-pages/man7/epoll.7.html
  - title: "epoll_ctl(2) manual page"
    url: https://man7.org/linux/man-pages/man2/epoll_ctl.2.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
resources:
  - title: "epoll_wait(2) manual page"
    url: https://man7.org/linux/man-pages/man2/epoll_wait.2.html
    kind: reference
    note: The waiting call, its ready-event array and timeout, and the exact return value.
  - title: "epoll_create1(2) manual page"
    url: https://man7.org/linux/man-pages/man2/epoll_create1.2.html
    kind: reference
    note: Creating the epoll instance, and why EPOLL_CLOEXEC is the flag you usually want.
---

`poll` works, but it has a cost that grows with the number of descriptors. Every call hands
the kernel the entire array, the kernel scans all of it, and you scan all of it again on the
way out. With ten descriptors that is nothing. With ten thousand, almost all idle at any
instant, you copy and scan ten thousand entries to find the three that are ready, on every
single loop. `epoll` is Linux's answer. You register your descriptors once into a kernel-held
set, and then each wait returns only the descriptors that are ready. The per-call work scales
with the number of ready descriptors, not the number you are watching. nginx, Redis and most
other high-connection servers on Linux are built on it.

## The three calls

`epoll` is three functions. `epoll_create1` makes an epoll instance and returns a descriptor
for it. `epoll_ctl` adds, modifies, or removes a descriptor in the instance's *interest set*,
the kernel's record of what you are watching and what you want to know about each.
`epoll_wait` blocks until one or more of them is ready and fills an array with just those.
This `main.c` watches one pipe:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <sys/epoll.h>

int main(void) {
    int pfd[2];
    pipe(pfd);

    int ep = epoll_create1(0);
    struct epoll_event ev = { .events = EPOLLIN, .data.fd = pfd[0] };
    epoll_ctl(ep, EPOLL_CTL_ADD, pfd[0], &ev);   // watch the read end for readable

    write(pfd[1], "ready", 5);

    struct epoll_event out[4];
    int n = epoll_wait(ep, out, 4, 1000);        // returns only the ready ones
    printf("epoll_wait returned %d\n", n);
    for (int i = 0; i < n; i++)
        printf("fd %d is readable\n", out[i].data.fd);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
epoll_wait returned 1
fd 3 is readable
```

Two details carry the design. The `epoll_event` you pass to `epoll_ctl` has a `data` field,
a union, that the kernel stores and hands straight back to you when that descriptor is ready.
Here it holds the `fd`, but it can hold a pointer to your own per-connection struct, which is
how real servers find their connection state in constant time. And `epoll_wait` fills `out`
with only the ready events and returns their count, so you never scan idle descriptors. The
interest set lives in the kernel across calls, so you register once with `epoll_ctl`, not on
every wait.

## Level-triggered and edge-triggered

This distinction causes more event-loop bugs than anything else. By default an `epoll`
descriptor is *level-triggered*. `epoll_wait` reports a descriptor as ready whenever it is
ready, so as long as unread data sits in the buffer, every call keeps telling you about it.
Add the `EPOLLET` flag and the descriptor becomes *edge-triggered*. `epoll_wait` reports it
only when its readiness changes, when new data arrives, and says nothing more until the next
arrival, no matter how much you left unread.

The consequence is a rule you must follow under edge triggering and may ignore under level
triggering. When an edge-triggered descriptor wakes you, you must read it until it returns
`EAGAIN`, because that one notification is all you get for the data that is there now. The
`main.c` below registers a pipe both ways, writes ten bytes in one shot, and in each case
reads only four bytes per wakeup, never draining, so you can watch the two behaviours
diverge.

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <sys/epoll.h>

// Read `chunk` bytes per wakeup, never draining, and count how many
// times epoll_wait reports the pipe readable. `et` picks edge triggering.
static void demo(const char *label, int et, int chunk) {
    int pfd[2];
    pipe(pfd);
    write(pfd[1], "0123456789", 10);   // 10 bytes, all at once

    int ep = epoll_create1(0);
    struct epoll_event ev = { .events = EPOLLIN | (et ? EPOLLET : 0), .data.fd = pfd[0] };
    epoll_ctl(ep, EPOLL_CTL_ADD, pfd[0], &ev);

    int wakeups = 0;
    long got = 0;
    for (;;) {
        struct epoll_event out;
        int n = epoll_wait(ep, &out, 1, 100);   // 100 ms: times out once nothing is pending
        if (n == 0) break;
        wakeups++;
        char buf[16];
        ssize_t r = read(pfd[0], buf, chunk);   // read only `chunk`, do NOT drain
        if (r > 0) got += r;
    }
    printf("%-14s wakeups=%d bytes_read=%ld\n", label, wakeups, got);
}

int main(void) {
    demo("level, read 4", 0, 4);
    demo("edge, read 4",  1, 4);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
level, read 4  wakeups=3 bytes_read=10
edge, read 4   wakeups=1 bytes_read=4
```

Read this carefully, because the rest of the module builds on it. Level-triggered woke the
loop three times, for reads of 4, 4 and 2 bytes, and all ten bytes came out, because the
descriptor stayed ready until it was empty. Edge-triggered woke the loop exactly once, for
the single arrival of the ten bytes. The loop read four and left six, and since no new data
arrived, `epoll_wait` never reported the pipe again and the last six bytes were stranded. That
stranded data is the classic edge-triggered bug, a connection that goes silent because its
handler read one bufferful and returned, expecting to be called back, and never was.

The fix is to drain. Under edge triggering, when a descriptor wakes you, loop reading until
`EAGAIN`. That is also why edge-triggered descriptors must be non-blocking, because on a
blocking descriptor the read that finds the pipe empty would sleep instead of returning
`EAGAIN`. This `main.c` drains:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <fcntl.h>
#include <sys/epoll.h>

int main(void) {
    int pfd[2];
    pipe(pfd);
    fcntl(pfd[0], F_SETFL, O_NONBLOCK);   // edge triggering needs non-blocking fds
    write(pfd[1], "0123456789", 10);

    int ep = epoll_create1(0);
    struct epoll_event ev = { .events = EPOLLIN | EPOLLET, .data.fd = pfd[0] };
    epoll_ctl(ep, EPOLL_CTL_ADD, pfd[0], &ev);

    int wakeups = 0;
    long got = 0;
    for (;;) {
        struct epoll_event out;
        int n = epoll_wait(ep, &out, 1, 100);
        if (n == 0) break;
        wakeups++;
        char buf[16];
        for (;;) {                        // drain until EAGAIN: the rule under edge triggering
            ssize_t r = read(pfd[0], buf, sizeof buf);
            if (r > 0) { got += r; continue; }
            break;                        // EAGAIN means empty now, 0 means EOF, -1 otherwise an error
        }
    }
    printf("edge + drain   wakeups=%d bytes_read=%ld\n", wakeups, got);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra main.c -o prog
$ ./prog
edge + drain   wakeups=1 bytes_read=10
```

One wakeup, all ten bytes, because the handler drained the pipe before returning. Why choose
edge triggering at all, given the extra care? It gives fewer wakeups under load, and it is the
natural fit when one `epoll_wait` may report many descriptors and you want each handler to do
all its available work in one pass. Level triggering is more forgiving and the right default
while you are learning, and edge triggering is the tool you reach for when the wakeup rate
itself becomes the bottleneck.

```quiz
id: edge-strand-trace
question: "A pipe gets 10 bytes in one write. It is registered EPOLLIN | EPOLLET. The handler reads 4 bytes on each wakeup and returns, never looping. How many bytes does the loop ever read?"
options:
  - text: "4, because edge triggering reports the single arrival once and the handler never drains the rest."
    correct: true
    why: One edge gives one wakeup, and reading 4 and returning leaves 6 that no further notification ever announces.
  - text: "10, because epoll keeps reporting the pipe until it is empty."
    why: That is level-triggered behaviour. EPOLLET reports only on change, so it does not report the leftover again.
  - text: "0, because edge-triggered descriptors must be non-blocking or the read fails."
    why: The read of ready data succeeds, and the bug is the 6 bytes left unread.
  - text: It is undefined behaviour to read fewer bytes than are available.
    why: A short read is well defined. The problem is relying on another wakeup that edge triggering will not send.
explain: Edge triggering notifies you only when readiness changes. The one arrival gives one wakeup, and a handler that does not drain to EAGAIN strands whatever it did not read until more data happens to arrive.
```

```quiz
id: epoll-scaling
question: Why does epoll scale to many idle descriptors better than poll?
options:
  - text: The interest set lives in the kernel across calls, and each wait returns only the ready descriptors, so per-call work tracks the ready count instead of the total.
    correct: true
    why: You register once, and epoll_wait copies back only what is ready, avoiding the full scan poll repeats each call.
  - text: epoll descriptors are non-blocking, and poll descriptors are not.
    why: Blocking mode is independent of poll versus epoll, and either works with blocking or non-blocking fds.
  - text: epoll uses threads internally to watch each descriptor in parallel.
    why: epoll is a single kernel data structure with no thread per fd, and the win is avoiding the repeated full scan.
  - text: poll is limited to FD_SETSIZE descriptors and epoll is not.
    why: That limit is select's, and poll takes an arbitrary array. The scaling difference is the per-call scan.
explain: poll passes and scans the whole array every call. epoll keeps the interest set in the kernel and returns only ready events, so a wait costs work proportional to how many are ready, not how many you watch.
```

## Drain an edge-triggered pipe

```task
id: epoll-edge-drain
title: Drain an edge-triggered pipe in one wakeup
goal: |
  In `~/lab/event-driven-io/epoll`, write `main.c` that makes a pipe, sets its read end
  non-blocking, registers it with `EPOLLIN | EPOLLET`, writes the ten bytes `"0123456789"`
  in one write, then runs an `epoll_wait` loop, with a timeout of 100 ms and a break on a
  return of 0, that drains the pipe to `EAGAIN` on each wakeup, counting wakeups and bytes. Print
  exactly:

  ```
  wakeups=1 bytes=10
  ```
hints:
  - "Edge triggering needs the read end non-blocking, with `fcntl(pfd[0], F_SETFL, O_NONBLOCK)`."
  - "On each wakeup, loop `read` into a buffer until it returns <= 0, adding to the byte count."
  - "`epoll_wait(ep, &out, 1, 100)` returning 0 means nothing more is pending, so break."
folder: /home/learner/lab/event-driven-io/epoll
setup: |
  mkdir -p /home/learner/lab/event-driven-io/epoll
  cd /home/learner/lab/event-driven-io/epoll
  [ -f main.c ] || cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <unistd.h>
  #include <fcntl.h>
  #include <sys/epoll.h>

  int main(void) {
      int pfd[2];
      pipe(pfd);
      /* TODO: non-blocking read end, register EPOLLIN|EPOLLET, write 10 bytes,
         then an epoll_wait loop that drains to EAGAIN counting wakeups and bytes */
      printf("wakeups=0 bytes=0\n");
      return 0;
  }
  C
checks:
  - name: one wakeup drains all ten bytes
    run: cy-run /home/learner/lab/event-driven-io/epoll
    expect: "wakeups=1 bytes=10"
solution: |
  cd /home/learner/lab/event-driven-io/epoll
  cat > main.c <<'C'
  #define _GNU_SOURCE
  #include <stdio.h>
  #include <unistd.h>
  #include <fcntl.h>
  #include <sys/epoll.h>

  int main(void) {
      int pfd[2];
      pipe(pfd);
      fcntl(pfd[0], F_SETFL, O_NONBLOCK);
      write(pfd[1], "0123456789", 10);

      int ep = epoll_create1(0);
      struct epoll_event ev = { .events = EPOLLIN | EPOLLET, .data.fd = pfd[0] };
      epoll_ctl(ep, EPOLL_CTL_ADD, pfd[0], &ev);

      int wakeups = 0;
      long bytes = 0;
      for (;;) {
          struct epoll_event out;
          int n = epoll_wait(ep, &out, 1, 100);
          if (n == 0) break;
          wakeups++;
          char buf[16];
          for (;;) {
              ssize_t r = read(pfd[0], buf, sizeof buf);
              if (r > 0) { bytes += r; continue; }
              break;
          }
      }
      printf("wakeups=%d bytes=%ld\n", wakeups, bytes);
      return 0;
  }
  C
  cy-build .
```

````mistakes
Registering the same descriptor twice is a mistake the error message names plainly.
`EPOLL_CTL_ADD` is for a descriptor not yet in the set, and to change one already there you
use `EPOLL_CTL_MOD`. `twice.c` tries both:

```c
#define _GNU_SOURCE
#include <stdio.h>
#include <unistd.h>
#include <sys/epoll.h>

int main(void) {
    int pfd[2];
    pipe(pfd);
    int ep = epoll_create1(0);
    struct epoll_event ev = { .events = EPOLLIN, .data.fd = pfd[0] };

    epoll_ctl(ep, EPOLL_CTL_ADD, pfd[0], &ev);
    if (epoll_ctl(ep, EPOLL_CTL_ADD, pfd[0], &ev) < 0)   // add it a second time
        perror("second EPOLL_CTL_ADD");

    ev.events = EPOLLIN | EPOLLOUT;
    if (epoll_ctl(ep, EPOLL_CTL_MOD, pfd[0], &ev) == 0)  // the right call to change it
        printf("EPOLL_CTL_MOD changed the events\n");
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra twice.c -o twice
$ ./twice
second EPOLL_CTL_ADD: File exists
EPOLL_CTL_MOD changed the events
```

`EEXIST`, "File exists", means the descriptor is already in the interest set. Add once when
the connection appears, modify with `EPOLL_CTL_MOD` when you want to change the events, say
to start or stop watching for writable, and delete with `EPOLL_CTL_DEL` when it closes.
Treating `ADD` as "set the events" and calling it repeatedly is the usual cause of this.
````
