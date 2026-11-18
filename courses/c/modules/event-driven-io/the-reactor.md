---
id: the-reactor
title: "The reactor pattern"
summary: "Give an event loop a shape that scales to a real program: register each descriptor with a handler, then let one dispatch loop wait, find the ready descriptors, and call their handlers."
minutes: 20
objectives:
  - Separate a server into a dispatch loop and per-descriptor handlers
  - Map a ready descriptor back to its handler and user data in the loop
  - Explain why every handler must drain its descriptor and return quickly
sources:
  - title: "epoll(7) manual page"
    url: https://man7.org/linux/man-pages/man7/epoll.7.html
  - title: "The Linux Programming Interface"
    url: https://man7.org/tlpi/
  - title: "The Reactor pattern (Schmidt)"
    url: https://www.dre.vanderbilt.edu/~schmidt/PDF/reactor-siemens.pdf
resources:
  - title: "epoll_wait(2) manual page"
    url: https://man7.org/linux/man-pages/man2/epoll_wait.2.html
    kind: reference
    note: The ready-event array whose data field carries your handler pointer back to you.
---

You now have every piece: non-blocking descriptors, `epoll` to wait on many of them, and
`timerfd` and `eventfd` so timers and wakeups join the same wait. What is missing is
structure. A server that writes its logic inline after `epoll_wait`, with a growing chain
of "if this fd then that", becomes unreadable as soon as it handles more than one kind of
descriptor. The **reactor pattern** is the structure that fixes this. You register each
descriptor together with a **handler**, a function to call when it is ready, and a single
**dispatch loop** does nothing but wait, find which descriptors are ready, and call their
handlers. The loop never knows what a handler does; a handler never knows about the loop.
That separation is what lets a reactor grow to serve sockets, timers and wakeups at once
without the loop itself changing.

## The interface

A reactor is a small object with four operations: register a descriptor with its handler,
remove one, ask the loop to stop, and run. The handler is a function pointer, and each
registration carries a `void *` of your own so the handler can find its state.

```c
#ifndef REACTOR_H
#define REACTOR_H

struct reactor;
typedef void (*handler_fn)(struct reactor *r, int fd, void *data);

struct reactor *reactor_new(void);
int  reactor_add(struct reactor *r, int fd, handler_fn cb, void *data);
void reactor_del(struct reactor *r, int fd);
void reactor_stop(struct reactor *r);
int  reactor_run(struct reactor *r);   // dispatch until stopped; returns events handled
void reactor_free(struct reactor *r);

#endif
```

`reactor_add` wraps `epoll_ctl(EPOLL_CTL_ADD)` and records the handler and its data beside
the descriptor. `reactor_del` wraps `EPOLL_CTL_DEL` and forgets it. The one that matters is
`reactor_run`, the dispatch loop: it calls `epoll_wait`, and for each ready descriptor it
looks up the handler that was registered for that descriptor and calls it. The lookup is
the heart of the pattern, turning "fd 7 is ready" back into "call this connection's
handler with its state."

```c
int reactor_run(struct reactor *r) {
    r->running = 1;
    int dispatched = 0;
    while (r->running) {
        struct epoll_event evs[MAX_FDS];
        int n = epoll_wait(r->epfd, evs, MAX_FDS, -1);
        for (int i = 0; i < n; i++) {
            struct entry *e = find(r, evs[i].data.fd);   // fd -> handler + data
            if (e) { e->cb(r, e->fd, e->data); dispatched++; }
        }
    }
    return dispatched;
}
```

The loop is tiny and never changes. Each pass waits with no timeout, then hands every ready
descriptor to its handler. A handler ends the whole loop by calling `reactor_stop`, which
clears `running` so the `while` exits after the current batch. (Production reactors store a
pointer in `evs[i].data.ptr` instead of looking the fd up, making dispatch O(1); the
lookup here keeps the example short.)

## Wiring handlers to the loop

Here is a reactor serving two different descriptors at once: a `timerfd` that fires three
times and an `eventfd` used to stop. The timer's handler counts ticks and, on the third,
posts to the eventfd; the eventfd's handler stops the loop. Neither handler knows about the
other except through the descriptors, and the loop knows about neither.

```c
#define _GNU_SOURCE
#include "reactor.h"
#include <stdio.h>
#include <stdint.h>
#include <unistd.h>
#include <sys/eventfd.h>
#include <sys/timerfd.h>

static int ticks = 0;
static int efd;

static void on_timer(struct reactor *r, int fd, void *data) {
    (void)data;
    uint64_t exp;
    read(fd, &exp, sizeof exp);              // drain the timerfd
    ticks++;
    printf("timer handler: tick %d\n", ticks);
    if (ticks == 3) {                        // after three ticks, post a wakeup
        uint64_t one = 1;
        write(efd, &one, sizeof one);
        reactor_del(r, fd);
    }
}

static void on_wakeup(struct reactor *r, int fd, void *data) {
    (void)data;
    uint64_t v;
    read(fd, &v, sizeof v);                  // drain the eventfd
    printf("wakeup handler: value %llu, stopping\n", (unsigned long long)v);
    reactor_stop(r);
}

int main(void) {
    struct reactor *r = reactor_new();

    int tfd = timerfd_create(CLOCK_MONOTONIC, 0);
    struct itimerspec spec = {
        .it_value    = { .tv_sec = 0, .tv_nsec = 10000000 },
        .it_interval = { .tv_sec = 0, .tv_nsec = 10000000 },
    };
    timerfd_settime(tfd, 0, &spec, nullptr);
    efd = eventfd(0, 0);

    reactor_add(r, tfd, on_timer, nullptr);
    reactor_add(r, efd, on_wakeup, nullptr);

    int n = reactor_run(r);
    printf("reactor dispatched %d events\n", n);

    reactor_free(r);
    close(tfd);
    close(efd);
    return 0;
}
```

```console
$ gcc -std=c23 -Wall -Wextra reactor.c main.c -o prog
$ ./prog
timer handler: tick 1
timer handler: tick 2
timer handler: tick 3
wakeup handler: value 1, stopping
reactor dispatched 4 events
```

Four events: three timer ticks and one wakeup. Follow the control flow and the pattern is
clear. The loop waited; the timerfd became ready; the loop found `on_timer` and called it;
`on_timer` drained the timer and counted. On the third tick it posted to the eventfd and
removed itself, so the next wait returned the eventfd; the loop called `on_wakeup`, which
stopped the loop. Adding a socket to this server is one more `reactor_add` and one more
handler function. The loop, the thing that is genuinely hard to get right, is written once.

Two rules every handler obeys. It must **drain** its descriptor, reading until `EAGAIN`,
because the loop will not return to the same descriptor until it signals readiness again.
And it must **return quickly**, because the loop is single-threaded: while one handler runs,
no other descriptor is served, so a handler that blocks or loops for a long time freezes
the whole server. Long work belongs on a worker thread that posts back to the loop through
an eventfd, exactly the wakeup descriptor you just saw.

```quiz
id: reactor-roles
question: In the reactor pattern, what does the dispatch loop know about what a handler does?
options:
  - text: Nothing; it only waits, finds the ready descriptors, and calls the handler registered for each.
    correct: true
    why: "The separation is the point: the loop dispatches, handlers do the work, and neither depends on the other's logic."
  - text: It knows each handler's protocol so it can parse the bytes before calling it.
    why: Parsing is the handler's job; the loop only routes readiness to the handler and stays generic.
  - text: It runs each handler on its own thread, so it must know their thread-safety needs.
    why: A basic reactor is single-threaded; the loop calls handlers in turn, not on separate threads.
  - text: It decides which handler to call based on the bytes available, not the descriptor.
    why: Dispatch is by descriptor identity (the data field epoll returns), not by inspecting the payload.
explain: The loop's only job is to wait and route a ready descriptor to its registered handler. It stays generic, so adding a new kind of descriptor is a new handler, not a change to the loop.
```

```quiz
id: reactor-blocking-trace
question: "One handler in a single-threaded reactor does a long blocking computation before returning. What happens to the other descriptors meanwhile?"
options:
  - text: They are not served at all until the handler returns, because the one loop thread is stuck inside it.
    correct: true
    why: A reactor dispatches handlers on its single thread; a handler that does not return starves every other descriptor.
  - text: epoll runs them in parallel on kernel threads while the handler works.
    why: epoll does not run handlers; your single thread does, one at a time, so a slow handler blocks the rest.
  - text: The loop interrupts the slow handler after a timeout and moves on.
    why: There is no preemption; the loop only regains control when the handler returns.
  - text: The other descriptors' events are lost.
    why: The events stay pending and are reported once the loop runs again; they are delayed, not lost, but the delay is the problem.
explain: "A reactor is single-threaded: while a handler runs, nothing else is served. Keep handlers short and move long work to a worker thread that signals the loop through an eventfd."
```

## Implement the dispatch loop

```task
id: reactor-run
title: Write the reactor's dispatch loop
goal: |
  In `~/lab/event-driven-io/reactor`, the reactor is built except for its dispatch loop:
  `reactor_run` in `reactor.c` is a stub that returns 0. Implement it so that it runs an
  `epoll_wait` loop (with a `-1` timeout) while the reactor is running, calls the handler
  registered for each ready descriptor via `find`, counts each handler call, and returns
  that count when stopped. The provided `find`, `reactor_add`, `reactor_stop` and the
  `struct reactor` fields `epfd` and `running` are what you need.
hints:
  - "Set `r->running = 1`, then loop while it is true calling `epoll_wait(r->epfd, evs, MAX_FDS, -1)`."
  - "For each returned event, `find(r, evs[i].data.fd)` gives the entry; call `e->cb(r, e->fd, e->data)`."
  - "Count every handler call and return the total after the loop ends."
folder: /home/learner/lab/event-driven-io/reactor
setup: |
  mkdir -p /home/learner/lab/event-driven-io/reactor
  cd /home/learner/lab/event-driven-io/reactor
  [ -f reactor.h ] || cat > reactor.h <<'H'
  #ifndef REACTOR_H
  #define REACTOR_H

  struct reactor;
  typedef void (*handler_fn)(struct reactor *r, int fd, void *data);

  struct reactor *reactor_new(void);
  int  reactor_add(struct reactor *r, int fd, handler_fn cb, void *data);
  void reactor_del(struct reactor *r, int fd);
  void reactor_stop(struct reactor *r);
  /* Dispatch ready fds to their handlers until a handler calls reactor_stop.
     Returns the number of handler calls made. */
  int  reactor_run(struct reactor *r);
  void reactor_free(struct reactor *r);

  #endif
  H
  [ -f reactor.c ] || cat > reactor.c <<'C'
  #define _GNU_SOURCE
  #include "reactor.h"
  #include <stdlib.h>
  #include <unistd.h>
  #include <sys/epoll.h>

  #define MAX_FDS 64
  struct entry { int fd; handler_fn cb; void *data; };
  struct reactor { int epfd; int running; struct entry handlers[MAX_FDS]; int n; };

  struct reactor *reactor_new(void) {
      struct reactor *r = calloc(1, sizeof *r);
      if (!r) return nullptr;
      r->epfd = epoll_create1(0);
      return r;
  }
  int reactor_add(struct reactor *r, int fd, handler_fn cb, void *data) {
      if (r->n >= MAX_FDS) return -1;
      struct epoll_event ev = { .events = EPOLLIN, .data.fd = fd };
      if (epoll_ctl(r->epfd, EPOLL_CTL_ADD, fd, &ev) < 0) return -1;
      r->handlers[r->n++] = (struct entry){ fd, cb, data };
      return 0;
  }
  static struct entry *find(struct reactor *r, int fd) {
      for (int i = 0; i < r->n; i++)
          if (r->handlers[i].fd == fd) return &r->handlers[i];
      return nullptr;
  }
  void reactor_del(struct reactor *r, int fd) {
      epoll_ctl(r->epfd, EPOLL_CTL_DEL, fd, nullptr);
      for (int i = 0; i < r->n; i++)
          if (r->handlers[i].fd == fd) { r->handlers[i] = r->handlers[--r->n]; return; }
  }
  void reactor_stop(struct reactor *r) { r->running = 0; }

  int reactor_run(struct reactor *r) {
      (void)find;
      (void)r;
      return 0;   /* TODO: epoll_wait loop that dispatches ready fds to handlers */
  }

  void reactor_free(struct reactor *r) {
      if (!r) return;
      close(r->epfd);
      free(r);
  }
  C
  [ -f main.c ] || cat > main.c <<'C'
  #include "reactor.h"
  #include <stdio.h>
  int main(void) { struct reactor *r = reactor_new(); reactor_free(r); printf("reactor\n"); return 0; }
  C
checks:
  - name: the loop dispatches until stopped and routes each fd to its handler
    run: |
      cy-test /home/learner/lab/event-driven-io/reactor <<'T'
      #define _GNU_SOURCE
      #include <cy/assert.h>
      #include <stdint.h>
      #include <unistd.h>
      #include <sys/eventfd.h>
      #include "reactor.h"

      static int hits = 0;
      static void on_tick(struct reactor *r, int fd, void *data) {
          (void)data;
          uint64_t v; read(fd, &v, sizeof v);
          hits++;
          if (hits < 3) { uint64_t one = 1; write(fd, &one, sizeof one); }
          else reactor_stop(r);
      }
      CY_TEST(dispatches_until_stop) {
          hits = 0;
          struct reactor *r = reactor_new();
          int efd = eventfd(0, 0);
          uint64_t one = 1; write(efd, &one, sizeof one);
          reactor_add(r, efd, on_tick, nullptr);
          int n = reactor_run(r);
          CY_ASSERT_EQ(hits, 3);
          CY_ASSERT_EQ(n, 3);
          reactor_free(r);
          close(efd);
      }
      static int flag_a = 0, flag_b = 0;
      static void on_a(struct reactor *r, int fd, void *data) {
          (void)data; uint64_t v; read(fd, &v, sizeof v);
          flag_a = 1; if (flag_a && flag_b) reactor_stop(r);
      }
      static void on_b(struct reactor *r, int fd, void *data) {
          (void)data; uint64_t v; read(fd, &v, sizeof v);
          flag_b = 1; if (flag_a && flag_b) reactor_stop(r);
      }
      CY_TEST(routes_to_right_handler) {
          flag_a = flag_b = 0;
          struct reactor *r = reactor_new();
          int a = eventfd(0, 0), b = eventfd(0, 0);
          uint64_t one = 1; write(a, &one, sizeof one); write(b, &one, sizeof one);
          reactor_add(r, a, on_a, nullptr);
          reactor_add(r, b, on_b, nullptr);
          int n = reactor_run(r);
          CY_ASSERT(flag_a);
          CY_ASSERT(flag_b);
          CY_ASSERT_EQ(n, 2);
          reactor_free(r);
          close(a); close(b);
      }
      T
    expect: ok
solution: |
  cd /home/learner/lab/event-driven-io/reactor
  cat > reactor.c <<'C'
  #define _GNU_SOURCE
  #include "reactor.h"
  #include <stdlib.h>
  #include <unistd.h>
  #include <sys/epoll.h>

  #define MAX_FDS 64
  struct entry { int fd; handler_fn cb; void *data; };
  struct reactor { int epfd; int running; struct entry handlers[MAX_FDS]; int n; };

  struct reactor *reactor_new(void) {
      struct reactor *r = calloc(1, sizeof *r);
      if (!r) return nullptr;
      r->epfd = epoll_create1(0);
      return r;
  }
  int reactor_add(struct reactor *r, int fd, handler_fn cb, void *data) {
      if (r->n >= MAX_FDS) return -1;
      struct epoll_event ev = { .events = EPOLLIN, .data.fd = fd };
      if (epoll_ctl(r->epfd, EPOLL_CTL_ADD, fd, &ev) < 0) return -1;
      r->handlers[r->n++] = (struct entry){ fd, cb, data };
      return 0;
  }
  static struct entry *find(struct reactor *r, int fd) {
      for (int i = 0; i < r->n; i++)
          if (r->handlers[i].fd == fd) return &r->handlers[i];
      return nullptr;
  }
  void reactor_del(struct reactor *r, int fd) {
      epoll_ctl(r->epfd, EPOLL_CTL_DEL, fd, nullptr);
      for (int i = 0; i < r->n; i++)
          if (r->handlers[i].fd == fd) { r->handlers[i] = r->handlers[--r->n]; return; }
  }
  void reactor_stop(struct reactor *r) { r->running = 0; }

  int reactor_run(struct reactor *r) {
      r->running = 1;
      int dispatched = 0;
      while (r->running) {
          struct epoll_event evs[MAX_FDS];
          int n = epoll_wait(r->epfd, evs, MAX_FDS, -1);
          for (int i = 0; i < n; i++) {
              struct entry *e = find(r, evs[i].data.fd);
              if (e) { e->cb(r, e->fd, e->data); dispatched++; }
          }
      }
      return dispatched;
  }

  void reactor_free(struct reactor *r) {
      if (!r) return;
      close(r->epfd);
      free(r);
  }
  C
  cy-build .
```

````mistakes
The reactor inherits every descriptor rule, and the one it punishes hardest is forgetting
to drain. Here a handler never reads its eventfd:

```c
static void on_wakeup(struct reactor *r, int fd, void *data) {
    (void)fd; (void)data;
    fired++;
    printf("wakeup handler fired (%d)\n", fired);
    /* BUG: never reads fd, so it stays readable and epoll reports it again */
    if (fired == 3) reactor_stop(r);
}
```

```console
$ ./busy
wakeup handler fired (1)
wakeup handler fired (2)
wakeup handler fired (3)
one post, but reactor dispatched 3 events
```

One `write` to the eventfd, but the handler ran three times, because level-triggered
`epoll` keeps reporting a descriptor that still has unread data. Left uncapped this is a
busy loop that pins a core, the handler called again and again for a byte it never
consumes. Every handler must drain its descriptor before it returns.
````
